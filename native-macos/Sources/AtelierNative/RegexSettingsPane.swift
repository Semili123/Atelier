import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 正则文本规则（全局 / 预设 / 卡片 三层 + 会话级覆盖，兼容 SillyTavern 正则脚本）

struct RegexSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var ruleName = ""
    @State private var rulePattern = ""
    @State private var ruleReplacement = ""
    @State private var ruleFlags = "g"
    @State private var rulePlacementUser = false
    @State private var rulePlacementAI = true
    @State private var rulePlacementWorld = false
    @State private var rulePlacementReasoning = false
    @State private var ruleRunPrompt = true
    @State private var ruleRunDisplay = true
    @State private var ruleRunOnEdit = false
    @State private var ruleMinDepth = ""
    @State private var ruleMaxDepth = ""
    @State private var ruleTrim = ""
    @State private var ruleSubstitute = 0
    @State private var regexNotice: String = ""
    @State private var regexRevision: String = ""
    @State private var previewText = "{{char}} 说：<tag>秘密计划</tag>"
    @State private var previewPlacement = 2
    @State private var previewIsDisplay = false
    @State private var previewOutput = ""
    @State private var previewSummary = ""

    private var session: SessionItem? { store.currentSession }
    private var effectivePreset: PresetInfo? {
        let pid = (session?.presetId ?? "").isEmpty ? store.activePresetId : (session?.presetId ?? "")
        return store.presets.first(where: { $0.id == pid })
    }
    private var effectiveCard: CharacterCard? {
        guard let cid = session?.characterId, !cid.isEmpty else { return nil }
        return store.characters.first(where: { $0.id == cid })
    }

    var body: some View {
        SettingsPageScaffold("正则文本", subtitle: "三层规则：全局规则、当前预设自带规则、当前角色卡自带规则；每局可单独启停预设/卡片规则而不改动原始数据。仅影响显示与发送给模型的提示词，不改磁盘原文。") {
            globalCard
            layerCard
            previewCard
        }
        .onAppear { regexRevision = store.regexRevision() }
        .onDisappear { _ = store.persistLibrary() }
    }

    // MARK: 全局规则

    private var globalCard: some View {
        SettingsCard("全局规则（\(store.textRules.count)）", subtitle: "对全部角色卡生效。支持 SillyTavern 的 placement、depth、trimStrings、substituteRegex、runOnEdit 等字段。", icon: "curlybraces") {
            VStack(alignment: .leading, spacing: 9) {
                if store.textRules.isEmpty {
                    Text("还没有全局正则规则。可导入 SillyTavern 正则脚本 JSON，或在下方展开「新增规则」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.textRules) { rule in
                    globalRuleRow(rule)
                }
                DisclosureGroup("新增规则") {
                    addRuleForm
                }
                HStack(spacing: 8) {
                    Button("导入 ST 正则 JSON…") { importRegex() }
                        .lmButton(.secondary, size: .small)
                    Button("导出 ST 正则 JSON…") { exportRegex() }
                        .lmButton(.secondary, size: .small)
                        .disabled(store.textRules.isEmpty)
                    Spacer()
                }
                if !regexNotice.isEmpty {
                    SettingsNotice(text: regexNotice, isError: regexNotice.contains("没有") || regexNotice.contains("失败"))
                }
            }
        }
    }

    private func globalRuleRow(_ rule: TextRule) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Toggle("", isOn: Binding(
                    get: { rule.enabled },
                    set: { v in store.updateTextRule(rule.id) { $0.enabled = v } }
                )).labelsHidden()
                Text(rule.name.isEmpty ? "未命名规则" : rule.name)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button("删除", role: .destructive) { deleteRule(rule.id) }
                    .lmButton(.ghost, size: .mini)
            }
            if !rule.pattern.isEmpty {
                Text("/\(rule.pattern)/\(rule.flags) → \(rule.replacement)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.leading, 2)
            }
            HStack(spacing: 10) {
                Text(RegexRuleCodec.displayScopeLabel(rule))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let mn = rule.minDepth { Text("深度≥\(mn)").font(.caption2).foregroundStyle(.secondary) }
                if let mx = rule.maxDepth { Text("深度≤\(mx)").font(.caption2).foregroundStyle(.secondary) }
                if !rule.trimStrings.isEmpty { Text("裁剪 \(rule.trimStrings.count) 项").font(.caption2).foregroundStyle(.secondary) }
                if rule.substituteRegex != 0 { Text(rule.substituteRegex == 2 ? "身份转义" : "身份直填").font(.caption2).foregroundStyle(.secondary) }
                Toggle("提示词", isOn: Binding(
                    get: { rule.runOnPrompt },
                    set: { v in store.updateTextRule(rule.id) { $0.runOnPrompt = v } }
                )).font(.caption)
                Toggle("显示", isOn: Binding(
                    get: { rule.runOnDisplay },
                    set: { v in store.updateTextRule(rule.id) { $0.runOnDisplay = v } }
                )).font(.caption)
                Spacer()
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
    }

    private var addRuleForm: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                TextField("名称", text: $ruleName).textFieldStyle(.plain).settingsFieldBackground()
                TextField("flags（g/i/m/s）", text: $ruleFlags).textFieldStyle(.plain).settingsFieldBackground().frame(width: 130)
            }
            TextField("正则表达式（/pattern/flags 或纯 pattern）", text: $rulePattern).textFieldStyle(.plain).settingsFieldBackground()
            TextField("替换文本（支持 $1、$<命名组>、{{match}}）", text: $ruleReplacement).textFieldStyle(.plain).settingsFieldBackground()
            HStack(spacing: 10) {
                Toggle("用户输入", isOn: $rulePlacementUser).font(.caption)
                Toggle("AI 输出", isOn: $rulePlacementAI).font(.caption)
                Toggle("世界书", isOn: $rulePlacementWorld).font(.caption)
                Toggle("思考", isOn: $rulePlacementReasoning).font(.caption)
                Spacer()
            }
            HStack(spacing: 8) {
                TextField("最小深度（空=不限）", text: $ruleMinDepth).textFieldStyle(.plain).settingsFieldBackground().frame(width: 150)
                TextField("最大深度（空=不限）", text: $ruleMaxDepth).textFieldStyle(.plain).settingsFieldBackground().frame(width: 150)
                TextField("裁剪字串（逗号分隔）", text: $ruleTrim).textFieldStyle(.plain).settingsFieldBackground()
            }
            HStack(spacing: 10) {
                Picker("身份替换", selection: $ruleSubstitute) {
                    Text("不替换").tag(0); Text("RAW 直填").tag(1); Text("ESCAPED 转义").tag(2)
                }.labelsHidden().frame(width: 140)
                Toggle("提示词", isOn: $ruleRunPrompt).font(.caption)
                Toggle("显示", isOn: $ruleRunDisplay).font(.caption)
                Toggle("编辑时", isOn: $ruleRunOnEdit).font(.caption)
                Spacer()
                Button("添加规则") { addRule() }
                    .lmButton(.secondary, size: .small)
                    .disabled(rulePattern.isEmpty || !(rulePlacementUser || rulePlacementAI || rulePlacementWorld || rulePlacementReasoning))
            }
        }
        .padding(.top, 6)
    }

    private func addRule() {
        var placements: [Int] = []
        if rulePlacementUser { placements.append(1) }
        if rulePlacementAI { placements.append(2) }
        if rulePlacementWorld { placements.append(5) }
        if rulePlacementReasoning { placements.append(6) }
        let scope = RegexRuleCodec.scope(fromPlacements: placements)
        let trims = ruleTrim.split(whereSeparator: { $0 == "," || $0 == "，" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let newRule = TextRule(
            id: "rule-\(UUID().uuidString.lowercased())",
            name: ruleName.isEmpty ? "正则规则" : ruleName,
            pattern: rulePattern,
            flags: ruleFlags,
            replacement: ruleReplacement,
            enabled: true,
            scope: scope,
            runOnPrompt: ruleRunPrompt,
            runOnDisplay: ruleRunDisplay,
            minDepth: Int(ruleMinDepth.trimmingCharacters(in: .whitespaces)),
            maxDepth: Int(ruleMaxDepth.trimmingCharacters(in: .whitespaces)),
            placements: placements,
            trimStrings: trims,
            substituteRegex: ruleSubstitute,
            runOnEdit: ruleRunOnEdit
        )
        let ok = store.applyGlobalRegexEdits(expectedRevision: regexRevision) { $0.append(newRule) }
        if !ok {
            regexNotice = "保存失败：全局正则已被其他窗口或导入操作修改，已取消本次添加，请关闭并重新打开面板后再试。"
            return
        }
        regexRevision = store.regexRevision()
        regexNotice = "已添加全局规则「\(ruleName.isEmpty ? "正则规则" : ruleName)」并保存。"
        ruleName = ""; rulePattern = ""; ruleReplacement = ""
        ruleMinDepth = ""; ruleMaxDepth = ""; ruleTrim = ""
    }

    private func deleteRule(_ id: String) {
        let ok = store.applyGlobalRegexEdits(expectedRevision: regexRevision) { rules in
            rules.removeAll { $0.id == id }
        }
        if !ok {
            regexNotice = "删除失败：全局正则已被其他窗口或导入操作修改，已取消本次删除，请关闭并重新打开面板后再试。"
            return
        }
        regexRevision = store.regexRevision()
        regexNotice = "已删除一条全局正则规则。"
    }

    // MARK: 预设 / 卡片层

    private var layerCard: some View {
        SettingsCard("预设与卡片规则", subtitle: "来自当前预设与当前角色卡自带的 SillyTavern 正则脚本；开关只作用于当前会话，不改写预设或卡片。", icon: "square.3.layers.3d") {
            VStack(alignment: .leading, spacing: 12) {
                if session == nil {
                    Text("请先选择一个会话，才能查看并覆盖该会话绑定的预设规则与卡片规则。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                layerSection(
                    title: "预设规则" + (effectivePreset.map { "（\($0.name)）" } ?? ""),
                    rules: effectivePreset?.regexScripts ?? [],
                    keyPrefix: "preset#"
                )
                Divider()
                layerSection(
                    title: "卡片规则" + (effectiveCard.map { "（\($0.name)）" } ?? "（群聊或未绑定角色卡）"),
                    rules: effectiveCard?.regexScripts ?? [],
                    keyPrefix: "card#"
                )
            }
        }
    }

    private func layerSection(title: String, rules: [TextRule], keyPrefix: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12.5, weight: .semibold))
            if rules.isEmpty {
                Text("没有规则。导入带 extensions.regex_scripts 的 SillyTavern 角色卡 / 预设后会自动出现在这里。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(Array(rules.enumerated()), id: \.offset) { idx, rule in
                    let key = "\(keyPrefix)\(idx)"
                    let hasOverride = session?.regexOverrides[key] != nil
                    let effective = store.effectiveRegexEnabled(defaultEnabled: rule.enabled, overrideKey: key, session: session)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Toggle("", isOn: Binding(
                                get: { effective },
                                set: { v in store.setRegexOverride(overrideKey: key, enabled: v) }
                            ))
                            .labelsHidden()
                            .disabled(session == nil)
                            Text(rule.name.isEmpty ? "未命名规则" : rule.name)
                                .font(.system(size: 12, weight: .semibold))
                            if hasOverride {
                                Text("本局覆盖").font(.caption2).foregroundStyle(.orange)
                                Button("恢复默认") { store.setRegexOverride(overrideKey: key, enabled: nil) }
                                    .lmButton(.ghost, size: .mini)
                            } else if !rule.enabled {
                                Text("默认停用").font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(RegexRuleCodec.displayScopeLabel(rule)).font(.caption2).foregroundStyle(.secondary)
                        }
                        if !rule.pattern.isEmpty {
                            Text("/\(rule.pattern)/\(rule.flags) → \(rule.replacement)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .padding(.leading, 26)
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.55)))
                }
            }
        }
    }

    // MARK: 预览试跑

    private var previewCard: some View {
        SettingsCard("试跑预览", subtitle: "用当前会话合并后的三层规则，对一段示例文本按指定挂载点试跑（不改动任何消息）。", icon: "play.rectangle") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Picker("挂载点", selection: $previewPlacement) {
                        Text("用户输入 (1)").tag(1)
                        Text("AI 输出 (2)").tag(2)
                        Text("斜杠命令 (3)").tag(3)
                        Text("世界书 (5)").tag(5)
                        Text("思考 (6)").tag(6)
                    }.labelsHidden().frame(width: 160)
                    Picker("投影", selection: $previewIsDisplay) {
                        Text("提示词").tag(false)
                        Text("显示").tag(true)
                    }.labelsHidden().frame(width: 100)
                    Spacer()
                    Button("试跑") { runPreview() }
                        .lmButton(.secondary, size: .small)
                        .disabled(previewText.isEmpty)
                }
                TextEditor(text: $previewText)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 70)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                if !previewOutput.isEmpty || !previewSummary.isEmpty {
                    Text("输出：").font(.caption).foregroundStyle(.secondary)
                    Text(previewOutput)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                    if !previewSummary.isEmpty {
                        Text(previewSummary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("当前生效规则：" + store.regexLayerSummary(for: session))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func runPreview() {
        let rules = store.resolvedRegexRules(for: session)
        let charName = effectiveCard?.name ?? "角色"
        let userName = store.resolvedPersonaName(for: session)
        let result = RegexTextEngine.applyDetailed(
            previewText,
            rules: rules,
            placement: previewPlacement,
            depth: 0,
            isMarkdown: previewIsDisplay,
            identity: RegexIdentity(charName: charName, userName: userName),
            skipOnMissingIdentity: true
        )
        previewOutput = result.text
        var parts: [String] = []
        if result.applied.isEmpty { parts.append("没有规则命中") }
        else { parts.append("命中：" + result.applied.map { "\($0.name)×\($0.count)" }.joined(separator: "、")) }
        if !result.warnings.isEmpty { parts.append("警告：" + result.warnings.joined(separator: "；")) }
        let skippedText = RegexTextEngine.describeSkipped(result.skipped)
        if !skippedText.isEmpty { parts.append("跳过：" + skippedText) }
        previewSummary = parts.joined(separator: " · ")
    }

    // MARK: 导入导出

    private func importRegex() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let rules = RegexTextEngine.importSTRegexJSON(data)
        guard !rules.isEmpty else { regexNotice = "没有从文件中解析到有效正则脚本。"; return }
        guard store.importGlobalRegexRules(rules, expectedRevision: regexRevision) else {
            regexNotice = "导入失败：全局正则已在导入前被其他窗口修改（revision 冲突），现有规则未改动，请关闭并重新打开面板后再试。"
            return
        }
        regexRevision = store.regexRevision()
        regexNotice = "已导入 \(rules.count) 条全局正则规则（placement / 深度 / trimStrings / substituteRegex 等字段完整保留）。"
    }

    private func exportRegex() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "atelier-regex.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url, let data = RegexTextEngine.exportSTRegexJSON(store.textRules) else { return }
        try? data.write(to: url, options: .atomic)
        regexNotice = "已导出 \(store.textRules.count) 条全局正则规则。"
    }
}