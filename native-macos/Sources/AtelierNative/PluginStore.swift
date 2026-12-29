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

struct CustomSkill: Identifiable, Equatable, Codable {
    let id: String
    var name: String
    var content: String
    let createdAt: String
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
    func addCustomSkill(name: String, content: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !c.isEmpty else { return false }
        if customSkills.contains(where: { $0.name == n }) {
            statusBanner = "已有同名 Skill：\(n)"
            return false
        }
        customSkills.insert(CustomSkill(id: "skill-\(UUID().uuidString.lowercased().prefix(10))", name: n, content: c, createdAt: isoNowString()), at: 0)
        _ = persistMetaSettings()
        statusBanner = "已添加 Skill「\(n)」，后台工具 load_skill 可以读取它。"
        return true
    }

    func deleteCustomSkill(_ id: String) {
        customSkills.removeAll { $0.id == id }
        _ = persistMetaSettings()
    }

    // MARK: 插件（委托 PluginManager）

    func installPluginFromZip(_ url: URL) -> Bool {
        if case .success = pluginManager.installFromZip(url) { return true }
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