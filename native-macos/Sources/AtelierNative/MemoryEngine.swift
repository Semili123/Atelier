import Foundation

/// 批次3：本地向量、记忆总结、事实记忆簿、RAG 文档与长程历史召回。
enum VectorWorldEngine {
    static let dimension = 384

    static func tokenize(_ text: String) -> [String] {
        let lowered = text.lowercased()
        var tokens: [String] = []
        var asciiBuf = ""
        var cjkChars: [Character] = []
        func flushAscii() {
            if asciiBuf.count >= 2 { tokens.append(asciiBuf) }
            asciiBuf = ""
        }
        func flushCJK() {
            guard !cjkChars.isEmpty else { return }
            if cjkChars.count == 1 { tokens.append(String(cjkChars[0])) }
            else {
                for i in 0..<(cjkChars.count - 1) { tokens.append(String(cjkChars[i...i+1])) }
            }
            cjkChars = []
        }
        for ch in lowered {
            if ch.isASCII, ch.isLetter || ch.isNumber {
                flushCJK()
                asciiBuf.append(ch)
            } else if ch.unicodeScalars.first.map({ $0.value >= 0x4E00 && $0.value <= 0x9FFF || $0.value >= 0x3040 && $0.value <= 0x30FF }) == true {
                flushAscii()
                cjkChars.append(ch)
            } else {
                flushAscii(); flushCJK()
            }
        }
        flushAscii(); flushCJK()
        return tokens
    }

    /// 稳定本地特征哈希嵌入：无需外部模型，跨平台可复现，离线也能做语义近似召回。
    static func embedLocal(_ text: String) -> [Double] {
        var vec = [Double](repeating: 0, count: dimension)
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return vec }
        for token in tokens {
            var h: UInt64 = 1469598103934665603
            for b in token.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
            let idx = Int(h % UInt64(dimension))
            let sign: Double = (h & 1) == 0 ? 1.0 : -1.0
            let weight = 1.0 + min(3.0, Double(token.count) / 6.0)
            vec[idx] += sign * weight
        }
        let norm = sqrt(vec.reduce(0) { $0 + $1 * $1 })
        if norm > 0 { vec = vec.map { $0 / norm } }
        return vec
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in 0..<a.count {
            dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i]
        }
        let denom = sqrt(na) * sqrt(nb)
        return denom > 0 ? dot / denom : 0
    }

    static func similarity(query: String, text: String) -> Double {
        let q = embedLocal(query), t = embedLocal(text)
        let vecScore = cosine(q, t)
        // 关键词重叠补充短文本精确命中
        let qTokens = Set(tokenize(query)), tTokens = Set(tokenize(text))
        let overlap = qTokens.isEmpty ? 0 : Double(qTokens.intersection(tTokens).count) / Double(qTokens.count)
        return max(vecScore, overlap)
    }

    static func isRelevant(query: String, text: String, threshold: Double = 0.2) -> Bool {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !text.isEmpty else { return false }
        return similarity(query: query, text: text) >= threshold
    }
}

struct StoredVectorIndex {
    let model: String
    let dimension: Int
    let vectors: [String: [Double]]
}

enum VectorIndexStore {
    static let localModelKey = "local-hash-384"

    static func directory(for dataDirectory: URL) -> URL { dataDirectory.appendingPathComponent("vectors") }

    static func save(
        namespace: String,
        items: [(key: String, text: String)],
        dataDirectory: URL,
        model: String = localModelKey,
        vectors inputVectors: [String: [Double]]? = nil,
        dimension inputDimension: Int? = nil
    ) throws -> URL {
        let url = directory(for: dataDirectory).appendingPathComponent("\(namespace).json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let vectors: [String: [Double]]
        let dimension: Int
        if let inputVectors {
            vectors = inputVectors
            dimension = inputDimension ?? inputVectors.values.first?.count ?? 0
            guard dimension > 0 else { throw EmbeddingEngineError.empty }
        } else {
            var built: [String: [Double]] = [:]
            for item in items { built[item.key] = VectorWorldEngine.embedLocal(item.text) }
            vectors = built
            dimension = VectorWorldEngine.dimension
        }
        let payload: [String: Any] = ["namespace": namespace, "model": model, "dimension": dimension, "vectors": vectors, "builtAt": isoNowString()]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 用真实 Embedding API 构建并写入索引；失败时不覆盖旧索引。
    static func saveEmbedded(
        namespace: String,
        items: [(key: String, text: String)],
        dataDirectory: URL,
        config: EmbeddingConfig
    ) async throws -> URL {
        guard !items.isEmpty else { throw EmbeddingEngineError.empty }
        let texts = items.map { "\($0.key.isEmpty ? "" : $0.key)\n" + $0.text }
        let vecs = try await EmbeddingEngine.embed(texts: texts, config: config)
        guard vecs.count == items.count else { throw EmbeddingEngineError.invalidResponse("向量数量与条目数量不一致") }
        var map: [String: [Double]] = [:]
        for (i, item) in items.enumerated() { map[item.key] = vecs[i] }
        return try save(
            namespace: namespace,
            items: items,
            dataDirectory: dataDirectory,
            model: config.modelKey,
            vectors: map,
            dimension: vecs.first?.count ?? 0
        )
    }

    static func loadIndex(namespace: String, dataDirectory: URL) -> StoredVectorIndex? {
        let url = directory(for: dataDirectory).appendingPathComponent("\(namespace).json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj["vectors"] as? [String: [Any]] else { return nil }
        let vectors = raw.reduce(into: [String: [Double]]()) { out, pair in
            out[pair.key] = pair.value.map { JSONField.double($0, default: 0) }
        }
        let model = JSONField.string(obj["model"], default: localModelKey)
        let dim = JSONField.int(obj["dimension"], default: vectors.values.first?.count ?? VectorWorldEngine.dimension)
        return StoredVectorIndex(model: model, dimension: dim, vectors: vectors)
    }

    static func load(namespace: String, dataDirectory: URL) -> [String: [Double]]? {
        loadIndex(namespace: namespace, dataDirectory: dataDirectory)?.vectors
    }

    static func search(
        query: String,
        namespace: String,
        dataDirectory: URL,
        topK: Int = 4,
        queryEmbedding: [Double]? = nil
    ) -> [(key: String, score: Double)] {
        guard let index = loadIndex(namespace: namespace, dataDirectory: dataDirectory) else { return [] }
        let q: [Double]
        if let queryEmbedding, let anyVec = index.vectors.values.first, anyVec.count == queryEmbedding.count {
            q = queryEmbedding
        } else {
            guard index.model == localModelKey else { return [] }
            q = VectorWorldEngine.embedLocal(query)
        }
        return index.vectors.map { (key: $0.key, score: VectorWorldEngine.cosine(q, $0.value)) }
            .filter { $0.score > 0.08 }
            .sorted { $0.score > $1.score }
            .prefix(max(1, topK)).map { $0 }
    }
}

enum MemoryEngine {
    static func recallFacts(_ facts: [MemoryFact], query: String, limit: Int = 8) -> [MemoryFact] {
        let active = facts.filter { $0.enabled && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !active.isEmpty else { return [] }
        let pinned = active.filter { $0.pinned }
        let rest = active.filter { !$0.pinned }
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, rest.count > limit else {
            return Array((pinned + rest).prefix(limit))
        }
        let scored = rest.map { (fact: $0, score: VectorWorldEngine.similarity(query: query, text: $0.content)) }
            .filter { $0.score > 0.12 }
            .sorted { $0.score > $1.score }
        var out = pinned
        for item in scored where out.count < limit && !out.contains(where: { $0.id == item.fact.id }) { out.append(item.fact) }
        // 不足时用最近事实补齐（最近更新优先）
        if out.count < limit {
            for f in rest.sorted(by: { $0.updatedAt > $1.updatedAt }) where out.count < limit && !out.contains(where: { $0.id == f.id }) { out.append(f) }
        }
        return Array(out.prefix(limit))
    }

    static func recallDocuments(
        _ docs: [RagDocument],
        query: String,
        topK: Int = 4,
        vectorEnabled: Bool = true,
        queryEmbedding: [Double]? = nil,
        docEmbeddings: [String: [Double]] = [:]
    ) -> [RagDocument] {
        let active = docs.filter { $0.enabled && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !active.isEmpty else { return [] }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let scored: [(doc: RagDocument, score: Double)] = active.map { doc in
            let text = doc.title + "\n" + doc.tags.joined(separator: " ") + "\n" + doc.content
            let score: Double
            if vectorEnabled {
                if let queryEmbedding, let dv = docEmbeddings[doc.id], dv.count == queryEmbedding.count {
                    score = VectorWorldEngine.cosine(queryEmbedding, dv)
                } else {
                    score = VectorWorldEngine.similarity(query: q, text: text)
                }
            } else {
                score = keywordOverlap(query: q, text: text)
            }
            return (doc, score)
        }.filter { $0.score > 0.12 }.sorted { $0.score > $1.score }
        return scored.prefix(max(1, topK)).map { $0.doc }
    }

    static func recallHistory(_ dropped: [ChatMessage], query: String, topK: Int = 3) -> [String] {
        guard !dropped.isEmpty, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var scored: [(String, Double, Int)] = []
        for (i, msg) in dropped.enumerated().reversed() {
            let text = MessageTextSanitizer.displayText(msg.content)
            guard text.count >= 12 else { continue }
            let snippet = String(text.prefix(800))
            let score = VectorWorldEngine.similarity(query: query, text: snippet)
            if score > 0.16 {
                let who = msg.speakerName.isEmpty ? (msg.role == "user" ? "用户" : "角色") : msg.speakerName
                scored.append(("\(who)：\(snippet.replacingOccurrences(of: "\n", with: " "))", score, i))
            }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(max(1, topK)).map { $0.0 }
    }

    static func keywordOverlap(query: String, text: String) -> Double {
        let q = Set(VectorWorldEngine.tokenize(query)), t = Set(VectorWorldEngine.tokenize(text))
        guard !q.isEmpty else { return 0 }
        return Double(q.intersection(t).count) / Double(q.count)
    }

    static func buildSummaryPrompt(messages: [ChatMessage], existing: String) -> [ChatTurnMessage] {
        let transcript = messages.filter { !$0.excludeFromContext }
            .map { m in "\(m.speakerName.isEmpty ? (m.role == "user" ? "玩家" : "角色") : m.speakerName)：\(MessageTextSanitizer.displayText(m.content))" }
            .joined(separator: "\n")
        let clipped = String(transcript.suffix(9000))
        let sys = "你是剧情记忆整理助手。请把对话压缩成简洁、连续、客观的中文剧情总结，保留人物关系、关键事件、地点、承诺、物品与未解决悬念。不要编造，不要输出列表以外的无关解释，控制在 500 字以内。"
        let user = (existing.isEmpty ? "" : "已有总结（请在其基础上更新，合并新信息）：\n\(existing)\n\n") + "新增对话：\n\(clipped)"
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    static func buildFactPrompt(messages: [ChatMessage], existing: [MemoryFact]) -> [ChatTurnMessage] {
        let transcript = messages.filter { !$0.excludeFromContext }
            .suffix(24)
            .map { m in "\(m.speakerName.isEmpty ? (m.role == "user" ? "玩家" : "角色") : m.speakerName)：\(MessageTextSanitizer.displayText(m.content))" }
            .joined(separator: "\n")
        let sys = "你是事实记忆提取器。只提取已经明确发生、以后会长期有用的稳定事实（人物身份、关系、约定、拥有物、地点、重要过去事件、偏好）。输出 JSON 数组，不要 markdown 代码块：每个元素为 {\"content\":\"一句中文事实\",\"category\":\"fact|relationship|promise|item|event|preference\"}。没有新事实则输出 []。"
        let user = "已有事实（避免重复）：\n" + existing.map { "- \($0.content)" }.joined(separator: "\n") + "\n\n对话：\n" + String(transcript.suffix(9000))
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    static func parseFacts(_ raw: String, existing: [MemoryFact]) -> [MemoryFact] {
        var out: [MemoryFact] = []
        let existingSet = Set(existing.map { $0.content.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        // 1) 尝试 JSON 数组（容忍 ```json 包裹）
        var jsonText = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = jsonText.firstIndex(of: "["), let end = jsonText.lastIndex(of: "]"), start < end {
            jsonText = String(jsonText[start...end])
        }
        if let data = jsonText.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for item in arr {
                let content = JSONField.string(item["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard content.count >= 3, !existingSet.contains(content.lowercased()), !out.contains(where: { $0.content == content }) else { continue }
                out.append(MemoryFact(content: content, category: JSONField.string(item["category"], default: "fact")))
            }
            return out
        }
        // 2) 回退：逐行解析
        for line in raw.components(separatedBy: .newlines) {
            var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
            for prefix in ["- ", "* ", "• "] where s.hasPrefix(prefix) { s = String(s.dropFirst(prefix.count)) }
            guard s.count >= 4, s.count <= 240 else { continue }
            if s.hasPrefix("```") || s.lowercased().hasPrefix("json") { continue }
            if existingSet.contains(s.lowercased()) || out.contains(where: { $0.content == s }) { continue }
            out.append(MemoryFact(content: s, category: "fact"))
        }
        return out
    }

    static func deduplicateFacts(_ facts: [MemoryFact]) -> [MemoryFact] {
        var seen = Set<String>()
        var out: [MemoryFact] = []
        for f in facts {
            let key = f.content.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if key.isEmpty || seen.contains(key) { continue }
            seen.insert(key); out.append(f)
        }
        return out
    }
}
