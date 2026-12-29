import SwiftUI

// MARK: - 右侧工具面板：首页（灯下列表风格）

struct ToolPanelCardItem: Identifiable {
    let id: String
    let title: String
    let icon: String
    var detail: String = ""
    var badge: String? = nil
}

struct ToolPanelHomeView: View {
    @EnvironmentObject var store: Store

    private var builtinItems: [ToolPanelCardItem] {
        var items: [ToolPanelCardItem] = [
            ToolPanelCardItem(id: "director", title: "侧边导演", icon: "movieclapper.fill", detail: "讨论剧情走向、人物动机与节奏")
        ]
        let details: [String: String] = [
            "dsh-dice": "四骰制检定、对抗交锋与宿命带",
            "narrative-damper": "套路表达与重复用词自检",
            "story-compass": "明线与暗线盲盒追踪"
        ]
        for p in store.plugins where p.builtin && p.enabled && p.panel != nil {
            items.append(ToolPanelCardItem(
                id: "plugin:\(p.id)",
                title: p.panel?.title ?? p.manifest.name,
                icon: p.panel?.icon ?? p.manifest.icon,
                detail: details[p.id] ?? p.manifest.detail
            ))
        }
        return items
    }

    private var libraryItems: [ToolPanelCardItem] {
        [
            ToolPanelCardItem(id: "guide", title: "Guide 库", icon: "text.bubble.fill", detail: "剧情指引模板与当前队列"),
            ToolPanelCardItem(id: "cardMemories", title: "改卡记忆", icon: "clock.arrow.circlepath", detail: "角色卡保存快照与一键恢复"),
            ToolPanelCardItem(id: "regex", title: "正则库", icon: "curlybraces", detail: "显示与提示词清洗规则模板"),
            ToolPanelCardItem(id: "skill", title: "Skill 库", icon: "books.vertical.fill", detail: "内置写作指南与自定义 Skill")
        ]
    }

    private var coreItems: [ToolPanelCardItem] {
        [
            ToolPanelCardItem(id: "background", title: "后台任务", icon: "bolt.fill", detail: "自动检定、压缩与变量结算队列"),
            ToolPanelCardItem(id: "diagnostics", title: "提示词诊断", icon: "waveform.path.ecg", detail: "上下文占用与注入来源")
        ]
    }

    private var tavernPluginItems: [ToolPanelCardItem] {
        var items: [ToolPanelCardItem] = []
        for p in store.plugins where !p.builtin && p.enabled && p.panel != nil {
            items.append(ToolPanelCardItem(
                id: "plugin:\(p.id)",
                title: p.panel?.title ?? p.manifest.name,
                icon: p.panel?.icon ?? p.manifest.icon,
                detail: "v\(p.manifest.version) 原生插件"
            ))
        }
        items.append(ToolPanelCardItem(id: "settings:plugins", title: "管理原生插件", icon: "puzzlepiece.extension.fill", detail: "安装、更新与卸载灯下 SDK 插件"))
        items.append(ToolPanelCardItem(id: "settings:extensions", title: "SillyTavern 扩展", icon: "square.stack.3d.up.fill", detail: "酒馆扩展导入与兼容状态（\(store.extensions.filter { $0.isSillyTavern }.count) 个已安装）"))
        return items
    }

    private var dataItems: [ToolPanelCardItem] {
        [
            ToolPanelCardItem(id: "settings:data", title: "导出与导入", icon: "square.and.arrow.up.on.square.fill", detail: "备份、恢复与迁移本机数据")
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "lamp.desk.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                        .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("灯下工具台")
                            .font(.system(size: 14, weight: .semibold))
                        Text("叙事、检定、资料与后台辅助")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                section("内置插件", caption: "随应用内置，免安装", items: builtinItems)
                section("叙事资料", caption: nil, items: libraryItems)
                section("后台与诊断", caption: nil, items: coreItems)
                section("插件与扩展", caption: "原生插件与 SillyTavern 扩展分开管理", items: tavernPluginItems)
                section("数据", caption: nil, items: dataItems)
            }
            .padding(14)
        }
    }

    private func section(_ title: String, caption: String?, items: [ToolPanelCardItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let caption, !caption.isEmpty {
                    Text(caption)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.leading, 2)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Divider()
                            .padding(.leading, 48)
                    }
                    ToolPanelRowButton(item: item) { perform(item.id) }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
    }

    private func perform(_ id: String) {
        if id.hasPrefix("settings:") {
            store.settingsTab = String(id.dropFirst("settings:".count))
            openNativeSettingsWindow()
        } else if id == "background" || id == "diagnostics" {
            store.activeToolPanel = nil
            store.inspectorTab = id == "background" ? .background : .diagnostics
        } else {
            store.openToolPanel(id)
        }
    }
}

private struct ToolPanelRowButton: View {
    let item: ToolPanelCardItem
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Brand.accent.opacity(hovered ? 0.20 : 0.12))
                    Image(systemName: item.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                    if !item.detail.isEmpty {
                        Text(item.detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let badge = item.badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Brand.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Brand.accent.opacity(0.10)))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .contentShape(Rectangle())
            .background(Color.primary.opacity(hovered ? 0.045 : 0))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

// MARK: - 右侧工具面板：详情容器

struct ToolPanelDetailView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    store.closeToolPanel()
                } label: {
                    Label("返回", systemImage: "chevron.left")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Brand.accent)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            Divider()
            Group {
                switch store.activeToolPanel ?? "" {
                case "guide": GuideLibraryPanel()
                case "cardMemories": CardMemoryPanel()
                case "regex": RegexLibraryPanel()
                case "skill": SkillLibraryPanel()
                case "director": SideDirectorPanel()
                default:
                    if let id = store.activeToolPanel, id.hasPrefix("plugin:") {
                        PluginPanelView(pluginId: String(id.dropFirst("plugin:".count)))
                    } else {
                        Text("请选择左侧卡片打开一个工具面板。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(16)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: - Guide 库（剧情指引模板 + 当前队列）

struct GuideLibraryPanel: View {
    @EnvironmentObject var store: Store
    @State private var newText = ""
    @State private var newTurns = 1
    @State private var templateMessage = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                panelTitle("Guide 库", "剧情指引：写入后将在接下来的若干轮回复中持续注入；模板可跨会话复用。", icon: "text.bubble.fill")

                VStack(alignment: .leading, spacing: 8) {
                    Text("写入当前会话")
                        .font(.system(size: 12, weight: .semibold))
                    TextField("例如：让角色在下一轮主动提起旧照片", text: $newText, axis: .vertical)
                        .lineLimit(2...4)
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                    HStack(spacing: 8) {
                        Stepper("持续 \(newTurns) 轮", value: $newTurns, in: 1...99)
                            .font(.caption)
                        Spacer()
                        Button("加入当前队列") {
                            if store.addGuide(newText, turns: newTurns) { newText = "" }
                        }
                        .lmButton(.primary, size: .mini)
                        .disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.currentSession == nil)
                        Button("存为模板") {
                            if store.addGuideTemplate(text: newText, turns: newTurns) {
                                templateMessage = "已保存为模板。"
                                newText = ""
                            }
                        }
                        .lmButton(.secondary, size: .mini)
                        .disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(10)
                .background(panelBox)

                VStack(alignment: .leading, spacing: 8) {
                    Text("当前队列（\(store.currentSession?.guideQueue.count ?? 0)）")
                        .font(.system(size: 12, weight: .semibold))
                    if let session = store.currentSession, !session.guideQueue.isEmpty {
                        ForEach(session.guideQueue) { g in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(g.text).font(.caption).fixedSize(horizontal: false, vertical: true)
                                    Text("剩余 \(g.remainingTurns) 轮").font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Button("移除") { store.removeGuide(g.id) }
                                    .lmButton(.danger, size: .mini)
                            }
                            .padding(8)
                            .background(panelBox)
                        }
                    } else {
                        Text("当前会话还没有剧情指引。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("模板库（\(store.guideLibraryTemplates.count)）")
                        .font(.system(size: 12, weight: .semibold))
                    if !templateMessage.isEmpty {
                        SettingsNotice(text: templateMessage, isError: false)
                    }
                    if store.guideLibraryTemplates.isEmpty {
                        Text("还没有保存的模板。把常用叙事指令写入队列前点「存为模板」。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.guideLibraryTemplates) { t in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(t.text).font(.caption).fixedSize(horizontal: false, vertical: true)
                                    Text("默认持续 \(t.remainingTurns) 轮").font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Button("加入队列") {
                                    if store.addGuide(t.text, turns: t.remainingTurns) { templateMessage = "已加入当前队列。" }
                                }
                                .lmButton(.soft, size: .mini)
                                Button("删除") { store.deleteGuideTemplate(t.id) }
                                    .lmButton(.danger, size: .mini)
                            }
                            .padding(8)
                            .background(panelBox)
                        }
                    }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - 改卡记忆

struct CardMemoryPanel: View {
    @EnvironmentObject var store: Store

    private var currentCard: CharacterCard? { store.currentCharacter }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                panelTitle("改卡记忆", "每次保存角色卡（编辑器保存、改卡工作台、卡片工具）前自动记录一份快照，最多保留 20 份，可一键恢复。", icon: "clock.arrow.circlepath")
                if let card = currentCard {
                    let memories = store.cardMemories[card.id] ?? []
                    VStack(alignment: .leading, spacing: 4) {
                        Text("当前角色卡：\(card.name)")
                            .font(.system(size: 12, weight: .semibold))
                        Text("描述 \(card.description.count) 字 · 世界书 \(card.loreEntries.count) 条 · 快照 \(memories.count) 份")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if memories.isEmpty {
                        Text("还没有历史快照。修改并保存角色卡后，旧版本会出现在这里。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(memories) { m in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(m.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                    SettingsTag(text: m.label, color: .secondary)
                                    Spacer(minLength: 4)
                                    Text(m.timeLabel).font(.caption2).foregroundStyle(.secondary)
                                }
                                Text(m.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                HStack {
                                    Spacer()
                                    Button("恢复此版本") {
                                        _ = store.restoreCardMemory(cardId: card.id, entryId: m.id)
                                    }
                                    .lmButton(.secondary, size: .mini)
                                }
                            }
                            .padding(9)
                            .background(panelBox)
                        }
                    }
                } else {
                    Text("请先打开一张角色卡或进入其会话，再查看改卡记忆。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
        }
    }
}

// MARK: - 正则库

struct RegexLibraryPanel: View {
    @EnvironmentObject var store: Store
    @State private var message = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                panelTitle("正则库", "常用正则模板一键加入；已启用的规则可在显示的正文与发送前提示词中生效（与设置 → 正则文本共用同一份规则）。", icon: "curlybraces")
                if !message.isEmpty { SettingsNotice(text: message, isError: false) }

                VStack(alignment: .leading, spacing: 8) {
                    Text("模板")
                        .font(.system(size: 12, weight: .semibold))
                    ForEach(RegexRuleTemplate.all) { tpl in
                        let exists = store.textRules.contains(where: { $0.name == tpl.name && $0.pattern == tpl.pattern })
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(tpl.name).font(.system(size: 12, weight: .semibold))
                                SettingsTag(text: tpl.scope == "display" ? "显示时" : (tpl.scope == "prompt" ? "发送前" : "两者"), color: .secondary)
                                Spacer()
                                Button(exists ? "已添加" : "添加为规则") {
                                    if store.addRegexTemplate(tpl) { message = "已添加规则「\(tpl.name)」。" }
                                }
                                .lmButton(.soft, size: .mini)
                                .disabled(exists)
                            }
                            Text(tpl.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Text("\(tpl.pattern)  [\(tpl.flags)]")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .lineLimit(2)
                        }
                        .padding(9)
                        .background(panelBox)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("已安装规则（\(store.textRules.count)）")
                        .font(.system(size: 12, weight: .semibold))
                    if store.textRules.isEmpty {
                        Text("还没有正则规则。").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(store.textRules) { rule in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Toggle("", isOn: Binding(
                                        get: { rule.enabled },
                                        set: { v in store.updateTextRule(rule.id) { $0.enabled = v } }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.mini)
                                    Text(rule.name.isEmpty ? rule.pattern : rule.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Button("删除") { store.deleteTextRule(rule.id) }
                                        .lmButton(.danger, size: .mini)
                                }
                                Text("\(rule.pattern)  [\(rule.flags)]")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(2)
                                Text("作用域 \(rule.scope) · 发送前 \(rule.runOnPrompt ? "开" : "关") · 显示时 \(rule.runOnDisplay ? "开" : "关")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(9)
                            .background(panelBox)
                            .opacity(rule.enabled ? 1 : 0.65)
                        }
                    }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - Skill 库

struct SkillLibraryPanel: View {
    @EnvironmentObject var store: Store
    @State private var name = ""
    @State private var content = ""
    @State private var message = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                panelTitle("Skill 库", "内置写作指南与自定义 Skill。改卡工作台与调试 Agent 可通过工具 load_skill 按名称读取。", icon: "books.vertical.fill")
                if !message.isEmpty { SettingsNotice(text: message, isError: false) }

                VStack(alignment: .leading, spacing: 7) {
                    Text("新增自定义 Skill").font(.system(size: 12, weight: .semibold))
                    TextField("名称（例如：古风对白规范）", text: $name)
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                    TextField("内容：给模型的指南正文", text: $content, axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                    HStack {
                        Spacer()
                        Button("添加 Skill") {
                            if store.addCustomSkill(name: name, content: content) {
                                message = "已添加 Skill「\(name.trimmingCharacters(in: .whitespacesAndNewlines))」。"
                                name = ""; content = ""
                            } else if let banner = store.statusBanner {
                                message = banner
                            }
                        }
                        .lmButton(.primary, size: .mini)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(10)
                .background(panelBox)

                VStack(alignment: .leading, spacing: 8) {
                    Text("内置指南（\(Store.builtinSkillGuides.count)）")
                        .font(.system(size: 12, weight: .semibold))
                    ForEach(Store.builtinSkillGuides.keys.sorted(), id: \.self) { key in
                        DisclosureGroup {
                            Text(Store.builtinSkillGuides[key] ?? "")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 4)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "book.closed.fill").font(.system(size: 10)).foregroundStyle(Brand.accent)
                                Text(key).font(.system(size: 12, weight: .medium))
                            }
                        }
                        .padding(9)
                        .background(panelBox)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("自定义 Skill（\(store.customSkills.count)）")
                        .font(.system(size: 12, weight: .semibold))
                    if store.customSkills.isEmpty {
                        Text("还没有自定义 Skill。").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(store.customSkills) { s in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(s.name).font(.system(size: 12, weight: .semibold))
                                    SettingsTag(text: "自定义", color: .teal)
                                    Spacer()
                                    Button("删除") { store.deleteCustomSkill(s.id) }
                                        .lmButton(.danger, size: .mini)
                                }
                                Text(s.content)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(4)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(9)
                            .background(panelBox)
                        }
                    }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - 声明式插件面板渲染

struct PluginPanelView: View {
    @EnvironmentObject var store: Store
    let pluginId: String

    private var plugin: InstalledPlugin? { store.plugins.first(where: { $0.id == pluginId }) }

    var body: some View {
        ScrollView {
            if let plugin, let spec = plugin.panel {
                VStack(alignment: .leading, spacing: 14) {
                    panelTitle(spec.title, spec.detail.isEmpty ? plugin.manifest.detail : spec.detail, icon: spec.icon)
                    if let err = plugin.loadError, !err.isEmpty {
                        SettingsNotice(text: err, isError: true)
                    }
                    if let toast = store.pluginPanelToast[pluginId], !toast.isEmpty {
                        SettingsNotice(text: toast, isError: false)
                    }
                    if !spec.controls.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(spec.controls) { control in
                                controlView(control)
                            }
                        }
                        .padding(10)
                        .background(panelBox)
                    }
                    let visibleActions = spec.actions.filter { $0.id != "refresh" }
                    if !visibleActions.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(visibleActions) { action in
                                Button(action.label) {
                                    store.pluginManager.runPanelAction(pluginId: pluginId, actionId: action.id)
                                }
                                .lmButton(action.primary ? .primary : .secondary, size: .small)
                            }
                            Spacer()
                        }
                    }
                    ForEach(spec.fields) { field in
                        let value = store.pluginPanelFields[pluginId]?[field.id] ?? ""
                        VStack(alignment: .leading, spacing: 4) {
                            Text(field.label)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(value.isEmpty ? "—" : value)
                                .font(field.multiline ? .system(size: 12) : .system(size: 20, weight: .bold, design: .rounded))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(panelBox)
                        }
                    }
                }
                .padding(12)
                .onAppear { store.pluginManager.ensurePanelState(pluginId: pluginId, autoRefresh: true) }
            } else {
                Text("插件面板不可用：插件可能已停用或被卸载。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(16)
            }
        }
    }

    @ViewBuilder
    private func controlView(_ c: PluginPanelControl) -> some View {
        let current = store.pluginPanelState[pluginId]?[c.id] ?? c.defaultValue
        switch c.kind {
        case .picker(let options):
            HStack(spacing: 8) {
                Text(c.label).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Picker(c.label, selection: Binding(
                    get: { current },
                    set: { store.setPluginPanelValue($0, pluginId: pluginId, controlId: c.id) }
                )) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 150)
            }
        case .stepper(let mn, let mx, let step):
            HStack(spacing: 8) {
                Text(c.label).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Stepper(value: Binding(
                    get: { Double(current) ?? mn },
                    set: { v in
                        let val = step >= 1 ? String(Int(v.rounded())) : String(format: "%.1f", v)
                        store.setPluginPanelValue(val, pluginId: pluginId, controlId: c.id)
                    }
                ), in: mn...mx, step: step) {
                    Text(step >= 1 ? String(Int(Double(current) ?? mn)) : (current))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .frame(minWidth: 30)
                }
                .controlSize(.small)
            }
        case .toggle:
            Toggle(c.label, isOn: Binding(
                get: { current == "true" || current == "1" },
                set: { store.setPluginPanelValue($0 ? "true" : "false", pluginId: pluginId, controlId: c.id) }
            ))
            .font(.caption)
        case .text:
            VStack(alignment: .leading, spacing: 3) {
                Text(c.label).font(.caption).foregroundStyle(.secondary)
                TextField(c.label, text: Binding(
                    get: { current },
                    set: { store.setPluginPanelValue($0, pluginId: pluginId, controlId: c.id) }
                ))
                .textFieldStyle(.plain)
                .settingsFieldBackground()
            }
        case .textarea:
            VStack(alignment: .leading, spacing: 3) {
                Text(c.label).font(.caption).foregroundStyle(.secondary)
                TextField(c.label, text: Binding(
                    get: { current },
                    set: { store.setPluginPanelValue($0, pluginId: pluginId, controlId: c.id) }
                ), axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.plain)
                .settingsFieldBackground()
            }
        }
    }
}

// MARK: - 面板公共样式

private let panelBox = RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.6))

private func panelTitle(_ title: String, _ detail: String, icon: String) -> some View {
    HStack(alignment: .top, spacing: 9) {
        Image(systemName: icon)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Brand.accent)
            .frame(width: 22, height: 22)
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            if !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        Spacer(minLength: 0)
    }
}

// MARK: - 侧边导演（v0.8.23）

struct SideDirectorPanel: View {
    @EnvironmentObject var store: Store
    @State private var input = ""

    private let quickPrompts = [
        "分析当前剧情节奏，给出下一步建议",
        "为下一个场景设计一个转折",
        "给在场 NPC 设计隐藏动机",
        "检查人物行为是否前后一致"
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                panelTitle("侧边导演", "在正文之外与导演模型讨论剧情、人物与节奏；导演给出的 <Guide> 建议可一键写入当前会话的 Guide 队列。", icon: "movieclapper.fill")
                if let err = store.sideDirectorError, !err.isEmpty {
                    SettingsNotice(text: err, isError: true)
                }
                let messages = store.sideDirectorActiveMessages
                HStack(spacing: 6) {
                    Text(store.currentSession == nil ? "未选中会话（讨论按全局保存）" : "当前会话：\(store.currentCharacter?.name ?? "未命名") · \(messages.count) 条讨论")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("清空讨论") { store.clearSideDirector() }
                        .lmButton(.danger, size: .mini)
                        .disabled(messages.isEmpty)
                }
                if messages.isEmpty {
                    Text("还没有讨论。可以点下方快捷问题，或直接输入你的想法。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(quickPrompts, id: \.self) { q in
                            Button {
                                Task { await store.sendSideDirectorMessage(q) }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles").font(.system(size: 10)).foregroundStyle(Brand.accent)
                                    Text(q).font(.caption)
                                    Spacer()
                                }
                                .padding(8)
                                .background(panelBox)
                            }
                            .buttonStyle(.plain)
                            .disabled(store.sideDirectorBusy)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(messages) { m in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(m.role == "user" ? "你" : "侧边导演")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(m.content)
                                    .font(.caption)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9)
                            .background(panelBox)
                        }
                    }
                }
                if store.sideDirectorBusy {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("侧边导演思考中…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !store.sideDirectorDrafts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("可写入 Guide 队列的建议（\(store.sideDirectorDrafts.count)）")
                            .font(.system(size: 12, weight: .semibold))
                        ForEach(store.sideDirectorDrafts) { d in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.text).font(.caption).fixedSize(horizontal: false, vertical: true)
                                    Text("持续 \(d.turns) 轮").font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Button(d.accepted ? "已加入" : "加入 Guide 队列") { store.acceptSideDirectorDraft(d.id) }
                                    .lmButton(d.accepted ? .soft : .primary, size: .mini)
                                    .disabled(d.accepted || store.currentSession == nil)
                            }
                            .padding(8)
                            .background(panelBox)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    TextField("和侧边导演讨论剧情…（如：让下一轮出现一个意外访客）", text: $input, axis: .vertical)
                        .lineLimit(2...5)
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                    HStack(spacing: 6) {
                        Text("使用后台模型配置").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Button("发送") {
                            let t = input
                            input = ""
                            Task { await store.sendSideDirectorMessage(t) }
                        }
                        .lmButton(.primary, size: .small)
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.sideDirectorBusy)
                    }
                }
                .padding(10)
                .background(panelBox)
                if let session = store.currentSession, !session.guideQueue.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("当前会话 Guide 队列（\(session.guideQueue.count)）")
                            .font(.system(size: 12, weight: .semibold))
                        ForEach(session.guideQueue) { g in
                            Text("· \(g.text)（剩 \(g.remainingTurns) 轮）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(9)
                    .background(panelBox)
                }
            }
            .padding(12)
        }
    }
}
