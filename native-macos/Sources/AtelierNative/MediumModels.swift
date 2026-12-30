import Foundation
import Compression

// MARK: - B8 人物档案

struct NPCProfile: Identifiable, Hashable {
    let id: String
    var name: String
    var traits: String
    var appearance: String
    var relationship: String
    var secret: String
    var notes: String
    var firstSeenMessageId: String
    var updatedAt: String

    init(
        id: String = "npc-\(UUID().uuidString.lowercased().prefix(8))",
        name: String,
        traits: String = "",
        appearance: String = "",
        relationship: String = "",
        secret: String = "",
        notes: String = "",
        firstSeenMessageId: String = "",
        updatedAt: String = isoNowString()
    ) {
        self.id = id
        self.name = name
        self.traits = traits
        self.appearance = appearance
        self.relationship = relationship
        self.secret = secret
        self.notes = notes
        self.firstSeenMessageId = firstSeenMessageId
        self.updatedAt = updatedAt
    }

    func toDict() -> [String: Any] {
        [
            "id": id, "name": name, "traits": traits, "appearance": appearance,
            "relationship": relationship, "secret": secret, "notes": notes,
            "firstSeenMessageId": firstSeenMessageId, "updatedAt": updatedAt
        ]
    }

    static func parseList(_ raw: Any?) -> [NPCProfile] {
        JSONField.list(raw).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let name = JSONField.string(d["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return NPCProfile(
                id: JSONField.string(d["id"], default: "npc-\(UUID().uuidString.lowercased().prefix(8))"),
                name: name,
                traits: JSONField.string(d["traits"]),
                appearance: JSONField.string(d["appearance"]),
                relationship: JSONField.string(d["relationship"]),
                secret: JSONField.string(d["secret"]),
                notes: JSONField.string(d["notes"]),
                firstSeenMessageId: JSONField.string(d["firstSeenMessageId"]),
                updatedAt: JSONField.string(d["updatedAt"], default: isoNowString())
            )
        }
    }
}

enum NPCProfileEngine {
    /// 从一段正文中提取可能的新登场人物姓名：中文引号/书名号/【】标签与「名叫/自称/叫做/他是」等模式。
    static func extractCandidateNames(from text: String, known: [String], charName: String, userName: String) -> [String] {
        var excluded = Set(known.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        for n in [charName, userName, "我", "你", "他", "她", "它", "玩家", "角色", "众人", "大家", "对方", "自己", "旁白"] where !n.isEmpty { excluded.insert(n) }
        var out: [String] = []
        func add(_ raw: String) {
            let n = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            guard n.count >= 2, n.count <= 12, !excluded.contains(n), !out.contains(n) else { return }
            // 过滤明显不是人名的普通词
            let stop: Set<String> = ["一声", "一阵", "这个", "那个", "什么", "怎么", "没有", "已经", "然后", "随后", "此时", "这时", "一个", "旁边", "身后", "面前", "手里", "眼中", "心里"]
            if stop.contains(n) { return }
            out.append(n)
        }
        let patterns: [(String, Int)] = [
            (#"(?:名叫|叫做|自称|名为|自称是|被称为|唤作)([\u4e00-\u9fffA-Za-z]{2,8}?)(?:的|了|，|。|！|？|、|说|道|笑|问|看|站|走|和|与|在|是|把|被|向|对|跟|便|就|又|也|还)"#, 1),
            (#"(?:【|\[)([\u4e00-\u9fffA-Za-z]{2,8})(?:】|\])"#, 1),
            (#"“([\u4e00-\u9fffA-Za-z]{2,6})”"#, 1),
            (#"(?:[，。！？\s])([小老阿][\u4e00-\u9fff]{1,3})(?:说|道|笑|问|看|站|走|抬|点)"#, 1)
        ]
        for (pattern, group) in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                if m.numberOfRanges > group { add(ns.substring(with: m.range(at: group))) }
            }
        }
        // 英文大写人名
        if let re = try? NSRegularExpression(pattern: #"\b([A-Z][a-z]{2,12})\b"#) {
            let ns = text as NSString
            var counts: [String: Int] = [:]
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let w = ns.substring(with: m.range(at: 1))
                counts[w, default: 0] += 1
            }
            for (w, c) in counts where c >= 1 && !excluded.contains(w) && !["The", "And", "But", "You", "What"].contains(w) { add(w) }
        }
        return out
    }

    static func buildPrompt(names: [String], replyText: String, charName: String) -> [ChatTurnMessage] {
        let system = """
        你是 Atelier 的人物档案整理员。仅根据给定正文，为下列新登场人物各输出一条档案。
        只输出 JSON 数组，不要解释。每条对象字段：name（姓名）、traits（性格 30 字内）、appearance（外貌 30 字内）、relationship（与主角/当前角色的关系 30 字内）、secret（隐藏动机或秘密，未提及则空）、notes（备注 30 字内）。
        如果正文信息不足，可留空字符串，但不得编造正文未支持的重大设定。
        """
        let user = "当前角色：\(charName)\n待整理人物：\(names.joined(separator: "、"))\n近期正文：\n" + String(replyText.prefix(1800))
        return [ChatTurnMessage(role: "system", content: system), ChatTurnMessage(role: "user", content: user)]
    }

    static func parseProfiles(_ raw: String, names: [String], messageId: String) -> [NPCProfile] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]") {
            text = String(text[start...end])
        } else if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") {
            text = "[" + String(text[start...end]) + "]"
        }
        guard let data = text.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var out: [NPCProfile] = []
        for d in arr.prefix(8) {
            let name = JSONField.string(d["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if !names.isEmpty && !names.contains(name) && !names.contains(where: { name.contains($0) || $0.contains(name) }) { continue }
            out.append(NPCProfile(
                name: name,
                traits: JSONField.string(d["traits"]).prefix(120).description,
                appearance: JSONField.string(d["appearance"]).prefix(120).description,
                relationship: JSONField.string(d["relationship"]).prefix(120).description,
                secret: JSONField.string(d["secret"]).prefix(160).description,
                notes: JSONField.string(d["notes"]).prefix(160).description,
                firstSeenMessageId: messageId
            ))
        }
        return out
    }

    /// 合并去重：同名档案合并非空字段并保留最早首次出现。
    static func merge(existing: [NPCProfile], new: [NPCProfile]) -> [NPCProfile] {
        var out = existing
        for p in new {
            if let i = out.firstIndex(where: { $0.name == p.name }) {
                var m = out[i]
                if !p.traits.isEmpty { m.traits = p.traits }
                if !p.appearance.isEmpty { m.appearance = p.appearance }
                if !p.relationship.isEmpty { m.relationship = p.relationship }
                if !p.secret.isEmpty { m.secret = p.secret }
                if !p.notes.isEmpty { m.notes = p.notes }
                m.updatedAt = p.updatedAt
                out[i] = m
            } else {
                out.append(p)
            }
        }
        return out
    }

    /// 生成注入段落：仅当人物在最近文本中被提及时注入；按预算截断。
    static func injectionBlock(profiles: [NPCProfile], recentText: String, maxChars: Int = 1200) -> String {
        guard !profiles.isEmpty else { return "" }
        let matched = profiles.filter { recentText.contains($0.name) }
        let picked = (matched.isEmpty ? Array(profiles.suffix(3)) : matched)
        var lines: [String] = []
        var total = 0
        for p in picked {
            var parts: [String] = []
            if !p.traits.isEmpty { parts.append("性格：" + p.traits) }
            if !p.appearance.isEmpty { parts.append("外貌：" + p.appearance) }
            if !p.relationship.isEmpty { parts.append("关系：" + p.relationship) }
            if !p.secret.isEmpty { parts.append("隐秘：" + p.secret) }
            if !p.notes.isEmpty { parts.append("备注：" + p.notes) }
            guard !parts.isEmpty else { continue }
            let line = "【\(p.name)】" + parts.joined(separator: "；")
            if total + line.count > maxChars { break }
            total += line.count
            lines.append(line)
        }
        return lines.isEmpty ? "" : lines.joined(separator: "\n")
    }
}

// MARK: - B11 书签

struct SessionBookmark: Identifiable, Hashable {
    let id: String
    var messageId: String
    var note: String
    let createdAt: String

    init(id: String = "bm-\(UUID().uuidString.lowercased().prefix(8))", messageId: String, note: String = "", createdAt: String = isoNowString()) {
        self.id = id
        self.messageId = messageId
        self.note = note
        self.createdAt = createdAt
    }

    func toDict() -> [String: Any] { ["id": id, "messageId": messageId, "note": note, "createdAt": createdAt] }

    static func parseList(_ raw: Any?) -> [SessionBookmark] {
        JSONField.list(raw).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let mid = JSONField.string(d["messageId"])
            guard !mid.isEmpty else { return nil }
            return SessionBookmark(
                id: JSONField.string(d["id"], default: "bm-\(UUID().uuidString.lowercased().prefix(8))"),
                messageId: mid,
                note: JSONField.string(d["note"]),
                createdAt: JSONField.string(d["createdAt"], default: isoNowString())
            )
        }
    }
}

// MARK: - B9 群聊增强

enum GroupChatEngine {
    /// 按回复顺序与权重选出下一位发言者；weights 为 0 的成员跳过。
    static func nextSpeakerIndex(current: Int, order: [Int], weights: [Int: Int]?, seed: Int = 0) -> Int {
        let candidates = order.isEmpty ? Array(0..<max(1, (weights?.keys.max() ?? 0) + 1)) : order
        guard !candidates.isEmpty else { return 0 }
        guard let weights, !weights.isEmpty else {
            if let idx = candidates.firstIndex(of: current) { return candidates[(idx + 1) % candidates.count] }
            return candidates[0]
        }
        let active = candidates.filter { (weights[$0] ?? 100) > 0 }
        let pool = active.isEmpty ? candidates : active
        guard !pool.isEmpty else { return 0 }
        // 排除当前发言者后按权重做确定性随机选择；只剩一人时直接返回
        let selectable: [Int]
        if pool.count > 1, pool.contains(current) {
            selectable = pool.filter { $0 != current }
        } else {
            selectable = pool
        }
        let total = selectable.reduce(0) { $0 + max(1, weights[$1] ?? 100) }
        guard total > 0 else { return selectable.first ?? 0 }
        let mixed = seed &* 1103515245 &+ 12345
        let r = Int(abs(mixed % total))
        var acc = 0
        for c in selectable {
            acc += max(1, weights[c] ?? 100)
            if r < acc { return c }
        }
        return selectable.last ?? 0
    }

    static func orderedMembers(_ group: GroupInfo, memberIds: [String]) -> [String] {
        let valid = Set(memberIds)
        let ordered = group.replyOrder.filter { valid.contains($0) }
        let rest = memberIds.filter { !ordered.contains($0) }
        return ordered + rest
    }

    static func autoChainCount(_ group: GroupInfo) -> Int {
        // P1-16：手动模式不自动连发。
        if group.speakingMode == "manual" { return 0 }
        return group.autoChain ? max(0, min(8, group.autoChainReplies)) : 0
    }
}

// MARK: - B4 SillyTavern 会话兼容 + 全局搜索

enum SessionCompatEngine {
    struct STMessage: Equatable {
        var isUser: Bool
        var isSystem: Bool
        var name: String
        var mes: String
        var swipes: [String]
        var swipeId: Int
        var sendDate: String
        var translation: String = ""
        var excludeFromContext: Bool = false
        var role: String = ""
    }

    /// 把会话导出为 SillyTavern 聊天数组（JSON）。
    static func exportToST(_ session: SessionItem, characterName: String, userName: String) -> [[String: Any]] {
        session.messages.map { m in
            let isUser = m.role == "user"
            let isSystem = m.role == "system" || m.excludeFromContext
            var swipes = m.alternatives.isEmpty ? [m.content] : m.alternatives
            if !swipes.contains(m.content) { swipes.append(m.content) }
            let swipeId = min(max(0, m.alternativeIndex), max(0, swipes.count - 1))
            let name = isUser ? userName : (m.speakerName.isEmpty ? characterName : m.speakerName)
            var d: [String: Any] = [
                "name": name,
                "is_user": isUser,
                "is_system": isSystem,
                "send_date": m.createdAt,
                "mes": m.content,
                "swipes": swipes,
                "swipe_id": swipeId
            ]
            var extra: [String: Any] = [:]
            if m.excludeFromContext {
                extra["atelier_exclude_from_context"] = true
                if !m.role.isEmpty { extra["atelier_role"] = m.role }
            }
            if !m.translation.isEmpty { extra["atelier_translation"] = m.translation }
            if !extra.isEmpty { d["extra"] = extra }
            return d
        }
    }

    /// 导出为 JSONL（每行一条消息对象）。
    static func exportToJSONL(_ session: SessionItem, characterName: String, userName: String) -> String {
        exportToST(session, characterName: characterName, userName: userName).compactMap { obj -> String? in
            guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
            return String(data: data, encoding: .utf8)
        }.joined(separator: "\n")
    }

    /// 解析 SillyTavern 聊天 JSON（数组）或 JSONL（逐行对象）。
    static func parseSTChat(_ raw: String) -> [STMessage] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var dicts: [[String: Any]] = []
        if let data = trimmed.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            dicts = arr
        } else if trimmed.contains("\n") {
            for line in trimmed.components(separatedBy: .newlines) {
                let l = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !l.isEmpty, let d = l.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                dicts.append(obj)
            }
        } else if let data = trimmed.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let chat = obj["chat"] as? [[String: Any]] { dicts = chat }
        }
        return dicts.compactMap { d in
            let mes = JSONField.string(d["mes"]).isEmpty ? JSONField.string(d["content"]) : JSONField.string(d["mes"])
            guard !mes.isEmpty else { return nil }
            let isUser = JSONField.bool(d["is_user"], default: JSONField.string(d["role"]) == "user")
            let isSystem = JSONField.bool(d["is_system"], default: JSONField.string(d["role"]) == "system")
            let rawSwipes = JSONField.list(d["swipes"]).map { JSONField.string($0) }.filter { !$0.isEmpty }
            let swipes = rawSwipes.isEmpty ? [mes] : rawSwipes
            let swipeId = max(0, min(swipes.count - 1, JSONField.int(d["swipe_id"], default: swipes.count - 1)))
            var extraDict: [String: Any] = [:]
            if let dExtra = d["extra"] as? [String: Any] {
                extraDict = dExtra
            } else if let sExtra = d["extra"] as? String, let data = sExtra.data(using: .utf8),
                      let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                extraDict = parsed
            }
            let translation = JSONField.string(extraDict["atelier_translation"])
            let excluded = JSONField.bool(extraDict["atelier_exclude_from_context"], default: false)
            let roleRaw = JSONField.string(extraDict["atelier_role"])
            let role = roleRaw.isEmpty ? JSONField.string(d["role"]) : roleRaw
            return STMessage(
                isUser: isUser,
                isSystem: isSystem,
                name: JSONField.string(d["name"]),
                mes: mes,
                swipes: swipes,
                swipeId: swipeId,
                sendDate: JSONField.string(d["send_date"], default: isoNowString()),
                translation: translation,
                excludeFromContext: excluded,
                role: role
            )
        }
    }

    static func makeSession(from messages: [STMessage], charId: String, title: String, id: String = "session-\(UUID().uuidString.lowercased().prefix(8))", now: String = isoNowString()) -> SessionItem {
        let created = messages.first?.sendDate ?? now
        let chats: [ChatMessage] = messages.enumerated().map { idx, m in
            let role: String
            if !m.role.isEmpty && ["user", "assistant", "system"].contains(m.role.lowercased()) { role = m.role.lowercased() }
            else { role = m.isUser ? "user" : (m.isSystem ? "system" : "assistant") }
            let ex = m.swipes.count > 1
            return ChatMessage(
                id: "st-msg-\(idx)-\(UUID().uuidString.lowercased().prefix(6))",
                role: role,
                content: m.mes,
                createdAt: m.sendDate.isEmpty ? now : m.sendDate,
                excludeFromContext: m.excludeFromContext || (m.isSystem && !m.isUser),
                alternatives: ex ? m.swipes : [],
                alternativeIndex: ex ? m.swipeId : 0,
                speakerName: (!m.isUser && !m.name.isEmpty) ? m.name : "",
                translation: m.translation
            )
        }
        return SessionItem(
            id: id, characterId: charId, title: title, createdAt: created, updatedAt: now,
            messages: chats, isArchived: false, mvuStatData: [:], mvuReceipts: [], modelId: "", presetId: "",
            timeline: nil, memorySummary: "", memoryBook: [], macroVariables: [:], contextBinding: nil
        )
    }
}

enum GlobalSearchEngine {
    struct Hit: Identifiable, Equatable {
        let id: String
        let sessionKey: String
        let sessionTitle: String
        let messageId: String
        let role: String
        let snippet: String
        let date: String
    }

    static func search(_ query: String, sessions: [SessionItem], characters: [CharacterCard]) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 1 else { return [] }
        var out: [Hit] = []
        let titles = Dictionary(uniqueKeysWithValues: characters.map { ($0.id, $0.name) })
        for s in sessions {
            let title = s.displayTitle.isEmpty ? (titles[s.characterId] ?? "会话") : s.displayTitle
            for m in s.messages where !m.content.isEmpty {
                let content = MessageTextSanitizer.displayText(m.content)
                let lower = content.lowercased()
                guard let r = lower.range(of: q) else { continue }
                let start = lower.index(r.lowerBound, offsetBy: -24, limitedBy: lower.startIndex) ?? lower.startIndex
                let end = lower.index(r.upperBound, offsetBy: 42, limitedBy: lower.endIndex) ?? lower.endIndex
                let snippet = (start > lower.startIndex ? "…" : "") + content[start..<end] + (end < lower.endIndex ? "…" : "")
                out.append(Hit(id: "\(s.key)|\(m.id)", sessionKey: s.key, sessionTitle: title, messageId: m.id, role: m.role, snippet: snippet, date: m.createdAt))
                if out.count >= 200 { return out }
            }
        }
        return out
    }
}

// MARK: - B5 多渠道配图

enum ImageProviderKind: String, CaseIterable, Identifiable {
    case openai, comfyui, novelai, gemini, customHTTP
    var id: String { rawValue }
    var label: String {
        switch self {
        case .openai: return "OpenAI 兼容"
        case .comfyui: return "ComfyUI 工作流"
        case .novelai: return "NovelAI"
        case .gemini: return "Gemini"
        case .customHTTP: return "自定义 HTTP"
        }
    }
}

struct ImageProviderConfig: Equatable {
    var kind: ImageProviderKind = .openai
    var endpoint: String = ""
    var apiKey: String = ""
    var model: String = ""
    var workflowJSON: String = ""
    var customBodyTemplate: String = ""
    var negativePrompt: String = ""
    var size: String = "1024x1024"
    var quality: String = ""
    // P2：ComfyUI 参考图与 LoRA
    var referenceImageData: Data? = nil
    var referenceImageFilename: String = "reference.png"
    var referenceImageName: String = ""
    var loraName: String = ""
    var loraStrength: Double = 1.0
}

/// P2：配图任务队列条目（内存队列，按顺序执行，避免并发请求互相覆盖）。
struct GalleryJob: Identifiable, Equatable {
    enum Status: String {
        case pending, running, succeeded, failed, cancelled
        var label: String {
            switch self {
            case .pending: return "排队中"
            case .running: return "绘制中"
            case .succeeded: return "已完成"
            case .failed: return "失败"
            case .cancelled: return "已取消"
            }
        }
    }
    let id: String
    var prompt: String
    let sessionKey: String
    var auto: Bool
    var anchorMessageId: String?
    var reusePrompt: String?
    var replaceMessageId: String?
    var status: Status
    var error: String?
    var createdAt: String

    init(
        id: String = "gjob-\(UUID().uuidString.lowercased())",
        prompt: String,
        sessionKey: String,
        auto: Bool = false,
        anchorMessageId: String? = nil,
        reusePrompt: String? = nil,
        replaceMessageId: String? = nil,
        status: Status = .pending,
        error: String? = nil,
        createdAt: String = isoNowString()
    ) {
        self.id = id; self.prompt = prompt; self.sessionKey = sessionKey; self.auto = auto
        self.anchorMessageId = anchorMessageId; self.reusePrompt = reusePrompt; self.replaceMessageId = replaceMessageId
        self.status = status; self.error = error; self.createdAt = createdAt
    }

    var displayPrompt: String {
        let t = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "自动规划剧情画面" : String(t.prefix(36))
    }
}

enum ImageProviderEngine {
    static func mimeType(from data: Data) -> String {
        if data.count >= 8 && data[0] == 0x89 && data[1] == 0x50 { return "image/png" }
        if data.count >= 3 && data[0] == 0xFF && data[1] == 0xD8 { return "image/jpeg" }
        if data.count >= 12, let head = String(data: data.prefix(12), encoding: .ascii), head.hasPrefix("RIFF") { return "image/webp" }
        return "image/png"
    }

    static func base64Value(_ data: Data) -> String { data.base64EncodedString() }

    /// 构造请求（纯函数，便于自检）：返回 URLRequest 与响应解析提示。
    static func buildRequest(_ cfg: ImageProviderConfig, prompt: String, negative: String) throws -> URLRequest {
        let endpoint = cfg.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endpoint.isEmpty, let url = URL(string: endpoint) else {
            throw GalleryEngineError.invalidURL(endpoint.isEmpty ? "（未填写接口地址）" : endpoint)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !cfg.apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
            if cfg.kind == .gemini {
                req.setValue(cfg.apiKey.trimmingCharacters(in: .whitespaces), forHTTPHeaderField: "x-goog-api-key")
            } else {
                req.setValue("Bearer \(cfg.apiKey.trimmingCharacters(in: .whitespaces))", forHTTPHeaderField: "Authorization")
            }
        }
        let size = cfg.size.isEmpty ? "1024x1024" : cfg.size
        var parts = size.split(separator: "x").compactMap { Int($0) }
        if parts.count != 2 { parts = [1024, 1024] }
        switch cfg.kind {
        case .openai:
            var body: [String: Any] = ["model": cfg.model, "prompt": prompt, "size": size, "n": 1]
            if !negative.isEmpty { body["negative_prompt"] = negative }
            if !cfg.quality.isEmpty { body["quality"] = cfg.quality }
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        case .comfyui:
            var workflow: [String: Any] = [:]
            if let raw = cfg.workflowJSON.data(using: .utf8), let d = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
                workflow = d
            } else {
                // 默认最小 txt2img 工作流
                workflow = ["3": ["class_type": "KSampler", "inputs": ["seed": 0, "steps": 20, "cfg": 7, "sampler_name": "euler", "scheduler": "normal", "denoise": 1, "model": ["4", 0], "positive": ["6", 0], "negative": ["7", 0], "latent_image": ["5", 0]]], "4": ["class_type": "CheckpointLoaderSimple", "inputs": ["ckpt_name": cfg.model]], "5": ["class_type": "EmptyLatentImage", "inputs": ["width": parts[0], "height": parts[1], "batch_size": 1]], "6": ["class_type": "CLIPTextEncode", "inputs": ["text": prompt, "clip": ["4", 1]]], "7": ["class_type": "CLIPTextEncode", "inputs": ["text": negative, "clip": ["4", 1]]], "8": ["class_type": "VAEDecode", "inputs": ["samples": ["3", 0], "vae": ["4", 2]]], "9": ["class_type": "SaveImage", "inputs": ["filename_prefix": "atelier", "images": ["8", 0]]]]
            }
            // P2：参考图需要工作流含 LoadImage 节点或 {{reference_image}} 占位
            if !cfg.referenceImageName.isEmpty {
                let hasPlaceholder = cfg.workflowJSON.contains("{{reference_image}}")
                let hasLoadImage = workflow.values.contains { node in
                    ((node as? [String: Any])?["class_type"] as? String)?.lowercased() == "loadimage"
                }
                if !hasPlaceholder && !hasLoadImage {
                    throw GalleryEngineError.invalidInput("ComfyUI 工作流未包含 LoadImage 节点或 {{reference_image}} 占位，无法注入参考图。")
                }
            }
            // P2：LoRA 需要工作流含 LoraLoader / CheckpointLoaderSimple 或 {{lora_name}} 占位
            if !cfg.loraName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let hasLoraPlaceholder = cfg.workflowJSON.contains("{{lora_name}}")
                let hasLoraNode = workflow.values.contains { node in
                    ((node as? [String: Any])?["class_type"] as? String)?.lowercased().contains("loraloader") == true
                }
                let hasCheckpoint = workflow.values.contains { node in
                    ((node as? [String: Any])?["class_type"] as? String) == "CheckpointLoaderSimple"
                }
                if !hasLoraPlaceholder && !hasLoraNode && !hasCheckpoint {
                    throw GalleryEngineError.invalidInput("ComfyUI 工作流未包含 LoraLoader / CheckpointLoaderSimple 节点或 {{lora_name}} 占位，无法注入 LoRA。")
                }
            }
            // 自动替换工作流里的提示词/尺寸/参考图/LoRA 占位并注入 LoRA 节点
            let placeholderValues: [String: Any] = [
                "{{prompt}}": prompt, "{{negative}}": negative,
                "{{width}}": parts[0], "{{height}}": parts[1],
                "{{reference_image}}": cfg.referenceImageName,
                "{{lora_name}}": cfg.loraName,
                "{{lora_strength}}": cfg.loraStrength
            ]
            let replacedRaw = replacePlaceholders(in: workflow, values: placeholderValues)
            let replaced = applyComfyEnhancements(
                (replacedRaw as? [String: Any]) ?? workflow,
                loraName: cfg.loraName,
                loraStrength: cfg.loraStrength,
                referenceImage: cfg.referenceImageName
            )
            req.httpBody = try JSONSerialization.data(withJSONObject: ["prompt": replaced, "client_id": "atelier-native"])
        case .novelai:
            let body: [String: Any] = ["input": prompt, "model": cfg.model.isEmpty ? "nai-diffusion-3" : cfg.model, "action": "generate", "parameters": ["width": parts[0], "height": parts[1], "scale": 5, "sampler": "k_euler", "steps": 28, "n_samples": 1, "ucPreset": 0, "negative_prompt": negative.isEmpty ? "lowres, bad anatomy" : negative]]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        case .gemini:
            let body: [String: Any] = ["contents": [["parts": [["text": prompt + (negative.isEmpty ? "" : "\nAvoid: " + negative)]]]], "generationConfig": ["responseModalities": ["IMAGE"]]]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        case .customHTTP:
            let template = cfg.customBodyTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            let bodyStr = template.isEmpty ? "{\"prompt\":\"{{prompt}}\",\"negative_prompt\":\"{{negative}}\",\"size\":\"{{size}}\"}" : template
            let filled = bodyStr.replacingOccurrences(of: "{{prompt}}", with: escapeJSON(prompt))
                .replacingOccurrences(of: "{{negative}}", with: escapeJSON(negative))
                .replacingOccurrences(of: "{{size}}", with: size)
                .replacingOccurrences(of: "{{model}}", with: escapeJSON(cfg.model))
            if let data = filled.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) != nil {
                req.httpBody = data
            } else {
                req.httpBody = try JSONSerialization.data(withJSONObject: ["prompt": prompt, "negative_prompt": negative, "size": size, "model": cfg.model])
            }
        }
        return req
    }

    // MARK: P2 ComfyUI 参考图 / LoRA 增强

    /// 将参考图名写入 LoadImage 节点，并在缺少 LoraLoader 时基于 CheckpointLoaderSimple 自动插入并改线。
    static func applyComfyEnhancements(_ workflow: [String: Any], loraName: String, loraStrength: Double, referenceImage: String) -> [String: Any] {
        var w = workflow
        let ref = referenceImage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ref.isEmpty {
            for key in w.keys.sorted() {
                guard var node = w[key] as? [String: Any], let cls = node["class_type"] as? String, cls.lowercased() == "loadimage" else { continue }
                var inputs = node["inputs"] as? [String: Any] ?? [:]
                inputs["image"] = ref
                node["inputs"] = inputs
                w[key] = node
            }
        }
        let lora = loraName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lora.isEmpty else { return w }
        let strength = max(0.0, min(4.0, loraStrength))
        // 1) 已有 LoraLoader：更新其参数
        for key in w.keys.sorted() {
            guard var node = w[key] as? [String: Any], let cls = node["class_type"] as? String, cls.lowercased().contains("loraloader") else { continue }
            var inputs = node["inputs"] as? [String: Any] ?? [:]
            inputs["lora_name"] = lora
            inputs["strength_model"] = strength
            inputs["strength_clip"] = strength
            node["inputs"] = inputs
            w[key] = node
            return w
        }
        // 2) 没有 LoraLoader：在 CheckpointLoaderSimple 后自动插入并改线
        guard let ckptKey = w.keys.sorted().first(where: {
            ((w[$0] as? [String: Any])?["class_type"] as? String) == "CheckpointLoaderSimple"
        }) else { return w }
        let intKeys = w.keys.compactMap { Int($0) }
        let newId = String((intKeys.max() ?? 0) + 1)
        let loraNode: [String: Any] = [
            "class_type": "LoraLoader",
            "inputs": [
                "lora_name": lora, "strength_model": strength, "strength_clip": strength,
                "model": [ckptKey, 0], "clip": [ckptKey, 1]
            ]
        ]
        for key in w.keys.sorted() where key != ckptKey && key != newId {
            guard var node = w[key] as? [String: Any], let inputs = node["inputs"] as? [String: Any] else { continue }
            node["inputs"] = rewireComfyReferences(inputs, ckptId: ckptKey, loraId: newId)
            w[key] = node
        }
        w[newId] = loraNode
        return w
    }

    private static func rewireComfyReferences(_ value: Any, ckptId: String, loraId: String) -> Any {
        if let arr = value as? [Any], arr.count == 2, let src = arr[0] as? String, src == ckptId {
            let outIdx: Int = (arr[1] as? Int) ?? (arr[1] as? NSNumber)?.intValue ?? 0
            if outIdx == 0 || outIdx == 1 { return [loraId, outIdx] }
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict { out[k] = rewireComfyReferences(v, ckptId: ckptId, loraId: loraId) }
            return out
        }
        if let arr = value as? [Any] { return arr.map { rewireComfyReferences($0, ckptId: ckptId, loraId: loraId) } }
        return value
    }

    /// 构造 ComfyUI /upload/image multipart 请求（纯函数便于自检）。
    static func buildComfyUploadRequest(baseURL: String, imageData: Data, filename: String, mime: String, boundary: String) -> URLRequest? {
        let base = comfyBaseURL(from: baseURL)
        guard let url = URL(string: base + "/upload/image") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let safeName = filename.replacingOccurrences(of: "\"", with: "_").replacingOccurrences(of: "\r", with: "_").replacingOccurrences(of: "\n", with: "_")
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"image\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mime)\r\n\r\n".utf8))
        body.append(imageData)
        body.append(Data("\r\n--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"overwrite\"\r\n\r\ntrue\r\n".utf8))
        body.append(Data("--\(boundary)--\r\n".utf8))
        req.httpBody = body
        return req
    }

    /// 解析 /upload/image 响应，返回可供 LoadImage 使用的名称（含 subfolder 前缀）。
    static func parseComfyUploadName(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let name = JSONField.string(obj["name"])
        guard !name.isEmpty else { return nil }
        let sub = JSONField.string(obj["subfolder"]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if sub.isEmpty || sub == "." { return name }
        return sub + "/" + name
    }

    static func uploadComfyReferenceImage(base: String, imageData: Data, filename: String) async throws -> String {
        let boundary = "AtelierBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let mime = mimeType(from: imageData)
        guard let req = buildComfyUploadRequest(baseURL: base, imageData: imageData, filename: filename, mime: mime, boundary: boundary) else {
            throw GalleryEngineError.invalidURL(base)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw GalleryEngineError.server("ComfyUI 上传参考图没有返回 HTTP 响应") }
        guard (200..<300).contains(http.statusCode) else {
            throw GalleryEngineError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        guard let name = parseComfyUploadName(data) else { throw GalleryEngineError.server("ComfyUI 上传参考图响应无法解析文件名") }
        return name
    }

    private static func replacePlaceholders(in obj: Any, values: [String: Any]) -> Any {
        if let dict = obj as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict { out[k] = replacePlaceholders(in: v, values: values) }
            return out
        }
        if let arr = obj as? [Any] { return arr.map { replacePlaceholders(in: $0, values: values) } }
        if let s = obj as? String {
            for (k, v) in values {
                if s == k { return v }
                if s.contains(k), let sv = v as? String { return s.replacingOccurrences(of: k, with: sv) }
            }
        }
        return obj
    }

    static func escapeJSON(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    /// 解析各家响应，返回 base64 或 URL。
    static func parseResponse(_ kind: ImageProviderKind, data: Data, baseURL: String = "") -> (b64: String?, url: String?)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        switch kind {
        case .openai, .novelai:
            if let items = obj["data"] as? [[String: Any]], let first = items.first {
                return (JSONField.string(first["b64_json"]), JSONField.string(first["url"]))
            }
            if let images = obj["images"] as? [[String: Any]], let first = images.first {
                // NovelAI 可能返回 base64 字符串在 images[0]，也兼容 data
                return (JSONField.string(first["b64_json"]), JSONField.string(first["url"]))
            }
            if let s = obj["image"] as? String { return (s, nil) }
        case .comfyui:
            if let images = obj["images"] as? [[String: Any]] {
                for img in images {
                    let fn = JSONField.string(img["filename"])
                    let sub = JSONField.string(img["subfolder"])
                    let typ = JSONField.string(img["type"], default: "output")
                    guard !fn.isEmpty else { continue }
                    let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    let url = "\(base)/view?filename=\(fn.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? fn)&subfolder=\(sub.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? sub)&type=\(typ)"
                    return (nil, url)
                }
            }
            if let output = obj["output"] as? [String: Any] {
                if let b = output["b64_json"] as? String { return (b, nil) }
                if let u = output["url"] as? String { return (nil, u) }
            }
        case .gemini:
            if let candidates = obj["candidates"] as? [[String: Any]],
               let content = candidates.first?["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]] {
                for p in parts {
                    if let inline = p["inlineData"] as? [String: Any], let d = inline["data"] as? String { return (d, nil) }
                    if let inline = p["inline_data"] as? [String: Any], let d = inline["data"] as? String { return (d, nil) }
                }
            }
            if let b = obj["image"], let s = b as? String { return (s, nil) }
        case .customHTTP:
            if let d = obj["b64_json"] as? String { return (d, nil) }
            if let d = obj["image_base64"] as? String { return (d, nil) }
            if let d = obj["image"] as? String {
                if d.hasPrefix("http") { return (nil, d) }
                return (d, nil)
            }
            if let u = obj["url"] as? String { return (nil, u) }
            if let dataArr = obj["data"] as? [[String: Any]], let first = dataArr.first {
                return (JSONField.string(first["b64_json"]), JSONField.string(first["url"]))
            }
        }
        return nil
    }

    /// ComfyUI：从 /prompt 端点推导根地址（去掉 /prompt 后缀）。
    static func comfyBaseURL(from endpoint: String) -> String {
        var e = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        while e.hasSuffix("/") { e.removeLast() }
        if e.lowercased().hasSuffix("/prompt") { e = String(e.dropLast("/prompt".count)) }
        return e
    }

    /// ComfyUI：解析 /history/{prompt_id} 响应，按输出节点顺序返回图片列表（filename/subfolder/type）。
    static func parseComfyHistoryImages(_ data: Data, promptId: String) -> [[String: String]] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var history: [String: Any]? = obj
        if let h = obj[promptId] as? [String: Any] { history = h }
        else if let h = obj["history"] as? [String: Any] { history = (h[promptId] as? [String: Any]) ?? h }
        guard let item = history, let outputs = item["outputs"] as? [String: Any] else { return [] }
        var out: [[String: String]] = []
        for key in outputs.keys.sorted(by: { (Int($0) ?? 0) < (Int($1) ?? 0) }) {
            guard let node = outputs[key] as? [String: Any], let images = node["images"] as? [[String: Any]] else { continue }
            for img in images {
                let fn = JSONField.string(img["filename"])
                guard !fn.isEmpty else { continue }
                out.append(["filename": fn, "subfolder": JSONField.string(img["subfolder"]), "type": JSONField.string(img["type"], default: "output")])
            }
        }
        return out
    }

    static func comfyViewURL(base: String, filename: String, subfolder: String, type: String) -> String? {
        let b = base.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !b.isEmpty, !filename.isEmpty else { return nil }
        var comps = URLComponents(string: "\(b)/view")
        var q: [URLQueryItem] = [URLQueryItem(name: "filename", value: filename), URLQueryItem(name: "type", value: type.isEmpty ? "output" : type)]
        if !subfolder.isEmpty { q.insert(URLQueryItem(name: "subfolder", value: subfolder), at: 1) }
        comps?.queryItems = q
        return comps?.url?.absoluteString
    }

    /// 从 ZIP 二进制（NovelAI /ai/generate-image 返回）提取第一张 PNG/JPEG/WebP 图片。
    /// 纯 Swift：解析中央目录 + 本地文件头，支持 stored(0) 与 deflate(8)。
    static func extractFirstImageFromZip(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> Int { Int(bytes[o]) | (Int(bytes[o + 1]) << 8) }
        func u32(_ o: Int) -> Int { Int(bytes[o]) | (Int(bytes[o + 1]) << 8) | (Int(bytes[o + 2]) << 16) | (Int(bytes[o + 3]) << 24) }
        func isImage(_ d: Data) -> Bool {
            if d.count >= 8 && d[0] == 0x89 && d[1] == 0x50 && d[2] == 0x4E && d[3] == 0x47 { return true }
            if d.count >= 3 && d[0] == 0xFF && d[1] == 0xD8 && d[2] == 0xFF { return true }
            if d.count >= 12, let h = String(data: d.prefix(12), encoding: .ascii), h.hasPrefix("RIFF") && h.contains("WEBP") { return true }
            return false
        }
        func extractEntry(method: Int, compSize: Int, uncompSize: Int, dataStart: Int) -> Data? {
            guard method == 0 || method == 8, compSize >= 0, uncompSize >= 0, uncompSize <= 30 * 1024 * 1024, dataStart >= 0, dataStart + compSize <= bytes.count else { return nil }
            let slice = Data(bytes[dataStart..<(dataStart + compSize)])
            if method == 0 { return slice }
            if compSize == 0 { return nil }
            var out = Data(count: max(1, uncompSize))
            let produced: Int = out.withUnsafeMutableBytes { dstRaw in
                slice.withUnsafeBytes { srcRaw in
                    guard let dst = dstRaw.bindMemory(to: UInt8.self).baseAddress, let src = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(dst, max(1, uncompSize), src, compSize, nil, COMPRESSION_ZLIB)
                }
            }
            guard produced > 0 else { return nil }
            out.removeSubrange(produced..<out.count)
            return out
        }
        // 优先解析中央目录（EOCD 在末尾 64KB 内）
        let minEOCD = max(0, bytes.count - 65557)
        var eocd = -1
        if bytes.count >= 22 {
            var i = bytes.count - 22
            while i >= minEOCD {
                if bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 { eocd = i; break }
                i -= 1
            }
        }
        if eocd >= 0 {
            let cdCount = u16(eocd + 10)
            let cdOffset = u32(eocd + 16)
            var p = cdOffset
            for _ in 0..<cdCount {
                guard p + 46 <= bytes.count, bytes[p] == 0x50, bytes[p + 1] == 0x4B, bytes[p + 2] == 0x01, bytes[p + 3] == 0x02 else { break }
                let method = u16(p + 10)
                let compSize = u32(p + 20)
                let uncompSize = u32(p + 24)
                let nameLen = u16(p + 28)
                let extraLen = u16(p + 30)
                let commentLen = u16(p + 32)
                let localOff = u32(p + 42)
                guard p + 46 + nameLen <= bytes.count, localOff + 30 <= bytes.count else { break }
                let nameData = Data(bytes[(p + 46)..<(p + 46 + nameLen)])
                let name = String(data: nameData, encoding: .utf8)?.lowercased() ?? ""
                p += 46 + nameLen + extraLen + commentLen
                let looksImage = name.hasSuffix(".png") || name.hasSuffix(".jpg") || name.hasSuffix(".jpeg") || name.hasSuffix(".webp")
                guard looksImage || name.isEmpty || !name.contains("/") else { continue }
                guard bytes[localOff] == 0x50, bytes[localOff + 1] == 0x4B, bytes[localOff + 2] == 0x03, bytes[localOff + 3] == 0x04 else { continue }
                let lnLen = u16(localOff + 26), leLen = u16(localOff + 28)
                let dataStart = localOff + 30 + lnLen + leLen
                var cSize = compSize
                if cSize == 0 && compSize == 0 { cSize = min(bytes.count - dataStart, uncompSize) }
                if let img = extractEntry(method: method, compSize: cSize, uncompSize: uncompSize, dataStart: dataStart), isImage(img) { return img }
            }
        }
        // 回退：顺序扫描本地文件头（无中央目录的流式 zip）
        var i = 0
        while i + 30 <= bytes.count {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x03, bytes[i + 3] == 0x04 {
                let method = u16(i + 8), compSize = u32(i + 18), uncompSize = u32(i + 22)
                let nl = u16(i + 26), el = u16(i + 28)
                let start = i + 30 + nl + el
                if let img = extractEntry(method: method, compSize: compSize, uncompSize: uncompSize, dataStart: start), isImage(img) { return img }
                if compSize > 0 { i = start + compSize; continue }
            }
            i += 1
        }
        return nil
    }

    static func generate(_ cfg: ImageProviderConfig, prompt: String, negative: String) async throws -> GalleryGeneratedImage {
        if cfg.kind == .openai {
            let provider = ProviderConfig(id: "img", name: "生图", protocolName: "openai", baseURL: cfg.endpoint, models: [cfg.model])
            return try await GalleryEngine.generate(provider: provider, model: cfg.model, apiKey: cfg.apiKey, prompt: prompt, size: cfg.size, quality: cfg.quality)
        }
        var cfg = cfg
        if cfg.kind == .comfyui, let refData = cfg.referenceImageData, !refData.isEmpty, cfg.referenceImageName.isEmpty {
            let base = comfyBaseURL(from: cfg.endpoint)
            let filename = cfg.referenceImageFilename.isEmpty ? "reference.png" : cfg.referenceImageFilename
            cfg.referenceImageName = try await uploadComfyReferenceImage(base: base, imageData: refData, filename: filename)
        }
        let req = try buildRequest(cfg, prompt: prompt, negative: negative)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw GalleryEngineError.server("生图接口没有返回 HTTP 响应") }
        guard (200..<300).contains(http.statusCode) else {
            throw GalleryEngineError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        if cfg.kind == .novelai, data.count >= 4, data[0] == 0x50, data[1] == 0x4B, data[2] == 0x03, data[3] == 0x04 {
            if let img = extractFirstImageFromZip(data) {
                if img.count > 25 * 1024 * 1024 { throw GalleryEngineError.tooLarge }
                return GalleryGeneratedImage(data: img, mimeType: mimeType(from: img))
            }
            throw GalleryEngineError.noImage
        }
        if let directMime = try? sniffDirectImage(data) { return GalleryGeneratedImage(data: data, mimeType: directMime) }
        if cfg.kind == .comfyui {
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let promptId = obj["prompt_id"] as? String ?? (obj["prompt_id"].map { JSONField.string($0) }), !promptId.isEmpty else {
                throw GalleryEngineError.noImage
            }
            let base = comfyBaseURL(from: cfg.endpoint)
            guard let historyURL = URL(string: "\(base)/history/\(promptId)") else { throw GalleryEngineError.invalidURL(cfg.endpoint) }
            var images: [[String: String]] = []
            for _ in 0..<90 {
                try Task.checkCancellation()
                var hreq = URLRequest(url: historyURL)
                hreq.httpMethod = "GET"
                hreq.timeoutInterval = 30
                let (hData, hResp) = try await URLSession.shared.data(for: hreq)
                if let hhttp = hResp as? HTTPURLResponse, !(200..<300).contains(hhttp.statusCode) { continue }
                images = parseComfyHistoryImages(hData, promptId: promptId)
                if !images.isEmpty { break }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard let first = images.first,
                  let viewStr = comfyViewURL(base: base, filename: first["filename"] ?? "", subfolder: first["subfolder"] ?? "", type: first["type"] ?? "output"),
                  let viewURL = URL(string: viewStr) else { throw GalleryEngineError.noImage }
            let (imgData, _) = try await URLSession.shared.data(from: viewURL)
            if imgData.count > 25 * 1024 * 1024 { throw GalleryEngineError.tooLarge }
            guard !imgData.isEmpty else { throw GalleryEngineError.noImage }
            return GalleryGeneratedImage(data: imgData, mimeType: mimeType(from: imgData))
        }
        guard let parsed = parseResponse(cfg.kind, data: data, baseURL: comfyBaseURL(from: cfg.endpoint)), parsed.b64 != nil || parsed.url != nil else {
            throw GalleryEngineError.noImage
        }
        if let b64 = parsed.b64, let bin = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)) {
            if bin.count > 25 * 1024 * 1024 { throw GalleryEngineError.tooLarge }
            return GalleryGeneratedImage(data: bin, mimeType: mimeType(from: bin))
        }
        if let urlStr = parsed.url, let u = URL(string: urlStr) {
            let (imgData, _) = try await URLSession.shared.data(from: u)
            if imgData.count > 25 * 1024 * 1024 { throw GalleryEngineError.tooLarge }
            return GalleryGeneratedImage(data: imgData, mimeType: mimeType(from: imgData))
        }
        throw GalleryEngineError.invalidBase64
    }

    private static func sniffDirectImage(_ data: Data) throws -> String? {
        if data.count >= 8 && data[0] == 0x89 && data[1] == 0x50 { return "image/png" }
        if data.count >= 3 && data[0] == 0xFF && data[1] == 0xD8 { return "image/jpeg" }
        if data.count >= 12, let head = String(data: data.prefix(12), encoding: .ascii), head.hasPrefix("RIFF") { return "image/webp" }
        return nil
    }
}

// MARK: - B7 翻译 + 图片 Caption

enum TranslateCaptionEngine {
    static let languages = ["简体中文", "繁體中文", "English", "日本語"]
    static let styles = ["忠实", "文学润色", "口语自然"]

    static func buildTranslateMessages(text: String, targetLanguage: String, style: String) -> [ChatTurnMessage] {
        let system = "你是 Atelier 的翻译助手。把用户给出的对话翻译成「\(targetLanguage)」，风格：\(style)。只输出译文，保留原有引号与换行，不要解释或添加标题。"
        return [ChatTurnMessage(role: "system", content: system), ChatTurnMessage(role: "user", content: text)]
    }

    static func buildCaptionMessages(imageDataURL: String, locale: String = "简体中文") -> [[String: Any]] {
        [
            ["role": "user", "content": [
                ["type": "text", "text": "请用\(locale)为这张剧情配图写一段 1-2 句的画面描述（caption），突出主体、环境与氛围，不超过 80 字，不要 Markdown 标题。"],
                ["type": "image_url", "image_url": ["url": imageDataURL]]
            ]]
        ]
    }

    static func cleanTranslation(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            let lines = t.components(separatedBy: .newlines).filter { !$0.hasPrefix("```") }
            t = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        t = t.replacingOccurrences(of: "译文：", with: "").replacingOccurrences(of: "翻译：", with: "")
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs: [(Character, Character)] = [("「", "」"), ("“", "”"), ("『", "』"), ("\"", "\"")]
        if let first = t.first, let last = t.last, t.count >= 2 {
            for (o, c) in pairs where first == o && last == c {
                t = String(t.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        return t
    }

    struct CaptionRequest {
        var url: String
        var headers: [String: String]
        var body: [String: Any]
    }

    static func cleanProtocolFamily(_ raw: String) -> String {
        let p = raw.lowercased()
        if p.contains("anthropic") || p.contains("claude") { return "anthropic" }
        if p.contains("gemini") || p.contains("vertex") || p.contains("google") { return "gemini" }
        return "openai"
    }

    /// B7：按当前通道协议构造视觉 caption 请求（纯函数便于自检）。
    static func buildCaptionRequest(protocolName: String, baseURL: String, model: String, apiKey: String, mime: String, base64: String, locale: String = "简体中文") -> CaptionRequest {
        let family = cleanProtocolFamily(protocolName)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var headers: [String: String] = ["Content-Type": "application/json"]
        let promptText = "请用\(locale)为这张剧情配图写一段 1-2 句的画面描述（caption），突出主体、环境与氛围，不超过 80 字，不要 Markdown 标题。"
        let rawBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if family == "anthropic" {
            let url: String
            if rawBase.hasSuffix("/messages") { url = rawBase }
            else if rawBase.hasSuffix("/v1") { url = rawBase + "/messages" }
            else if rawBase.isEmpty { url = "https://api.anthropic.com/v1/messages" }
            else { url = rawBase + "/v1/messages" }
            if !key.isEmpty { headers["x-api-key"] = key }
            headers["anthropic-version"] = "2023-06-01"
            let body: [String: Any] = [
                "model": model,
                "max_tokens": 300,
                "messages": [[
                    "role": "user",
                    "content": [
                        ["type": "image", "source": ["type": "base64", "media_type": mime, "data": base64]],
                        ["type": "text", "text": promptText]
                    ]
                ]]
            ]
            return CaptionRequest(url: url, headers: headers, body: body)
        }
        if family == "gemini" {
            let url: String
            if let u = try? ProviderAdapters.geminiEndpointURL(base: rawBase.isEmpty ? "https://generativelanguage.googleapis.com/v1beta" : rawBase, proto: "gemini", model: model, stream: false) {
                url = u.absoluteString
            } else {
                url = "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent"
            }
            if !key.isEmpty { headers["x-goog-api-key"] = key }
            let body: [String: Any] = [
                "contents": [[
                    "role": "user",
                    "parts": [
                        ["inline_data": ["mime_type": mime, "data": base64]],
                        ["text": promptText]
                    ]
                ]]
            ]
            return CaptionRequest(url: url, headers: headers, body: body)
        }
        let endpoint: String
        if rawBase.hasSuffix("/chat/completions") { endpoint = rawBase }
        else if rawBase.hasSuffix("/v1") || rawBase.hasSuffix("/v1beta") || rawBase.hasSuffix("/openai") { endpoint = rawBase + "/chat/completions" }
        else { endpoint = rawBase.isEmpty ? "https://api.openai.com/v1/chat/completions" : rawBase + "/v1/chat/completions" }
        if !key.isEmpty { headers["Authorization"] = "Bearer \(key)" }
        let dataURL = "data:\(mime);base64,\(base64)"
        let body: [String: Any] = [
            "model": model,
            "messages": buildCaptionMessages(imageDataURL: dataURL, locale: locale),
            "max_tokens": 300,
            "temperature": 0.3
        ]
        return CaptionRequest(url: endpoint, headers: headers, body: body)
    }

    /// B7：按协议解析 caption 响应文本。
    static func parseCaptionResponse(protocolName: String, data: Data) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        let family = cleanProtocolFamily(protocolName)
        if family == "anthropic" {
            if let content = obj["content"] as? [[String: Any]] {
                return content.compactMap { $0["text"] as? String }.joined(separator: "\n")
            }
            return ""
        }
        if family == "gemini" {
            if let candidates = obj["candidates"] as? [[String: Any]],
               let content = candidates.first?["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]] {
                return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
            }
            return ""
        }
        if let choices = obj["choices"] as? [[String: Any]], let message = choices.first?["message"] as? [String: Any] {
            if let s = message["content"] as? String { return s }
            if let parts = message["content"] as? [[String: Any]] {
                return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
            }
        }
        return ""
    }

    static func cleanCaption(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "画面描述：", with: "")
            .replacingOccurrences(of: "Caption:", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(t.prefix(120))
    }
}

// MARK: - B6 有声书分页

struct AudiobookPage: Equatable {
    let index: Int
    let text: String
    let sourceMessageIds: [String]
}

enum AudiobookEngine {
    /// 把消息按段落/长度切页，默认每页不超过 maxChars 个字符，避免一屏过长导致自动翻页过慢。
    static func paginate(messages: [ChatMessage], pageCharLimit: Int = 520) -> [AudiobookPage] {
        var pages: [AudiobookPage] = []
        var cur = ""
        var ids: [String] = []
        func flush() {
            let trimmed = cur.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                pages.append(AudiobookPage(index: pages.count, text: trimmed, sourceMessageIds: ids))
            }
            cur = ""
            ids = []
        }
        for m in messages where !m.excludeFromContext && (m.role == "user" || m.role == "assistant") {
            let content = MessageTextSanitizer.displayText(m.content).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            let speaker = m.speakerName.isEmpty ? (m.role == "user" ? "你" : "旁白") : m.speakerName
            let paragraphs = content.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            for p in paragraphs {
                let line = (m.role == "assistant" && !m.speakerName.isEmpty ? "【\(speaker)】" : "") + p
                if cur.count + line.count + 1 > pageCharLimit, !cur.isEmpty { flush() }
                if line.count > pageCharLimit {
                    // 超长段落按句末标点切分
                    var chunk = ""
                    for ch in line {
                        chunk.append(ch)
                        if "。！？!?；;\n".contains(ch) && chunk.count >= pageCharLimit * 2 / 3 {
                            if cur.count + chunk.count > pageCharLimit, !cur.isEmpty { flush() }
                            cur += chunk
                            if cur.count >= pageCharLimit { flush() }
                            chunk = ""
                        }
                    }
                    if !chunk.isEmpty {
                        if cur.count + chunk.count > pageCharLimit, !cur.isEmpty { flush() }
                        cur += chunk
                    }
                } else {
                    cur += (cur.isEmpty ? "" : "\n") + line
                }
                if !ids.contains(m.id) { ids.append(m.id) }
            }
            if cur.count >= pageCharLimit { flush() }
        }
        flush()
        if pages.isEmpty { pages.append(AudiobookPage(index: 0, text: "", sourceMessageIds: [])) }
        return pages
    }
}

// MARK: - B12 性能观测

struct PerfRecord: Identifiable, Equatable {
    let id: String
    let at: String
    let model: String
    let durationMs: Int
    let firstTokenMs: Int
    let promptTokens: Int
    let outputChars: Int
    let cacheHitRatio: Double
    let streaming: Bool

    func toDict() -> [String: Any] {
        [
            "id": id, "at": at, "model": model, "durationMs": durationMs, "firstTokenMs": firstTokenMs,
            "promptTokens": promptTokens, "outputChars": outputChars, "cacheHitRatio": cacheHitRatio, "streaming": streaming
        ]
    }

    static func parseList(_ raw: Any?) -> [PerfRecord] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        return arr.compactMap { d in
            let id = JSONField.string(d["id"])
            guard !id.isEmpty else { return nil }
            return PerfRecord(
                id: id,
                at: JSONField.string(d["at"]),
                model: JSONField.string(d["model"]),
                durationMs: JSONField.int(d["durationMs"], default: 0),
                firstTokenMs: JSONField.int(d["firstTokenMs"], default: 0),
                promptTokens: JSONField.int(d["promptTokens"], default: 0),
                outputChars: JSONField.int(d["outputChars"], default: 0),
                cacheHitRatio: JSONField.double(d["cacheHitRatio"], default: 0),
                streaming: JSONField.bool(d["streaming"], default: false)
            )
        }
    }
}

/// App 启动时间基准（用于性能面板展示真实启动耗时）。
enum AppLaunchClock {
    static let startedAt: TimeInterval = ProcessInfo.processInfo.systemUptime
}

enum PerformanceMetrics {
    static func cachePrefixRatio(previous: [ChatTurnMessage], current: [ChatTurnMessage]) -> Double {
        guard !previous.isEmpty, !current.isEmpty else { return 0 }
        let totalChars = current.reduce(0) { $0 + $1.content.count } + current.count * 4
        guard totalChars > 0 else { return 0 }
        var matched = 0
        for (a, b) in zip(previous, current) {
            if a.role == b.role && a.content == b.content { matched += b.content.count + 4 } else { break }
        }
        return min(1.0, Double(matched) / Double(totalChars))
    }

    static func residentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size) / 1024.0 / 1024.0
    }

    static func summary(_ records: [PerfRecord]) -> (count: Int, avgFirstTokenMs: Int, avgDurationMs: Int, avgCacheHit: Double) {
        guard !records.isEmpty else { return (0, 0, 0, 0) }
        let n = Double(records.count)
        let ft = records.reduce(0) { $0 + $1.firstTokenMs } / records.count
        let dur = records.reduce(0) { $0 + $1.durationMs } / records.count
        let hit = records.reduce(0.0) { $0 + $1.cacheHitRatio } / n
        return (records.count, ft, dur, hit)
    }
}
