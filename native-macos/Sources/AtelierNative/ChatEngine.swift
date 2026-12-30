import Foundation

// MARK: - 提示词组装（对齐 SillyTavern 宏 / 世界书触发 / 作者注，并参考 dsh-tavern 的剧情规则边界）

enum PromptBuilder {
    struct Result {
        let messages: [ChatTurnMessage]
        let matchedLoreTitles: [String]
        let droppedHistoryCount: Int
        let systemPromptChars: Int
        let diagnostics: PromptDiagnostics?

        init(messages: [ChatTurnMessage], matchedLoreTitles: [String], droppedHistoryCount: Int, systemPromptChars: Int, diagnostics: PromptDiagnostics? = nil) {
            self.messages = messages
            self.matchedLoreTitles = matchedLoreTitles
            self.droppedHistoryCount = droppedHistoryCount
            self.systemPromptChars = systemPromptChars
            self.diagnostics = diagnostics
        }
    }

    static let defaultSystemPrompt = "你是一位沉浸式角色扮演的叙事者。严格保持角色口吻与既定设定，不替用户决定行动，不跳出角色解释规则。"

    static func resolveMacros(_ text: String, charName: String, userName: String) -> String {
        var ctx = MacroContext(charName: charName, userName: userName)
        return MacroEngine.resolve(text, context: &ctx)
    }

    /// 扫描最近若干条消息，命中关键词或常驻的词条才进入提示词；世界书来源为预设 + 角色卡内嵌。
    static func triggeredLore(
        card: CharacterCard?,
        preset: PresetInfo?,
        history: [ChatMessage],
        scanLimit: Int = 6,
        charBudget: Int = .max
    ) -> [LoreEntry] {
        PromptEngine.matchLore(card: card, preset: preset, history: history, scanLimit: scanLimit, charBudget: charBudget)
    }

    static func build(
        card: CharacterCard?,
        preset: PresetInfo?,
        userName: String,
        history: [ChatMessage],
        contextLength: Int,
        extraInstruction: String = ""
    ) -> Result {
        PromptEngine.assemble(PromptEngine.Input(
            card: card, preset: preset, userName: userName, userDescription: "",
            history: history, contextLength: contextLength, extraInstruction: extraInstruction,
            worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [],
            ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:],
            extensions: [], textRules: [], model: "", contextBudgetRatio: 0.5,
            ragTopK: 6, vectorEnabled: false, sessionMessages: history
        ))
    }
}

// MARK: - 流式推理客户端（OpenAI 兼容 / Ollama / Anthropic 基础适配）

enum ChatEngineError: LocalizedError {
    case missingBaseURL
    case missingModel
    case missingAPIKey
    case unsupportedProtocol(String)
    case invalidURL(String)
    case http(status: Int, body: String)
    case emptyResponse
    case server(String)

    var errorDescription: String? {
        switch self {
        case .missingBaseURL: return "当前接口未配置 Base URL，请检查 meta.json 或设置页。"
        case .missingModel: return "当前没有可用模型。"
        case .missingAPIKey: return "未找到接口密钥。请打开设置 → 模型与 API 填入 API Key。"
        case .unsupportedProtocol(let p): return "当前原生对话暂不支持协议「\(p)」，请使用 OpenAI 兼容 / DeepSeek / OpenRouter / Azure / Gemini / Vertex / Ollama / Anthropic 接口。"
        case .invalidURL(let raw): return "接口地址无效：\(raw)"
        case .http(let status, let body):
            let cleaned = body.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            return "上游返回 HTTP \(status)\(cleaned.isEmpty ? "" : "：\(String(cleaned.prefix(220)))")"
        case .emptyResponse: return "模型没有返回任何正文内容。"
        case .server(let message): return message
        }
    }
}

enum OpenAIStreamParse: Equatable {
    case ignore
    case done
    case delta(String)
    case reasoning(String)
    case usage(input: Int, output: Int)
    case error(String)
}

struct ChatStreamConfig {
    let provider: ProviderConfig
    let apiKey: String
    let model: String
    let temperature: Double
    let topP: Double
    let maxTokens: Int?
    let stream: Bool
    /// OpenAI 兼容：effort / thinking；Anthropic：anthropic；Ollama：ollama；nil 表示关闭思考参数。
    let reasoningMode: String?
    let reasoningEffort: String?
    let thinkingBudget: Int?
    // 高级采样参数（默认值表示不发送，保持既有请求体不变）
    var topK: Int? = nil
    var minP: Double? = nil
    var frequencyPenalty: Double? = nil
    var presencePenalty: Double? = nil
    var repetitionPenalty: Double? = nil
    var seed: Int? = nil
    var stopSequences: [String] = []
    /// P0-07：用户显式关闭思考（Gemini 2.5 Flash 等默认开启思考的模型需要发送 thinkingBudget: 0）。
    var thinkingDisabled: Bool = false
}

enum ChatEngine {
    static func protoIsOpenAI(_ raw: String) -> Bool {
        ["openai", "", "deepseek", "openrouter"].contains(raw.lowercased())
    }

    static func parseOpenAILine(_ raw: String) -> OpenAIStreamParse {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !line.hasPrefix(":") else { return .ignore }
        var payload = line
        if line.hasPrefix("data:") {
            payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if !line.hasPrefix("{") {
            return .ignore
        }
        if payload == "[DONE]" { return .done }
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .ignore }
        if let err = obj["error"] {
            if let e = err as? [String: Any], let m = e["message"] as? String { return .error(m) }
            if let s = err as? String { return .error(s) }
            return .error("上游返回错误")
        }
        // P2-01：流式 usage-only chunk 的 choices 为空数组，必须先读取 usage 再判断 choices。
        if let usage = obj["usage"] as? [String: Any] {
            let input = JSONField.int(usage["prompt_tokens"] ?? usage["input_tokens"], default: 0)
            let output = JSONField.int(usage["completion_tokens"] ?? usage["output_tokens"], default: 0)
            if let choicesCheck = obj["choices"] as? [[String: Any]], !choicesCheck.isEmpty {
                // 带 choices 的 usage 附加在末尾 chunk 上，允许同时解析正文
            } else if input > 0 || output > 0 {
                return .usage(input: input, output: output)
            }
        }
        guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first else { return .ignore }
        if let delta = first["delta"] as? [String: Any] {
            if let content = delta["content"] as? String, !content.isEmpty { return .delta(content) }
            if let reasoning = delta["reasoning_content"] as? String ?? delta["reasoning"] as? String, !reasoning.isEmpty {
                return .reasoning(reasoning)
            }
        }
        if let message = first["message"] as? [String: Any] {
            if let content = message["content"] as? String, !content.isEmpty { return .delta(content) }
            if let reasoning = message["reasoning_content"] as? String ?? message["reasoning"] as? String, !reasoning.isEmpty {
                return .reasoning(reasoning)
            }
        }
        if let text = first["text"] as? String, !text.isEmpty {
            return .delta(text)
        }
        if (first["finish_reason"] as? String) == "content_filter" || (first["finish_reason"] as? String) == "sensitive" {
            return .error("上游内容审核拦截了这次请求，未返回可用正文。")
        }
        return .ignore
    }

    static func parseOllamaLine(_ raw: String) -> OpenAIStreamParse {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .ignore }
        if let err = obj["error"] as? String { return .error(err) }
        if let message = obj["message"] as? [String: Any] {
            if let content = message["content"] as? String, !content.isEmpty { return .delta(content) }
            if let thinking = message["thinking"] as? String, !thinking.isEmpty { return .reasoning(thinking) }
        }
        if obj["done"] as? Bool == true { return .done }
        return .ignore
    }

    static func parseAnthropicLine(_ raw: String) -> OpenAIStreamParse {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !line.hasPrefix(":") else { return .ignore }
        var payload = line
        if line.hasPrefix("data:") {
            payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if !line.hasPrefix("{") {
            return .ignore
        }
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .ignore }
        let type = JSONField.string(obj["type"])
        if type == "error" {
            let err = JSONField.dict(obj["error"])
            return .error(JSONField.string(err["message"], default: "上游返回错误"))
        }
        if type == "message_stop" { return .done }
        if type == "message_delta", let usage = obj["usage"] as? [String: Any], let output = usage["output_tokens"] as? NSNumber {
            return .usage(input: (usage["input_tokens"] as? NSNumber)?.intValue ?? 0, output: output.intValue)
        }
        if type == "content_block_delta", let delta = obj["delta"] as? [String: Any] {
            if JSONField.string(delta["type"]) == "thinking_delta", let thinking = delta["thinking"] as? String, !thinking.isEmpty {
                return .reasoning(thinking)
            }
            if let text = delta["text"] as? String, !text.isEmpty { return .delta(text) }
        }
        if let content = obj["content"] as? [[String: Any]] {
            let thinking = content.filter { JSONField.string($0["type"]) == "thinking" }.compactMap { $0["thinking"] as? String }.joined()
            if !thinking.isEmpty { return .reasoning(thinking) }
            let text = content.filter { JSONField.string($0["type"], default: "text") == "text" }.compactMap { $0["text"] as? String }.joined()
            if !text.isEmpty { return .delta(text) }
        }
        return .ignore
    }

    // MARK: - 请求体构造（流式 / 非流式共用，自检可直接断言）

    static func buildOpenAIBody(config: ChatStreamConfig, messages: [ChatTurnMessage]) -> [String: Any] {
        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespaces),
            "messages": messages.map { m -> [String: Any] in
                guard !m.images.isEmpty else { return ["role": m.role, "content": m.content] }
                var parts: [[String: Any]] = [["type": "text", "text": m.content]]
                for url in m.images { parts.append(["type": "image_url", "image_url": ["url": url]]) }
                return ["role": m.role, "content": parts]
            },
            "stream": config.stream
        ]
        if config.stream {
            body["stream_options"] = ["include_usage": true]
        }
        let reasoning = config.reasoningMode
        if reasoning == "effort" {
            if let effort = config.reasoningEffort { body["reasoning_effort"] = effort }
        } else if reasoning == "thinking" {
            body["thinking"] = ["type": "enabled"]
        }
        // P2-02：只有 OpenAI 官方推理模型（o1/o3/o4/gpt-5）在 effort 模式下才必须省略采样参数；
        // 本地/自建 OpenAI 兼容端点（vLLM/SGLang/Qwen 思考模式等）仍允许用户设置 temperature/top_p/惩罚/stop。
        let modelLower = config.model.lowercased()
        let host = URL(string: config.provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() ?? ""
        let isOfficialOpenAI = host == "api.openai.com"
        let officialReasoning = isOfficialOpenAI && ["o1", "o3", "o4", "gpt-5"].contains(where: { modelLower.hasPrefix($0) })
        let stripSampling = reasoning != nil && (officialReasoning || (reasoning == "effort" && isOfficialOpenAI))
        if !stripSampling {
            body["temperature"] = config.temperature
            body["top_p"] = config.topP
            // 高级采样参数仅在用户显式设置时发送，避免严格端点在默认状态下拒绝未知字段。
            if let topK = config.topK, topK > 0 { body["top_k"] = topK }
            if let minP = config.minP, minP > 0 { body["min_p"] = minP }
            if let fp = config.frequencyPenalty, fp != 0 { body["frequency_penalty"] = fp }
            if let pp = config.presencePenalty, pp != 0 { body["presence_penalty"] = pp }
            if let rp = config.repetitionPenalty, abs(rp - 1.0) > 0.0001 { body["repetition_penalty"] = rp }
            if let seed = config.seed { body["seed"] = seed }
            let stops = config.stopSequences.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !stops.isEmpty { body["stop"] = stops }
        }
        if let maxTokens = config.maxTokens {
            if reasoning == "effort" {
                body["max_completion_tokens"] = maxTokens
            } else {
                body["max_tokens"] = maxTokens
            }
        }
        return body
    }

    static func buildOllamaBody(config: ChatStreamConfig, messages: [ChatTurnMessage]) -> [String: Any] {
        var options: [String: Any] = [
            "temperature": config.temperature,
            "top_p": config.topP
        ]
        if let maxTokens = config.maxTokens { options["num_predict"] = maxTokens }
        if let topK = config.topK, topK > 0 { options["top_k"] = topK }
        if let minP = config.minP, minP > 0 { options["min_p"] = minP }
        if let fp = config.frequencyPenalty, fp != 0 { options["frequency_penalty"] = fp }
        if let pp = config.presencePenalty, pp != 0 { options["presence_penalty"] = pp }
        if let rp = config.repetitionPenalty, abs(rp - 1.0) > 0.0001 { options["repeat_penalty"] = rp }
        if let seed = config.seed { options["seed"] = seed }
        let stops = config.stopSequences.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !stops.isEmpty { options["stop"] = stops }
        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespaces),
            "messages": messages.map { m -> [String: Any] in
                var d: [String: Any] = ["role": m.role, "content": m.content]
                if !m.images.isEmpty {
                    d["images"] = m.images.compactMap { url -> String? in
                        guard let r = url.range(of: "base64,") else { return nil }
                        return String(url[r.upperBound...])
                    }
                }
                return d
            },
            "stream": config.stream,
            "options": options
        ]
        if config.reasoningMode == "ollama", let effort = config.reasoningEffort {
            body["think"] = effort
        }
        return body
    }

    static func buildAnthropicBody(config: ChatStreamConfig, messages: [ChatTurnMessage]) -> [String: Any] {
        // P0-06：只有位于首条非 system 消息之前的系统段才提升到顶层 system；
        // 对话中途/末尾的 system（深度注入、后置指令/jailbreak）保持在原位置转换为 user 轮次，
        // 避免 Claude 丢失临近生成的注意力位置。
        let leadingSystemCount = messages.prefix(while: { $0.role == "system" }).count
        let leadingSystem = messages.prefix(leadingSystemCount).map { $0.content }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let rest = messages.dropFirst(leadingSystemCount)
        var chat: [[String: Any]] = []
        for (idx, m) in rest.enumerated() {
            let role = m.role == "assistant" ? "assistant" : "user"
            var blocks: [[String: Any]] = [["type": "text", "text": m.content]]
            // P1-24：用户消息附带图片时按 Anthropic image block 发送（data URL 走 base64，https 走 url）。
            if role == "user" {
                for img in m.images {
                    if let r = img.range(of: "base64,") {
                        let meta = String(img[..<r.lowerBound])
                        let mime = meta.components(separatedBy: "data:").last?.components(separatedBy: ";").first ?? "image/png"
                        blocks.append(["type": "image", "source": ["type": "base64", "media_type": mime.isEmpty ? "image/png" : mime, "data": String(img[r.upperBound...])]])
                    } else if let u = img.range(of: "^https?://", options: .regularExpression) != nil ? img : nil {
                        blocks.append(["type": "image", "source": ["type": "url", "url": u]])
                    }
                }
            }
            // P2-02：给最后一条消息加 prompt caching 断点（长系统提示+长历史每轮只增一条，命中缓存可降延迟与费用）。
            if idx == rest.count - 1 && rest.count > 1 {
                blocks[blocks.count - 1]["cache_control"] = ["type": "ephemeral"]
            }
            chat.append(["role": role, "content": blocks])
        }
        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespaces),
            "messages": chat,
            "stream": config.stream
        ]
        if !leadingSystem.isEmpty {
            var blocks: [[String: Any]] = leadingSystem.enumerated().map { idx, text in
                var b: [String: Any] = ["type": "text", "text": text]
                if idx == leadingSystem.count - 1 { b["cache_control"] = ["type": "ephemeral"] }
                return b
            }
            body["system"] = blocks
        }
        if config.reasoningMode == "anthropic" {
            let budget = max(1024, config.thinkingBudget ?? 4096)
            body["thinking"] = ["type": "enabled", "budget_tokens": budget]
            body["max_tokens"] = max(config.maxTokens ?? 8192, budget + 1024)
        } else {
            body["max_tokens"] = config.maxTokens ?? 2048
            body["temperature"] = min(max(config.temperature, 0.0), 1.0)
            body["top_p"] = min(max(config.topP, 0.0), 1.0)
            if let topK = config.topK, topK > 0 { body["top_k"] = topK }
        }
        let stops = config.stopSequences.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !stops.isEmpty { body["stop_sequences"] = stops }
        return body
    }

    private static func errorText(from obj: [String: Any]) -> String? {
        guard let err = obj["error"] else { return nil }
        if let e = err as? [String: Any], let m = e["message"] as? String { return m }
        if let s = err as? String { return s }
        return "上游返回错误"
    }

    static func parseOpenAICompletion(_ data: Data) throws -> String {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ChatEngineError.server("上游返回了无法解析的 JSON")
        }
        if let message = errorText(from: obj) { throw ChatEngineError.server(message) }
        guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw ChatEngineError.server("上游响应缺少 choices[0].message")
        }
        let finishReason = (first["finish_reason"] as? String)?.lowercased() ?? ""
        if finishReason == "content_filter" || finishReason == "sensitive" {
            throw ChatEngineError.server("上游内容审核拦截了这次请求，未返回可用正文。")
        }
        if let content = message["content"] as? String, !content.isEmpty { return content }
        if let reasoning = message["reasoning_content"] as? String, !reasoning.isEmpty {
            throw ChatEngineError.server("模型只返回了思考过程而没有正文，请降低思考等级或切换模型。")
        }
        if let reasoning = message["reasoning"] as? String, !reasoning.isEmpty {
            throw ChatEngineError.server("模型只返回了思考过程而没有正文，请降低思考等级或切换模型。")
        }
        throw ChatEngineError.emptyResponse
    }

    static func parseOllamaCompletion(_ data: Data) throws -> String {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ChatEngineError.server("上游返回了无法解析的 JSON")
        }
        if let message = errorText(from: obj) { throw ChatEngineError.server(message) }
        if let message = obj["message"] as? [String: Any], let content = message["content"] as? String, !content.isEmpty {
            return content
        }
        throw ChatEngineError.emptyResponse
    }

    static func parseAnthropicCompletion(_ data: Data) throws -> String {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ChatEngineError.server("上游返回了无法解析的 JSON")
        }
        if let message = errorText(from: obj) { throw ChatEngineError.server(message) }
        let content = (obj["content"] as? [[String: Any]])?.compactMap { block -> String? in
            guard JSONField.string(block["type"], default: "text") == "text" else { return nil }
            return block["text"] as? String
        }.joined() ?? ""
        guard !content.isEmpty else { throw ChatEngineError.emptyResponse }
        return content
    }

    static func stream(config: ChatStreamConfig, messages: [ChatTurnMessage], onReasoning: ((String) -> Void)? = nil, onUsage: ((Int, Int) -> Void)? = nil) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let proto = config.provider.protocolName.lowercased()
                    switch proto {
                    case "openai", "":
                        try await streamOpenAI(config: config, messages: messages, onDelta: { continuation.yield($0) }, onReasoning: onReasoning, onUsage: onUsage)
                    case "ollama":
                        try await streamOllama(config: config, messages: messages, onDelta: { continuation.yield($0) }, onReasoning: onReasoning, onUsage: onUsage)
                    case "anthropic":
                        try await streamAnthropic(config: config, messages: messages, onDelta: { continuation.yield($0) }, onReasoning: onReasoning, onUsage: onUsage)
                    case "deepseek", "openrouter", "azure":
                        try await ProviderAdapters.streamOpenAICompatible(config: config, messages: messages, onDelta: { continuation.yield($0) }, onReasoning: onReasoning, onUsage: onUsage)
                    case "gemini", "vertex":
                        try await ProviderAdapters.streamGemini(config: config, messages: messages, onDelta: { continuation.yield($0) }, onReasoning: onReasoning, onUsage: onUsage)
                    default:
                        throw ChatEngineError.unsupportedProtocol(config.provider.protocolName)
                    }
                    continuation.finish()
                } catch {
                    if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                        continuation.finish(throwing: CancellationError())
                    } else {
                        continuation.finish(throwing: error)
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 120
        // P2-09：不再设置 10 分钟总硬超时（长思考+长回复会被系统强制掐断）；单次请求超时仍限 120s。
        cfg.timeoutIntervalForResource = 3600
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpCookieStorage = nil
        return URLSession(configuration: cfg)
    }

    private static func normalizedBase(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ChatEngineError.missingBaseURL }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw ChatEngineError.invalidURL(trimmed)
        }
        return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func httpBodyText(_ bytes: URLSession.AsyncBytes, limit: Int = 6000) async -> String {
        var data = Data()
        do {
            for try await b in bytes {
                data.append(b)
                if data.count >= limit { break }
            }
        } catch { /* 保留已读取到的错误正文 */ }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func streamOpenAI(config: ChatStreamConfig, messages: [ChatTurnMessage], onDelta: (String) -> Void, onReasoning: ((String) -> Void)? = nil, onUsage: ((Int, Int) -> Void)? = nil) async throws {
        // P2-08：统一 Base URL 归一化（剥离误粘贴的 /chat/completions 等后缀），与模型列表保持同一规则。
        let url = try ProviderAdapters.openAIChatURL(base: config.provider.baseURL, proto: config.provider.protocolName, model: config.model)
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        let body = buildOpenAIBody(config: config, messages: messages)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw ChatEngineError.server("上游响应格式异常") }
        guard (200...299).contains(http.statusCode) else {
            let text = await httpBodyText(bytes)
            throw ChatEngineError.http(status: http.statusCode, body: text)
        }
        var pending: [String] = []
        func consume(_ payload: String) throws -> Bool {
            let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            switch parseOpenAILine("data: " + trimmed) {
            case .delta(let text): onDelta(text)
            case .reasoning(let text): onReasoning?(text)
            case .usage(let input, let output): onUsage?(input, output)
            case .done: return true
            case .error(let msg): throw ChatEngineError.server(msg)
            case .ignore: break
            }
            return false
        }
        for try await line in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            if line.isEmpty {
                if !pending.isEmpty { let joined = pending.joined(separator: "\n"); pending.removeAll(); if try consume(joined) { return } }
                continue
            }
            if line.hasPrefix("data:") {
                pending.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix(":") || line.hasPrefix("event:") || line.hasPrefix("id:") || line.hasPrefix("retry:") {
                continue
            } else {
                if !pending.isEmpty { let joined = pending.joined(separator: "\n"); pending.removeAll(); if try consume(joined) { return } }
                if try consume(line) { return }
            }
        }
        if !pending.isEmpty { _ = try consume(pending.joined(separator: "\n")) }
    }

    private static func streamOllama(config: ChatStreamConfig, messages: [ChatTurnMessage], onDelta: (String) -> Void, onReasoning: ((String) -> Void)? = nil, onUsage: ((Int, Int) -> Void)? = nil) async throws {
        var base = try normalizedBase(config.provider.baseURL)
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        if base.lowercased().hasSuffix("/v1") { base = String(base.dropLast(3)) }
        guard let url = URL(string: base + "/api/chat") else { throw ChatEngineError.invalidURL(base) }
        let body = buildOllamaBody(config: config, messages: messages)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw ChatEngineError.server("上游响应格式异常") }
        guard (200...299).contains(http.statusCode) else {
            let text = await httpBodyText(bytes)
            throw ChatEngineError.http(status: http.statusCode, body: text)
        }
        for try await line in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            switch parseOllamaLine(line) {
            case .delta(let text): onDelta(text)
            case .reasoning(let text): onReasoning?(text)
            case .usage(let input, let output): onUsage?(input, output)
            case .done: return
            case .error(let msg): throw ChatEngineError.server(msg)
            case .ignore: continue
            }
        }
    }

    private static func streamAnthropic(config: ChatStreamConfig, messages: [ChatTurnMessage], onDelta: (String) -> Void, onReasoning: ((String) -> Void)? = nil, onUsage: ((Int, Int) -> Void)? = nil) async throws {
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        let url = try anthropicMessagesURL(base: config.provider.baseURL)
        let body = buildAnthropicBody(config: config, messages: messages)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "x-api-key") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw ChatEngineError.server("上游响应格式异常") }
        guard (200...299).contains(http.statusCode) else {
            let text = await httpBodyText(bytes)
            throw ChatEngineError.http(status: http.statusCode, body: text)
        }
        for try await line in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            switch parseAnthropicLine(line) {
            case .delta(let text): onDelta(text)
            case .reasoning(let text): onReasoning?(text)
            case .usage(let input, let output): onUsage?(input, output)
            case .done: return
            case .error(let msg): throw ChatEngineError.server(msg)
            case .ignore: continue
            }
        }
    }
    // MARK: - 非流式完整响应

    static func complete(config: ChatStreamConfig, messages: [ChatTurnMessage]) async throws -> String {
        try await completeWithUsage(config: config, messages: messages).text
    }

    /// P2-01：非流式完整响应并解析 usage（OpenAI / Anthropic / Ollama / Gemini 兼容字段）。
    static func completeWithUsage(config: ChatStreamConfig, messages: [ChatTurnMessage]) async throws -> ChatCompletionResult {
        let proto = config.provider.protocolName.lowercased()
        var usage: (input: Int, output: Int)? = nil
        let onUsage: (Int, Int) -> Void = { input, output in
            if input > 0 || output > 0 { usage = (input: input, output: output) }
        }
        let text: String
        switch proto {
        case "openai", "":
            text = try await completeOpenAI(config: config, messages: messages, onUsage: onUsage)
        case "ollama":
            text = try await completeOllama(config: config, messages: messages, onUsage: onUsage)
        case "anthropic":
            text = try await completeAnthropic(config: config, messages: messages, onUsage: onUsage)
        case "deepseek", "openrouter", "azure":
            text = try await ProviderAdapters.completeOpenAICompatible(config: config, messages: messages, onUsage: onUsage)
        case "gemini", "vertex":
            text = try await ProviderAdapters.completeGemini(config: config, messages: messages, onUsage: onUsage)
        default:
            throw ChatEngineError.unsupportedProtocol(config.provider.protocolName)
        }
        return ChatCompletionResult(text: text, usage: usage)
    }

    /// 从非流式响应 JSON 中提取 Token 用量；兼容 OpenAI / Anthropic / Ollama / Gemini 字段。
    static func extractUsageTokens(from data: Data) -> (input: Int, output: Int)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let usage = obj["usage"] as? [String: Any] {
            let input = JSONField.int(usage["prompt_tokens"] ?? usage["input_tokens"] ?? usage["input"], default: 0)
            let output = JSONField.int(usage["completion_tokens"] ?? usage["output_tokens"] ?? usage["output"], default: 0)
            if input > 0 || output > 0 { return (input, output) }
        }
        if let meta = obj["usageMetadata"] as? [String: Any] {
            let input = JSONField.int(meta["promptTokenCount"], default: 0)
            let output = JSONField.int(meta["candidatesTokenCount"], default: 0)
            if input > 0 || output > 0 { return (input, output) }
        }
        return nil
    }

    private static func completionData(for request: URLRequest) async throws -> Data {
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ChatEngineError.server("上游响应格式异常") }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw ChatEngineError.http(status: http.statusCode, body: text)
        }
        try Task.checkCancellation()
        return data
    }

    // MARK: 渠道 URL 归一化

    /// Anthropic 原生协议根地址：兼容用户填写 https://api.anthropic.com、.../v1 或完整 .../v1/messages。
    static func anthropicBaseV1(_ rawBase: String) throws -> String {
        var base = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty else { throw ChatEngineError.missingBaseURL }
        for suffix in ["/messages", "/models"] where base.lowercased().hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            break
        }
        if base.lowercased().hasSuffix("/v1") { return base }
        if let comps = URLComponents(string: base), let host = comps.host?.lowercased(), host == "api.anthropic.com" {
            return base + "/v1"
        }
        // 自定义 Anthropic 兼容代理：未带 /v1 时默认补上
        if let comps = URLComponents(string: base), comps.path.isEmpty || comps.path == "/" { return base + "/v1" }
        return base
    }

    static func anthropicMessagesURL(base rawBase: String) throws -> URL {
        let base = try anthropicBaseV1(rawBase)
        guard let url = URL(string: base + "/messages") else { throw ChatEngineError.invalidURL(rawBase) }
        return url
    }

    static func anthropicModelsURL(base rawBase: String) throws -> URL {
        let base = try anthropicBaseV1(rawBase)
        guard let url = URL(string: base + "/models") else { throw ChatEngineError.invalidURL(rawBase) }
        return url
    }

    /// 剥离 OpenAI 兼容 Base URL 末尾误填的 /chat/completions、/completions 或 /models。
    static func normalizedOpenAIBaseForModels(_ rawBase: String) -> String {
        var base = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        let lower = base.lowercased()
        for suffix in ["/chat/completions", "/completions", "/models"] where lower.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            break
        }
        return base
    }

    /// 计算“拉取模型列表”的目标 URL（纯函数，便于自检）。
    static func modelsListURL(provider: ProviderConfig) throws -> URL {
        let raw = provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw ChatEngineError.missingBaseURL }
        let proto = provider.protocolName.lowercased()
        let base = try normalizedBase(raw)
        switch proto {
        case "azure":
            if let u = ProviderAdapters.azureModelsURL(base: base) { return u }
            guard let u = URL(string: normalizedOpenAIBaseForModels(base) + "/models") else { throw ChatEngineError.invalidURL(base) }
            return u
        case "anthropic":
            return try anthropicModelsURL(base: base)
        case "ollama":
            var b = base
            if b.lowercased().hasSuffix("/v1") { b = String(b.dropLast(3)) }
            if b.lowercased().hasSuffix("/api") { b = String(b.dropLast(4)) }
            guard let u = URL(string: b + "/api/tags") else { throw ChatEngineError.invalidURL(b) }
            return u
        case "openai", "", "deepseek", "openrouter":
            let b = normalizedOpenAIBaseForModels(base)
            guard let u = URL(string: b + "/models") else { throw ChatEngineError.invalidURL(b) }
            return u
        case "gemini", "vertex":
            throw ChatEngineError.unsupportedProtocol("gemini/vertex 使用独立模型列表接口")
        default:
            // 其他 OpenAI 兼容自定义协议也按 /models 处理
            let b = normalizedOpenAIBaseForModels(base)
            guard let u = URL(string: b + "/models") else { throw ChatEngineError.invalidURL(b) }
            return u
        }
    }

    /// 测试通道连通性并拉取模型列表（OpenAI 兼容 / Anthropic / Ollama）。
    static func fetchModels(provider: ProviderConfig, apiKey: String) async throws -> [String] {
        let base = try normalizedBase(provider.baseURL)
        let proto = provider.protocolName.lowercased()
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if proto == "gemini" || proto == "vertex" {
            return try await ProviderAdapters.fetchGeminiModels(base: base, apiKey: key)
        }
        let url = try modelsListURL(provider: provider)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if proto == "anthropic" {
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "x-api-key") }
        } else if proto == "azure" {
            if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "api-key") }
        } else if !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let data = try await completionData(for: req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ChatEngineError.server("模型列表响应不是 JSON 对象")
        }
        let rawList = JSONField.list(obj["data"]) + JSONField.list(obj["models"])
        var result: [String] = []
        for item in rawList {
            let name: String
            if let s = item as? String {
                name = s
            } else if let d = item as? [String: Any] {
                name = JSONField.string(d["id"]) != "" ? JSONField.string(d["id"])
                    : (JSONField.string(d["name"]) != "" ? JSONField.string(d["name"]) : JSONField.string(d["model"]))
            } else {
                name = ""
            }
            var trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if proto == "gemini" || proto == "vertex", trimmed.hasPrefix("models/") { trimmed = String(trimmed.dropFirst("models/".count)) }
            if !trimmed.isEmpty && !result.contains(trimmed) { result.append(trimmed) }
        }
        guard !result.isEmpty else {
            throw ChatEngineError.server("接口连通，但未返回任何模型")
        }
        return result
    }

    private static func completeOpenAI(config: ChatStreamConfig, messages: [ChatTurnMessage], onUsage: ((Int, Int) -> Void)? = nil) async throws -> String {
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        let url = try ProviderAdapters.openAIChatURL(base: config.provider.baseURL, proto: config.provider.protocolName, model: config.model)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: buildOpenAIBody(config: config, messages: messages))
        let data = try await completionData(for: req)
        if let u = extractUsageTokens(from: data) { onUsage?(u.input, u.output) }
        return try parseOpenAICompletion(data)
    }

    private static func completeOllama(config: ChatStreamConfig, messages: [ChatTurnMessage], onUsage: ((Int, Int) -> Void)? = nil) async throws -> String {
        var base = try normalizedBase(config.provider.baseURL)
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        if base.lowercased().hasSuffix("/v1") { base = String(base.dropLast(3)) }
        guard let url = URL(string: base + "/api/chat") else { throw ChatEngineError.invalidURL(base) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: buildOllamaBody(config: config, messages: messages))
        let data = try await completionData(for: req)
        if let u = extractUsageTokens(from: data) { onUsage?(u.input, u.output) }
        return try parseOllamaCompletion(data)
    }

    private static func completeAnthropic(config: ChatStreamConfig, messages: [ChatTurnMessage], onUsage: ((Int, Int) -> Void)? = nil) async throws -> String {
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        let url = try anthropicMessagesURL(base: config.provider.baseURL)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "x-api-key") }
        req.httpBody = try JSONSerialization.data(withJSONObject: buildAnthropicBody(config: config, messages: messages))
        let data = try await completionData(for: req)
        if let u = extractUsageTokens(from: data) { onUsage?(u.input, u.output) }
        return try parseAnthropicCompletion(data)
    }
}

/// P2-01：非流式回复正文与 Token 用量。
struct ChatCompletionResult {
    let text: String
    let usage: (input: Int, output: Int)?
}

// MARK: - 工具调用（OpenAI function calling）

struct ToolCallRequest: Equatable {
    var id: String
    var name: String
    var arguments: String
}

struct ToolModelReply: Equatable {
    var content: String
    var toolCalls: [ToolCallRequest]
}

extension ChatEngine {
    /// OpenAI 兼容协议的原生 function calling 非流式调用；其他协议由调用方回退到文本协议。
    static func completeWithTools(config: ChatStreamConfig, messages: [[String: Any]], tools: [[String: Any]]) async throws -> ToolModelReply {
        let base = try normalizedBase(config.provider.baseURL)
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        guard let url = URL(string: base + "/chat/completions") else { throw ChatEngineError.invalidURL(base) }
        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespaces),
            "messages": messages,
            "stream": false
        ]
        if let maxTokens = config.maxTokens { body["max_tokens"] = maxTokens }
        body["temperature"] = min(max(config.temperature, 0.0), 2.0)
        if !tools.isEmpty {
            body["tools"] = tools
            body["tool_choice"] = "auto"
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await completionData(for: req)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ChatEngineError.server("上游返回了无法解析的 JSON")
        }
        if let message = errorText(from: obj) { throw ChatEngineError.server(message) }
        guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw ChatEngineError.server("上游响应缺少 choices[0].message")
        }
        let finishReason = (first["finish_reason"] as? String)?.lowercased() ?? ""
        if finishReason == "content_filter" || finishReason == "sensitive" {
            throw ChatEngineError.server("上游内容审核拦截了这次请求。")
        }
        let content = (message["content"] as? String) ?? ""
        var calls: [ToolCallRequest] = []
        if let rawCalls = message["tool_calls"] as? [[String: Any]] {
            for (i, c) in rawCalls.enumerated() {
                guard let fn = c["function"] as? [String: Any] else { continue }
                let name = JSONField.string(fn["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                var args = fn["arguments"] as? String ?? ""
                if args.isEmpty, let dict = fn["arguments"] as? [String: Any],
                   let d = try? JSONSerialization.data(withJSONObject: dict), let s = String(data: d, encoding: .utf8) { args = s }
                let cid = JSONField.string(c["id"], default: "call_\(i)_\(UUID().uuidString.prefix(6))")
                calls.append(ToolCallRequest(id: cid, name: name, arguments: args))
            }
        }
        return ToolModelReply(content: content, toolCalls: calls)
    }
}
