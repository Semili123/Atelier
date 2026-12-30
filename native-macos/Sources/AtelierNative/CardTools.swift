import AppKit
import Foundation
import UniformTypeIdentifiers

enum CardImportPanel {
    /// PNG / JSON 角色卡以及 .charx 角色包
    static var contentTypes: [UTType] {
        var types: [UTType] = [.png, .json]
        if let charx = UTType(filenameExtension: "charx") { types.append(charx) }
        return types
    }
}

struct CardAuditIssue: Identifiable, Hashable {
    let id = UUID()
    let severity: String // 严重 / 警告 / 建议
    let field: String
    let message: String
}

struct CardPatchOp: Identifiable, Hashable {
    let id = UUID()
    let op: String // replace / append
    let field: String
    let value: String
}

enum CardToolsError: LocalizedError {
    case invalidFile(String)
    case noCard(String)
    case exportFailed(String)
    case patchParse(String)
    var errorDescription: String? {
        switch self {
        case .invalidFile(let s), .noCard(let s), .exportFailed(let s), .patchParse(let s): return s
        }
    }
}

enum CardTools {
    // MARK: - 解析角色卡字典（兼容 V1/V2）

    static func parseCardDict(_ raw: [String: Any], fallbackId: String) -> CharacterCard? {
        let data = (raw["data"] as? [String: Any]) ?? raw
        let inner = (data["data"] as? [String: Any]) ?? data
        func pick(_ keys: [String]) -> String {
            for k in keys {
                let v = JSONField.string(inner[k])
                if !v.isEmpty { return v }
                let v2 = JSONField.string(data[k])
                if !v2.isEmpty { return v2 }
            }
            return ""
        }
        func pickList(_ keys: [String]) -> [String] {
            for k in keys {
                if let arr = inner[k] as? [Any] { return arr.map { JSONField.string($0) }.filter { !$0.isEmpty } }
                if let arr = data[k] as? [Any] { return arr.map { JSONField.string($0) }.filter { !$0.isEmpty } }
            }
            return []
        }
        let name = pick(["name"])
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let ext = JSONField.dict(inner["extensions"])
        let dshTavernJSON = CardTools.dshTavernJSONString(ext["dsh_tavern"])
        let tavernHelperJSON = CardTools.dshTavernJSONString(ext["tavern_helper"])
        let depth = JSONField.dict(ext["depth_prompt"])
        let book = JSONField.dict(inner["character_book"])
        let entriesRaw = book["entries"]
        let id = fallbackId
        let lore = ShardParsing.parseLoreEntries(from: entriesRaw, prefix: id)
        let tags = pickList(["tags"])
        let alt = pickList(["alternate_greetings", "alternateGreetings"])
        let example = pick(["mes_example", "example_dialogues", "exampleDialogues"])
        return CharacterCard(
            id: id,
            name: name,
            description: pick(["description"]),
            personality: pick(["personality"]),
            scenario: pick(["scenario"]),
            firstMessage: pick(["first_mes", "firstMessage", "first_message"]),
            alternateGreetings: alt,
            tags: tags,
            avatarURL: nil,
            portraitURL: nil,
            loreEntries: lore,
            creatorNotes: pick(["creator_notes", "creatorNotes"]),
            systemPrompt: pick(["system_prompt", "systemPrompt"]),
            postHistoryInstructions: pick(["post_history_instructions", "postHistoryInstructions"]),
            exampleDialogues: example,
            depthPrompt: JSONField.string(depth["prompt"]),
            depthPromptDepth: JSONField.int(depth["depth"], default: 4),
            depthPromptRole: JSONField.int(depth["role"], default: 0),
            characterVersion: pick(["character_version", "characterVersion"]),
            sourceCharacterBookName: JSONField.string(book["name"]),
            regexScripts: RegexRuleCodec.parseRules(ext["regex_scripts"], idPrefix: "card-\(id)-regex"),
            externalDshTavernJSON: dshTavernJSON,
            externalTavernHelperJSON: tavernHelperJSON,
            externalCreator: pick(["creator"]),
            externalExtensionsJSON: CardTools.dshTavernJSONString(ext)
        )
    }

    /// 把 extensions.dsh_tavern 对象稳定序列化为 JSON 字符串；为空或非法时返回空串。
    static func dshTavernJSONString(_ raw: Any?) -> String {
        guard let d = raw as? [String: Any], !d.isEmpty, JSONSerialization.isValidJSONObject(d),
              let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { return "" }
        return s
    }

    // MARK: - PNG tEXt/iTXt 读取

    static func parsePNGCard(_ data: Data) throws -> CharacterCard {
        let bytes = [UInt8](data)
        let sig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard bytes.count > 8, Array(bytes.prefix(8)) == sig else {
            throw CardToolsError.invalidFile("不是有效的 PNG 文件。")
        }
        var pos = 8
        var candidates: [(String, Data)] = []
        while pos + 12 <= bytes.count {
            let length = Int(readUInt32(bytes, pos))
            pos += 4
            guard pos + 4 + length + 4 <= bytes.count else { break }
            let type = String(bytes: bytes[pos..<pos+4], encoding: .ascii) ?? ""
            let chunkData = Data(bytes[pos+4..<pos+4+length])
            pos += 4 + length + 4 // skip data + crc
            if type == "tEXt" || type == "iTXt" {
                if let text = extractTextChunk(chunkData, isITXt: type == "iTXt"), let json = decodeCardJSONText(text) {
                    candidates.append((type, json))
                }
            }
            if type == "IEND" { break }
        }
        // 优先 ccv3，其次 chara；解析 V2/V1 JSON。
        var best: (score: Int, dict: [String: Any])?
        for (_, json) in candidates {
            let obj = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any]
            let dict = (obj?["data"] as? [String: Any]) ?? obj
            guard let dict else { continue }
            let spec = (obj?["spec"] as? String) ?? (dict["spec"] as? String) ?? ""
            let score = spec.contains("3") ? 3 : (spec.contains("2") ? 2 : 1)
            if best == nil || score > best!.score { best = (score, obj ?? dict) }
        }
        guard let chosen = best?.dict else {
            throw CardToolsError.noCard("PNG 中没有找到 chara / ccv3 角色卡数据块。")
        }
        let id = "char-\(UUID().uuidString.lowercased().prefix(8))"
        guard let card = parseCardDict(chosen, fallbackId: id) else {
            throw CardToolsError.noCard("PNG 内角色卡字段缺失（没有 name）。")
        }
        return card
    }

    private static func decodeCardJSONText(_ text: String) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), let d = trimmed.data(using: .utf8) { return d }
        let cleaned = trimmed.components(separatedBy: .whitespacesAndNewlines).joined()
        if let d = Data(base64Encoded: cleaned, options: [.ignoreUnknownCharacters]) {
            if (try? JSONSerialization.jsonObject(with: d)) != nil { return d }
        }
        return nil
    }

    private static func extractTextChunk(_ data: Data, isITXt: Bool) -> String? {
        let bytes = [UInt8](data)
        guard let nul = bytes.firstIndex(of: 0) else { return nil }
        let keyword = String(bytes: bytes.prefix(nul), encoding: .isoLatin1) ?? ""
        guard keyword == "chara" || keyword == "ccv3" else { return nil }
        if !isITXt {
            return String(data: Data(bytes[(nul + 1)...]), encoding: .utf8)
        }
        // iTXt: keyword\0 compressionFlag(1) compressionMethod(1) language\0 translated\0 text
        var p = nul + 1
        guard p + 2 <= bytes.count else { return nil }
        let compressed = bytes[p] == 1
        p += 2
        guard let langEnd = bytes[p...].firstIndex(of: 0) else { return nil }
        p = langEnd + 1
        guard let transEnd = bytes[p...].firstIndex(of: 0) else { return nil }
        p = transEnd + 1
        guard p <= bytes.count else { return nil }
        if compressed { return nil }
        return String(data: Data(bytes[p...]), encoding: .utf8)
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16) | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    // MARK: - 导出 JSON / PNG

    static func exportDict(for card: CharacterCard) -> [String: Any] {
        let data: [String: Any] = [
            "name": card.name,
            "description": card.description,
            "personality": card.personality,
            "scenario": card.scenario,
            "first_mes": card.firstMessage,
            "mes_example": card.exampleDialogues,
            "creator_notes": card.creatorNotes,
            "system_prompt": card.systemPrompt,
            "post_history_instructions": card.postHistoryInstructions,
            "alternate_greetings": card.alternateGreetings,
            "character_book": ["name": card.sourceCharacterBookName.isEmpty ? "\(card.name) 世界书" : card.sourceCharacterBookName, "entries": card.loreEntries.enumerated().map { idx, e in ShardParsing.loreDictForCard(e, index: idx) }],
            "tags": card.tags,
            "creator": card.externalCreator.isEmpty ? "灯下 Fablewick" : card.externalCreator,
            "character_version": card.characterVersion,
            "extensions": {
                var ext: [String: Any] = {
                    if let data = card.externalExtensionsJSON.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return obj }
                    return [:]
                }()
                ext["depth_prompt"] = ["prompt": card.depthPrompt, "depth": card.depthPromptDepth, "role": card.depthPromptRole]
                if !card.regexScripts.isEmpty {
                    ext["regex_scripts"] = RegexRuleCodec.exportSTArray(card.regexScripts)
                } else {
                    ext.removeValue(forKey: "regex_scripts")
                }
                if let d = card.externalDshTavernJSON.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any], !obj.isEmpty {
                    ext["dsh_tavern"] = obj
                } else {
                    ext.removeValue(forKey: "dsh_tavern")
                }
                if let d = card.externalTavernHelperJSON.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any], !obj.isEmpty {
                    ext["tavern_helper"] = obj
                } else {
                    ext.removeValue(forKey: "tavern_helper")
                }
                return ext
            }()
        ]
        return ["spec": "chara_card_v2", "spec_version": "2.0", "data": data]
    }

    /// P0-08：单独生成 Character Card V3 包装（ccv3 块），避免把 v2 spec 塞进 ccv3。
    static func exportV3Dict(for card: CharacterCard) -> [String: Any] {
        let v2 = exportDict(for: card)
        return ["spec": "chara_card_v3", "spec_version": "3.0", "data": v2["data"] ?? [:]]
    }

    static func exportJSONData(for card: CharacterCard) -> Data? {
        try? JSONSerialization.data(withJSONObject: exportDict(for: card), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    static func exportV3JSONData(for card: CharacterCard) -> Data? {
        try? JSONSerialization.data(withJSONObject: exportV3Dict(for: card), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    static let transparentPNG1x1: Data = {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32) else { return Data() }
        rep.size = NSSize(width: 1, height: 1)
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }()

    static func exportPNGData(for card: CharacterCard) -> Data? {
        var base = transparentPNG1x1
        if let url = card.avatarURL, let raw = try? Data(contentsOf: url), raw.count > 8, Data(raw.prefix(8)) == Data(base.prefix(8)) {
            base = raw
        }
        guard let json = exportJSONData(for: card), let v3json = exportV3JSONData(for: card) else { return nil }
        // P0-08：同时写入 chara（V2 兼容）与 ccv3（真正 V3 包装）两个数据块。
        let withChara = embedTextChunk(into: base, keyword: "chara", text: json.base64EncodedString())
        return embedTextChunk(into: withChara, keyword: "ccv3", text: v3json.base64EncodedString())
    }

    static func embedTextChunk(into png: Data, keyword: String, text: String) -> Data {
        let bytes = [UInt8](png)
        guard bytes.count > 8 else { return png }
        var out = Data(bytes.prefix(8))
        var pos = 8
        var inserted = false
        while pos + 12 <= bytes.count {
            let length = Int(readUInt32(bytes, pos))
            guard pos + 12 + length <= bytes.count else { break }
            let typeBytes = Array(bytes[pos+4..<pos+8])
            let type = String(bytes: typeBytes, encoding: .ascii) ?? ""
            let chunkEnd = pos + 12 + length
            if type == "IEND" {
                if !inserted {
                    let chunk = makeChunk(type: "tEXt", data: Data((keyword + "\0" + text).utf8))
                    out.append(chunk)
                    inserted = true
                }
                out.append(contentsOf: bytes[pos..<chunkEnd])
                // 保留 IEND 之后任何数据
                if chunkEnd < bytes.count { out.append(contentsOf: bytes[chunkEnd...]) }
                return out
            }
            // P0-08：只跳过与本次写入同关键字的旧块，保留另一个数据块（chara / ccv3）。
            var skip = false
            if type == "tEXt" || type == "iTXt" {
                let data = [UInt8](bytes[pos+8..<pos+8+length])
                if let nul = data.firstIndex(of: 0) {
                    let kw = String(bytes: data.prefix(nul), encoding: .isoLatin1) ?? ""
                    if kw == keyword { skip = true }
                }
            }
            if !skip { out.append(contentsOf: bytes[pos..<chunkEnd]) }
            pos = chunkEnd
        }
        return out
    }

    private static func makeChunk(type: String, data: Data) -> Data {
        var out = Data()
        var len = UInt32(data.count).bigEndian
        out.append(Data(bytes: &len, count: 4))
        let typeData = type.data(using: .ascii) ?? Data()
        out.append(typeData)
        out.append(data)
        var crcInput = Data(typeData)
        crcInput.append(data)
        var crc = crc32([UInt8](crcInput)).bigEndian
        out.append(Data(bytes: &crc, count: 4))
        return out
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
            table[i] = c
        }
        var crc: UInt32 = 0xFFFFFFFF
        for b in bytes { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }

    // MARK: - 体检与 AI 改卡

    static func audit(_ card: CharacterCard) -> [CardAuditIssue] {
        var issues: [CardAuditIssue] = []
        func add(_ sev: String, _ field: String, _ msg: String) { issues.append(CardAuditIssue(severity: sev, field: field, message: msg)) }
        if card.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { add("严重", "description", "缺少角色描述。") }
        if card.personality.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { add("建议", "personality", "未填写性格，模型可能难以保持口吻。") }
        if card.scenario.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { add("建议", "scenario", "未填写场景背景。") }
        if card.firstMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && card.alternateGreetings.isEmpty { add("警告", "firstMessage", "没有任何开场白。") }
        let greetings = card.allGreetings
        let normalized = greetings.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if Set(normalized).count != normalized.count { add("警告", "alternateGreetings", "存在完全相同的开场白。") }
        if card.alternateGreetings.count > 12 { add("建议", "alternateGreetings", "备选开场白超过 12 条，可精简。") }
        if card.systemPrompt.count > 4000 { add("警告", "systemPrompt", "角色卡系统提示词超过 4000 字，会挤占上下文。") }
        if card.description.count > 12000 { add("建议", "description", "角色描述超过 12000 字，建议拆分到世界书。") }
        if card.exampleDialogues.count > 8000 { add("建议", "exampleDialogues", "示例对话超过 8000 字。") }
        if !card.depthPrompt.isEmpty && (card.depthPromptDepth < 0 || card.depthPromptDepth > 50) { add("警告", "depthPrompt", "深度提示插入深度超出 0–50 范围。") }
        if card.depthPrompt.isEmpty && (card.depthPromptDepth != 4 || card.depthPromptRole != 0) { add("建议", "depthPrompt", "设置了深度提示深度/角色但没有提示词内容。") }
        for e in card.loreEntries {
            if !e.constant && e.keys.isEmpty { add("警告", "世界书：\(e.title)", "未设置关键词且不是常驻条目，永远不会触发。") }
            if e.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { add("警告", "世界书：\(e.title)", "条目内容为空。") }
            if e.probability < 10 && e.probability < 100 { add("建议", "世界书：\(e.title)", "触发概率仅 \(e.probability)%。") }
            if e.position == 4 && e.depth < 0 { add("警告", "世界书：\(e.title)", "深度插入深度为负。") }
            if e.wholeWord && e.keys.contains(where: { containsCJK($0) }) { add("建议", "世界书：\(e.title)", "中文关键词启用整词匹配可能无法命中。") }
        }
        let allText = [card.description, card.personality, card.scenario, card.systemPrompt, card.postHistoryInstructions, card.firstMessage].joined(separator: "\n") + card.alternateGreetings.joined(separator: "\n")
        if allText.contains("{{char}}") && card.name.isEmpty { add("信息", "name", "角色名为空但提示词引用了 {{char}}。") }
        if card.alternateGreetings.contains(where: { $0.contains("<UpdateVariable>") || $0.contains("<JSONPatch>") }) { add("信息", "alternateGreetings", "备选开场白含控制标签，原生版显示与提示词会自动清理。") }
        return issues
    }

    private static func containsCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
    }

    static func patchPrompt(for card: CharacterCard, instruction: String) -> [ChatTurnMessage] {
        let summary: [String: Any] = [
            "name": card.name, "description": card.description, "personality": card.personality,
            "scenario": card.scenario, "firstMessage": card.firstMessage,
            "alternateGreetings": card.alternateGreetings, "exampleDialogues": card.exampleDialogues,
            "systemPrompt": card.systemPrompt, "postHistoryInstructions": card.postHistoryInstructions,
            "depthPrompt": card.depthPrompt, "tags": card.tags
        ]
        let json: String
        if let d = try? JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]), let s = String(data: d, encoding: .utf8) { json = s } else { json = "{}" }
        let sys = "你是 SillyTavern 角色卡编辑助手。根据用户指令修改角色卡。只输出 JSON 数组，不要 markdown 代码块或解释。每个元素格式：{\"op\":\"replace\"或\"append\",\"field\":\"字段名\",\"value\":\"新的字符串内容\"}。允许字段：name, description, personality, scenario, firstMessage, exampleDialogues, systemPrompt, postHistoryInstructions, depthPrompt, tags, alternateGreetings。append 表示在原文末尾追加。不要修改未涉及的字段。"
        let user = "当前角色卡：\n\(json)\n\n修改指令：\n\(instruction)"
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    static func parsePatchOps(_ raw: String) -> [CardPatchOp] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"), start < end { text = String(text[start...end]) }
        guard let data = text.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let allowed: Set<String> = ["name","description","personality","scenario","firstMessage","exampleDialogues","systemPrompt","postHistoryInstructions","depthPrompt","tags","alternateGreetings"]
        var out: [CardPatchOp] = []
        for item in arr {
            let field = JSONField.string(item["field"])
            guard allowed.contains(field) else { continue }
            let op = JSONField.string(item["op"], default: "replace").lowercased() == "append" ? "append" : "replace"
            let value: String
            if let arrVal = item["value"] as? [Any] { value = arrVal.map { JSONField.string($0) }.joined(separator: "\n") }
            else { value = JSONField.string(item["value"]) }
            guard !value.isEmpty || op == "replace" else { continue }
            out.append(CardPatchOp(op: op, field: field, value: value))
        }
        return out
    }

    static func applyPatch(_ ops: [CardPatchOp], to original: CharacterCard) -> CharacterCard {
        var name = original.name, desc = original.description, pers = original.personality, scen = original.scenario
        var first = original.firstMessage, alt = original.alternateGreetings, ex = original.exampleDialogues
        var sys = original.systemPrompt, phi = original.postHistoryInstructions, depth = original.depthPrompt
        var tags = original.tags
        func merge(_ old: String, _ op: CardPatchOp) -> String {
            if op.op == "append" { return old.isEmpty ? op.value : old + (old.hasSuffix("\n") ? "" : "\n") + op.value }
            return op.value
        }
        for op in ops {
            switch op.field {
            case "name": name = op.op == "append" ? name + op.value : op.value
            case "description": desc = merge(desc, op)
            case "personality": pers = merge(pers, op)
            case "scenario": scen = merge(scen, op)
            case "firstMessage": first = merge(first, op)
            case "exampleDialogues": ex = merge(ex, op)
            case "systemPrompt": sys = merge(sys, op)
            case "postHistoryInstructions": phi = merge(phi, op)
            case "depthPrompt": depth = merge(depth, op)
            case "tags": tags = op.value.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" }).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            case "alternateGreetings":
                let items = op.op == "append" ? alt + op.value.components(separatedBy: "\n---\n") : op.value.components(separatedBy: "\n---\n")
                alt = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            default: break
            }
        }
        return CharacterCard(id: original.id, name: name, description: desc, personality: pers, scenario: scen, firstMessage: first, alternateGreetings: alt, tags: tags, avatarURL: original.avatarURL, portraitURL: original.portraitURL, loreEntries: original.loreEntries, creatorNotes: original.creatorNotes, systemPrompt: sys, postHistoryInstructions: phi, exampleDialogues: ex, depthPrompt: depth, depthPromptDepth: original.depthPromptDepth, depthPromptRole: original.depthPromptRole, characterVersion: original.characterVersion, sourceCharacterBookName: original.sourceCharacterBookName, regexScripts: original.regexScripts, externalDshTavernJSON: original.externalDshTavernJSON, externalTavernHelperJSON: original.externalTavernHelperJSON, externalCreator: original.externalCreator, externalExtensionsJSON: original.externalExtensionsJSON)
    }
}

extension ShardParsing {
    /// P0-08：按 SillyTavern Character Card V2 Character Book Entry 标准导出，完整字段写入 extensions。
    static func loreDictForCard(_ e: LoreEntry, index: Int = 0) -> [String: Any] {
        var ext: [String: Any] = [
            "position": e.position,
            "exclude_recursion": e.excludeRecursion,
            "prevent_recursion": e.preventRecursion,
            "delay_until_recursion": e.delayUntilRecursion,
            "depth": e.depth,
            "role": e.role,
            "selectiveLogic": e.selectiveLogic,
            "probability": e.probability,
            "useProbability": e.useProbability,
            "group": e.group,
            "group_override": e.groupOverride,
            "group_weight": e.groupWeight,
            "use_group_scoring": e.useGroupScoring,
            "group_scoring": e.groupScoring,
            "sticky": e.sticky,
            "cooldown": e.cooldown,
            "delay": e.delay,
            "case_sensitive": e.caseSensitive,
            "match_whole_words": e.wholeWord,
            "triggers": e.triggers,
            "vectorized": e.vectorized,
            "automation_id": e.automationId,
            "order": e.order
        ]
        if e.groupScoring.isEmpty { ext.removeValue(forKey: "group_scoring") }
        if e.automationId.isEmpty { ext.removeValue(forKey: "automation_id") }
        return [
            "id": index,
            "keys": e.keys,
            "secondary_keys": e.secondaryKeys,
            "comment": e.title,
            "content": e.content,
            "constant": e.constant,
            "selective": !e.secondaryKeys.isEmpty,
            "insertion_order": e.order,
            "enabled": e.enabled,
            "position": e.position == 0 ? "before_char" : "after_char",
            "use_regex": true,
            "extensions": ext
        ]
    }
}

extension Store {
    @discardableResult
    func importCharacterCard(from url: URL) -> CharacterCard? {
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 32 * 1024 * 1024 else {
                throw CardToolsError.invalidFile("角色卡文件不能超过 32 MB。")
            }
            let ext = url.pathExtension.lowercased()
            let img = NSImage(contentsOf: url)
            _ = img
            var card: CharacterCard
            var charxAvatarData: Data?
            var charxPortraitData: Data?
            if ext == "png" {
                card = try CardTools.parsePNGCard(data)
            } else if ext == "json" {
                guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw CardToolsError.invalidFile("JSON 不是对象格式。")
                }
                let sourceId = "char-\(UUID().uuidString.lowercased().prefix(8))"
                guard let parsed = CardTools.parseCardDict(obj, fallbackId: sourceId) else {
                    throw CardToolsError.noCard("JSON 中缺少角色卡字段（name）。")
                }
                card = parsed
            } else if ext == "charx" {
                let pkg = try CharxArchive.extract(data)
                let sourceId = "char-\(UUID().uuidString.lowercased().prefix(8))"
                guard let parsed = CardTools.parseCardDict(pkg.cardJson, fallbackId: sourceId) else {
                    throw CardToolsError.noCard(".charx 的 card.json 中缺少角色卡字段（name）。")
                }
                card = parsed
                let picked = CharxArchive.pickAvatarAndPortrait(package: pkg)
                charxAvatarData = picked.avatar?.data
                charxPortraitData = picked.portrait?.data
            } else {
                throw CardToolsError.invalidFile("仅支持 PNG / JSON / .charx 角色卡文件。")
            }
            var finalId = card.id
            if characters.contains(where: { $0.id == finalId }) {
                finalId = "char-\(UUID().uuidString.lowercased().prefix(8))"
            }
            // 把封面/头像保存到 media/，便于原生界面展示与再次导出。
            var avatarURL: URL? = card.avatarURL
            var portraitURL: URL? = card.portraitURL
            let mediaDir = dataDirectory.appendingPathComponent("media")
            try? FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
            if ext == "png" {
                let filename = "card-\(finalId).png"
                let target = mediaDir.appendingPathComponent(filename)
                if (try? data.write(to: target, options: .atomic)) != nil {
                    avatarURL = target
                    portraitURL = nil
                }
            }
            if ext == "charx" {
                if let avatarData = charxAvatarData, let saved = saveCardImageAsset(avatarData, baseName: "card-\(finalId)", mediaDir: mediaDir) {
                    avatarURL = saved
                }
                if let portraitData = charxPortraitData, let saved = saveCardImageAsset(portraitData, baseName: "portrait-\(finalId)", mediaDir: mediaDir) {
                    portraitURL = saved
                }
            }
            if finalId != card.id || avatarURL != card.avatarURL || portraitURL != card.portraitURL {
                card = CharacterCard(id: finalId, name: card.name, description: card.description, personality: card.personality, scenario: card.scenario, firstMessage: card.firstMessage, alternateGreetings: card.alternateGreetings, tags: card.tags, avatarURL: avatarURL, portraitURL: portraitURL, loreEntries: card.loreEntries, creatorNotes: card.creatorNotes, systemPrompt: card.systemPrompt, postHistoryInstructions: card.postHistoryInstructions, exampleDialogues: card.exampleDialogues, depthPrompt: card.depthPrompt, depthPromptDepth: card.depthPromptDepth, depthPromptRole: card.depthPromptRole, characterVersion: card.characterVersion, sourceCharacterBookName: card.sourceCharacterBookName, regexScripts: card.regexScripts, externalDshTavernJSON: card.externalDshTavernJSON, externalTavernHelperJSON: card.externalTavernHelperJSON, externalCreator: card.externalCreator, externalExtensionsJSON: card.externalExtensionsJSON)
            }
            guard saveCharacterCard(card) else { return nil }
            reloadKeepingSelection(nil)
            let importedScripts = importTavernHelperScriptsFromCard(card)
            if let saved = characters.first(where: { $0.id == finalId }) {
                openCardDetail(saved)
                if importedScripts > 0 {
                    statusBanner = "已导入人物卡「\(saved.name)」：\(saved.allGreetings.count) 条开场白、\(saved.loreEntries.count) 条世界书，以及 \(importedScripts) 个酒馆助手脚本（设置 → 扩展 → 酒馆扩展）。"
                } else {
                    statusBanner = "已导入人物卡「\(saved.name)」：\(saved.allGreetings.count) 条开场白、\(saved.loreEntries.count) 条世界书。"
                }
                return saved
            }
            return nil
        } catch {
            statusBanner = "导入人物卡失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// 将 charx 内嵌头像/立绘写入 media/：PNG/JPEG 原样保存，其余格式用 NSImage 转为 PNG。
private func saveCardImageAsset(_ data: Data, baseName: String, mediaDir: URL) -> URL? {
        let isPNG = data.count >= 8 && Array(data.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let isJPEG = data.count >= 3 && Array(data.prefix(3)) == [0xFF, 0xD8, 0xFF]
        if isPNG || isJPEG {
            let target = mediaDir.appendingPathComponent("\(baseName).\(isPNG ? "png" : "jpg")")
            if (try? data.write(to: target, options: .atomic)) != nil { return target }
            return nil
        }
        guard let image = NSImage(data: data),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let target = mediaDir.appendingPathComponent("\(baseName).png")
        guard (try? png.write(to: target, options: .atomic)) != nil else { return nil }
        return target
    }

    func exportCardJSONToFile(_ card: CharacterCard, to url: URL) -> Bool {
        guard let data = CardTools.exportJSONData(for: card) else { statusBanner = "导出角色卡失败。"; return false }
        do {
            try data.write(to: url, options: .atomic)
            statusBanner = "已导出 JSON 人物卡：\(url.lastPathComponent)"
            return true
        } catch { statusBanner = "导出失败：\(error.localizedDescription)"; return false }
    }

    func exportCardPNGToFile(_ card: CharacterCard, to url: URL) -> Bool {
        guard let data = CardTools.exportPNGData(for: card) else { statusBanner = "导出 PNG 角色卡失败。"; return false }
        do {
            try data.write(to: url, options: .atomic)
            statusBanner = "已导出 PNG 人物卡（内嵌 chara + ccv3 元数据）：\(url.lastPathComponent)"
            return true
        } catch { statusBanner = "导出失败：\(error.localizedDescription)"; return false }
    }

    func requestCardPatch(for card: CharacterCard, instruction: String) async -> Result<[CardPatchOp], Error> {
        let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(CardToolsError.patchParse("请先输入改卡指令。")) }
        guard let config = memoryModelConfig(maxTokens: 1600, temperature: 0.3) else {
            return .failure(CardToolsError.patchParse(memoryNotice ?? "没有可用模型。"))
        }
        do {
            let raw = try await ChatEngine.complete(config: config, messages: CardTools.patchPrompt(for: card, instruction: trimmed))
            let ops = CardTools.parsePatchOps(raw)
            if ops.isEmpty { return .failure(CardToolsError.patchParse("模型没有返回可应用的改卡操作（白名单字段）。")) }
            return .success(ops)
        } catch { return .failure(error) }
    }
}
