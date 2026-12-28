import AVFoundation
import Foundation
import JavaScriptCore

// MARK: - 正则文本规则（显示 / 提示词双向）

enum RegexTextEngine {
    static func apply(_ text: String, rules: [TextRule], depth: Int) -> String {
        guard !text.isEmpty, !rules.isEmpty else { return text }
        var out = text
        for rule in rules where rule.enabled {
            if let minD = rule.minDepth, depth < minD { continue }
            if let maxD = rule.maxDepth, depth > maxD { continue }
            guard !rule.pattern.isEmpty else { continue }
            var opts: NSRegularExpression.Options = []
            if rule.flags.contains("i") { opts.insert(.caseInsensitive) }
            if rule.flags.contains("m") { opts.insert(.anchorsMatchLines) }
            if rule.flags.contains("s") { opts.insert(.dotMatchesLineSeparators) }
            guard let re = try? NSRegularExpression(pattern: rule.pattern, options: opts) else { continue }
            let template = rule.replacement.replacingOccurrences(of: "{{match}}", with: "$0")
            let ns = out as NSString
            if rule.flags.contains("g") {
                out = re.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: ns.length), withTemplate: template)
            } else if let m = re.firstMatch(in: out, range: NSRange(location: 0, length: ns.length)) {
                out = ns.replacingCharacters(in: m.range, with: re.replacementString(for: m, in: out, offset: 0, template: template))
            }
        }
        return out
    }

    static func applyDisplay(_ text: String, rules: [TextRule], role: String, depth: Int) -> String {
        let filtered = rules.filter { r in
            guard r.runOnDisplay else { return false }
            switch r.scope {
            case "assistant": return role == "assistant"
            case "user": return role == "user"
            default: return true
            }
        }
        return apply(text, rules: filtered, depth: depth)
    }

    /// 解析 SillyTavern 正则脚本 JSON（支持数组或 { regex_scripts: [...] }）为 TextRule。
    static func importSTRegexJSON(_ data: Data) -> [TextRule] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let list = (obj as? [Any]) ?? JSONField.list(JSONField.dict(obj)["regex_scripts"])
        var out: [TextRule] = []
        for item in list {
            guard let d = item as? [String: Any] else { continue }
            let findRaw = JSONField.string(d["findRegex"])
            guard !findRaw.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let disabled = JSONField.bool(d["disabled"])
            var pattern = findRaw, flags = ""
            let trimmed = findRaw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("/") {
                let body = Array(trimmed.dropFirst())
                var closing: Int? = nil
                var j = body.count - 1
                while j >= 0 {
                    if body[j] == "/" {
                        var backslashes = 0
                        var k = j - 1
                        while k >= 0 && body[k] == "\\" { backslashes += 1; k -= 1 }
                        if backslashes % 2 == 0 { closing = j; break }
                    }
                    j -= 1
                }
                if let closing, closing + 1 <= body.count {
                    pattern = String(body[0..<closing]).replacingOccurrences(of: "\\/", with: "/")
                    flags = String(body[(closing + 1)...])
                }
            }
            let placements = JSONField.list(d["placement"]).map { JSONField.int($0) }
            let markdownOnly = JSONField.bool(d["markdownOnly"])
            let promptOnly = JSONField.bool(d["promptOnly"])
            // ST placement: 1=用户输入,2=AI输出,3=斜杠命令,5=世界书,6=思考
            let scope: String
            if placements.isEmpty { scope = "assistant" }
            else if placements.contains(2) && placements.contains(1) { scope = "both" }
            else if placements.contains(2) { scope = "assistant" }
            else if placements.contains(1) { scope = "user" }
            else { scope = "both" }
            let rule = TextRule(
                id: "rule-\(UUID().uuidString.lowercased())",
                name: JSONField.string(d["scriptName"]).isEmpty ? JSONField.string(d["name"], default: "ST 正则") : JSONField.string(d["scriptName"]),
                pattern: pattern,
                flags: flags,
                replacement: JSONField.string(d["replaceString"]).isEmpty ? JSONField.string(d["replacement"]) : JSONField.string(d["replaceString"]),
                enabled: !disabled,
                scope: scope,
                runOnPrompt: promptOnly || !markdownOnly,
                runOnDisplay: !promptOnly,
                minDepth: nil,
                maxDepth: nil
            )
            guard !rule.pattern.isEmpty else { continue }
            out.append(rule)
        }
        return out
    }

    static func exportSTRegexJSON(_ rules: [TextRule]) -> Data? {
        let arr: [[String: Any]] = rules.map { r in
            ["id": r.id, "scriptName": r.name, "findRegex": "/\(r.pattern)/\(r.flags)", "replaceString": r.replacement, "placement": r.scope == "both" ? [1, 2] : (r.scope == "user" ? [1] : [2]), "disabled": !r.enabled, "markdownOnly": !r.runOnPrompt, "promptOnly": false]
        }
        return try? JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

// MARK: - 扩展脚本运行时（macOS 内置 JavaScriptCore，无网络/DOM 宿主对象）

struct ExtensionHookResult {
    let text: String?
    let error: String?
}

enum ExtensionRuntime {
    static func execute(script: String, hook: String, text: String, messages: [[String: String]], worldEntries: [[String: Any]] = [], characterName: String = "", userName: String = "", generationType: String = "chat") -> ExtensionHookResult {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ExtensionHookResult(text: text, error: nil) }
        let context: [String: Any] = [
            "hook": hook, "text": text, "messages": messages,
            "worldEntries": worldEntries, "characterName": characterName,
            "userName": userName, "generationType": generationType
        ]
        guard let ctxData = try? JSONSerialization.data(withJSONObject: context),
              let ctxJSON = String(data: ctxData, encoding: .utf8),
              let scriptData = try? JSONSerialization.data(withJSONObject: [trimmed]),
              let scriptJSONArr = String(data: scriptData, encoding: .utf8) else {
            return ExtensionHookResult(text: text, error: "扩展脚本上下文序列化失败")
        }
        // scriptJSONArr 是 ["..."]，取出内部 JSON 字符串字面量即可安全嵌入 JS。
        let scriptLiteral = String(scriptJSONArr.dropFirst().dropLast())
        let bootstrap = """
        (() => {
          "use strict";
          const deepFreeze = (value) => {
            if (value && typeof value === "object" && !Object.isFrozen(value)) {
              Object.freeze(value);
              for (const key of Object.keys(value)) deepFreeze(value[key]);
            }
            return value;
          };
          const context = deepFreeze(JSON.parse(\(String(data: try! JSONSerialization.data(withJSONObject: [ctxJSON]), encoding: .utf8)!.dropFirst().dropLast())));
          try {
            const run = new Function("context", \(scriptLiteral));
            const result = run(context);
            if (result && typeof result.then === "function") return JSON.stringify({ __error: "扩展脚本必须同步返回结果" });
            return JSON.stringify({ __ok: true, result: result === undefined ? null : result });
          } catch (e) {
            return JSON.stringify({ __error: String(e && e.message ? e.message : e) });
          }
        })()
        """
        guard let js = JSContext() else { return ExtensionHookResult(text: text, error: "JavaScriptCore 初始化失败") }
        var evalError: JSValue?
        js.exceptionHandler = { _, value in evalError = value }
        let result = js.evaluateScript(bootstrap)
        if let evalError { return ExtensionHookResult(text: text, error: evalError.toString() ?? "扩展脚本异常") }
        guard let jsonString = result?.toString(),
              let data = jsonString.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ExtensionHookResult(text: text, error: "扩展脚本返回格式无效")
        }
        if let err = obj["__error"] as? String { return ExtensionHookResult(text: text, error: err) }
        if let s = obj["result"] as? String { return ExtensionHookResult(text: s, error: nil) }
        if let d = obj["result"] as? [String: Any], let s = d["text"] as? String { return ExtensionHookResult(text: s, error: nil) }
        return ExtensionHookResult(text: text, error: nil)
    }
}

// MARK: - TTS（OpenAI 兼容 /audio/speech）

enum TTSEngineError: LocalizedError {
    case invalidURL(String)
    case invalidInput(String)
    case http(status: Int, body: String)
    case server(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw): return "TTS 接口地址无效：\(raw)"
        case .invalidInput(let m): return m
        case .http(let status, let body): return "TTS 返回 HTTP \(status)\(body.isEmpty ? "" : "：\(String(body.prefix(220)))")"
        case .server(let m): return m
        }
    }
}

enum TTSEngine {
    static let voices = ["alloy", "echo", "fable", "onyx", "nova", "shimmer"]
    static let formats = ["mp3", "wav", "opus", "aac", "flac"]

    static func endpointURL(baseURL: String) throws -> URL {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        for suffix in ["/chat/completions", "/completions", "/audio/speech"] {
            if trimmed.lowercased().hasSuffix(suffix) {
                trimmed = String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            }
        }
        guard var comps = URLComponents(string: trimmed), let scheme = comps.scheme?.lowercased(), scheme == "http" || scheme == "https", let host = comps.host, !host.isEmpty else {
            throw TTSEngineError.invalidURL(baseURL)
        }
        trimmed += "/audio/speech"
        comps = URLComponents(string: trimmed) ?? comps
        guard let url = comps.url else { throw TTSEngineError.invalidURL(baseURL) }
        return url
    }

    static func splitSegments(_ text: String, maxChars: Int = 380) -> [String] {
        let cleaned = MessageTextSanitizer.displayText(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        var segments: [String] = []
        var current = ""
        let boundaries = CharacterSet(charactersIn: "。！？!?；;\n")
        for ch in cleaned {
            current.append(ch)
            if boundaries.contains(ch.unicodeScalars.first!) || current.count >= maxChars {
                let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { segments.append(t) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { segments.append(tail) }
        return segments
    }

    static func synthesize(provider: ProviderConfig, apiKey: String, model: String, voice: String, speed: Double, format: String, text: String) async throws -> Data {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw TTSEngineError.invalidInput("朗读文本为空。") }
        guard t.count <= 4096 else { throw TTSEngineError.invalidInput("单段朗读文本超过 4096 字上限。") }
        let url = try endpointURL(baseURL: provider.baseURL)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let body: [String: Any] = [
            "model": model.isEmpty ? "tts-1" : model,
            "input": t,
            "voice": voice.isEmpty ? "alloy" : voice,
            "speed": max(0.25, min(4.0, speed)),
            "response_format": format.isEmpty ? "mp3" : format
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw TTSEngineError.server("TTS 请求失败：\(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else { throw TTSEngineError.server("TTS 没有返回 HTTP 响应") }
        guard (200..<300).contains(http.statusCode) else {
            throw TTSEngineError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        guard !data.isEmpty else { throw TTSEngineError.server("TTS 返回空音频") }
        return data
    }
}

final class TTSPlayerBox {
    static let shared = TTSPlayerBox()
    var player: AVAudioPlayer?
    var task: Task<Void, Never>?
}

extension Store {
    func stopSpeaking() {
        TTSPlayerBox.shared.task?.cancel()
        TTSPlayerBox.shared.task = nil
        TTSPlayerBox.shared.player?.stop()
        TTSPlayerBox.shared.player = nil
        isSpeaking = false
        ttsNotice = "已停止朗读。"
    }

    private func ttsDirectories() -> (audio: URL, speech: URL) {
        (dataDirectory.appendingPathComponent("tts"), dataDirectory.appendingPathComponent("tts-speech"))
    }

    /// 朗读一段文本（分段请求并顺序播放）；支持角色音色映射按角色名传 voice。
    func speakText(_ rawText: String, characterName: String = "", voice overrideVoice: String? = nil) {
        let segments = TTSEngine.splitSegments(rawText)
        guard !segments.isEmpty else { ttsNotice = "没有可朗读的文本。"; return }
        stopSpeaking()
        let model = currentModelForSession
        guard let provider = providerForModel(model) else { ttsNotice = "没有可用 API 通道。"; return }
        let key = resolveAPIKey(for: provider)
        if provider.protocolName.lowercased() != "ollama" && key.isEmpty && !isLocalBaseURL(provider.baseURL) {
            ttsNotice = "当前通道缺少 API Key，无法调用 TTS。"; return
        }
        let voice = overrideVoice ?? ttsVoice
        let fmt = ttsFormat.isEmpty ? "mp3" : ttsFormat
        let speed = ttsSpeed
        let speechModel = ttsModel
        let dirs = ttsDirectories()
        isSpeaking = true
        ttsNotice = "正在合成语音（\(segments.count) 段）…"
        TTSPlayerBox.shared.task = Task { [weak self] in
            do {
                var urls: [URL] = []
                try FileManager.default.createDirectory(at: dirs.speech, withIntermediateDirectories: true)
                for (idx, seg) in segments.enumerated() {
                    try Task.checkCancellation()
                    let data = try await TTSEngine.synthesize(provider: provider, apiKey: key, model: speechModel, voice: voice, speed: speed, format: fmt, text: seg)
                    let url = dirs.speech.appendingPathComponent("speech-\(UUID().uuidString.lowercased())-\(idx).\(fmt)")
                    try data.write(to: url, options: .atomic)
                    urls.append(url)
                }
                try await MainActor.run {
                    guard let self else { return }
                    self.ttsNotice = "正在播放（\(urls.count) 段）…"
                    self.playTTSQueue(urls)
                }
            } catch is CancellationError {
                await MainActor.run { self?.isSpeaking = false; self?.ttsNotice = "已取消朗读。" }
            } catch {
                await MainActor.run { self?.isSpeaking = false; self?.ttsNotice = "朗读失败：\(error.localizedDescription)" }
            }
        }
    }

    private func playTTSQueue(_ urls: [URL]) {
        guard let first = urls.first else { isSpeaking = false; return }
        do {
            let player = try AVAudioPlayer(contentsOf: first)
            TTSPlayerBox.shared.player = player
            if player.play() {
                // 顺序播放下一段：asyncAfter 简化；循环等待播放结束。
                DispatchQueue.global().async { [weak self] in
                    while player.isPlaying { Thread.sleep(forTimeInterval: 0.2) }
                    Task { @MainActor [weak self] in
                        guard let self, self.isSpeaking else { return }
                        let rest = Array(urls.dropFirst())
                        if rest.isEmpty {
                            self.isSpeaking = false
                            self.ttsNotice = "朗读完成。"
                        } else {
                            self.playTTSQueue(rest)
                        }
                    }
                }
            }
        } catch {
            isSpeaking = false
            ttsNotice = "播放失败：\(error.localizedDescription)"
        }
    }

    func speakLastAssistantMessage() {
        guard let msg = lastAssistantMessage else { ttsNotice = "没有可朗读的角色回复。"; return }
        speakText(msg.content, characterName: currentCharacter?.name ?? msg.speakerName)
    }

    func autoSpeakLastAssistantIfNeeded() {
        guard ttsAutoRead, let msg = lastAssistantMessage, !msg.excludeFromContext, !msg.content.isEmpty else { return }
        speakText(msg.content, characterName: currentCharacter?.name ?? msg.speakerName)
    }
}
