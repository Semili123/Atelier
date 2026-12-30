import AVFoundation
import AppKit
import Foundation
import JavaScriptCore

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
        let result = js.atelierEvaluate(bootstrap)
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
    case modelUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw): return "本地推理地址无效：\(raw)"
        case .invalidInput(let m): return m
        case .http(let status, let body): return "TTS 返回 HTTP \(status)\(body.isEmpty ? "" : "：\(String(body.prefix(220)))")"
        case .server(let m): return m
        case .modelUnavailable(let m): return m
        }
    }
}

/// 本地 TTS：macOS 系统语音 + 导入的本地模型（Piper ONNX / GPT-SoVITS / 本地 OpenAI 兼容）。
enum TTSEngine {
    /// 载入持久化设置时归一 TTS 引擎与模型选择：没有本地模型就回退系统语音；选中模型失效则回退第一个模型。
    static func normalizedLoadedSelection(engineKind: String, modelIds: [String], selectedId: String) -> (engineKind: String, selectedId: String) {
        guard !modelIds.isEmpty else {
            return ("system", "")
        }
        let engine = engineKind == "localModel" ? "localModel" : "system"
        if modelIds.contains(selectedId) { return (engine, selectedId) }
        return (engine, modelIds[0])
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

    static func systemVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().sorted { a, b in
            let aZh = a.language.lowercased().hasPrefix("zh")
            let bZh = b.language.lowercased().hasPrefix("zh")
            if aZh != bZh { return aZh && !bZh }
            if a.language != b.language { return a.language < b.language }
            return a.name < b.name
        }
    }

    private static func resolve(_ raw: String, base: URL) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        if t.hasPrefix("/") { return t }
        if t.hasPrefix("~") { return (t as NSString).expandingTildeInPath }
        return base.appendingPathComponent(t).standardizedFileURL.path
    }

    private static func normalizedKind(_ raw: String) -> String? {
        let k = raw.lowercased()
        if k.isEmpty { return nil }
        if k.contains("piper") { return "piper" }
        if k.contains("sovits") || k.contains("gpt-sovits") || k.contains("gpt_sovits") || k.contains("sovits4") { return "gpt-sovits" }
        if k.contains("openai") || k.contains("kokoro") || k.contains("local-api") || k.contains("http") { return "openai-local" }
        return nil
    }

    private static func manifestModel(dict: [String: Any], base: URL, fallbackName: String) -> LocalTTSModel? {
        let engineRaw = JSONField.string(dict["engine"]).isEmpty ? JSONField.string(dict["kind"]) : JSONField.string(dict["engine"])
        let kind = normalizedKind(engineRaw)
            ?? (dict["model_path"] != nil || dict["modelPath"] != nil ? "piper" : nil)
            ?? (dict["endpoint"] != nil || dict["base_url"] != nil || dict["api_url"] != nil ? "openai-local" : nil)
            ?? (dict["ref_audio_path"] != nil || dict["reference_audio"] != nil || dict["referenceAudio"] != nil ? "gpt-sovits" : nil)
        guard let kind else { return nil }
        let name = JSONField.string(dict["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawModelPath = JSONField.string(dict["modelPath"]).isEmpty ? JSONField.string(dict["model_path"]) : JSONField.string(dict["modelPath"])
        let modelPath = kind == "openai-local" && rawModelPath.hasPrefix("http") ? "" : resolve(rawModelPath, base: base)
        let modelName = JSONField.string(dict["model"]).isEmpty ? JSONField.string(dict["modelName"]) : JSONField.string(dict["model"])
        var endpoint = JSONField.string(dict["endpoint"])
        if endpoint.isEmpty { endpoint = JSONField.string(dict["base_url"]) }
        if endpoint.isEmpty { endpoint = JSONField.string(dict["api_url"]) }
        if endpoint.isEmpty { endpoint = kind == "gpt-sovits" ? "http://127.0.0.1:9880" : (kind == "openai-local" ? "http://127.0.0.1:8880/v1" : "") }
        let refRaw = JSONField.string(dict["referenceAudio"]).isEmpty ? JSONField.string(dict["ref_audio_path"]) : JSONField.string(dict["referenceAudio"])
        if refRaw.isEmpty { _ = JSONField.string(dict["reference_audio"]) }
        let refAudio = resolve(JSONField.string(dict["referenceAudio"]).isEmpty ? (JSONField.string(dict["ref_audio_path"]).isEmpty ? JSONField.string(dict["reference_audio"]) : JSONField.string(dict["ref_audio_path"])) : JSONField.string(dict["referenceAudio"]), base: base)
        let refText = JSONField.string(dict["referenceText"]).isEmpty ? (JSONField.string(dict["prompt_text"]).isEmpty ? JSONField.string(dict["reference_text"]) : JSONField.string(dict["prompt_text"])) : JSONField.string(dict["referenceText"])
        return LocalTTSModel(
            name: name.isEmpty ? fallbackName : name,
            kind: kind,
            modelPath: modelPath,
            modelName: modelName,
            executablePath: resolve(JSONField.string(dict["executablePath"]).isEmpty ? JSONField.string(dict["executable"]) : JSONField.string(dict["executablePath"]), base: base),
            endpoint: endpoint,
            voice: JSONField.string(dict["voice"]),
            referenceAudio: refAudio,
            referenceText: refText,
            promptLang: JSONField.string(dict["promptLang"]).isEmpty ? (JSONField.string(dict["prompt_lang"]).isEmpty ? "zh" : JSONField.string(dict["prompt_lang"])) : JSONField.string(dict["promptLang"]),
            notes: JSONField.string(dict["notes"])
        )
    }

    /// 从模型文件、模型目录或 manifest JSON 自动识别并生成可导入的本地 TTS 模型。
    static func detectModel(at url: URL) -> LocalTTSModel? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        let base = isDir.boolValue ? url : url.deletingLastPathComponent()
        let folderName = base.lastPathComponent

        if !isDir.boolValue {
            let ext = url.pathExtension.lowercased()
            if ext == "json" {
                guard let data = try? Data(contentsOf: url),
                      let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
                return manifestModel(dict: dict, base: base, fallbackName: folderName)
            }
            if ext == "onnx" {
                let exe = executableCandidate(in: base)
                return LocalTTSModel(name: folderName, kind: "piper", modelPath: url.path, executablePath: exe)
            }
            return nil
        }

        // 1) manifest 文件优先
        let fileNames = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
        for manifestName in ["tts-model.json", "model.json", "tts.json"] {
            if fileNames.contains(manifestName), let data = try? Data(contentsOf: url.appendingPathComponent(manifestName)),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let m = manifestModel(dict: dict, base: url, fallbackName: folderName) {
                return m
            }
        }
        if fileNames.contains("config.json"), let data = try? Data(contentsOf: url.appendingPathComponent("config.json")),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let m = manifestModel(dict: dict, base: url, fallbackName: folderName) {
            return m
        }

        // 2) Piper ONNX
        if let onnx = fileNames.first(where: { $0.lowercased().hasSuffix(".onnx") && !$0.hasPrefix(".") && fm.fileExists(atPath: url.appendingPathComponent($0 + ".json").path) })
            ?? fileNames.first(where: { $0.lowercased().hasSuffix(".onnx") && !$0.hasPrefix(".") }) {
            let modelURL = url.appendingPathComponent(onnx)
            return LocalTTSModel(name: folderName, kind: "piper", modelPath: modelURL.path, executablePath: executableCandidate(in: url))
        }

        // 3) GPT-SoVITS 权重 + 参考音频
        if let ckpt = fileNames.first(where: { let e = URL(fileURLWithPath: $0).pathExtension.lowercased(); return (e == "ckpt" || e == "pth") && !$0.hasPrefix(".") }) {
            let audioExts: Set<String> = ["wav", "mp3", "m4a", "flac", "ogg"]
            let refAudio = fileNames.first(where: { audioExts.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }).map { url.appendingPathComponent($0).path } ?? ""
            var refText = ""
            for txt in ["reference.txt", "prompt.txt", "ref.txt"] {
                if let t = try? String(contentsOf: url.appendingPathComponent(txt), encoding: .utf8) {
                    refText = t.trimmingCharacters(in: .whitespacesAndNewlines); break
                }
            }
            return LocalTTSModel(
                name: folderName, kind: "gpt-sovits",
                modelPath: url.appendingPathComponent(ckpt).path,
                endpoint: "http://127.0.0.1:9880",
                referenceAudio: refAudio, referenceText: refText, promptLang: "zh",
                notes: "导入 GPT-SoVITS 权重；需启动本地 GPT-SoVITS API（v2 /tts），参考音频与文本可在下方调整。"
            )
        }
        return nil
    }

    private static func executableCandidate(in folder: URL) -> String {
        let fm = FileManager.default
        for rel in ["piper", "bin/piper", "piper/piper", "piper-tts"] {
            let p = folder.appendingPathComponent(rel).path
            if fm.isExecutableFile(atPath: p) { return p }
        }
        for p in ["/opt/homebrew/bin/piper", "/usr/local/bin/piper", "/opt/homebrew/bin/piper-tts", "/usr/local/bin/piper-tts"] {
            if fm.isExecutableFile(atPath: p) { return p }
        }
        return ""
    }

    static func piperExecutable(for model: LocalTTSModel) -> String? {
        let fm = FileManager.default
        if !model.executablePath.isEmpty && fm.isExecutableFile(atPath: model.executablePath) { return model.executablePath }
        if !model.modelPath.isEmpty {
            let folder = URL(fileURLWithPath: model.modelPath).deletingLastPathComponent()
            let found = executableCandidate(in: folder)
            if !found.isEmpty { return found }
        }
        return nil
    }

    // MARK: - 本地推理

    static func synthesizeLocal(model: LocalTTSModel, speed: Double, text: String) async throws -> Data {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw TTSEngineError.invalidInput("朗读文本为空。") }
        guard t.count <= 4096 else { throw TTSEngineError.invalidInput("单段朗读文本超过 4096 字上限。") }
        switch model.kind.lowercased() {
        case "piper": return try await synthesizePiper(model: model, speed: speed, text: t)
        case "gpt-sovits": return try await synthesizeGptSoVITS(model: model, speed: speed, text: t)
        case "openai-local": return try await synthesizeOpenAICompatible(model: model, speed: speed, text: t)
        default: throw TTSEngineError.modelUnavailable("暂不支持的本地 TTS 模型类型：\(model.kind)")
        }
    }

    private static func synthesizePiper(model: LocalTTSModel, speed: Double, text: String) async throws -> Data {
        let fm = FileManager.default
        guard fm.fileExists(atPath: model.modelPath) else { throw TTSEngineError.modelUnavailable("找不到 Piper 模型文件：\(model.modelPath)") }
        guard let exe = piperExecutable(for: model) else {
            throw TTSEngineError.modelUnavailable("未找到 piper 可执行文件。请把 piper 放入模型目录，或在模型设置里填写可执行文件路径。")
        }
        let outURL = fm.temporaryDirectory.appendingPathComponent("fablewick-piper-\(UUID().uuidString).wav")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        var args = ["--model", model.modelPath, "--output_file", outURL.path]
        if abs(speed - 1.0) > 0.01 { args += ["--length_scale", String(format: "%.3f", 1.0 / max(0.25, min(3.0, speed)))] }
        process.arguments = args
        let stdin = Pipe(); let stderr = Pipe(); let stdout = Pipe()
        process.standardInput = stdin; process.standardError = stderr; process.standardOutput = stdout
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            process.terminationHandler = { proc in
                let errData = stderr.fileHandleForReading.readDataToEndOfFile()
                _ = stdout.fileHandleForReading.readDataToEndOfFile()
                defer { try? fm.removeItem(at: outURL) }
                guard proc.terminationStatus == 0 else {
                    let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    cont.resume(throwing: TTSEngineError.server("Piper 合成失败（退出码 \(proc.terminationStatus)）：\(msg.isEmpty ? "未知错误" : String(msg.prefix(240)))"))
                    return
                }
                guard let data = try? Data(contentsOf: outURL), !data.isEmpty else {
                    cont.resume(throwing: TTSEngineError.server("Piper 没有生成音频文件。"))
                    return
                }
                cont.resume(returning: data)
            }
            do {
                try process.run()
                if let data = (text + "\n").data(using: .utf8) {
                    stdin.fileHandleForWriting.write(data)
                }
                try? stdin.fileHandleForWriting.close()
            } catch {
                try? fm.removeItem(at: outURL)
                cont.resume(throwing: TTSEngineError.server("无法启动 Piper：\(error.localizedDescription)"))
            }
        }
    }

    private static func trimmedBase(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private static func synthesizeGptSoVITS(model: LocalTTSModel, speed: Double, text: String) async throws -> Data {
        let base = trimmedBase(model.endpoint.isEmpty ? "http://127.0.0.1:9880" : model.endpoint)
        let urlString = base.lowercased().hasSuffix("/tts") ? base : base + "/tts"
        guard let url = URL(string: urlString), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw TTSEngineError.invalidURL(urlString)
        }
        guard !model.referenceAudio.isEmpty else { throw TTSEngineError.modelUnavailable("GPT-SoVITS 本地模型需要填写参考音频路径。") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "text": text,
            "text_lang": model.promptLang.isEmpty ? "zh" : model.promptLang,
            "ref_audio_path": model.referenceAudio,
            "prompt_text": model.referenceText,
            "prompt_lang": model.promptLang.isEmpty ? "zh" : model.promptLang,
            "text_split_method": "cut5",
            "media_type": "wav",
            "streaming_mode": false,
            "speed_factor": max(0.5, min(2.0, speed))
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await performLocalTTS(req: req)
    }

    private static func synthesizeOpenAICompatible(model: LocalTTSModel, speed: Double, text: String) async throws -> Data {
        var base = trimmedBase(model.endpoint.isEmpty ? "http://127.0.0.1:8880/v1" : model.endpoint)
        let lower = base.lowercased()
        for suffix in ["/chat/completions", "/completions"] where lower.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let urlString = base.lowercased().hasSuffix("/audio/speech") ? base : base + "/audio/speech"
        guard let url = URL(string: urlString), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw TTSEngineError.invalidURL(urlString)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model.modelName.isEmpty ? "tts-1" : model.modelName,
            "input": text,
            "voice": model.voice.isEmpty ? "alloy" : model.voice,
            "speed": max(0.25, min(4.0, speed)),
            "response_format": "wav"
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await performLocalTTS(req: req)
    }

    // MARK: - P2 云端 TTS 预设

    /// 构造云端 TTS 请求（纯函数便于自检）：OpenAI 兼容 / ElevenLabs / Azure OpenAI。
    static func buildCloudTTSRequest(model: CloudTTSModel, apiKey: String, speed: Double, text: String) throws -> URLRequest {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw TTSEngineError.invalidInput("朗读文本为空。") }
        guard t.count <= 4096 else { throw TTSEngineError.invalidInput("单段朗读文本超过 4096 字上限。") }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawBase = trimmedBase(model.baseURL)
        guard !rawBase.isEmpty else { throw TTSEngineError.invalidURL(model.baseURL) }
        let kind = model.kind.lowercased()
        let voice = model.voice.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = model.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        var req: URLRequest
        switch kind {
        case "elevenlabs":
            let base = rawBase.lowercased().hasSuffix("/v1") ? rawBase : rawBase + "/v1"
            let voiceId = voice.isEmpty ? "21m00Tcm4TlvDq8ikWAM" : voice
            let encoded = voiceId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? voiceId
            guard let url = URL(string: "\(base)/text-to-speech/\(encoded)?output_format=mp3_44100_128") else {
                throw TTSEngineError.invalidURL(model.baseURL)
            }
            req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 180
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "xi-api-key") }
            let body: [String: Any] = [
                "text": t,
                "model_id": modelName.isEmpty ? "eleven_multilingual_v2" : modelName,
                "voice_settings": ["stability": 0.5, "similarity_boost": 0.75]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        case "azure":
            let deployment = modelName.isEmpty ? "tts" : modelName
            let encoded = deployment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? deployment
            guard let url = URL(string: "\(rawBase)/openai/deployments/\(encoded)/audio/speech?api-version=2024-10-21") else {
                throw TTSEngineError.invalidURL(model.baseURL)
            }
            req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 180
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "api-key") }
            let body: [String: Any] = [
                "model": deployment,
                "input": t,
                "voice": voice.isEmpty ? "alloy" : voice,
                "speed": max(0.25, min(4.0, speed)),
                "response_format": "mp3"
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        default:
            var base = rawBase
            let lower = base.lowercased()
            if lower.hasSuffix("/audio/speech") {
                // 已是完整端点
            } else if lower.hasSuffix("/v1") {
                base += "/audio/speech"
            } else if let host = URL(string: base)?.host?.lowercased(), host == "api.openai.com" {
                base += "/v1/audio/speech"
            } else {
                base += "/audio/speech"
            }
            guard let url = URL(string: base) else { throw TTSEngineError.invalidURL(model.baseURL) }
            req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 180
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            let body: [String: Any] = [
                "model": modelName.isEmpty ? "tts-1" : modelName,
                "input": t,
                "voice": voice.isEmpty ? "alloy" : voice,
                "speed": max(0.25, min(4.0, speed)),
                "response_format": "mp3"
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    static func synthesizeCloud(model: CloudTTSModel, apiKey: String, speed: Double, text: String) async throws -> Data {
        let req = try buildCloudTTSRequest(model: model, apiKey: apiKey, speed: speed, text: text)
        return try await performLocalTTS(req: req)
    }

    private static func performLocalTTS(req: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw TTSEngineError.server("TTS 推理连接失败：\(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else { throw TTSEngineError.server("TTS 没有返回 HTTP 响应") }
        guard (200..<300).contains(http.statusCode) else {
            throw TTSEngineError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        guard !data.isEmpty else { throw TTSEngineError.server("TTS 返回空音频") }
        return data
    }
}

final class TTSPlayerBox: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = TTSPlayerBox()
    var player: AVAudioPlayer?
    var task: Task<Void, Never>?
    var synthesizer: AVSpeechSynthesizer?
    var onFinish: (() -> Void)?
    var utteranceTotal = 0
    var utteranceDone = 0
    var queueURLs: [URL] = []

    private func finishOneUtterance(from synthesizer: AVSpeechSynthesizer) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.synthesizer === synthesizer else { return }
            self.utteranceDone += 1
            if self.utteranceDone >= self.utteranceTotal {
                let cb = self.onFinish
                self.onFinish = nil
                self.synthesizer = nil
                cb?()
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finishOneUtterance(from: synthesizer)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finishOneUtterance(from: synthesizer)
    }
}

extension Store {
    func stopSpeaking(announce: Bool = true) {
        TTSPlayerBox.shared.task?.cancel()
        TTSPlayerBox.shared.task = nil
        TTSPlayerBox.shared.synthesizer?.stopSpeaking(at: .immediate)
        TTSPlayerBox.shared.synthesizer = nil
        TTSPlayerBox.shared.onFinish = nil
        TTSPlayerBox.shared.utteranceTotal = 0
        TTSPlayerBox.shared.utteranceDone = 0
        TTSPlayerBox.shared.player?.stop()
        TTSPlayerBox.shared.player = nil
        let leftovers = TTSPlayerBox.shared.queueURLs
        TTSPlayerBox.shared.queueURLs = []
        for url in leftovers where url.lastPathComponent.hasPrefix("speech-") {
            try? FileManager.default.removeItem(at: url)
        }
        isSpeaking = false
        if announce { ttsNotice = "已停止朗读。" }
    }

    /// 切换朗读引擎（系统语音 / 本地模型），并保持提示文案与当前引擎一致。
    func selectTTSEngine(_ kind: String) {
        if kind == "localModel" {
            guard !ttsLocalModels.isEmpty else {
                ttsNotice = "还没有本地 TTS 模型，请先在下方「本地模型库」导入模型目录或添加本地服务。"
                return
            }
            if ttsSelectedModelId.isEmpty || !ttsLocalModels.contains(where: { $0.id == ttsSelectedModelId }) {
                ttsSelectedModelId = ttsLocalModels.first?.id ?? ""
            }
            ttsEngineKind = "localModel"
            ttsNotice = "已切换到本地 TTS 模型：\(selectedLocalTTSModel?.name ?? "未命名模型")。"
        } else if kind == "cloudTTS" {
            guard !ttsCloudModels.isEmpty else {
                ttsNotice = "还没有云端 TTS 预设，请先在下方「云端 TTS 预设」添加。"
                return
            }
            if ttsCloudSelectedModelId.isEmpty || !ttsCloudModels.contains(where: { $0.id == ttsCloudSelectedModelId }) {
                ttsCloudSelectedModelId = ttsCloudModels.first?.id ?? ""
            }
            ttsEngineKind = "cloudTTS"
            ttsNotice = "已切换到云端 TTS 预设：\(selectedCloudTTSModel?.name ?? "未命名预设")。"
        } else {
            ttsEngineKind = "system"
            ttsNotice = nil
        }
        _ = persistMetaSettings()
    }

    // MARK: 云端 TTS 预设管理（API Key 存 NativeSecretStore，不进 meta.json）

    func ttsCloudSecretAccount(_ id: String) -> String { "tts-cloud-\(id)" }

    func ttsCloudAPIKey(for id: String) -> String {
        NativeSecretStore.read(dataDirectory: dataDirectory, account: ttsCloudSecretAccount(id)) ?? ""
    }

    @discardableResult
    func saveTTSCloudAPIKey(_ key: String, for id: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return NativeSecretStore.delete(dataDirectory: dataDirectory, account: ttsCloudSecretAccount(id))
        }
        return NativeSecretStore.save(dataDirectory: dataDirectory, account: ttsCloudSecretAccount(id), secret: trimmed)
    }

    var selectedCloudTTSModel: CloudTTSModel? {
        ttsCloudModels.first(where: { $0.id == ttsCloudSelectedModelId }) ?? ttsCloudModels.first
    }

    func selectCloudTTSModel(_ id: String) {
        guard let model = ttsCloudModels.first(where: { $0.id == id }) else { return }
        ttsCloudSelectedModelId = id
        ttsEngineKind = "cloudTTS"
        ttsNotice = "已选择云端 TTS 预设「\(model.name)」。"
        _ = persistMetaSettings()
    }

    @discardableResult
    func addCloudTTSModel(_ model: CloudTTSModel, apiKey: String) -> CloudTTSModel {
        var m = model
        if m.name.trimmingCharacters(in: .whitespaces).isEmpty { m.name = "云端 TTS 预设" }
        ttsCloudModels.append(m)
        ttsCloudSelectedModelId = m.id
        ttsEngineKind = "cloudTTS"
        _ = saveTTSCloudAPIKey(apiKey, for: m.id)
        ttsNotice = "已添加云端 TTS 预设「\(m.name)」。"
        _ = persistMetaSettings()
        return m
    }

    func updateCloudTTSModel(_ model: CloudTTSModel, apiKey: String?) {
        guard let idx = ttsCloudModels.firstIndex(where: { $0.id == model.id }) else { return }
        ttsCloudModels[idx] = model
        if let apiKey { _ = saveTTSCloudAPIKey(apiKey, for: model.id) }
        ttsNotice = "已保存云端 TTS 预设「\(model.name)」。"
        _ = persistMetaSettings()
    }

    func removeCloudTTSModel(_ id: String) {
        let removed = ttsCloudModels.first(where: { $0.id == id })
        ttsCloudModels.removeAll { $0.id == id }
        _ = NativeSecretStore.delete(dataDirectory: dataDirectory, account: ttsCloudSecretAccount(id))
        if ttsCloudSelectedModelId == id { ttsCloudSelectedModelId = ttsCloudModels.first?.id ?? "" }
        if ttsCloudModels.isEmpty {
            if ttsEngineKind == "cloudTTS" { ttsEngineKind = "system" }
            ttsNotice = "已删除云端预设\(removed.map { "「\($0.name)」" } ?? "")。"
        } else if ttsEngineKind == "cloudTTS" {
            ttsNotice = "已删除云端预设\(removed.map { "「\($0.name)」" } ?? "")，当前预设切换为「\(selectedCloudTTSModel?.name ?? "")」。"
        } else {
            ttsNotice = "已删除云端预设\(removed.map { "「\($0.name)」" } ?? "")。"
        }
        _ = persistMetaSettings()
    }

    /// 在模型库中选择并启用某个本地模型。
    func selectLocalTTSModel(_ id: String) {
        guard let model = ttsLocalModels.first(where: { $0.id == id }) else { return }
        ttsSelectedModelId = id
        ttsEngineKind = "localModel"
        ttsNotice = "已选择本地 TTS 模型「\(model.name)」。"
        _ = persistMetaSettings()
    }

    /// 使用一段固定文本试听当前语音，不依赖最后一条回复。
    func previewTTS() {
        speakText("灯下语音测试成功。这是一段本地合成的试听文本。")
    }

    private func ttsDirectories() -> (audio: URL, speech: URL) {
        (dataDirectory.appendingPathComponent("tts"), dataDirectory.appendingPathComponent("tts-speech"))
    }

    // MARK: 本地模型库

    @discardableResult
    func importLocalTTSModel(from url: URL) -> LocalTTSModel? {
        guard let detected = TTSEngine.detectModel(at: url) else {
            ttsNotice = "无法识别该文件或目录。支持 Piper 模型目录（.onnx + .onnx.json）、GPT-SoVITS 模型目录、或含 engine/endpoint 的 tts-model.json。"
            return nil
        }
        if let idx = ttsLocalModels.firstIndex(where: { $0.kind == detected.kind && $0.modelPath == detected.modelPath && !detected.modelPath.isEmpty }) {
            var merged = detected
            merged = LocalTTSModel(
                id: ttsLocalModels[idx].id, name: detected.name, kind: detected.kind, modelPath: detected.modelPath,
                modelName: detected.modelName, executablePath: detected.executablePath.isEmpty ? ttsLocalModels[idx].executablePath : detected.executablePath,
                endpoint: detected.endpoint, voice: detected.voice, referenceAudio: detected.referenceAudio.isEmpty ? ttsLocalModels[idx].referenceAudio : detected.referenceAudio,
                referenceText: detected.referenceText, promptLang: detected.promptLang, notes: detected.notes, importedAt: detected.importedAt
            )
            ttsLocalModels[idx] = merged
            ttsSelectedModelId = merged.id
        } else {
            ttsLocalModels.append(detected)
            ttsSelectedModelId = detected.id
        }
        ttsEngineKind = "localModel"
        _ = persistMetaSettings()
        ttsNotice = "已导入本地 TTS 模型：\(detected.name)（\(detected.kindLabel)）。"
        return detected
    }

    func updateLocalTTSModel(_ model: LocalTTSModel) {
        guard let idx = ttsLocalModels.firstIndex(where: { $0.id == model.id }) else { return }
        ttsLocalModels[idx] = model
        _ = persistMetaSettings()
    }

    func removeLocalTTSModel(_ id: String) {
        let removed = ttsLocalModels.first(where: { $0.id == id })
        ttsLocalModels.removeAll { $0.id == id }
        if ttsSelectedModelId == id { ttsSelectedModelId = ttsLocalModels.first?.id ?? "" }
        if ttsLocalModels.isEmpty {
            ttsEngineKind = "system"
            ttsNotice = "已删除本地模型\(removed.map { "「\($0.name)」" } ?? "")，当前使用本机系统语音。"
        } else if ttsEngineKind == "localModel" {
            ttsNotice = "已删除本地模型\(removed.map { "「\($0.name)」" } ?? "")，当前模型切换为「\(selectedLocalTTSModel?.name ?? "")」。"
        } else {
            ttsNotice = "已删除本地模型\(removed.map { "「\($0.name)」" } ?? "")。"
        }
        _ = persistMetaSettings()
    }

    var selectedLocalTTSModel: LocalTTSModel? {
        ttsLocalModels.first(where: { $0.id == ttsSelectedModelId }) ?? ttsLocalModels.first
    }

    /// 朗读一段文本（分段合成并顺序播放）。系统语音与导入的本地模型都完全离线。
    func speakText(_ rawText: String, characterName: String = "", voice overrideVoice: String? = nil) {
        stopSpeaking(announce: false)
        let segments = TTSEngine.splitSegments(rawText)
        guard !segments.isEmpty else { ttsNotice = "没有可朗读的文本。"; return }

        if ttsEngineKind == "cloudTTS", let cloud = selectedCloudTTSModel {
            let key = ttsCloudAPIKey(for: cloud.id)
            if key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isLocalBaseURL(cloud.baseURL) {
                ttsNotice = "云端 TTS 预设「\(cloud.name)」缺少 API Key，请在设置 → 语音朗读 → 云端 TTS 预设中填写。"
                isSpeaking = false
                return
            }
            let speed = ttsSpeed
            let dirs = ttsDirectories()
            isSpeaking = true
            ttsNotice = "正在使用云端 TTS「\(cloud.name)」合成语音（\(segments.count) 段）…"
            TTSPlayerBox.shared.task = Task { [weak self] in
                do {
                    var urls: [URL] = []
                    try FileManager.default.createDirectory(at: dirs.speech, withIntermediateDirectories: true)
                    for (idx, seg) in segments.enumerated() {
                        try Task.checkCancellation()
                        let data = try await TTSEngine.synthesizeCloud(model: cloud, apiKey: key, speed: speed, text: seg)
                        let url = dirs.speech.appendingPathComponent("speech-\(UUID().uuidString.lowercased())-\(idx).mp3")
                        try data.write(to: url, options: .atomic)
                        urls.append(url)
                    }
                    await MainActor.run {
                        guard let self else { return }
                        guard self.isSpeaking else {
                            for url in urls { try? FileManager.default.removeItem(at: url) }
                            return
                        }
                        self.ttsNotice = "正在播放（\(urls.count) 段）…"
                        self.playTTSQueue(urls)
                    }
                } catch is CancellationError {
                    await MainActor.run { self?.isSpeaking = false; self?.isAudiobookPlaying = false }
                } catch {
                    await MainActor.run { self?.isSpeaking = false; self?.isAudiobookPlaying = false; self?.ttsNotice = "云端 TTS 朗读失败：\(error.localizedDescription)" }
                }
            }
            return
        }
        let selectedModel = selectedLocalTTSModel
        let usesLocalModel = ttsEngineKind == "localModel"
        if usesLocalModel, let model = selectedModel {
            let speed = ttsSpeed
            let dirs = ttsDirectories()
            isSpeaking = true
            ttsNotice = "正在使用本地模型「\(model.name)」合成语音（\(segments.count) 段）…"
            TTSPlayerBox.shared.task = Task { [weak self] in
                do {
                    var urls: [URL] = []
                    try FileManager.default.createDirectory(at: dirs.speech, withIntermediateDirectories: true)
                    for (idx, seg) in segments.enumerated() {
                        try Task.checkCancellation()
                        let data = try await TTSEngine.synthesizeLocal(model: model, speed: speed, text: seg)
                        let url = dirs.speech.appendingPathComponent("speech-\(UUID().uuidString.lowercased())-\(idx).wav")
                        try data.write(to: url, options: .atomic)
                        urls.append(url)
                    }
                    await MainActor.run {
                        guard let self else { return }
                        guard self.isSpeaking else {
                            for url in urls { try? FileManager.default.removeItem(at: url) }
                            return
                        }
                        self.ttsNotice = "正在播放（\(urls.count) 段）…"
                        self.playTTSQueue(urls)
                    }
                } catch is CancellationError {
                    await MainActor.run { self?.isSpeaking = false; self?.isAudiobookPlaying = false }
                } catch {
                    await MainActor.run { self?.isSpeaking = false; self?.isAudiobookPlaying = false; self?.ttsNotice = "本地模型朗读失败：\(error.localizedDescription)" }
                }
            }
            return
        }

        // 本机系统语音：AVSpeechSynthesizer 直接离线朗读，无需任何模型文件。
        // 若数据异常处于 localModel 但找不到模型，则温和回退到系统语音而不是卡在错误提示。
        let fallbackNote = (usesLocalModel && selectedModel == nil) ? "未找到可用的本地模型，已改用本机系统语音。" : nil
        let voices = TTSEngine.systemVoices()
        let mappedVoice = overrideVoice ?? ttsCharacterVoices[characterName]
        let chosen = voices.first(where: { $0.identifier == (mappedVoice ?? ttsSystemVoice) })
            ?? voices.first(where: { $0.identifier == ttsSystemVoice })
            ?? voices.first(where: { $0.language.lowercased().hasPrefix("zh") })
            ?? voices.first
        let synth = AVSpeechSynthesizer()
        TTSPlayerBox.shared.synthesizer?.stopSpeaking(at: .immediate)
        TTSPlayerBox.shared.synthesizer = synth
        synth.delegate = TTSPlayerBox.shared
        TTSPlayerBox.shared.utteranceTotal = segments.count
        TTSPlayerBox.shared.utteranceDone = 0
        TTSPlayerBox.shared.onFinish = { [weak self] in
            self?.isSpeaking = false
            self?.ttsNotice = "朗读完成。"
            self?.handleTTSPlaybackFinished()
        }
        isSpeaking = true
        ttsNotice = fallbackNote ?? "正在使用本机系统语音朗读（\(segments.count) 段）…"
        let speed = max(0.5, min(2.0, ttsSpeed))
        let rate = min(max(AVSpeechUtteranceDefaultSpeechRate * Float(speed), AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        for seg in segments {
            let utterance = AVSpeechUtterance(string: seg)
            utterance.voice = chosen
            utterance.rate = rate
            synth.speak(utterance)
        }
    }

    private func playTTSQueue(_ urls: [URL]) {
        guard let first = urls.first else { isSpeaking = false; isAudiobookPlaying = false; return }
        TTSPlayerBox.shared.queueURLs = urls
        do {
            let player = try AVAudioPlayer(contentsOf: first)
            TTSPlayerBox.shared.player = player
            if player.play() {
                DispatchQueue.global().async { [weak self] in
                    while player.isPlaying { Thread.sleep(forTimeInterval: 0.08) }
                    Task { @MainActor [weak self] in
                        guard let self, self.isSpeaking else { return }
                        if let used = TTSPlayerBox.shared.queueURLs.first {
                            try? FileManager.default.removeItem(at: used)
                        }
                        let rest = Array(urls.dropFirst())
                        if rest.isEmpty {
                            TTSPlayerBox.shared.queueURLs = []
                            self.isSpeaking = false
                            self.ttsNotice = "朗读完成。"
                            self.handleTTSPlaybackFinished()
                        } else {
                            self.playTTSQueue(rest)
                        }
                    }
                }
            } else {
                isSpeaking = false
                isAudiobookPlaying = false
                ttsNotice = "播放失败：系统音频播放器未能开始播放。"
            }
        } catch {
            isSpeaking = false
            isAudiobookPlaying = false
            for url in urls { try? FileManager.default.removeItem(at: url) }
            TTSPlayerBox.shared.queueURLs = []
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
