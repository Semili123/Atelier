import Foundation

// MARK: - 直连渠道适配（A7）：Azure OpenAI / DeepSeek / OpenRouter / Google Gemini / Vertex AI
// 所有 URL、Header、请求体与 SSE/JSON 解析均为纯静态函数，便于自检与离线验证。

enum ProviderAdapters {
    static let extraProtocolIds = ["deepseek", "openrouter", "azure", "gemini", "vertex"]
    static let allProtocolIds = ["openai", "deepseek", "openrouter", "anthropic", "azure", "gemini", "vertex", "ollama"]

    static func isOpenAICompatible(_ proto: String) -> Bool {
        ["openai", "", "deepseek", "openrouter"].contains(proto.lowercased())
    }

    static func defaultBaseURL(for proto: String) -> String {
        switch proto.lowercased() {
        case "azure": return "https://your-resource.openai.azure.com"
        case "gemini": return "https://generativelanguage.googleapis.com/v1beta"
        case "vertex": return "https://aiplatform.googleapis.com/v1/publishers/google"
        case "deepseek": return "https://api.deepseek.com/v1"
        case "openrouter": return "https://openrouter.ai/api/v1"
        default: return ""
        }
    }

    static func protocolLabel(_ proto: String) -> String {
        switch proto.lowercased() {
        case "openai", "": return "OpenAI 兼容"
        case "deepseek": return "DeepSeek 直连"
        case "openrouter": return "OpenRouter"
        case "anthropic": return "Anthropic"
        case "azure": return "Azure OpenAI"
        case "gemini": return "Google Gemini"
        case "vertex": return "Vertex AI"
        case "ollama": return "Ollama"
        default: return proto
        }
    }

    static func percentEncodePathComponent(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    // MARK: OpenAI / Azure / DeepSeek / OpenRouter URL、Header 与请求体

    static func openAIChatURL(base rawBase: String, proto: String, model: String) throws -> URL {
        var base = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty, var comps = URLComponents(string: base), comps.scheme != nil else {
            throw ChatEngineError.invalidURL(rawBase)
        }
        let lower = proto.lowercased()
        if lower == "azure" {
            // 若用户已填写完整 deployments/<name>/chat/completions 或查询参数，保留并补齐 api-version。
            let apiVersion = URLComponents(string: base)?.queryItems?.first(where: { $0.name == "api-version" })?.value ?? "2024-10-21"
            var path = comps.path
            while path.hasSuffix("/") { path.removeLast() }
            if path.contains("/openai/deployments/") {
                if path.hasSuffix("/chat/completions") {
                    comps.path = path
                } else {
                    comps.path = path + "/chat/completions"
                }
            } else {
                comps.path = path + "/openai/deployments/" + percentEncodePathComponent(model.trimmingCharacters(in: .whitespacesAndNewlines)) + "/chat/completions"
            }
            var items = comps.queryItems ?? []
            items.removeAll { $0.name == "api-version" }
            items.append(URLQueryItem(name: "api-version", value: apiVersion))
            comps.queryItems = items
            guard let url = comps.url else { throw ChatEngineError.invalidURL(rawBase) }
            return url
        }
        var path = comps.path
        while path.hasSuffix("/") { path.removeLast() }
        if !path.hasSuffix("/chat/completions") { path += "/chat/completions" }
        comps.path = path
        guard let url = comps.url else { throw ChatEngineError.invalidURL(rawBase) }
        return url
    }

    static func applyOpenAIHeaders(to req: inout URLRequest, config: ChatStreamConfig, acceptSSE: Bool) {
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(acceptSSE ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let proto = config.provider.protocolName.lowercased()
        if proto == "azure" {
            if !key.isEmpty { req.setValue(key, forHTTPHeaderField: "api-key") }
        } else {
            if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        }
        if proto == "openrouter" {
            req.setValue("https://atelier.local", forHTTPHeaderField: "HTTP-Referer")
            req.setValue("Atelier", forHTTPHeaderField: "X-Title")
        }
    }

    static func buildOpenAICompatibleBody(config: ChatStreamConfig, messages: [ChatTurnMessage]) -> [String: Any] {
        var body = ChatEngine.buildOpenAIBody(config: config, messages: messages)
        if config.provider.protocolName.lowercased() == "azure" {
            body.removeValue(forKey: "model")
            if let maxTokens = config.maxTokens {
                body["max_tokens"] = maxTokens
                body.removeValue(forKey: "max_completion_tokens")
            }
        }
        return body
    }

    static func azureModelsURL(base rawBase: String) -> URL? {
        var base = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if let range = base.range(of: "/openai/deployments/") {
            base = String(base[..<range.lowerBound])
        }
        return URL(string: base + "/openai/models?api-version=2024-10-21")
    }

    // MARK: Gemini / Vertex AI

    static func geminiEndpointURL(base rawBase: String, proto: String, model rawModel: String, stream: Bool) throws -> URL {
        var base = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        var model = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.hasPrefix("models/") { model = String(model.dropFirst("models/".count)) }
        guard !model.isEmpty else { throw ChatEngineError.missingModel }
        guard !base.isEmpty, var comps = URLComponents(string: base) else { throw ChatEngineError.invalidURL(rawBase) }
        var path = comps.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.contains(":streamGenerateContent") || path.contains(":generateContent") {
            if let range = path.range(of: ":", options: .backwards) { path = String(path[..<range.lowerBound]) }
        } else if path.contains("/models/") {
            // 用户直接粘贴了 .../models/<model> 形式的 Base URL
            if let range = path.range(of: "/models/", options: .backwards) {
                path = String(path[..<range.lowerBound])
            }
        }
        path += "/models/" + percentEncodePathComponent(model) + (stream ? ":streamGenerateContent" : ":generateContent")
        comps.path = path
        if stream {
            var items = comps.queryItems ?? []
            items.removeAll { $0.name == "alt" }
            items.append(URLQueryItem(name: "alt", value: "sse"))
            comps.queryItems = items
        }
        guard let url = comps.url else { throw ChatEngineError.invalidURL(rawBase) }
        return url
    }

    static func applyGeminiHeaders(to req: inout URLRequest, apiKey: String, acceptSSE: Bool) {
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(acceptSSE ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if key.hasPrefix("ya29.") {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        } else {
            req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        }
    }

    static func buildGeminiBody(config: ChatStreamConfig, messages: [ChatTurnMessage]) -> [String: Any] {
        let systemText = messages.filter { $0.role == "system" }.map { $0.content }.joined(separator: "\n\n")
        var merged: [(role: String, text: String, images: [String])] = []
        for m in messages where m.role != "system" {
            let role = m.role == "assistant" ? "model" : "user"
            if let last = merged.last, last.role == role {
                merged[merged.count - 1].text += "\n" + m.content
                merged[merged.count - 1].images.append(contentsOf: m.images)
            } else {
                merged.append((role: role, text: m.content, images: m.images))
            }
        }
        let contents: [[String: Any]] = merged.map { item in
            var parts: [[String: Any]] = [["text": item.text]]
            if item.role == "user" {
                for img in item.images {
                    if let r = img.range(of: "base64,") {
                        let meta = String(img[..<r.lowerBound])
                        let mime = meta.components(separatedBy: "data:").last?.components(separatedBy: ";").first ?? "image/png"
                        parts.append(["inlineData": ["mimeType": mime.isEmpty ? "image/png" : mime, "data": String(img[r.upperBound...])]])
                    } else if img.hasPrefix("https://") || img.hasPrefix("http://") {
                        let mime = img.lowercased().hasSuffix(".png") ? "image/png" : "image/jpeg"
                        parts.append(["fileData": ["mimeType": mime, "fileUri": img]])
                    }
                }
            }
            return ["role": item.role, "parts": parts]
        }
        var generationConfig: [String: Any] = [
            "temperature": config.temperature,
            "topP": config.topP,
            "maxOutputTokens": max(64, config.maxTokens ?? 2048),
            "candidateCount": 1
        ]
        if let topK = config.topK, topK > 0 { generationConfig["topK"] = topK }
        if let minP = config.minP, minP > 0 { generationConfig["minP"] = minP }
        let stops = config.stopSequences.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !stops.isEmpty { generationConfig["stopSequences"] = stops }
        // P0-07：Gemini 2.5 Flash 等默认开启思考，关闭时必须显式 thinkingBudget: 0；
        // Gemini 3+ 使用 thinkingLevel（thinkingBudget 已弃用并可能 400），并允许 includeThoughts。
        let modelLower = config.model.lowercased()
        let isGemini3Plus = modelLower.contains("gemini-3") || modelLower.contains("gemini-4") || modelLower.contains("gemini-5")
        if isGemini3Plus {
            if config.thinkingDisabled {
                generationConfig["thinkingConfig"] = ["thinkingLevel": "low", "includeThoughts": false]
            } else if config.reasoningMode == "gemini" {
                let budget = config.thinkingBudget ?? 4096
                let fallbackLevel: String = budget >= 8192 ? "high" : (budget >= 4096 ? "medium" : "low")
                let effort = (config.reasoningEffort ?? "").lowercased()
                let level = ["high", "medium", "low"].contains(effort) ? effort : fallbackLevel
                generationConfig["thinkingConfig"] = ["thinkingLevel": level, "includeThoughts": true]
            }
        } else if config.thinkingDisabled {
            if !modelLower.contains("pro") {
                generationConfig["thinkingConfig"] = ["thinkingBudget": 0]
            }
        } else if config.reasoningMode == "gemini" {
            let budget = config.thinkingBudget ?? 4096
            generationConfig["thinkingConfig"] = ["thinkingBudget": budget, "includeThoughts": true]
        }
        var body: [String: Any] = ["contents": contents, "generationConfig": generationConfig]
        if !systemText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["systemInstruction"] = ["parts": [["text": systemText]]]
        }
        return body
    }

    private static func geminiBlockedError(_ obj: [String: Any]) -> String? {
        if let err = obj["error"] as? [String: Any] {
            let msg = JSONField.string(err["message"])
            return msg.isEmpty ? "上游返回错误" : msg
        }
        let promptFeedback = JSONField.dict(obj["promptFeedback"])
        let blockReason = JSONField.string(promptFeedback["blockReason"])
        if !blockReason.isEmpty && blockReason != "BLOCK_REASON_UNSPECIFIED" {
            return "上游内容审核拦截了这次请求（\(blockReason)）。"
        }
        return nil
    }

    static func parseGeminiLine(_ raw: String) -> OpenAIStreamParse {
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
        if let err = geminiBlockedError(obj) { return .error(err) }
        guard let candidates = obj["candidates"] as? [[String: Any]], let first = candidates.first else { return .ignore }
        let finish = JSONField.string(first["finishReason"]).uppercased()
        if ["SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII", "IMAGE_SAFETY"].contains(finish) {
            return .error("上游内容审核拦截了这次请求（\(finish)）。")
        }
        let content = JSONField.dict(first["content"])
        let parts = JSONField.list(content["parts"]).compactMap { $0 as? [String: Any] }
        let thought = parts.compactMap { part -> String? in
            guard JSONField.bool(part["thought"]) else { return nil }
            return part["text"] as? String
        }.joined()
        let text = parts.compactMap { part -> String? in
            if JSONField.bool(part["thought"]) { return nil }
            return part["text"] as? String
        }.joined()
        if !text.isEmpty { return .delta(text) }
        if !thought.isEmpty { return .reasoning(thought) }
        if let usage = obj["usageMetadata"] as? [String: Any] {
            let input = JSONField.int(usage["promptTokenCount"], default: 0)
            let output = JSONField.int(usage["candidatesTokenCount"], default: 0)
            if input > 0 || output > 0 { return .usage(input: input, output: output) }
        }
        return .ignore
    }

    static func parseGeminiCompletion(_ data: Data) throws -> String {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ChatEngineError.server("上游返回了无法解析的 JSON")
        }
        if let err = geminiBlockedError(obj) { throw ChatEngineError.server(err) }
        guard let candidates = obj["candidates"] as? [[String: Any]], let first = candidates.first else {
            throw ChatEngineError.emptyResponse
        }
        let finish = JSONField.string(first["finishReason"]).uppercased()
        let content = JSONField.dict(first["content"])
        let parts = JSONField.list(content["parts"]).compactMap { $0 as? [String: Any] }
        let text = parts.compactMap { part -> String? in
            if JSONField.bool(part["thought"]) { return nil }
            return part["text"] as? String
        }.joined()
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        if ["SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT"].contains(finish) {
            throw ChatEngineError.server("上游内容审核拦截了这次请求（\(finish)）。")
        }
        throw ChatEngineError.emptyResponse
    }

    static func parseGeminiModelsResponse(_ data: Data) -> [String] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        var result: [String] = []
        for raw in JSONField.list(obj["models"]) {
            guard let d = raw as? [String: Any] else { continue }
            let rawName = JSONField.string(d["name"])
            let name = rawName.hasPrefix("models/") ? String(rawName.dropFirst("models/".count)) : rawName
            if name.isEmpty { continue }
            let methods = JSONField.list(d["supportedGenerationMethods"]).map { JSONField.string($0) }
            if !methods.isEmpty && !methods.contains("generateContent") { continue }
            let lower = name.lowercased()
            if lower.contains("embedding") || lower.contains("aqa") || lower.contains("imagen") { continue }
            if !result.contains(name) { result.append(name) }
        }
        return result
    }

    // MARK: 网络执行封装

    static func streamOpenAICompatible(config: ChatStreamConfig, messages: [ChatTurnMessage], onDelta: (String) -> Void, onReasoning: ((String) -> Void)? = nil, onUsage: ((Int, Int) -> Void)? = nil) async throws {
        let base = config.provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { throw ChatEngineError.missingBaseURL }
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        let url = try openAIChatURL(base: base, proto: config.provider.protocolName, model: config.model)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        applyOpenAIHeaders(to: &req, config: config, acceptSSE: true)
        req.httpBody = try JSONSerialization.data(withJSONObject: buildOpenAICompatibleBody(config: config, messages: messages))
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 3600
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpCookieStorage = nil
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw ChatEngineError.server("上游响应格式异常") }
        guard (200...299).contains(http.statusCode) else {
            var data = Data()
            for try await b in bytes { data.append(b); if data.count >= 6000 { break } }
            throw ChatEngineError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        var pending: [String] = []
        func consume(_ payload: String) throws -> Bool {
            let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            switch ChatEngine.parseOpenAILine("data: " + trimmed) {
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

    static func completeOpenAICompatible(config: ChatStreamConfig, messages: [ChatTurnMessage], onUsage: ((Int, Int) -> Void)? = nil) async throws -> String {
        let base = config.provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { throw ChatEngineError.missingBaseURL }
        guard !config.model.trimmingCharacters(in: .whitespaces).isEmpty else { throw ChatEngineError.missingModel }
        let url = try openAIChatURL(base: base, proto: config.provider.protocolName, model: config.model)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        applyOpenAIHeaders(to: &req, config: config, acceptSSE: false)
        req.httpBody = try JSONSerialization.data(withJSONObject: buildOpenAICompatibleBody(config: config, messages: messages))
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 3600
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpCookieStorage = nil
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ChatEngineError.server("上游响应格式异常") }
        guard (200...299).contains(http.statusCode) else {
            throw ChatEngineError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        if let u = ChatEngine.extractUsageTokens(from: data) { onUsage?(u.input, u.output) }
        return try ChatEngine.parseOpenAICompletion(data)
    }

    static func streamGemini(config: ChatStreamConfig, messages: [ChatTurnMessage], onDelta: (String) -> Void, onReasoning: ((String) -> Void)? = nil, onUsage: ((Int, Int) -> Void)? = nil) async throws {
        let url = try geminiEndpointURL(base: config.provider.baseURL, proto: config.provider.protocolName, model: config.model, stream: true)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        applyGeminiHeaders(to: &req, apiKey: config.apiKey, acceptSSE: true)
        req.httpBody = try JSONSerialization.data(withJSONObject: buildGeminiBody(config: config, messages: messages))
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 3600
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpCookieStorage = nil
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw ChatEngineError.server("上游响应格式异常") }
        guard (200...299).contains(http.statusCode) else {
            var data = Data()
            for try await b in bytes { data.append(b); if data.count >= 6000 { break } }
            throw ChatEngineError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        var pending: [String] = []
        func consume(_ payload: String) throws -> Bool {
            let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            switch parseGeminiLine("data: " + trimmed) {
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

    static func completeGemini(config: ChatStreamConfig, messages: [ChatTurnMessage], onUsage: ((Int, Int) -> Void)? = nil) async throws -> String {
        let url = try geminiEndpointURL(base: config.provider.baseURL, proto: config.provider.protocolName, model: config.model, stream: false)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        applyGeminiHeaders(to: &req, apiKey: config.apiKey, acceptSSE: false)
        req.httpBody = try JSONSerialization.data(withJSONObject: buildGeminiBody(config: config, messages: messages))
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 3600
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpCookieStorage = nil
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ChatEngineError.server("上游响应格式异常") }
        guard (200...299).contains(http.statusCode) else {
            throw ChatEngineError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        if let u = ChatEngine.extractUsageTokens(from: data) { onUsage?(u.input, u.output) }
        return try parseGeminiCompletion(data)
    }

    static func fetchGeminiModels(base rawBase: String, apiKey: String) async throws -> [String] {
        var base = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if let range = base.range(of: "/models", options: .backwards) {
            base = String(base[..<range.lowerBound])
        }
        guard let url = URL(string: base + "/models") else { throw ChatEngineError.invalidURL(base) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        applyGeminiHeaders(to: &req, apiKey: apiKey, acceptSSE: false)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ChatEngineError.server("上游响应格式异常") }
        guard (200...299).contains(http.statusCode) else {
            throw ChatEngineError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        return parseGeminiModelsResponse(data)
    }
}
