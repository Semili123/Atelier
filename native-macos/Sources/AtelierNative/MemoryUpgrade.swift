import Foundation

// MARK: - 长局记忆升级（A6）：BM25 检索、记忆簿按轮快照与还原、出处定位、压缩质量指标

struct MemoryRoundSnapshot: Identifiable, Hashable {
    let id: String
    let at: String
    let label: String
    let messageId: String
    let messageCount: Int
    let facts: [MemoryFact]
    let summary: String

    init(
        id: String = "msnap-\(UUID().uuidString.lowercased())",
        at: String = isoNowString(),
        label: String,
        messageId: String,
        messageCount: Int,
        facts: [MemoryFact],
        summary: String
    ) {
        self.id = id
        self.at = at
        self.label = label
        self.messageId = messageId
        self.messageCount = messageCount
        self.facts = facts
        self.summary = summary
    }

    func toDict() -> [String: Any] {
        [
            "id": id, "at": at, "label": label, "messageId": messageId,
            "messageCount": messageCount,
            "facts": ShardParsing.memoryBookDicts(facts),
            "summary": summary
        ]
    }

    static func parseList(_ raw: Any?) -> [MemoryRoundSnapshot] {
        JSONField.list(raw).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            return MemoryRoundSnapshot(
                id: JSONField.string(d["id"], default: "msnap-\(UUID().uuidString.lowercased())"),
                at: JSONField.string(d["at"], default: isoNowString()),
                label: JSONField.string(d["label"], default: "记忆快照"),
                messageId: JSONField.string(d["messageId"]),
                messageCount: max(0, JSONField.int(d["messageCount"])),
                facts: ShardParsing.parseMemoryBook(d["facts"]),
                summary: JSONField.string(d["summary"])
            )
        }
    }
}

struct CompactionQualityMetrics: Hashable {
    let at: String
    let compactedMessages: Int
    let keptMessages: Int
    let beforeTokens: Int
    let summaryTokens: Int
    let compressionRatio: Double
    let entityRetention: Double
    let unchangedSummary: Bool
    let score: Int
    let grade: String
    let notes: [String]

    func toDict() -> [String: Any] {
        [
            "at": at, "compactedMessages": compactedMessages, "keptMessages": keptMessages,
            "beforeTokens": beforeTokens, "summaryTokens": summaryTokens,
            "compressionRatio": compressionRatio, "entityRetention": entityRetention,
            "unchangedSummary": unchangedSummary, "score": score, "grade": grade, "notes": notes
        ]
    }

    var summaryLine: String {
        "压缩 \(compactedMessages) 条 → 摘要 \(summaryTokens) tokens（压缩比 \(String(format: "%.1f", compressionRatio * 100))%），关键线索保留率 \(Int((entityRetention * 100).rounded()))%，质量 \(grade)（\(score) 分）"
    }

    static func parse(_ raw: Any?) -> CompactionQualityMetrics? {
        guard let d = raw as? [String: Any] else { return nil }
        return CompactionQualityMetrics(
            at: JSONField.string(d["at"]),
            compactedMessages: JSONField.int(d["compactedMessages"]),
            keptMessages: JSONField.int(d["keptMessages"]),
            beforeTokens: JSONField.int(d["beforeTokens"]),
            summaryTokens: JSONField.int(d["summaryTokens"]),
            compressionRatio: JSONField.double(d["compressionRatio"]),
            entityRetention: JSONField.double(d["entityRetention"]),
            unchangedSummary: JSONField.bool(d["unchangedSummary"]),
            score: JSONField.int(d["score"]),
            grade: JSONField.string(d["grade"], default: "-"),
            notes: JSONField.list(d["notes"]).map { JSONField.string($0) }
        )
    }

    static func fromJSONString(_ raw: String) -> CompactionQualityMetrics? {
        guard !raw.isEmpty, let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return parse(obj)
    }
}

struct MemorySourceLocation: Equatable {
    let messageId: String
    let roundIndex: Int // 在有效消息中的序号（从 1 起）
    let role: String
    let excerpt: String
    let score: Double
    let isDirect: Bool // true = sourceMessageId 直接命中；false = BM25 近似回溯定位

    var sourceLabel: String {
        "\(role == "user" ? "玩家" : "角色") · 第 \(roundIndex) 条有效消息" + (isDirect ? "" : "（近似定位）")
    }
}

enum BM25Engine {
    struct Hit {
        let index: Int
        let score: Double
    }

    static func queryTerms(_ query: String) -> [String] {
        var terms = VectorWorldEngine.tokenize(query).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        // 查询里的单字中文也纳入（tokenize 对多字词只产 bigram，加少量单字有助于短查询）
        let cjkChars = query.filter { $0.unicodeScalars.first.map { $0.value >= 0x4E00 && $0.value <= 0x9FFF } == true }
        if terms.isEmpty && !cjkChars.isEmpty {
            terms = Array(Set(cjkChars.map { String($0) }))
        }
        var seen = Set<String>()
        return terms.filter { seen.insert($0).inserted }
    }

    static func search(query: String, documents: [String], k1: Double = 1.5, b: Double = 0.75) -> [Hit] {
        let qTerms = queryTerms(query)
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !documents.isEmpty else { return [] }
        let docTokens: [[String]] = documents.map { VectorWorldEngine.tokenize($0) }
        let docLens = docTokens.map { max(1, $0.count) }
        let avgdl = max(1.0, Double(docLens.reduce(0, +)) / Double(docTokens.count))
        let n = Double(docTokens.count)
        var idf: [String: Double] = [:]
        for t in qTerms {
            var df = 0
            for tokens in docTokens where tokens.contains(t) { df += 1 }
            idf[t] = log(1.0 + (n - Double(df) + 0.5) / (Double(df) + 0.5))
        }
        var hits: [Hit] = []
        for i in documents.indices {
            let tokens = docTokens[i]
            var tf: [String: Int] = [:]
            for t in tokens where idf[t] != nil { tf[t, default: 0] += 1 }
            var score = 0.0
            for t in qTerms {
                let f = Double(tf[t] ?? 0)
                guard f > 0, let w = idf[t] else { continue }
                score += w * (f * (k1 + 1.0)) / (f + k1 * (1.0 - b + b * Double(docLens[i]) / avgdl))
            }
            if !trimmedQuery.isEmpty, documents[i].lowercased().contains(trimmedQuery) {
                score += 4.0
            }
            if score > 0.01 { hits.append(Hit(index: i, score: score)) }
        }
        return hits.sorted { a, b in
            if abs(a.score - b.score) > 0.0001 { return a.score > b.score }
            return a.index > b.index // 同分偏向最近消息
        }
    }

    static func makeSnippet(_ text: String, query: String, halfWindow: Int = 70) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        let lower = flat.lowercased()
        let q = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty, let range = lower.range(of: q) {
            let lo = flat.index(range.lowerBound, offsetBy: -halfWindow, limitedBy: flat.startIndex) ?? flat.startIndex
            let hi = flat.index(range.upperBound, offsetBy: halfWindow, limitedBy: flat.endIndex) ?? flat.endIndex
            return (lo > flat.startIndex ? "…" : "") + String(flat[lo..<hi]) + (hi < flat.endIndex ? "…" : "")
        }
        for term in queryTerms(q) where term.count >= 2 {
            if let range = lower.range(of: term.lowercased()) {
                let lo = flat.index(range.lowerBound, offsetBy: -halfWindow, limitedBy: flat.startIndex) ?? flat.startIndex
                let hi = flat.index(range.upperBound, offsetBy: halfWindow, limitedBy: flat.endIndex) ?? flat.endIndex
                return (lo > flat.startIndex ? "…" : "") + String(flat[lo..<hi]) + (hi < flat.endIndex ? "…" : "")
            }
        }
        return String(flat.prefix(180))
    }
}

enum MemoryUpgradeEngine {
    /// 对所有有效消息（包含已被上下文压缩折叠的原文）做 BM25 相关性检索。
    static func searchLongTermHistory(query: String, messages: [ChatMessage], limit: Int = 6) -> [(message: ChatMessage, roundIndex: Int, score: Double, snippet: String)] {
        let pool: [(msg: ChatMessage, round: Int)] = messages.enumerated()
            .filter { !$0.element.excludeFromContext && ($0.element.role == "user" || $0.element.role == "assistant") }
            .map { (msg: $0.element, round: $0.offset + 1) }
        let docs = pool.map { MessageTextSanitizer.displayText($0.msg.content) }
        let hits = BM25Engine.search(query: query, documents: docs)
        return hits.prefix(max(1, limit)).map { hit in
            (message: pool[hit.index].msg, roundIndex: pool[hit.index].round, score: hit.score, snippet: BM25Engine.makeSnippet(docs[hit.index], query: query))
        }
    }

    static func locateSource(fact: MemoryFact, in messages: [ChatMessage]) -> MemorySourceLocation? {
        let allValid = messages.enumerated().filter { !$0.element.excludeFromContext && ($0.element.role == "user" || $0.element.role == "assistant") }
        if let sid = fact.sourceMessageId, !sid.isEmpty,
           let found = allValid.first(where: { $0.element.id == sid }) {
            let round = (allValid.firstIndex(where: { $0.element.id == sid }) ?? 0) + 1
            let text = MessageTextSanitizer.displayText(found.element.content)
            return MemorySourceLocation(
                messageId: sid, roundIndex: round, role: found.element.role,
                excerpt: BM25Engine.makeSnippet(text, query: fact.content, halfWindow: 90),
                score: 1, isDirect: true
            )
        }
        let pool = allValid.map(\.element)
        let docs = pool.map { MessageTextSanitizer.displayText($0.content) }
        guard let best = BM25Engine.search(query: fact.content, documents: docs).first, best.score > 0.8 else { return nil }
        let idx = allValid[best.index].offset
        return MemorySourceLocation(
            messageId: pool[best.index].id,
            roundIndex: idx + 1,
            role: pool[best.index].role,
            excerpt: BM25Engine.makeSnippet(docs[best.index], query: fact.content, halfWindow: 90),
            score: best.score,
            isDirect: false
        )
    }

    /// 为新提取的事实分配最可能的出处消息 ID（用 BM25 在最近 24 条消息中定位）。
    static func assignSourceMessageIds(facts: [MemoryFact], in messages: [ChatMessage]) -> [MemoryFact] {
        let pool = Array(messages.filter { !$0.excludeFromContext && ($0.role == "user" || $0.role == "assistant") }.suffix(24))
        let docs = pool.map { MessageTextSanitizer.displayText($0.content) }
        return facts.map { fact in
            guard fact.sourceMessageId == nil else { return fact }
            let hits = BM25Engine.search(query: fact.content, documents: docs)
            guard let best = hits.first, best.score > 0.6, pool.indices.contains(best.index) else { return fact }
            var copy = fact
            copy.sourceMessageId = pool[best.index].id
            return copy
        }
    }

    /// 计算压缩质量指标：压缩比、关键实体/线索保留率、摘要是否未更新。
    static func evaluateCompaction(compactable: [ChatMessage], keptCount: Int, previousSummary: String, newSummary: String) -> CompactionQualityMetrics {
        let transcript = compactable.map { MessageTextSanitizer.displayText($0.content) }.joined(separator: "\n")
        let beforeTokens = TokenEstimator.estimate(transcript)
        let summaryTokens = max(1, TokenEstimator.estimate(newSummary))
        let ratio = beforeTokens > 0 ? Double(summaryTokens) / Double(beforeTokens) : 1.0

        // 关键线索：高频主题词 + 引号内专名/称呼
        var anchors = ScriptEngine.extractKeywords(transcript, limit: 36)
        let quotePattern = "[「\"“]([^」\"”]{2,16})[」\"”]"
        if let re = try? NSRegularExpression(pattern: quotePattern) {
            let ns = transcript as NSString
            for m in re.matches(in: transcript, range: NSRange(location: 0, length: ns.length)).prefix(12) {
                let q = ns.substring(with: m.range(at: 1))
                if !anchors.contains(q) { anchors.append(q) }
            }
        }
        let hay = newSummary.lowercased()
        let retained = anchors.filter { !$0.isEmpty && hay.contains($0.lowercased()) }.count
        let retention = anchors.isEmpty ? 1.0 : Double(retained) / Double(anchors.count)
        let unchanged = newSummary.trimmingCharacters(in: .whitespacesAndNewlines) == previousSummary.trimmingCharacters(in: .whitespacesAndNewlines) && !previousSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        var score = Int((retention * 65.0).rounded())
        if ratio > 0.03 && ratio < 0.35 { score += 20 }
        else if ratio >= 0.35 && ratio <= 0.55 { score += 10 }
        else { score -= 5 }
        if unchanged { score -= 35 }
        score = min(100, max(0, score))
        let grade = score >= 80 ? "优秀" : (score >= 62 ? "良好" : (score >= 45 ? "及格" : "偏低"))
        var notes: [String] = []
        if unchanged { notes.append("新摘要与旧摘要完全相同，较早剧情可能未并入摘要。") }
        if retention < 0.35 { notes.append("关键线索保留率偏低，建议先用「提取记忆事实」固化重要设定。") }
        if ratio >= 0.35 { notes.append("摘要占原文比例偏高，可适当增大保留轮数以外的压缩量。") }
        if notes.isEmpty { notes.append("摘要长度与关键线索保留处于健康区间。") }

        return CompactionQualityMetrics(
            at: isoNowString(), compactedMessages: compactable.count, keptMessages: keptCount,
            beforeTokens: beforeTokens, summaryTokens: summaryTokens,
            compressionRatio: ratio, entityRetention: retention,
            unchangedSummary: unchanged, score: score, grade: grade, notes: notes
        )
    }
}

// MARK: - Store：记忆簿编辑、快照还原与手动检索

extension Store {
    func recordMemorySnapshot(sessionKey: String? = nil, label: String? = nil, force: Bool = false) {
        guard let key = sessionKey ?? currentSession?.key,
              let session = sessions.first(where: { $0.key == key }), !session.isArchived else { return }
        let assistantTurns = session.messages.filter { $0.role == "assistant" && !$0.excludeFromContext }.count
        let anchorId = session.messages.last?.id ?? ""
        // 自动快照若与上一条内容完全一致，只保留最新一轮的时间与位置，避免堆积重复项
        if !force, let last = session.memorySnapshots.last, last.facts == session.memoryBook, last.summary == session.memorySummary {
            mutateSession(key: key) { s in
                s.memorySnapshots.removeLast()
                s.memorySnapshots.append(MemoryRoundSnapshot(
                    id: last.id, at: isoNowString(), label: label ?? "第 \(assistantTurns) 轮",
                    messageId: anchorId, messageCount: session.messages.count,
                    facts: session.memoryBook, summary: session.memorySummary
                ))
            }
        } else {
            mutateSession(key: key) { s in
                s.memorySnapshots.append(MemoryRoundSnapshot(
                    label: label ?? "第 \(max(1, assistantTurns)) 轮",
                    messageId: anchorId, messageCount: session.messages.count,
                    facts: session.memoryBook, summary: session.memorySummary
                ))
                if s.memorySnapshots.count > 30 {
                    s.memorySnapshots.removeFirst(s.memorySnapshots.count - 30)
                }
            }
        }
        _ = persistSession(key: key)
    }

    func editMemoryFact(_ factId: String, content: String, category: String, pinned: Bool? = nil, enabled: Bool? = nil) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { memoryNotice = "记忆内容不能为空。"; return false }
        guard let session = currentSession, !session.isArchived,
              session.memoryBook.contains(where: { $0.id == factId }) else { return false }
        recordMemorySnapshot(sessionKey: session.key, label: "编辑前备份", force: true)
        mutateSession(key: session.key) { s in
            guard let i = s.memoryBook.firstIndex(where: { $0.id == factId }) else { return }
            s.memoryBook[i].content = trimmed
            s.memoryBook[i].category = category
            if let p = pinned { s.memoryBook[i].pinned = p }
            if let e = enabled { s.memoryBook[i].enabled = e }
            s.memoryBook[i].updatedAt = isoNowString()
            s.updatedAt = isoNowString()
        }
        _ = persistSession(key: session.key)
        memoryNotice = "已更新该条记忆事实（已自动留存编辑前快照）。"
        return true
    }

    func restoreMemorySnapshot(_ snapshotId: String, sessionKey: String? = nil) -> Bool {
        guard let key = sessionKey ?? currentSession?.key,
              let session = sessions.first(where: { $0.key == key }), !session.isArchived,
              let snap = session.memorySnapshots.first(where: { $0.id == snapshotId }) else { return false }
        // 先备份当前记忆，使还原本身也可撤销
        recordMemorySnapshot(sessionKey: key, label: "还原前备份", force: true)
        mutateSession(key: key) { s in
            s.memoryBook = snap.facts
            s.memorySummary = snap.summary
            s.updatedAt = isoNowString()
        }
        _ = persistSession(key: key)
        memoryNotice = "已还原「\(snap.label)」的记忆簿（\(snap.facts.count) 条）与剧情摘要；还原前的状态已存入「还原前备份」。"
        return true
    }

    func compactionMetrics(for session: SessionItem?) -> CompactionQualityMetrics? {
        guard let raw = session?.compactionMetricsJSON else { return nil }
        return CompactionQualityMetrics.fromJSONString(raw)
    }

    @discardableResult
    func saveCompactionMetrics(_ metrics: CompactionQualityMetrics, sessionKey: String) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: metrics.toDict()),
              let json = String(data: data, encoding: .utf8) else { return false }
        mutateSession(key: sessionKey) { s in
            s.compactionMetricsJSON = json
            s.updatedAt = isoNowString()
        }
        return persistSession(key: sessionKey)
    }

    /// 跳转/定位出处：切到对话页并返回定位上下文说明（用于界面展示原文位置卡片）。
    func sourceContextMessages(messageId: String) -> [ChatMessage] {
        guard let session = currentSession,
              let idx = session.messages.firstIndex(where: { $0.id == messageId }) else { return [] }
        let lo = max(0, idx - 1)
        let hi = min(session.messages.count - 1, idx + 1)
        guard lo <= hi else { return [] }
        return Array(session.messages[lo...hi])
    }
}
