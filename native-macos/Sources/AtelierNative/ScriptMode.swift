import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 剧本模式模型（A1）

struct ScriptBeat: Identifiable, Hashable {
    let id: String
    var index: Int
    var title: String
    var content: String
    var summary: String
    var keywords: [String]
    var keyEvent: String

    func toDict() -> [String: Any] {
        [
            "id": id, "index": index, "title": title, "content": content,
            "summary": summary, "keywords": keywords, "keyEvent": keyEvent
        ]
    }

    static func parse(_ raw: Any?) -> ScriptBeat? {
        guard let d = raw as? [String: Any] else { return nil }
        let title = JSONField.string(d["title"])
        let content = JSONField.string(d["content"])
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return ScriptBeat(
            id: JSONField.string(d["id"], default: "beat-\(UUID().uuidString.lowercased())"),
            index: max(0, JSONField.int(d["index"])),
            title: title.isEmpty ? "片段" : title,
            content: content,
            summary: JSONField.string(d["summary"], default: String(content.prefix(160))),
            keywords: JSONField.list(d["keywords"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
            keyEvent: JSONField.string(d["keyEvent"])
        )
    }

    static func parseList(_ raw: Any?) -> [ScriptBeat] {
        JSONField.list(raw).compactMap { parse($0) }.enumerated().map { idx, b in
            var copy = b
            copy.index = idx
            return copy
        }
    }
}

struct ScriptBook: Identifiable, Hashable {
    let id: String
    var name: String
    var sourceName: String
    var createdAt: String
    var updatedAt: String
    var sliceMode: String // chapter / size
    var totalChars: Int
    var beats: [ScriptBeat]
    var keyEvents: [String]

    func toDict() -> [String: Any] {
        [
            "id": id, "name": name, "sourceName": sourceName,
            "createdAt": createdAt, "updatedAt": updatedAt,
            "sliceMode": sliceMode, "totalChars": totalChars,
            "beats": beats.map { $0.toDict() }, "keyEvents": keyEvents
        ]
    }

    static func parse(_ raw: Any?) -> ScriptBook? {
        guard let d = raw as? [String: Any] else { return nil }
        let name = JSONField.string(d["name"])
        let beats = ScriptBeat.parseList(d["beats"])
        guard !name.isEmpty, !beats.isEmpty else { return nil }
        return ScriptBook(
            id: JSONField.string(d["id"], default: "script-\(UUID().uuidString.lowercased())"),
            name: name,
            sourceName: JSONField.string(d["sourceName"]),
            createdAt: JSONField.string(d["createdAt"], default: isoNowString()),
            updatedAt: JSONField.string(d["updatedAt"], default: isoNowString()),
            sliceMode: JSONField.string(d["sliceMode"], default: "size"),
            totalChars: JSONField.int(d["totalChars"], default: 0),
            beats: beats,
            keyEvents: JSONField.list(d["keyEvents"]).map { JSONField.string($0) }.filter { !$0.isEmpty }
        )
    }

    static func parseList(_ raw: Any?) -> [ScriptBook] {
        JSONField.list(raw).compactMap { parse($0) }
    }
}

struct ScriptSessionState: Hashable {
    var scriptId: String
    var scriptTitle: String
    var currentBeatIndex: Int = 0
    var strictMode: Bool = false
    var antiSpoiler: Bool = true
    var autoAdvance: Bool = true
    var deviationStatus: String = "onTrack" // onTrack / mild / offTrack
    var deviationScore: Double = 1.0
    var lastDeviationNote: String = ""
    var lastAdvanceReason: String = ""
    var updatedAt: String = ""

    func toDict() -> [String: Any] {
        [
            "scriptId": scriptId, "scriptTitle": scriptTitle,
            "currentBeatIndex": currentBeatIndex, "strictMode": strictMode,
            "antiSpoiler": antiSpoiler, "autoAdvance": autoAdvance,
            "deviationStatus": deviationStatus, "deviationScore": deviationScore,
            "lastDeviationNote": lastDeviationNote, "lastAdvanceReason": lastAdvanceReason,
            "updatedAt": updatedAt
        ]
    }

    static func parse(_ raw: Any?) -> ScriptSessionState? {
        guard let d = raw as? [String: Any] else { return nil }
        let sid = JSONField.string(d["scriptId"])
        guard !sid.isEmpty else { return nil }
        return ScriptSessionState(
            scriptId: sid,
            scriptTitle: JSONField.string(d["scriptTitle"]),
            currentBeatIndex: max(0, JSONField.int(d["currentBeatIndex"])),
            strictMode: JSONField.bool(d["strictMode"]),
            antiSpoiler: JSONField.bool(d["antiSpoiler"], default: true),
            autoAdvance: JSONField.bool(d["autoAdvance"], default: true),
            deviationStatus: JSONField.string(d["deviationStatus"], default: "onTrack"),
            deviationScore: JSONField.double(d["deviationScore"], default: 1.0),
            lastDeviationNote: JSONField.string(d["lastDeviationNote"]),
            lastAdvanceReason: JSONField.string(d["lastAdvanceReason"]),
            updatedAt: JSONField.string(d["updatedAt"])
        )
    }
}

struct ScriptDeviationReport: Equatable {
    var status: String // onTrack / mild / offTrack
    var score: Double
    var currentHits: Int
    var nextHits: Int
    var advanceSuggested: Bool
    var note: String

    var label: String {
        switch status {
        case "onTrack": return "贴合剧本"
        case "mild": return "轻微偏离"
        default: return "明显偏离"
        }
    }
}

// MARK: - 剧本切片、注入与偏离/进度判定引擎

enum ScriptEngine {
    static let stopwords: Set<String> = [
        "我们", "你们", "他们", "她们", "这个", "那个", "什么", "怎么", "已经", "还是", "就是", "没有",
        "一个", "自己", "知道", "觉得", "时候", "现在", "然后", "因为", "所以", "但是", "如果", "可以",
        "the", "and", "for", "that", "with", "you", "are", "not"
    ]

    static func extractKeywords(_ text: String, limit: Int = 8) -> [String] {
        let tokens = VectorWorldEngine.tokenize(text)
        var counts: [String: Int] = [:]
        var order: [String] = []
        for t in tokens {
            let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.count < 2 || stopwords.contains(clean) { continue }
            // 纯数字噪声跳过
            if clean.allSatisfy({ $0.isNumber }) { continue }
            if counts[clean] == nil { order.append(clean) }
            counts[clean, default: 0] += 1
        }
        let indexMap = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        let ranked = order.sorted { a, b in
            if counts[a] != counts[b] { return (counts[a] ?? 0) > (counts[b] ?? 0) }
            return (indexMap[a] ?? 0) < (indexMap[b] ?? 0)
        }
        return Array(ranked.prefix(limit))
    }

    private static func cleanHeading(_ line: String) -> String {
        var t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasPrefix("#") { t = String(t.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) }
        return String(t.prefix(28))
    }

    private static func summarize(_ body: String, limit: Int = 180) -> String {
        let flat = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(4)
            .joined(separator: " ")
        let clean = flat.replacingOccurrences(of: "\n", with: " ")
        return String(clean.prefix(limit))
    }

    private static func packParagraphs(_ paragraphs: [String], targetChars: Int) -> [String] {
        var chunks: [String] = []
        var current = ""
        let target = max(300, targetChars)
        for p in paragraphs {
            let para = p.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !para.isEmpty else { continue }
            if para.count > target * 2 {
                if !current.isEmpty { chunks.append(current); current = "" }
                var rest = para
                while rest.count > target {
                    let cut = rest.index(rest.startIndex, offsetBy: target)
                    chunks.append(String(rest[..<cut]))
                    rest = String(rest[cut...])
                }
                if !rest.isEmpty { current = rest }
            } else if current.isEmpty {
                current = para
            } else if current.count + para.count + 1 <= Int(Double(target) * 1.35) {
                current += "\n\n" + para
            } else {
                chunks.append(current)
                current = para
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    static func chapterHeaders(in text: String) -> [(range: Range<String.Index>, title: String)] {
        let pattern = #"(?m)^[ \t]*(第[0-9零一二三四五六七八九十百千万两]+[章节回卷幕][^\n]{0,40}|Chapter[ \t]+\d+[^\n]{0,40}|CHAPTER[ \t]+\d+[^\n]{0,40}|#{1,3}[ \t]+[^\n]{1,60})[ \t]*$"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let r = Range(m.range, in: text) else { return nil }
            let line = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (r, cleanHeading(line))
        }
    }

    static func sliceScript(name rawName: String, rawText: String, mode rawMode: String = "auto", targetChars: Int = 1400) -> ScriptBook? {
        let cleaned = rawText.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let text = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 80 else { return nil }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名剧本" : String(rawName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        let headers = chapterHeaders(in: text)
        let useChapters = rawMode == "chapter" || (rawMode == "auto" && headers.count >= 2)
        var segments: [(title: String, body: String)] = []

        if useChapters && !headers.isEmpty {
            // 序幕
            let pre = String(text[..<headers[0].range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if pre.count >= 80 {
                segments.append(("序幕", pre))
            }
            for (i, h) in headers.enumerated() {
                let start = h.range.lowerBound
                let end = i + 1 < headers.count ? headers[i + 1].range.lowerBound : text.endIndex
                let body = String(text[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !body.isEmpty else { continue }
                if body.count > targetChars * 3 {
                    let lines = body.components(separatedBy: "\n")
                    let subChunks = packParagraphs(Array(lines.dropFirst()), targetChars: Int(Double(targetChars) * 1.2))
                    for (si, chunk) in subChunks.enumerated() {
                        segments.append(("\(h.title)（\(si + 1)）", chunk))
                    }
                } else {
                    segments.append((h.title, body))
                }
            }
        } else {
            let paragraphs = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            let chunks = packParagraphs(paragraphs, targetChars: targetChars)
            segments = chunks.enumerated().map { idx, body in
                ("片段 \(idx + 1)：\(String(body.prefix(14)))", body)
            }
        }

        // 控制最大片段数（不超过 160 个切片，避免过长小说碎片爆炸）
        if segments.count > 160 {
            let group = Int(ceil(Double(segments.count) / 160.0))
            var merged: [(String, String)] = []
            var i = 0
            while i < segments.count {
                let end = min(segments.count, i + group)
                let part = segments[i..<end]
                merged.append((part.first?.title ?? "片段 \(merged.count + 1)", part.map(\.body).joined(separator: "\n\n")))
                i = end
            }
            segments = merged
        }

        guard !segments.isEmpty else { return nil }
        let now = isoNowString()
        let beats: [ScriptBeat] = segments.enumerated().map { idx, seg in
            let keywords = extractKeywords(seg.title + "\n" + seg.body, limit: 8)
            let summary = summarize(seg.body)
            return ScriptBeat(
                id: "beat-\(UUID().uuidString.lowercased())",
                index: idx,
                title: seg.title.isEmpty ? "片段 \(idx + 1)" : seg.title,
                content: seg.body,
                summary: summary,
                keywords: keywords,
                keyEvent: summary.isEmpty ? seg.title : String(summary.prefix(120))
            )
        }
        let events = beats.map { "第\($0.index + 1)段「\($0.title)」：\($0.keyEvent)" }
        return ScriptBook(
            id: "script-\(UUID().uuidString.lowercased())",
            name: name,
            sourceName: name,
            createdAt: now,
            updatedAt: now,
            sliceMode: useChapters && !headers.isEmpty ? "chapter" : "size",
            totalChars: text.count,
            beats: beats,
            keyEvents: events
        )
    }

    /// 计算回复与当前片段及下一片段关键词的重叠程度，用于本地即时偏离与推进判断。
    static func detectDeviation(replyText: String, book: ScriptBook, beatIndex: Int) -> ScriptDeviationReport {
        let clamped = min(max(0, beatIndex), max(0, book.beats.count - 1))
        guard book.beats.indices.contains(clamped) else {
            return ScriptDeviationReport(status: "onTrack", score: 1, currentHits: 0, nextHits: 0, advanceSuggested: false, note: "无剧本片段")
        }
        let text = replyText.lowercased()
        let curBeat = book.beats[clamped]
        let curKeys = Array(Set((curBeat.keywords + extractKeywords(curBeat.keyEvent, limit: 5)).map { $0.lowercased() }))
        let curHits = curKeys.filter { text.contains($0) }.count
        var nextHits = 0
        var nextTitle = ""
        if clamped + 1 < book.beats.count {
            let next = book.beats[clamped + 1]
            nextTitle = next.title
            let nextKeys = Array(Set((next.keywords + extractKeywords(next.keyEvent, limit: 5)).map { $0.lowercased() }))
            nextHits = nextKeys.filter { text.contains($0) }.count
        }
        let curRatio = curKeys.isEmpty ? 0.5 : Double(curHits) / Double(curKeys.count)
        let status: String
        let score: Double
        if curHits == 0 && nextHits >= 2 {
            status = "mild"; score = 0.5
        } else if curHits == 0 && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            status = "offTrack"; score = max(0.05, min(0.3, Double(curRatio)))
        } else if curRatio < 0.15 && curHits <= 1 && nextHits >= 1 {
            status = "mild"; score = 0.45
        } else {
            status = "onTrack"
            score = min(1.0, max(0.6, curRatio + 0.3))
        }
        let advance = clamped + 1 < book.beats.count && nextHits >= max(3, curHits + 2)
        let note: String
        switch status {
        case "onTrack": note = "命中当前片段线索 \(curHits) 项，剧情仍在当前片段轨道上。"
        case "mild": note = "当前片段线索命中较少（\(curHits) 项）" + (nextHits > 0 ? "，出现后续片段「\(nextTitle)」线索 \(nextHits) 项" : "") + "，存在轻微偏移。"
        default: note = "本轮几乎未命中当前片段「\(curBeat.title)」的关键线索，剧情可能偏离主线。"
        }
        return ScriptDeviationReport(status: status, score: score, currentHits: curHits, nextHits: nextHits, advanceSuggested: advance, note: note)
    }

    /// 防剧透注入：当前片段正文 + 关键事件 + 后续未发生边界 + 偏离纠偏约束。
    static func promptInjection(for book: ScriptBook, state: ScriptSessionState, charName: String, userName: String) -> PromptInjection? {
        guard !book.beats.isEmpty else { return nil }
        let idx = min(max(0, state.currentBeatIndex), book.beats.count - 1)
        let beat = book.beats[idx]
        let excerpt = String(beat.content.prefix(1500))
        var content = """
        【剧本模式 · 《\(book.name)》】
        当前进度：第 \(idx + 1)/\(book.beats.count) 片段「\(beat.title)」。角色为 \(charName)，玩家为 \(userName)。
        本片段关键事件锚点：\(beat.keyEvent)
        本片段剧本切片参考（仅供取材与对齐剧情，不要整段照抄原文）：
        \(excerpt)
        """
        if state.antiSpoiler {
            var futureTitles: [String] = []
            let maxFuture = min(book.beats.count - 1, idx + 2)
            if maxFuture >= idx + 1 {
                for i in (idx + 1)...maxFuture { futureTitles.append(book.beats[i].title) }
            }
            let remaining = max(0, book.beats.count - idx - 1)
            content += """

            【防剧透硬约束】当前片段之后仍有 \(remaining) 个片段的剧情尚未发生，严禁提前写成既成事实、提前揭露身份/真凶/结局，或替玩家说出未来才会得知的秘密；只能埋下不泄露答案的细微伏笔。
            """
            if !futureTitles.isEmpty {
                content += "\n后续未发生片段边界（仅供你核对方向、禁止提前实写）：\(futureTitles.joined(separator: "、"))。"
            }
        }
        if state.strictMode {
            content += "\n【严格剧本约束】本轮正文必须围绕当前片段目标推进，不要无关支线延展；如玩家上一行动带偏了方向，用自然的情境因果把故事拉回关键事件，而不是生硬打断或说教。"
        } else {
            content += "\n【宽松剧本约束】允许玩家自由行动与合理支线偏离，但保持人物性格、世界观与已发生事实一致；在合适的叙事节点给出呼应「\(beat.keyEvent)」的契机，不要强行替玩家做决定。"
        }
        if state.deviationStatus == "offTrack" || state.deviationStatus == "mild" {
            content += "\n【偏离修正提示】上一轮回合出现\(state.deviationStatus == "offTrack" ? "明显偏离" : "轻微偏移")（\(state.lastDeviationNote)）。本轮在不否定已发生内容的前提下，提供一个与当前片段目标相关的钩子或事件，引导剧情回到正轨。"
        }
        return PromptInjection(
            id: "script-mode-\(state.scriptId)",
            title: "剧本模式进度与防剧透",
            content: content,
            priority: 92,
            position: "system",
            depth: 0,
            role: "system",
            maxTokens: 900
        )
    }

    static func candidateInstruction(for book: ScriptBook, state: ScriptSessionState) -> String {
        let idx = min(max(0, state.currentBeatIndex), max(0, book.beats.count - 1))
        guard !book.beats.isEmpty else { return "" }
        let beat = book.beats[idx]
        return "当前处于剧本《\(book.name)》第 \(idx + 1)/\(book.beats.count) 片段「\(beat.title)」，本段关键事件为「\(beat.keyEvent)」。候选玩家行动至少有一条能自然推进该关键事件，其余可以是贴合处境的试探、对话或应变；严禁让候选直接剧透或跳到第 \(idx + 2) 片段之后的未来剧情。"
    }

    /// 用模型整理关键事件与片段目标（JSON 数组，按顺序对应片段 index）。
    static func buildRefineKeyEventsPrompt(book: ScriptBook) -> [ChatTurnMessage] {
        let sys = """
        你是剧本导演。请为给定剧本片段清单提炼「每段关键事件」与「全局关键事件时间线」。
        只输出 JSON 对象，格式：
        {"beats":[{"index":0,"keyEvent":"该段必须发生或呼应的具体事件，30-80字","goal":"本段推进目标，20-50字"}],"keyEvents":["全局关键事件1","全局关键事件2"]}
        要求：忠于给定片段内容，不编造后续未给出的情节，keyEvents 数量控制在 8-20 条。
        """
        let listText = book.beats.map { b in
            let clipped = String(b.content.prefix(900))
            return "#\(b.index) 标题：\(b.title)\n片段内容：\(clipped)"
        }.joined(separator: "\n\n")
        let user = "剧本名：《\(book.name)》，共 \(book.beats.count) 个片段。\n\n" + String(listText.prefix(24000)) + "\n\n请只输出 JSON。"
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    static func applyRefinedKeyEvents(raw: String, to book: ScriptBook) -> ScriptBook? {
        guard let json = StructuredJSON.extractObject(raw) else { return nil }
        let items = JSONField.list(json["beats"]).compactMap { $0 as? [String: Any] }
        var copy = book
        var changed = false
        for item in items {
            let idx = JSONField.int(item["index"], default: -1)
            guard copy.beats.indices.contains(idx) else { continue }
            let ke = JSONField.string(item["keyEvent"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let goal = JSONField.string(item["goal"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ke.isEmpty else { continue }
            copy.beats[idx].keyEvent = ke
            if !goal.isEmpty { copy.beats[idx].summary = goal }
            changed = true
        }
        let events = JSONField.list(json["keyEvents"]).map { JSONField.string($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !events.isEmpty { copy.keyEvents = Array(events.prefix(40)); changed = true }
        guard changed else { return nil }
        copy.updatedAt = isoNowString()
        return copy
    }
}

/// 通用容错 JSON 提取（去除代码围栏，截取首个配对的数组或对象）。
enum StructuredJSON {
    static func extractArray(_ raw: String) -> [Any]? {
        let cleaned = stripFences(raw)
        if let data = cleaned.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] { return arr }
        guard let s = cleaned.firstIndex(of: "["), let e = cleaned.lastIndex(of: "]"), s < e else { return nil }
        let slice = String(cleaned[s...e])
        if let data = slice.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] { return arr }
        // 模型输出末尾截断时，裁剪到最后一个完整对象后闭合数组
        if let lastBrace = slice.lastIndex(of: "}"), let open = slice.firstIndex(of: "{"), lastBrace > open {
            let repaired = String(slice[...lastBrace]) + "]"
            if let data = repaired.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] { return arr }
        }
        return nil
    }

    static func extractObject(_ raw: String) -> [String: Any]? {
        let cleaned = stripFences(raw)
        if let data = cleaned.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return obj }
        guard let s = cleaned.firstIndex(of: "{"), let e = cleaned.lastIndex(of: "}"), s < e else { return nil }
        let slice = String(cleaned[s...e])
        if let data = slice.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return obj }
        return nil
    }

    static func stripFences(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            if let nl = t.firstIndex(of: "\n") { t = String(t[t.index(after: nl)...]) }
            if let fence = t.range(of: "```", options: .backwards) { t = String(t[..<fence.lowerBound]) }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Store：剧本库持久化与会话剧本控制

extension Store {
    private var scriptLibraryFileURL: URL { dataDirectory.appendingPathComponent("script-library.json") }

    func loadScriptLibrary() {
        guard let data = try? Data(contentsOf: scriptLibraryFileURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        scriptLibrary = ScriptBook.parseList(obj["scripts"])
    }

    @discardableResult
    func saveScriptLibrary() -> Bool {
        let payload: [String: Any] = ["version": 1, "scripts": scriptLibrary.map { $0.toDict() }]
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return false }
        do {
            try data.write(to: scriptLibraryFileURL, options: .atomic)
            return true
        } catch {
            statusBanner = "剧本库保存失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func importScriptFromText(title: String, rawText: String, mode: String = "auto") -> ScriptBook? {
        guard let book = ScriptEngine.sliceScript(name: title, rawText: rawText, mode: mode) else {
            statusBanner = "剧本导入失败：有效正文过短或无法切片（至少 80 字）。"
            return nil
        }
        scriptLibrary.removeAll { $0.id == book.id }
        scriptLibrary.insert(book, at: 0)
        _ = saveScriptLibrary()
        statusBanner = "已导入剧本《\(book.name)》，切片 \(book.beats.count) 个片段。"
        return book
    }

    @discardableResult
    func importScriptFromFile(_ url: URL) -> ScriptBook? {
        guard let data = try? Data(contentsOf: url) else {
            statusBanner = "无法读取文件：\(url.lastPathComponent)"
            return nil
        }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: String.Encoding(rawValue: 0x80000_000 + 19))
        guard let text else {
            statusBanner = "无法解码文本编码（请使用 UTF-8 .txt / .md 文件）。"
            return nil
        }
        let name = url.deletingPathExtension().lastPathComponent
        let book = importScriptFromText(title: name, rawText: text, mode: "auto")
        if let b = book, let idx = scriptLibrary.firstIndex(where: { $0.id == b.id }) { scriptLibrary[idx].sourceName = url.lastPathComponent; _ = saveScriptLibrary() }
        return book
    }

    func deleteScriptBook(_ scriptId: String) {
        scriptLibrary.removeAll { $0.id == scriptId }
        for i in sessions.indices where sessions[i].scriptState?.scriptId == scriptId {
            sessions[i].scriptState = nil
            sessions[i].updatedAt = isoNowString()
            _ = persistSession(key: sessions[i].key)
        }
        _ = saveScriptLibrary()
        statusBanner = "已删除剧本并解绑相关会话。"
    }

    func scriptBook(for id: String) -> ScriptBook? {
        scriptLibrary.first(where: { $0.id == id })
    }

    func bindScriptToCurrentSession(_ scriptId: String?) {
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "请先选择一个进行中的会话再绑定剧本。"
            return
        }
        let key = session.key
        if let scriptId, let book = scriptBook(for: scriptId) {
            mutateSession(key: key) { s in
                s.scriptState = ScriptSessionState(
                    scriptId: book.id,
                    scriptTitle: book.name,
                    currentBeatIndex: min(s.scriptState?.currentBeatIndex ?? 0, book.beats.count - 1),
                    updatedAt: isoNowString()
                )
                s.updatedAt = isoNowString()
            }
            statusBanner = "已为本局开启剧本模式：《\(book.name)》。"
        } else {
            mutateSession(key: key) { s in
                s.scriptState = nil
                s.updatedAt = isoNowString()
            }
            statusBanner = "已关闭本局剧本模式。"
        }
        _ = persistSession(key: key)
    }

    func updateScriptState(for sessionKey: String, _ body: (inout ScriptSessionState) -> Void) {
        mutateSession(key: sessionKey) { s in
            guard var state = s.scriptState else { return }
            body(&state)
            state.updatedAt = isoNowString()
            s.scriptState = state
            s.updatedAt = isoNowString()
        }
        _ = persistSession(key: sessionKey)
    }

    func stepScriptBeat(_ delta: Int, for sessionKey: String? = nil) {
        guard let session = sessionKey.flatMap({ key in sessions.first(where: { $0.key == key }) }) ?? currentSession,
              let book = session.scriptState.flatMap({ scriptBook(for: $0.scriptId) }) else { return }
        let cur = session.scriptState?.currentBeatIndex ?? 0
        let next = min(max(0, cur + delta), book.beats.count - 1)
        updateScriptState(for: session.key) { st in
            st.currentBeatIndex = next
            st.deviationStatus = "onTrack"
            st.lastAdvanceReason = delta >= 0 ? "手动推进至「\(book.beats[next].title)」" : "手动回退至「\(book.beats[next].title)」"
        }
    }

    func jumpScriptBeat(to index: Int, for sessionKey: String? = nil) {
        guard let session = sessionKey.flatMap({ key in sessions.first(where: { $0.key == key }) }) ?? currentSession,
              let book = session.scriptState.flatMap({ scriptBook(for: $0.scriptId) }) else { return }
        let next = min(max(0, index), book.beats.count - 1)
        updateScriptState(for: session.key) { st in
            st.currentBeatIndex = next
            st.deviationStatus = "onTrack"
            st.lastAdvanceReason = "手动跳转至片段 \(next + 1)"
        }
    }

    func scriptPromptInjections(for session: SessionItem?) -> [PromptInjection] {
        guard let session, let state = session.scriptState, let book = scriptBook(for: state.scriptId) else { return [] }
        let charName = resolvedCharacterName(for: session)
        let userName = resolvedPersonaName(for: session)
        guard let inj = ScriptEngine.promptInjection(for: book, state: state, charName: charName, userName: userName) else { return [] }
        return [inj]
    }

    func scriptCandidateExtra(for session: SessionItem?) -> String {
        guard let session, let state = session.scriptState, let book = scriptBook(for: state.scriptId) else { return "" }
        return ScriptEngine.candidateInstruction(for: book, state: state)
    }

    /// 回复落盘后本地判定剧本偏离与自动推进（零 API 成本，立即更新进度）。
    func handleScriptAfterReply(sessionKey: String, replyText: String) {
        guard let session = sessions.first(where: { $0.key == sessionKey }),
              let state = session.scriptState,
              let book = scriptBook(for: state.scriptId), !book.beats.isEmpty else { return }
        let report = ScriptEngine.detectDeviation(replyText: replyText, book: book, beatIndex: state.currentBeatIndex)
        mutateSession(key: sessionKey) { s in
            guard var st = s.scriptState else { return }
            st.deviationStatus = report.status
            st.deviationScore = report.score
            st.lastDeviationNote = report.note
            if st.autoAdvance && report.advanceSuggested {
                let next = min(book.beats.count - 1, st.currentBeatIndex + 1)
                if next != st.currentBeatIndex {
                    st.currentBeatIndex = next
                    st.lastAdvanceReason = "自动核对推进到第 \(next + 1) 片段「\(book.beats[next].title)」（命中后续线索 \(report.nextHits) 项）"
                }
            }
            st.updatedAt = isoNowString()
            s.scriptState = st
            s.updatedAt = isoNowString()
        }
        _ = persistSession(key: sessionKey)
    }

    
    /// 调用后台模型整理剧本每段关键事件与全局事件时间线。
    func refineScriptKeyEvents(scriptId: String) {
        guard !isScriptRefining, let book = scriptBook(for: scriptId) else { return }
        guard let config = backgroundModelConfig(maxTokens: 1800, temperature: 0.2) else {
            statusBanner = "没有可用的后台模型配置，无法整理关键事件。"
            return
        }
        isScriptRefining = true
        statusBanner = "正在整理剧本关键事件…"
        Task { [weak self] in
            guard let self else { return }
            defer { self.isScriptRefining = false }
            do {
                let raw = try await ChatEngine.complete(config: config, messages: ScriptEngine.buildRefineKeyEventsPrompt(book: book))
                if let updated = ScriptEngine.applyRefinedKeyEvents(raw: raw, to: book) {
                    if let idx = self.scriptLibrary.firstIndex(where: { $0.id == scriptId }) {
                        self.scriptLibrary[idx] = updated
                    }
                    _ = self.saveScriptLibrary()
                    self.statusBanner = "已更新剧本《\(updated.name)》的关键事件锚点。"
                } else {
                    self.statusBanner = "关键事件整理结果解析失败，已保留本地摘要锚点。"
                }
            } catch {
                self.statusBanner = "整理关键事件失败：\(error.localizedDescription)"
            }
        }
    }

    /// 打开系统文件选择器导入 .txt/.md 剧本。
    func chooseScriptFile() {
        let panel = NSOpenPanel()
        panel.title = "导入小说 / 剧本"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.plainText, .text, UTType(filenameExtension: "md") ?? .plainText]
        if panel.runModal() == .OK, let url = panel.url {
            _ = importScriptFromFile(url)
        }
    }
}
