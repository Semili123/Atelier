import Foundation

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
        if let idx = pool.firstIndex(of: current) {
            // 优先按顺序找下一位有权重的成员
            for step in 1...pool.count {
                let cand = pool[(idx + step) % pool.count]
                if (weights[cand] ?? 100) > 0 { return cand }
            }
        }
        let total = pool.reduce(0) { $0 + max(1, weights[$1] ?? 100) }
        guard total > 0 else { return pool[0] }
        let r = abs(seed &* 31 + 17) % total
        var acc = 0
        for c in pool {
            acc += max(1, weights[c] ?? 100)
            if r < acc { return c }
        }
        return pool.last ?? 0
    }

    static func orderedMembers(_ group: GroupInfo, memberIds: [String]) -> [String] {
        let valid = Set(memberIds)
        let ordered = group.replyOrder.filter { valid.contains($0) }
        let rest = memberIds.filter { !ordered.contains($0) }
        return ordered + rest
    }

    static func autoChainCount(_ group: GroupInfo) -> Int {
        group.autoChain ? max(0, min(8, group.autoChainReplies)) : 0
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
            if m.excludeFromContext { d["extra"] = ["atelier_exclude_from_context": true] }
            if !m.translation.isEmpty { d["extra"] = ["atelier_translation": m.translation] }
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
            return STMessage(
                isUser: isUser,
                isSystem: isSystem,
                name: JSONField.string(d["name"]),
                mes: mes,
                swipes: swipes,
                swipeId: swipeId,
                sendDate: JSONField.string(d["send_date"], default: isoNowString())
            )
        }
    }

    static func makeSession(from messages: [STMessage], charId: String, title: String, id: String = "session-\(UUID().uuidString.lowercased().prefix(8))", now: String = isoNowString()) -> SessionItem {
        let created = messages.first?.sendDate ?? now
        let chats: [ChatMessage] = messages.enumerated().map { idx, m in
            let role = m.isUser ? "user" : (m.isSystem ? "system" : "assistant")
            let ex = m.swipes.count > 1
            return ChatMessage(
                id: "st-msg-\(idx)-\(UUID().uuidString.lowercased().prefix(6))",
                role: role,
                content: m.mes,
                createdAt: m.sendDate.isEmpty ? now : m.sendDate,
                excludeFromContext: m.isSystem && !m.isUser,
                alternatives: ex ? m.swipes : [],
                alternativeIndex: ex ? m.swipeId : 0,
                speakerName: (!m.isUser && !m.name.isEmpty) ? m.name : ""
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
            // 自动替换工作流里的提示词占位与尺寸
            let replaced = replacePlaceholders(in: workflow, values: ["{{prompt}}": prompt, "{{negative}}": negative, "{{width}}": parts[0], "{{height}}": parts[1]])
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

    static func generate(_ cfg: ImageProviderConfig, prompt: String, negative: String) async throws -> GalleryGeneratedImage {
        if cfg.kind == .openai {
            let provider = ProviderConfig(id: "img", name: "生图", protocolName: "openai", baseURL: cfg.endpoint, models: [cfg.model])
            return try await GalleryEngine.generate(provider: provider, model: cfg.model, apiKey: cfg.apiKey, prompt: prompt, size: cfg.size, quality: cfg.quality)
        }
        let req = try buildRequest(cfg, prompt: prompt, negative: negative)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw GalleryEngineError.server("生图接口没有返回 HTTP 响应") }
        guard (200..<300).contains(http.statusCode) else {
            throw GalleryEngineError.http(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        if let directMime = try? sniffDirectImage(data) { return GalleryGeneratedImage(data: data, mimeType: directMime) }
        guard let parsed = parseResponse(cfg.kind, data: data, baseURL: cfg.endpoint), parsed.b64 != nil || parsed.url != nil else {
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
