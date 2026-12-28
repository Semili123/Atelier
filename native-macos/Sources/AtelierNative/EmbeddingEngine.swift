import Foundation

/// 真实 Embedding API 配置（OpenAI 兼容 `/embeddings` 或 Ollama `/api/embed`）。
struct EmbeddingConfig: Equatable {
    let providerId: String
    let protocolName: String
    let baseURL: String
    let apiKey: String
    let model: String

    var modelKey: String { "api:\(providerId):\(model)" }
}

enum EmbeddingEngineError: LocalizedError {
    case unsupported(String)
    case badURL(String)
    case invalidResponse(String)
    case server(Int, String)
    case empty

    var errorDescription: String? {
        switch self {
        case .unsupported(let m): return m
        case .badURL(let u): return "Embedding Base URL 无效：\(u)"
        case .invalidResponse(let m): return "Embedding 响应异常：\(m)"
        case .server(let code, let body): return "Embedding 请求失败（HTTP \(code)）：\(String(body.prefix(300)))"
        case .empty: return "Embedding 未返回向量"
        }
    }
}

enum EmbeddingEngine {
    /// 单条文本最多送入的字符数，避免超长世界书条目触发 embedding 端点上限。
    static let maxCharsPerText = 6000
    static let batchSize = 16

    static func normalizedBase(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw EmbeddingEngineError.badURL(raw)
        }
        return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// 解析 OpenAI 兼容 `/embeddings` 或 Ollama `/api/embed`、`/api/embeddings` 的响应。
    static func parseResponse(_ data: Data, protocolName: String) throws -> [[Double]] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EmbeddingEngineError.invalidResponse("不是 JSON 对象")
        }
        let proto = protocolName.lowercased()
        if proto == "ollama" {
            if let embeddings = obj["embeddings"] as? [[Any]] {
                let vecs = embeddings.map { $0.map { JSONField.double($0, default: 0) } }
                guard !vecs.isEmpty else { throw EmbeddingEngineError.empty }
                return vecs
            }
            if let single = obj["embedding"] as? [Any] {
                let vec = single.map { JSONField.double($0, default: 0) }
                guard !vec.isEmpty else { throw EmbeddingEngineError.empty }
                return [vec]
            }
            throw EmbeddingEngineError.invalidResponse("Ollama 响应缺少 embeddings")
        }
        if let list = obj["data"] as? [[String: Any]] {
            var indexed: [(Int, [Double])] = []
            for (pos, item) in list.enumerated() {
                guard let arr = item["embedding"] as? [Any] else { continue }
                let vec = arr.map { JSONField.double($0, default: 0) }
                guard !vec.isEmpty else { continue }
                indexed.append((JSONField.int(item["index"], default: pos), vec))
            }
            indexed.sort { $0.0 < $1.0 }
            guard !indexed.isEmpty else { throw EmbeddingEngineError.empty }
            return indexed.map { $0.1 }
        }
        throw EmbeddingEngineError.invalidResponse("响应缺少 data[].embedding")
    }

    /// 异步批量计算向量（按批切分，保持与输入顺序一致）。
    static func embed(texts: [String], config: EmbeddingConfig) async throws -> [[Double]] {
        guard !texts.isEmpty else { return [] }
        let proto = config.protocolName.lowercased()
        guard proto == "openai" || proto == "" || proto == "ollama" else {
            throw EmbeddingEngineError.unsupported("当前协议（\(config.protocolName)）不支持 Embedding API；请选择 OpenAI 兼容或 Ollama 提供商。")
        }
        guard !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EmbeddingEngineError.invalidResponse("未填写 Embedding 模型名")
        }
        let base = try normalizedBase(config.baseURL)
        var all: [[Double]] = []
        var start = 0
        while start < texts.count {
            let end = min(texts.count, start + batchSize)
            let chunk = texts[start..<end].map { String($0.prefix(maxCharsPerText)) }
            let vecs = try await embedChunk(chunk, config: config, base: base, proto: proto)
            guard vecs.count == chunk.count else {
                throw EmbeddingEngineError.invalidResponse("返回向量数量（\(vecs.count)）与输入（\(chunk.count)）不一致")
            }
            all.append(contentsOf: vecs)
            start = end
        }
        return all
    }

    private static func embedChunk(_ texts: [String], config: EmbeddingConfig, base: String, proto: String) async throws -> [[Double]] {
        if proto == "ollama" {
            // 新版 Ollama /api/embed 支持批量；旧版 /api/embeddings 逐条回退。
            do {
                return try await requestEmbeddings(urlString: base + "/api/embed", body: ["model": config.model, "input": texts], config: config)
            } catch let e as EmbeddingEngineError {
                if case .server(let code, _) = e, code == 404 {
                    var out: [[Double]] = []
                    for text in texts {
                        let vecs = try await requestEmbeddings(urlString: base + "/api/embeddings", body: ["model": config.model, "prompt": text], config: config)
                        out.append(contentsOf: vecs)
                    }
                    return out
                }
                throw e
            }
        }
        return try await requestEmbeddings(urlString: base + "/embeddings", body: ["model": config.model, "input": texts], config: config)
    }

    private static func requestEmbeddings(urlString: String, body: [String: Any], config: EmbeddingConfig) async throws -> [[Double]] {
        guard let url = URL(string: urlString) else { throw EmbeddingEngineError.badURL(urlString) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 120
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw EmbeddingEngineError.invalidResponse("非 HTTP 响应") }
        guard (200...299).contains(http.statusCode) else {
            throw EmbeddingEngineError.server(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return try parseResponse(data, protocolName: config.protocolName)
    }

    // MARK: - 查询时同步嵌入（带缓存，供同步提示词组装使用）

    private static let cacheLock = NSLock()
    private static var queryCache: [String: [Double]] = [:]
    private static var cacheOrder: [String] = []
    private static let cacheLimit = 64

    /// 查询向量缓存 + 同步请求。仅当用户显式配置了 Embedding API 且索引模型匹配时调用。
    static func cachedQueryEmbedding(text: String, config: EmbeddingConfig, timeout: TimeInterval = 12) -> [Double]? {
        let trimmed = String(text.prefix(maxCharsPerText))
        guard !trimmed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let key = config.modelKey + "|" + trimmed
        cacheLock.lock()
        if let hit = queryCache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()

        guard let base = try? normalizedBase(config.baseURL) else { return nil }
        let body: [String: Any]
        let urlString: String
        let proto = config.protocolName.lowercased()
        if proto == "ollama" {
            urlString = base + "/api/embed"
            body = ["model": config.model, "input": [trimmed]]
        } else {
            urlString = base + "/embeddings"
            body = ["model": config.model, "input": [trimmed]]
        }
        guard let url = URL(string: urlString),
              let payload = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        req.httpBody = payload

        let sem = DispatchSemaphore(value: 0)
        var vector: [Double]?
        let task = URLSession.shared.dataTask(with: req) { data, response, _ in
            defer { sem.signal() }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), let data else { return }
            if proto == "ollama" {
                if let vecs = try? parseResponse(data, protocolName: "ollama"), let first = vecs.first {
                    vector = first
                    return
                }
                // 旧版 Ollama：/api/embed 404 时再试 /api/embeddings
                if let legacyURL = URL(string: base + "/api/embeddings"),
                   let legacyBody = try? JSONSerialization.data(withJSONObject: ["model": config.model, "prompt": trimmed]) {
                    var legacyReq = URLRequest(url: legacyURL)
                    legacyReq.httpMethod = "POST"
                    legacyReq.timeoutInterval = timeout
                    legacyReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    if !apiKey.isEmpty { legacyReq.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
                    legacyReq.httpBody = legacyBody
                    let legacySem = DispatchSemaphore(value: 0)
                    URLSession.shared.dataTask(with: legacyReq) { data2, resp2, _ in
                        defer { legacySem.signal() }
                        guard let http2 = resp2 as? HTTPURLResponse, (200...299).contains(http2.statusCode), let data2 else { return }
                        if let vecs = try? parseResponse(data2, protocolName: "ollama"), let first = vecs.first { vector = first }
                    }.resume()
                    legacySem.wait(timeout: .now() + timeout)
                }
            } else if let vecs = try? parseResponse(data, protocolName: "openai"), let first = vecs.first {
                vector = first
            }
        }
        task.resume()
        _ = sem.wait(timeout: .now() + timeout)
        guard let vector else { return nil }
        cacheLock.lock()
        if queryCache.count >= cacheLimit, let oldest = cacheOrder.first {
            cacheOrder.removeFirst()
            queryCache.removeValue(forKey: oldest)
        }
        queryCache[key] = vector
        cacheOrder.append(key)
        cacheLock.unlock()
        return vector
    }

    static func clearQueryCache() {
        cacheLock.lock()
        queryCache.removeAll()
        cacheOrder.removeAll()
        cacheLock.unlock()
    }
}