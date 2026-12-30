import Foundation

// MARK: - 资料库面板模型

struct CardMemoryEntry: Identifiable {
    let id: String
    let createdAt: String
    let label: String
    let name: String
    let snapshot: [String: Any]

    var timeLabel: String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: createdAt) ?? ISO8601DateFormatter().date(from: createdAt) {
            let out = DateFormatter()
            out.locale = Locale(identifier: "zh_CN")
            out.dateFormat = "MM-dd HH:mm:ss"
            return out.string(from: d)
        }
        return createdAt
    }

    var summary: String {
        let desc = JSONField.string(snapshot["description"])
        let loreCount = (snapshot["loreEntries"] as? [Any])?.count ?? 0
        let first = desc.replacingOccurrences(of: "\n", with: " ")
        return "描述 \(desc.count) 字 · 世界书 \(loreCount) 条" + (first.isEmpty ? "" : " · " + String(first.prefix(42)))
    }
}

struct SkillReference: Identifiable, Hashable, Codable {
    var path: String
    var content: String
    var id: String { path }
}

struct CustomSkill: Identifiable, Equatable, Codable {
    let id: String
    var name: String
    var content: String
    let createdAt: String
    var summary: String
    /// card（改卡工作台/调试 Agent）/ writing（主对话自动注入，也可被 Agent 读取）/ background（调试 Agent）
    var purpose: String
    var modelInvocable: Bool
    var userInvocable: Bool
    var references: [SkillReference]
    /// 来源：user（用户新建或导入）/ worldbook（角色卡/预设/世界书内嵌 [skill] 条目）
    var source: String
    /// 显式分配的 Agent 集合（card 改卡工作台 / foreground 主对话写作 / background 后台与调试 Agent）；为空时按 purpose 推导默认值。
    var agents: [String] = []

    init(id: String, name: String, content: String, createdAt: String, summary: String = "", purpose: String = "card", modelInvocable: Bool = true, userInvocable: Bool = true, references: [SkillReference] = [], source: String = "user", agents: [String] = []) {
        self.id = id
        self.name = name
        self.content = content
        self.createdAt = createdAt
        self.summary = summary
        self.purpose = purpose
        self.modelInvocable = modelInvocable
        self.userInvocable = userInvocable
        self.references = references
        self.source = source
        self.agents = CustomSkill.normalizeAgents(agents)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, content, createdAt, summary, purpose, modelInvocable, userInvocable, references, source, agents
    }

    static let validAgentRoles: [String] = ["card", "foreground", "background"]

    static func normalizeAgents(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for r in raw.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }) where validAgentRoles.contains(r) && !seen.contains(r) {
            seen.insert(r); out.append(r)
        }
        return out
    }

    static func defaultAgents(for purpose: String) -> [String] {
        switch purpose {
        case "writing": return ["card", "foreground", "background"]
        case "background": return ["background"]
        default: return ["card", "background"]
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        content = try c.decode(String.self, forKey: .content)
        createdAt = (try? c.decode(String.self, forKey: .createdAt)) ?? ""
        summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        purpose = (try? c.decode(String.self, forKey: .purpose)) ?? "card"
        modelInvocable = (try? c.decode(Bool.self, forKey: .modelInvocable)) ?? true
        userInvocable = (try? c.decode(Bool.self, forKey: .userInvocable)) ?? true
        references = (try? c.decode([SkillReference].self, forKey: .references)) ?? []
        source = (try? c.decode(String.self, forKey: .source)) ?? "user"
        agents = CustomSkill.normalizeAgents((try? c.decode([String].self, forKey: .agents)) ?? [])
    }

    var purposeLabel: String {
        switch purpose {
        case "writing": return "写作（主对话）"
        case "background": return "后台 / 调试 Agent"
        default: return "卡片（工作台/调试）"
        }
    }

    /// 实际生效的 Agent 分配；未显式分配时回退到按用途推导的默认集合。
    var effectiveAgents: [String] {
        let explicit = CustomSkill.normalizeAgents(agents)
        return explicit.isEmpty ? CustomSkill.defaultAgents(for: purpose) : explicit
    }

    var agentLabels: String {
        effectiveAgents.map { role in
            switch role {
            case "card": return "改卡工作台"
            case "foreground": return "主对话/写作"
            case "background": return "后台/调试"
            default: return role
            }
        }.joined(separator: "、")
    }

    var sourceLabel: String {
        source == "worldbook" ? "世界书来源" : "用户 Skill"
    }

    /// 该 Skill 是否分配给指定 Agent 角色（支持旧称呼 debug → background、writing → foreground 以及角色原名）。
    func readable(by agent: String) -> Bool {
        let role: String
        switch agent.lowercased() {
        case "card": role = "card"
        case "foreground", "writing": role = "foreground"
        case "background", "debug": role = "background"
        default: role = agent.lowercased()
        }
        return effectiveAgents.contains(role)
    }
}

struct RegexRuleTemplate: Identifiable {
    let id: String
    let name: String
    let detail: String
    let pattern: String
    let flags: String
    let replacement: String
    let scope: String
    let runOnPrompt: Bool
    let runOnDisplay: Bool

    static let all: [RegexRuleTemplate] = [
        RegexRuleTemplate(id: "strip-think", name: "隐藏 <think> 思维链", detail: "仅显示时隐藏模型泄漏的思维链块，不改写提示词。", pattern: #"(?s)<think>.*?</think>\s*"#, flags: "is", replacement: "", scope: "display", runOnPrompt: false, runOnDisplay: true),
        RegexRuleTemplate(id: "strip-html", name: "隐藏泄漏的 HTML 标签", detail: "显示时移除正文里残留的 HTML 标签。", pattern: #"</?[a-zA-Z][^>]*>"#, flags: "g", replacement: "", scope: "display", runOnPrompt: false, runOnDisplay: true),
        RegexRuleTemplate(id: "strip-mvu", name: "隐藏变量更新标签", detail: "显示时隐藏 <UpdateVariable> 结算块。", pattern: #"(?s)<UpdateVariable>.*?</UpdateVariable>\s*"#, flags: "is", replacement: "", scope: "display", runOnPrompt: false, runOnDisplay: true),
        RegexRuleTemplate(id: "collapse-blank", name: "压缩连续空行", detail: "把 3 个以上连续换行压成 2 个。", pattern: #"\n{3,}"#, flags: "g", replacement: "\n\n", scope: "both", runOnPrompt: true, runOnDisplay: true),
        RegexRuleTemplate(id: "trim-spaces", name: "清理行尾空格", detail: "去掉每一行末尾多余的空格和制表符。", pattern: #"[ \t]+$"#, flags: "gm", replacement: "", scope: "both", runOnPrompt: true, runOnDisplay: true)
    ]
}

// MARK: - 资料库写入与解析

extension Store {
    func loadCardMemories(from settings: [String: Any]) {
        var out: [String: [CardMemoryEntry]] = [:]
        if let raw = settings["cardMemories"] as? [String: Any] {
            for (cardId, value) in raw {
                let list = (value as? [[String: Any]]) ?? []
                let entries: [CardMemoryEntry] = list.compactMap { d in
                    let id = JSONField.string(d["id"])
                    guard !id.isEmpty, let snap = d["snapshot"] as? [String: Any] else { return nil }
                    return CardMemoryEntry(id: id, createdAt: JSONField.string(d["createdAt"]), label: JSONField.string(d["label"]), name: JSONField.string(d["name"]), snapshot: snap)
                }
                if !entries.isEmpty { out[cardId] = entries }
            }
        }
        cardMemories = out
    }

    func cardMemoriesDict() -> [String: Any] {
        var out: [String: Any] = [:]
        for (cardId, list) in cardMemories {
            out[cardId] = list.map { e -> [String: Any] in
                ["id": e.id, "createdAt": e.createdAt, "label": e.label, "name": e.name, "snapshot": e.snapshot]
            }
        }
        return out
    }

    func loadToolLibrary(from settings: [String: Any]) {
        guideLibraryTemplates = GuideItem.parseList(settings["guideLibraryTemplates"])
        if let raw = settings["customSkills"],
           let data = try? JSONSerialization.data(withJSONObject: raw),
           let list = try? JSONDecoder().decode([CustomSkill].self, from: data) {
            customSkills = list
        } else {
            customSkills = []
        }
    }

    func customSkillsArray() -> [[String: Any]] {
        customSkills.compactMap { s in
            guard let d = try? JSONEncoder().encode(s), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
            return obj
        }
    }

    /// 记录角色卡修改前的快照（供「改卡记忆」面板查看与回滚）。
    func recordCardMemory(cardId: String, previous: CharacterCard, label: String) {
        let snapshot = cardToShardDict(previous)
        var list = cardMemories[cardId] ?? []
        if let last = list.first, NSDictionary(dictionary: last.snapshot).isEqual(to: snapshot) { return }
        let entry = CardMemoryEntry(id: "mem-\(UUID().uuidString.lowercased().prefix(10))", createdAt: isoNowString(), label: label, name: previous.name, snapshot: snapshot)
        list.insert(entry, at: 0)
        if list.count > 20 { list = Array(list.prefix(20)) }
        cardMemories[cardId] = list
    }

    @discardableResult
    func restoreCardMemory(cardId: String, entryId: String) -> Bool {
        guard let entry = cardMemories[cardId]?.first(where: { $0.id == entryId }),
              let parsed = CardTools.parseCardDict(entry.snapshot, fallbackId: cardId) else {
            statusBanner = "恢复改卡记忆失败：快照无法解析。"
            return false
        }
        guard parsed.id == cardId else {
            statusBanner = "恢复改卡记忆失败：快照不属于当前角色卡。"
            return false
        }
        let card = parsed
        let ok = saveCharacterCard(card)
        statusBanner = ok ? "已恢复《\(card.name)》到 \(entry.timeLabel) 的版本（\(entry.label)）。" : "恢复改卡记忆失败。"
        return ok
    }

    // MARK: Guide 模板库

    @discardableResult
    func addGuideTemplate(text: String, turns: Int = 1) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        guideLibraryTemplates.insert(GuideItem(text: t, remainingTurns: max(1, min(99, turns))), at: 0)
        _ = persistMetaSettings()
        return true
    }

    func deleteGuideTemplate(_ id: String) {
        guideLibraryTemplates.removeAll { $0.id == id }
        _ = persistMetaSettings()
    }

    // MARK: 正则模板

    @discardableResult
    func addRegexTemplate(_ tpl: RegexRuleTemplate) -> Bool {
        if textRules.contains(where: { $0.name == tpl.name && $0.pattern == tpl.pattern }) { return false }
        addTextRule(name: tpl.name, pattern: tpl.pattern, flags: tpl.flags, replacement: tpl.replacement, scope: tpl.scope, runOnPrompt: tpl.runOnPrompt, runOnDisplay: tpl.runOnDisplay)
        return true
    }

    // MARK: Skill 库（自定义技能）

    @discardableResult
    func addCustomSkill(name: String, content: String, summary: String = "", purpose: String = "card", references: [SkillReference] = [], modelInvocable: Bool = true, userInvocable: Bool = true, agents: [String] = []) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !c.isEmpty else { return false }
        if customSkills.contains(where: { $0.name == n }) {
            statusBanner = "已有同名 Skill：\(n)"
            return false
        }
        let validPurpose = ["card", "writing", "background"].contains(purpose) ? purpose : "card"
        let refs = references.prefix(30).map { SkillReference(path: $0.path, content: $0.content) }
        let explicitAgents = CustomSkill.normalizeAgents(agents)
        let finalAgents = explicitAgents.isEmpty ? CustomSkill.defaultAgents(for: validPurpose) : explicitAgents
        customSkills.insert(CustomSkill(id: "skill-\(UUID().uuidString.lowercased().prefix(10))", name: n, content: c, createdAt: isoNowString(), summary: summary.trimmingCharacters(in: .whitespacesAndNewlines), purpose: validPurpose, modelInvocable: modelInvocable, userInvocable: userInvocable, references: Array(refs), source: "user", agents: finalAgents), at: 0)
        _ = persistMetaSettings()
        statusBanner = "已添加 Skill「\(n)」（\(CustomSkill(id: "", name: "", content: "", createdAt: "", purpose: validPurpose).purposeLabel)），可通过 load_skill 读取。"
        return true
    }

    func deleteCustomSkill(_ id: String) {
        customSkills.removeAll { $0.id == id }
        for i in sessions.indices { sessions[i].disabledWritingSkillIds.removeAll { $0 == id } }
        _ = persistMetaSettings()
    }

    func updateCustomSkill(_ id: String, _ mutate: (inout CustomSkill) -> Void) {
        guard let i = customSkills.firstIndex(where: { $0.id == id }) else { return }
        mutate(&customSkills[i])
        if !["card", "writing", "background"].contains(customSkills[i].purpose) { customSkills[i].purpose = "card" }
        if customSkills[i].references.count > 30 { customSkills[i].references = Array(customSkills[i].references.prefix(30)) }
        _ = persistMetaSettings()
    }

    /// 校验并添加/覆盖一条参考文件（路径必须位于 references/ 下、以 .md 结尾，内容 ≤100000 字）。
    @discardableResult
    func upsertSkillReference(skillId: String, path rawPath: String, content: String) -> Bool {
        let normalized = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
            .replacingOccurrences(of: "^\\.?/", with: "", options: .regularExpression)
        let parts = normalized.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let validChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./-")
        guard normalized.hasPrefix("references/"), normalized.hasSuffix(".md"), normalized.count > "references/.md".count,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.unicodeScalars.allSatisfy({ validChars.contains($0) }) }) else {
            statusBanner = "参考文件路径必须形如 references/xxx.md（仅字母、数字、_ . / -）。"
            return false
        }
        guard content.count <= 100000 else { statusBanner = "参考文件正文不能超过 100000 个字符。"; return false }
        guard let i = customSkills.firstIndex(where: { $0.id == skillId }) else { return false }
        if let ri = customSkills[i].references.firstIndex(where: { $0.path == normalized }) {
            customSkills[i].references[ri].content = content
        } else {
            guard customSkills[i].references.count < 30 else { statusBanner = "每个 Skill 最多附带 30 个参考文件。"; return false }
            customSkills[i].references.append(SkillReference(path: normalized, content: content))
        }
        _ = persistMetaSettings()
        return true
    }

    func deleteSkillReference(skillId: String, path: String) {
        guard let i = customSkills.firstIndex(where: { $0.id == skillId }) else { return }
        customSkills[i].references.removeAll { $0.path == path }
        _ = persistMetaSettings()
    }

    // MARK: 插件（委托 PluginManager）

    func installPluginFromZip(_ url: URL) -> Bool {
        if case .success = pluginManager.installFromZip(url) { return true }
        return false
    }

    @discardableResult
    func installPluginFromZipAsync(_ url: URL) async -> Bool {
        if case .success = await pluginManager.installFromZipAsync(url) { return true }
        return false
    }

    func openToolPanel(_ id: String) {
        activeToolPanel = id
        showInspector = true
        if id.hasPrefix("plugin:") {
            let pid = String(id.dropFirst("plugin:".count))
            pluginPanelToast.removeValue(forKey: pid)
            pluginManager.ensurePanelState(pluginId: pid, autoRefresh: true)
        }
    }

    func closeToolPanel() {
        activeToolPanel = nil
    }

    func setPluginPanelValue(_ value: String, pluginId: String, controlId: String) {
        var state = pluginPanelState[pluginId] ?? [:]
        state[controlId] = value
        pluginPanelState[pluginId] = state
    }
}