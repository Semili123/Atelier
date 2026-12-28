import Foundation

// MARK: - 提示词组装（对齐 SillyTavern 宏 / 世界书触发 / 作者注，并参考 dsh-tavern 的剧情规则边界）

enum PromptBuilder {
    struct Result {
        let messages: [ChatTurnMessage]
        let matchedLoreTitles: [String]
        let droppedHistoryCount: Int
        let systemPromptChars: Int
    }

    static let defaultSystemPrompt = "你是一位沉浸式角色扮演的叙事者。严格保持角色口吻与既定设定，不替用户决定行动，不跳出角色解释规则。"

    static func resolveMacros(_ text: String, charName: String, userName: String) -> String {
        var out = text
        let pairs = [
            ("{{char}}", charName),
            ("{{user}}", userName),
            ("<CHAR>", charName),
            ("<BOT>", charName),
            ("<USER>", userName)
        ]
        for (raw, value) in pairs {
            out = out.replacingOccurrences(of: raw, with: value, options: [.caseInsensitive])
        }
        return out
    }

    /// 扫描最近若干条消息，命中关键词或常驻的词条才进入提示词；世界书来源为预设 + 角色卡内嵌。
    /// `charBudget` 为世界书注入的字符预算（参考 SillyTavern 的 World Info budget 思路），超出预算的词条跳过，避免挤爆上下文。
    static func triggeredLore(
        card: CharacterCard?,
        preset: PresetInfo?,
        history: [ChatMessage],
        scanLimit: Int = 6,
        charBudget: Int = .max
    ) -> [LoreEntry] {
        var pool: [LoreEntry] = []
        if let preset { pool.append(contentsOf: preset.worldEntries) }
        if let card { pool.append(contentsOf: card.loreEntries) }
        guard !pool.isEmpty else { return [] }

        let scanText = history.suffix(max(1, scanLimit))
            .map { $0.content }
            .joined(separator: "\n")
            .lowercased()

        var seenKeys = Set<String>()
        var hits: [LoreEntry] = []
        for entry in pool where entry.enabled {
            let content = entry.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            let dedupeKey = "\(entry.title)|\(content.prefix(80))"
            guard !seenKeys.contains(dedupeKey) else { continue }
            let keyHit = !scanText.isEmpty && entry.keys.contains { key in
                let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
                return !k.isEmpty && scanText.contains(k.lowercased())
            }
            guard entry.constant || keyHit else { continue }
            seenKeys.insert(dedupeKey)
            hits.append(entry)
        }

        // 常驻词条优先，其次保持来源中的顺序；按预算装填，装不下的跳过（限制 24 条上限）。
        let prioritized = hits.filter { $0.constant } + hits.filter { !$0.constant }
        var matched: [LoreEntry] = []
        var used = 0
        for entry in prioritized {
            let cost = entry.content.count + entry.title.count + 8
            if matched.count >= 24 { break }
            if used + cost > charBudget { continue }
            matched.append(entry)
            used += cost
        }
        return matched
    }

    static func build(
        card: CharacterCard?,
        preset: PresetInfo?,
        userName: String,
        history: [ChatMessage],
        contextLength: Int,
        extraInstruction: String = ""
    ) -> Result {
        let charName = card?.name ?? "角色"
        let totalBudget = max(2400, contextLength * 2)
        // 世界书最多占上下文预算的 35%（上限 6000 字），给系统提示词与近聊历史留出空间
        let loreBudget = min(6000, max(600, Int(Double(totalBudget) * 0.35)))
        let matched = triggeredLore(card: card, preset: preset, history: history, charBudget: loreBudget)
        let matchedTitles = matched.map { $0.title }

        var systemParts: [String] = []
        let basePrompt = (preset?.systemPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        systemParts.append(resolveMacros(basePrompt.isEmpty ? defaultSystemPrompt : basePrompt, charName: charName, userName: userName))

        if let card {
            var cardLines: [String] = []
            if !card.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cardLines.append("角色描述：\(card.description)")
            }
            if !card.personality.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cardLines.append("性格：\(card.personality)")
            }
            if !card.scenario.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cardLines.append("背景场景：\(card.scenario)")
            }
            if !cardLines.isEmpty {
                systemParts.append("[角色设定]\n" + resolveMacros(cardLines.joined(separator: "\n"), charName: charName, userName: userName))
            }
        }

        if !userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            systemParts.append("[玩家]\n姓名：\(userName)\n请称呼玩家为“\(userName)”。")
        }

        if !matched.isEmpty {
            let loreBody = matched.map { "【\($0.title)】\($0.content)" }.joined(separator: "\n")
            systemParts.append("[世界书设定]\n" + resolveMacros(loreBody, charName: charName, userName: userName))
        }

        if let note = preset?.authorNote.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            systemParts.append("[作者注]\n" + resolveMacros(note, charName: charName, userName: userName))
        }

        let extra = extraInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            systemParts.append("[本轮指令]\n" + resolveMacros(extra, charName: charName, userName: userName))
        }

        let system = systemParts.joined(separator: "\n\n")

        // 近似上下文预算：中文约 1–2 字/token，按每 token 2 字符估算；优先保留最近消息。
        let historyBudget = max(600, totalBudget - system.count)
        var keptReversed: [(role: String, content: String)] = []
        var used = 0
        for msg in history.reversed() {
            if msg.excludeFromContext { continue }
            let role = msg.role.lowercased()
            guard role == "user" || role == "assistant" else { continue }
            let content = MessageTextSanitizer.displayText(msg.content)
            guard !content.isEmpty else { continue }
            let cost = content.count + 16
            if !keptReversed.isEmpty && used + cost > historyBudget { break }
            keptReversed.append((role: role, content: content))
            used += cost
        }
        let kept = keptReversed.reversed()
        let dropped = history.filter { !$0.excludeFromContext && ($0.role == "user" || $0.role == "assistant") }.count - kept.count

        var turns: [ChatTurnMessage] = [ChatTurnMessage(role: "system", content: system)]
        for msg in kept {
            turns.append(ChatTurnMessage(role: msg.role, content: msg.content))
        }
        return Result(
            messages: turns,
            matchedLoreTitles: matchedTitles,
            droppedHistoryCount: max(0, dropped),
            systemPromptChars: system.count
        )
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
        case .unsupportedProtocol(let p): return "当前原生对话暂不支持协议「\(p)」，请使用 OpenAI 兼容 / Ollama / Anthropic 接口。"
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
}

enum ChatEngine {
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
        guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first else { return .ignore }
        if let delta = first["delta"] as? [String: Any], let content = delta["content"] as? String, !content.isEmpty {
            return .delta(content)
        }
        if let message = first["message"] as? [String: Any], let content = message["content"] as? String, !content.isEmpty {
            return .delta(content)
        }
        if let text = first["text"] as? String, !text.isEmpty {
            return .delta(text)
        }
        return .ignore
    }

    static func parseOllamaLine(_ raw: String) -> OpenAIStreamParse {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .ignore }
        if let err = obj["error"] as? String { return .error(err) }
        if let message = obj["message"] as? [String: Any], let content = message["content"] as? String, !content.isEmpty {
            if obj["done"] as? Bool == true { return .delta(content) }
            return .delta(content)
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
        if type == "content_block_delta", let delta = obj["delta"] as? [String: Any], let text = delta["text"] as? String, !text.isEmpty {
            return .delta(text)
        }
        if let content = obj["content"] as? [[String: Any]] {
            let text = content.compactMap { $0["text"] as? String }.joined()
            if !text.isEmpty { return .delta(text) }
        }
        return .ignore
    }

    // MARK: - 请求体构造（流式 / 非流式共用，自检可直接断言）

    static func buildOpenAIBody(config: ChatStreamConfig, messages: [ChatTurnMessage]) -> [String: Any] {
        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespaces),
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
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
        if reasoning == nil {
            body["temperature"] = config.temperature
            body["top_p"] = config.topP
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
        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespaces),
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
            "stream": config.stream,
            "options": options
        ]
        if config.reasoningMode == "ollama", let effort = config.reasoningEffort {
            body["think"] = effort
        }
        return body
    }

    static func buildAnthropicBody(config: ChatStreamConfig, messages: [ChatTurnMessage]) -> [String: Any] {
        let system = messages.filter { $0.role == "system" }.map { $0.content }.joined(separator: "\n\n")
        let chat = messages.filter { $0.role != "system" }.map { ["role": $0.role, "content": $0.content] }
        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespaces),
            "messages": chat,
            "stream": config.stream
        ]
        if !system.isEmpty { body["system"] = system }
        if config.reasoningMode == "anthropic" {
            let budget = max(1024, config.thinkingBudget ?? 4096)
            body["thinking"] = ["type": "enabled", "budget_tokens": budget]
            body["max_tokens"] = max(config.maxTokens ?? 8192, budget + 1024)
        } else {
            body["max_tokens"] = config.maxTokens ?? 2048
            body["temperature"] = min(max(config.temperature, 0.0), 1.0)
            body["top_p"] = min(max(config.topP, 0.0), 1.0)
        }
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

    static func stream(config: ChatStreamConfig, messages: [ChatTurnMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let proto = config.provider.protocolName.lowercased()
                    switch proto {
                    case "openai", "":
                        try await streamOpenAI(config: config, messages: messages) { continuation.yield($0) }
                    case "ollama":
                        try await streamOllama(config: config, messages: messages) { continuation.yield($0) }
                    case "anthropic":
                        try await streamAnthropic(config: config, messages: messages) { continuation.yield($0) }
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
        cfg.timeoutIntervalForResource = 600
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

    private static func streamOpenAI(config: ChatStreamConfig, messages: [ChatTurnMessage], onDelta: (String) -> Void) async throws {
        let base = try normalizedBase(config.provider.baseURL)
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        guard let url = URL(string: base + "/chat/completions") else { throw ChatEngineError.invalidURL(base) }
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
        for try await line in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            switch parseOpenAILine(line) {
            case .delta(let text): onDelta(text)
            case .done: return
            case .error(let msg): throw ChatEngineError.server(msg)
            case .ignore: continue
            }
        }
    }

    private static func streamOllama(config: ChatStreamConfig, messages: [ChatTurnMessage], onDelta: (String) -> Void) async throws {
        let base = try normalizedBase(config.provider.baseURL)
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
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
            case .done: return
            case .error(let msg): throw ChatEngineError.server(msg)
            case .ignore: continue
            }
        }
    }

    private static func streamAnthropic(config: ChatStreamConfig, messages: [ChatTurnMessage], onDelta: (String) -> Void) async throws {
        let base = try normalizedBase(config.provider.baseURL)
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        guard let url = URL(string: base + "/messages") else { throw ChatEngineError.invalidURL(base) }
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
            case .done: return
            case .error(let msg): throw ChatEngineError.server(msg)
            case .ignore: continue
            }
        }
    }
    // MARK: - 非流式完整响应

    static func complete(config: ChatStreamConfig, messages: [ChatTurnMessage]) async throws -> String {
        let proto = config.provider.protocolName.lowercased()
        switch proto {
        case "openai", "":
            return try await completeOpenAI(config: config, messages: messages)
        case "ollama":
            return try await completeOllama(config: config, messages: messages)
        case "anthropic":
            return try await completeAnthropic(config: config, messages: messages)
        default:
            throw ChatEngineError.unsupportedProtocol(config.provider.protocolName)
        }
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

    /// 测试通道连通性并拉取模型列表（OpenAI 兼容 / Anthropic / Ollama）。
    static func fetchModels(provider: ProviderConfig, apiKey: String) async throws -> [String] {
        let base = try normalizedBase(provider.baseURL)
        let proto = provider.protocolName.lowercased()
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var urlString = base + "/models"
        switch proto {
        case "openai", "":
            break
        case "ollama":
            urlString = base + "/api/tags"
        case "anthropic":
            break
        default:
            throw ChatEngineError.unsupportedProtocol(provider.protocolName)
        }
        guard let url = URL(string: urlString) else { throw ChatEngineError.invalidURL(urlString) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if proto == "anthropic" {
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "x-api-key") }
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
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !result.contains(trimmed) { result.append(trimmed) }
        }
        guard !result.isEmpty else {
            throw ChatEngineError.server("接口连通，但未返回任何模型")
        }
        return result
    }

    private static func completeOpenAI(config: ChatStreamConfig, messages: [ChatTurnMessage]) async throws -> String {
        let base = try normalizedBase(config.provider.baseURL)
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        guard let url = URL(string: base + "/chat/completions") else { throw ChatEngineError.invalidURL(base) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: buildOpenAIBody(config: config, messages: messages))
        let data = try await completionData(for: req)
        return try parseOpenAICompletion(data)
    }

    private static func completeOllama(config: ChatStreamConfig, messages: [ChatTurnMessage]) async throws -> String {
        let base = try normalizedBase(config.provider.baseURL)
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        guard let url = URL(string: base + "/api/chat") else { throw ChatEngineError.invalidURL(base) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: buildOllamaBody(config: config, messages: messages))
        let data = try await completionData(for: req)
        return try parseOllamaCompletion(data)
    }

    private static func completeAnthropic(config: ChatStreamConfig, messages: [ChatTurnMessage]) async throws -> String {
        let base = try normalizedBase(config.provider.baseURL)
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        guard let url = URL(string: base + "/messages") else { throw ChatEngineError.invalidURL(base) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "x-api-key") }
        req.httpBody = try JSONSerialization.data(withJSONObject: buildAnthropicBody(config: config, messages: messages))
        let data = try await completionData(for: req)
        return try parseAnthropicCompletion(data)
    }
}
