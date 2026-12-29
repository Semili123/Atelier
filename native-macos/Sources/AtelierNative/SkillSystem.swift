import Foundation

// MARK: - Skill 导入（SKILL.md / Skill 文件夹压缩包）与 frontmatter 解析

enum SkillImportError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case .invalid(let m): return m }
    }
}

enum SkillImporter {
    struct ParsedSkill {
        var name: String
        var description: String
        var purpose: String
        var modelInvocable: Bool
        var userInvocable: Bool
        var body: String
        var references: [SkillReference]
        var skipped: [String]
        var agents: [String] = []
    }

    static func parseFrontmatter(_ raw: String) -> (meta: [String: String], body: String) {
        let text = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\r", with: "") == "---" else {
            return ([:], text)
        }
        guard let close = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\r", with: "") == "---" }) else {
            return ([:], text)
        }
        var meta: [String: String] = [:]
        var indentStack: [(indent: Int, key: String)] = []
        var i = lines.startIndex + 1
        while i < close {
            let rawLine = lines[i].replacingOccurrences(of: "\r", with: "")
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            i += 1
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = rawLine.prefix(while: { $0 == " " }).count
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            var value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            while !indentStack.isEmpty && indentStack.last!.indent >= indent { indentStack.removeLast() }
            let path = (indentStack.map(\.key) + [key]).joined(separator: ".")
            if value == "|" || value == ">" || value == "|-" || value == ">-" {
                var collected: [String] = []
                while i < close {
                    let next = lines[i].replacingOccurrences(of: "\r", with: "")
                    let nextTrim = next.trimmingCharacters(in: .whitespaces)
                    if !nextTrim.isEmpty && next.prefix(while: { $0 == " " }).count <= indent { break }
                    collected.append(nextTrim)
                    i += 1
                }
                value = collected.joined(separator: value.hasPrefix(">") ? " " : "\n")
                meta[path] = value
                continue
            }
            if value.isEmpty { indentStack.append((indent, key)); continue }
            if value.count >= 2, (value.hasPrefix("\"") && value.hasSuffix("\"") || value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
            meta[path] = value
        }
        let body = lines[min(close + 1, lines.endIndex)...].joined(separator: "\n")
        return (meta, body)
    }

    private static func str(_ dict: [String: Any], _ key: String) -> String {
        guard let v = dict[key], !(v is NSNull) else { return "" }
        return String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseSKILLMD(_ raw: String, fallbackName: String = "导入Skill") -> ParsedSkill? {
        let (meta, body) = parseFrontmatter(raw)
        let name = meta["name"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let finalName = name.isEmpty ? fallbackName : name
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty else { return nil }
        guard trimmedBody.count <= 100000 else { return nil }
        let description = meta["description"] ?? meta["desc"] ?? ""
        let rawPurpose = (meta["metadata.tavern.purpose"] ?? meta["tavern.purpose"] ?? meta["purpose"] ?? "card").lowercased()
        let purpose = ["card", "writing", "background"].contains(rawPurpose) ? rawPurpose : "card"
        let modelInvocable = !(meta["disable-model-invocation"]?.lowercased() == "true")
        let userInvocable = !(meta["user-invocable"]?.lowercased() == "false")
        let rawAgents = (meta["metadata.tavern.agents"] ?? meta["tavern.agents"] ?? meta["agents"] ?? "")
            .replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        let agents = CustomSkill.normalizeAgents(rawAgents.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "，" }).map(String.init))
        return ParsedSkill(name: finalName, description: description, purpose: purpose, modelInvocable: modelInvocable, userInvocable: userInvocable, body: trimmedBody, references: [], skipped: [], agents: agents)
    }

    private static func runUnzip(_ args: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }

    static func parseZip(_ url: URL) throws -> ParsedSkill {
        guard let listData = runUnzip(["-Z1", url.path]),
              let listText = String(data: listData, encoding: .utf8) else {
            throw SkillImportError.invalid("无法读取 Skill 压缩包（需要 zip 格式）。")
        }
        let entries = listText.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard entries.allSatisfy({ !$0.hasPrefix("/") && !$0.split(separator: "/").contains("..") }) else {
            throw SkillImportError.invalid("压缩包包含不安全路径。")
        }
        let skillEntries = entries.filter { $0.lowercased().hasSuffix("skill.md") || $0.lowercased() == "skill.md" }
            .sorted { $0.split(separator: "/").count < $1.split(separator: "/").count }
        guard let entry = skillEntries.first else { throw SkillImportError.invalid("压缩包里没有找到 SKILL.md。") }
        guard let rawData = runUnzip(["-p", url.path, entry]), let rawText = String(data: rawData, encoding: .utf8) else {
            throw SkillImportError.invalid("读取压缩包内的 SKILL.md 失败。")
        }
        let base = String(entry.dropLast("SKILL.md".count))
        guard var parsed = parseSKILLMD(rawText, fallbackName: url.deletingPathExtension().lastPathComponent) else {
            throw SkillImportError.invalid("SKILL.md 正文为空或超过 100000 字符。")
        }
        var skipped: [String] = []
        for item in entries where item != entry && item.hasPrefix(base) {
            let rel = String(item.dropFirst(base.count))
            if rel.hasSuffix("/") { continue }
            if rel.hasPrefix("references/"), rel.hasSuffix(".md"), !rel.split(separator: "/").contains("..") {
                guard parsed.references.count < 30 else { skipped.append(rel); continue }
                guard let d = runUnzip(["-p", url.path, item]), let text = String(data: d, encoding: .utf8), text.count <= 100000 else { skipped.append(rel); continue }
                parsed.references.append(SkillReference(path: rel, content: text))
            } else {
                skipped.append(rel)
            }
        }
        parsed.skipped = skipped
        return parsed
    }

    static func parseFile(_ url: URL) throws -> ParsedSkill {
        let ext = url.pathExtension.lowercased()
        if ext == "zip" { return try parseZip(url) }
        guard let data = try? Data(contentsOf: url), data.count <= 2 * 1024 * 1024, let text = String(data: data, encoding: .utf8) else {
            throw SkillImportError.invalid("仅支持 UTF-8 的 SKILL.md / .md 文件（≤2MB）或 Skill 文件夹 zip 压缩包。")
        }
        let fallback = url.deletingPathExtension().lastPathComponent
        guard var parsed = parseSKILLMD(text, fallbackName: fallback == "SKILL" ? "导入Skill" : fallback) else {
            throw SkillImportError.invalid("SKILL.md 正文为空或超过 100000 字符。")
        }
        let refDir = url.deletingLastPathComponent().appendingPathComponent("references")
        if let files = try? FileManager.default.contentsOfDirectory(at: refDir, includingPropertiesForKeys: nil) {
            for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where f.pathExtension.lowercased() == "md" {
                guard parsed.references.count < 30 else { break }
                if let c = try? String(contentsOf: f, encoding: .utf8), c.count <= 100000 {
                    parsed.references.append(SkillReference(path: "references/\(f.lastPathComponent)", content: c))
                }
            }
        }
        return parsed
    }
}

// MARK: - 世界书内嵌 Skill（[skill] / [skill-ref:父]）与三层 Skill 目录

extension Store {
    func skillSession(_ sessionKey: String?) -> SessionItem? {
        if let sessionKey, let s = sessions.first(where: { $0.key == sessionKey }) { return s }
        return currentSession
    }

    static let builtinSkillSummaries: [String: String] = [
        "card-authoring": "角色卡写作：描述/性格/场景/开场白/示例对话/系统提示与世界书写法",
        "mvu-authoring": "MVU 状态变量：JSONPatch 更新、[InitVar] 初始化与变量更新规则",
        "regex-authoring": "正则规则：显示美化与提示词清洗、深度与挂载点写法",
        "preset-authoring": "提示词预设：提示词块角色、注入位置与采样参数",
        "debugging": "调试排查：会话、日志、诊断与变量状态检查",
        "card-polish": "人物卡精修：按文字类型审稿、去人机味并提交提案",
        "skill-authoring": "Skill 编写：给灯下 Skill 库写可复用的操作指南",
        "writing-skill-authoring": "写作 Skill 编写：给主对话写场景写作提示词"
    ]

    /// 解析世界书条目标题中的 [skill] / [skill-ref:父] 标记。
    static func parseWorldbookSkillTag(_ title: String) -> (kind: String, name: String)? {
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return nil }
        if let refRegex = try? NSRegularExpression(pattern: "\\[skill-(?:ref|reference|refernce)\\s*[:：]\\s*([^\\]]+)\\]", options: [.caseInsensitive]),
           let m = refRegex.firstMatch(in: label, range: NSRange(location: 0, length: (label as NSString).length)) {
            let parent = (label as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let remainder = refRegex.stringByReplacingMatches(in: label, range: NSRange(location: 0, length: (label as NSString).length), withTemplate: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " ·-:：|/"))
            if !parent.isEmpty { return ("reference", parent + "|" + (remainder.isEmpty ? "参考资料" : remainder)) }
        }
        if let skillRegex = try? NSRegularExpression(pattern: "\\[skill\\]", options: [.caseInsensitive]),
           skillRegex.firstMatch(in: label, range: NSRange(location: 0, length: (label as NSString).length)) != nil {
            let remainder = skillRegex.stringByReplacingMatches(in: label, range: NSRange(location: 0, length: (label as NSString).length), withTemplate: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " ·-:：|/"))
            return ("skill", remainder.isEmpty ? "未命名Skill" : remainder)
        }
        return nil
    }

    private static func worldbookSkillSummary(from content: String) -> String {
        let lines = content.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for line in lines {
            for prefix in ["description:", "description：", "desc:", "desc：", "简介:", "简介：", "触发:", "触发：", "触发条件:", "触发条件："] {
                if line.lowercased().hasPrefix(prefix.lowercased()) {
                    return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return lines.first.map { String($0.prefix(80)) } ?? ""
    }

    /// 当前会话可见的世界书内嵌 Skill：角色卡世界书 + 当前预设世界书 + 会话绑定的世界书。
    func worldbookSkills(for session: SessionItem?) -> [CustomSkill] {
        var entries: [LoreEntry] = []
        if let session {
            if let card = characters.first(where: { $0.id == session.characterId }) { entries.append(contentsOf: card.loreEntries) }
            let pid = session.presetId.isEmpty ? activePresetId : session.presetId
            if let preset = presets.first(where: { $0.id == pid }) { entries.append(contentsOf: preset.worldEntries) }
            let boundIds = session.contextBinding?.worldBookIds ?? []
            for wb in worldBooks where boundIds.contains(wb.id) { entries.append(contentsOf: wb.entries) }
        }
        var skills: [CustomSkill] = []
        var refsByParent: [String: [SkillReference]] = [:]
        for entry in entries where entry.enabled {
            guard let tag = Self.parseWorldbookSkillTag(entry.title) else { continue }
            if tag.kind == "skill" {
                let name = tag.name
                let content = entry.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !content.isEmpty else { continue }
                if skills.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { continue }
                skills.append(CustomSkill(
                    id: "wb-skill-\(entry.id)", name: name, content: content, createdAt: "",
                    summary: Self.worldbookSkillSummary(from: content), purpose: "writing",
                    modelInvocable: true, userInvocable: true, references: [], source: "worldbook"
                ))
            } else if tag.kind == "reference" {
                let parts = tag.name.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                let parent = parts[0].trimmingCharacters(in: .whitespaces)
                let refName = parts[1].trimmingCharacters(in: .whitespaces)
                let path = "references/\(refName.replacingOccurrences(of: "/", with: "_")).md"
                refsByParent[parent.lowercased(), default: []].append(SkillReference(path: path, content: entry.content))
            }
        }
        for i in skills.indices {
            if let refs = refsByParent[skills[i].name.lowercased()] {
                var seen = Set<String>()
                skills[i].references = refs.filter { seen.insert($0.path).inserted }
            }
        }
        return skills
    }

    /// 本局启用并会自动注入主对话提示词的写作 Skill（自定义 writing + 世界书 Skill）。
    func writingSkills(for session: SessionItem?) -> [CustomSkill] {
        let disabled = Set(session?.disabledWritingSkillIds ?? [])
        var out = customSkills.filter { $0.source != "worldbook" && $0.readable(by: "foreground") && !disabled.contains($0.id) }
        out.append(contentsOf: worldbookSkills(for: session).filter { !disabled.contains($0.id) && $0.readable(by: "foreground") })
        return out
    }

    func writingSkillBlock(for session: SessionItem?, maxChars: Int = 12000) -> String {
        let skills = writingSkills(for: session)
        guard !skills.isEmpty else { return "" }
        var parts: [String] = ["[写作 Skill]（本局已启用以下写作指引，请按相关场景遵循；它们不改变既定剧情事实）"]
        for s in skills {
            var block = "【\(s.name)】" + (s.summary.isEmpty ? "" : " \(s.summary)")
            block += "\n" + String(s.content.prefix(6000))
            if !s.references.isEmpty {
                block += "\n参考文件（如需细节可由工具读取）：" + s.references.map { $0.path }.joined(separator: "、")
            }
            parts.append(block)
        }
        var text = parts.joined(separator: "\n\n")
        if text.count > maxChars { text = String(text.prefix(maxChars)) + "\n…（写作 Skill 超出预算已截断）" }
        return text
    }

    func skillCatalogText(agent: String, sessionKey: String?) -> String {
        let session = skillSession(sessionKey)
        var lines: [String] = ["可用 Skill 目录（用 load_skill(name) 加载，load_skill(name, reference) 读取参考文件）："]
        for key in Store.builtinSkillGuides.keys.sorted() {
            let desc = Store.builtinSkillSummaries[key] ?? ""
            lines.append("• \(key) [内置指南] \(desc)")
        }
        for s in customSkills where s.readable(by: agent) {
            var line = "• \(s.name) [\(s.sourceLabel) · \(s.agentLabels)] \(s.summary)"
            if !s.references.isEmpty { line += " · 参考文件：\(s.references.map { $0.path }.joined(separator: "、"))" }
            if !s.modelInvocable { line += "（已关闭模型调用）" }
            lines.append(line)
        }
        for s in worldbookSkills(for: session) {
            var line = "• \(s.name) [世界书 Skill] \(s.summary)"
            if !s.references.isEmpty { line += " · 参考文件：\(s.references.map { $0.path }.joined(separator: "、"))" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// load_skill 工具的统一实现；agent 为 "card"（改卡工作台）或 "debug"（调试 Agent）。
    func loadSkillResult(name rawName: String, reference rawReference: String, agent: String, sessionKey: String?) -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return skillCatalogText(agent: agent, sessionKey: sessionKey) }
        let refPath = rawReference.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^(\\./|/)", with: "", options: .regularExpression)
        let key = name.lowercased()
        if let guide = Store.builtinSkillGuides[key] {
            if !refPath.isEmpty { return "内置指南「\(key)」没有参考文件。" }
            return guide
        }
        let session = skillSession(sessionKey)
        let wbSkills = worldbookSkills(for: session)
        let candidate: CustomSkill? = customSkills.first(where: { $0.name.lowercased() == key || $0.id.lowercased() == key })
            ?? wbSkills.first(where: { $0.name.lowercased() == key || $0.id.lowercased() == key })
        guard let skill = candidate else {
            let names = Store.builtinSkillGuides.keys.sorted() + customSkills.filter { $0.readable(by: agent) }.map { $0.name } + wbSkills.map { $0.name }
            return "未找到 Skill「\(name)」。可用 Skill：\(names.joined(separator: "、"))"
        }
        if skill.source != "worldbook" {
            guard skill.readable(by: agent) else {
                return "Skill「\(skill.name)」已分配给：\(skill.agentLabels)，未分配给当前 Agent（当前：\(agent == "card" ? "改卡工作台" : "后台/调试 Agent")）。"
            }
            guard skill.modelInvocable else {
                return "Skill「\(skill.name)」已关闭模型调用（modelInvocable=false），不能由模型加载。"
            }
        }
        if !refPath.isEmpty {
            guard let ref = skill.references.first(where: { $0.path == refPath }) else {
                let paths = skill.references.map { $0.path }
                return paths.isEmpty ? "Skill「\(skill.name)」没有参考文件。" : "Skill「\(skill.name)」中没有参考文件「\(refPath)」。可用：\(paths.joined(separator: "、"))"
            }
            return ref.content
        }
        var lines: [String] = [
            "<skill_content name=\"\(skill.name)\">",
            "<skill_resources>"
        ]
        if skill.references.isEmpty {
            lines.append("这个 Skill 没有参考文件。")
        } else {
            lines.append("可用参考文件：" + skill.references.map { $0.path }.joined(separator: "、"))
            lines.append("需要细节时调用 load_skill，name=「\(skill.name)」，reference=「\(skill.references[0].path)」。")
        }
        lines.append("</skill_resources>")
        lines.append("")
        lines.append("<skill_instructions>")
        lines.append(skill.content)
        lines.append("</skill_instructions>")
        lines.append("</skill_content>")
        return lines.joined(separator: "\n")
    }

    /// 从 SKILL.md / Skill 文件夹压缩包导入为自定义 Skill。
    func importSkill(from url: URL) -> Bool {
        do {
            let parsed = try SkillImporter.parseFile(url)
            let baseName = parsed.name
            var finalName = baseName
            if customSkills.contains(where: { $0.name == finalName }) { finalName = "\(baseName)（导入）" }
            let ok = addCustomSkill(name: finalName, content: parsed.body, summary: parsed.description, purpose: parsed.purpose, references: parsed.references, modelInvocable: parsed.modelInvocable, userInvocable: parsed.userInvocable, agents: parsed.agents)
            if ok {
                let refNote = parsed.references.isEmpty ? "" : "，\(parsed.references.count) 个参考文件"
                let skipNote = parsed.skipped.isEmpty ? "" : "，跳过 \(parsed.skipped.count) 个不支持的文件"
                let purposeLabels = ["card": "卡片", "writing": "写作", "background": "后台"]
                statusBanner = "已导入 Skill「\(finalName)」（\(purposeLabels[parsed.purpose] ?? parsed.purpose)）\(refNote)\(skipNote)。"
            }
            return ok
        } catch {
            statusBanner = "导入 Skill 失败：\(error.localizedDescription)"
            return false
        }
    }
}