import AppKit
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

    private var panelItems: [ToolPanelCardItem] {
        var items: [ToolPanelCardItem] = BuiltinToolsCatalog.enabledPanels(plugins: store.plugins).map { entry in
            ToolPanelCardItem(id: entry.id, title: entry.title, icon: entry.icon, detail: entry.detail)
        }
        for p in store.plugins where !p.builtin && p.enabled && p.panel != nil {
            items.append(ToolPanelCardItem(
                id: "plugin:\(p.id)",
                title: p.panel?.title ?? p.manifest.name,
                icon: p.panel?.icon ?? p.manifest.icon,
                detail: "v\(p.manifest.version) 灯下插件"
            ))
        }
        return items
    }

    private var libraryItems: [ToolPanelCardItem] {
        [
            ToolPanelCardItem(id: "stcontext", title: "STcontext 引擎", icon: "text.append", detail: "独立 ST 预设与模型、完整历史生成/重生成"),
            ToolPanelCardItem(id: "cardMemories", title: "改卡记忆", icon: "clock.arrow.circlepath", detail: "角色卡保存快照与一键恢复"),
            ToolPanelCardItem(id: "guide", title: "Guide 库", icon: "text.bubble.fill", detail: "剧情指引模板与当前队列"),
            ToolPanelCardItem(id: "regex", title: "正则库", icon: "curlybraces", detail: "显示与提示词清洗规则模板"),
            ToolPanelCardItem(id: "skill", title: "Skill 库", icon: "books.vertical.fill", detail: "内置写作指南与自定义 Skill"),
            ToolPanelCardItem(id: "script", title: "剧本模式", icon: "book.closed", detail: "小说按章/按量切片、逐拍推进与偏离度报告"),
            ToolPanelCardItem(id: "compass", title: "剧情罗盘", icon: "safari", detail: "明线暗线、盲盒暗线不泄底、候选角标与分叉试玩"),
            ToolPanelCardItem(id: "cardFoundry", title: "造卡与 MVU", icon: "person.text.rectangle", detail: "小说/想法自动拆卡、卡转 MVU 变量与状态栏"),
            ToolPanelCardItem(id: "audiobook", title: "有声书", icon: "headphones", detail: "分页连续朗读、自动翻页与角色音色"),
            ToolPanelCardItem(id: "npcProfiles", title: "人物档案", icon: "person.crop.rectangle.stack.fill", detail: "新登场人物自动建档与去重注入"),
            ToolPanelCardItem(id: "translateCaption", title: "翻译与配图描述", icon: "character.bubble", detail: "消息翻译与配图 Caption"),
            ToolPanelCardItem(id: "bookmarks", title: "书签与临时会话", icon: "bookmark.fill", detail: "书签、临时聊天、ST 会话导入导出与资源库"),
            ToolPanelCardItem(id: "performance", title: "性能观测", icon: "speedometer", detail: "首 Token 延迟、耗时、缓存命中与内存")
        ]
    }

    private var managerItems: [ToolPanelCardItem] {
        [
            ToolPanelCardItem(id: "settings:plugins", title: "管理灯下插件", icon: "puzzlepiece.extension.fill", detail: "内置插件、第三方插件与权限审计")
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
                        Text("资料库与插件面板快捷入口")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                section("快捷面板", caption: "内置插件与第三方插件面板；启停与管理在「设置 → 插件」", items: panelItems)
                section("叙事资料", caption: "按对象整理的创作资料库", items: libraryItems)
                section("插件管理", caption: nil, items: managerItems)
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
                case "stcontext": STContextQuickPanel()
                case "cardMemories": CardMemoryPanel()
                case "regex": RegexLibraryPanel()
                case "skill": SkillLibraryPanel()
            case "script": ScriptModePanel()
            case "compass": StoryCompassPanel()
            case "cardFoundry": CardFoundryPanel()
                case "audiobook": AudiobookPanel()
                case "npcProfiles": NPCProfilePanel()
                case "translateCaption": TranslateCaptionPanel()
                case "bookmarks": BookmarksPanel()
                case "performance": PerformancePanel()
                case "director": SideDirectorPanel()
                case "phone": PhoneSimulatorPanel()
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
    @State private var summary = ""
    @State private var purpose = "card"
    @State private var modelInvocable = true
    @State private var userInvocable = true
    @State private var refSkillId = ""
    @State private var refPath = ""
    @State private var refContent = ""
    @State private var message = ""
    private let purposes = [("card", "卡片"), ("writing", "写作"), ("background", "后台")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                panelTitle("Skill 库", "内置指南、自定义 Skill 与世界书 [skill] 条目。改卡工作台/调试 Agent 可用 load_skill 按目录读取并加载参考文件；写作类 Skill 会自动注入本局主对话。", icon: "books.vertical.fill")
                if !message.isEmpty { SettingsNotice(text: message, isError: message.contains("失败") || message.contains("不能") || message.contains("已存在") || message.contains("请先")) }
                if let banner = store.statusBanner, !banner.isEmpty {
                    Text(banner).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text("新增自定义 Skill").font(.system(size: 12, weight: .semibold))
                    TextField("名称（例如：古风对白规范）", text: $name)
                        .textFieldStyle(.plain).settingsFieldBackground()
                    TextField("简介（可选：AI 选择 Skill 时看到的摘要）", text: $summary)
                        .textFieldStyle(.plain).settingsFieldBackground()
                    Picker("用途", selection: $purpose) {
                        ForEach(purposes, id: \.0) { p in Text(p.1).tag(p.0) }
                    }
                    .pickerStyle(.segmented)
                    HStack(spacing: 14) {
                        Toggle("模型可调用", isOn: $modelInvocable)
                        Toggle("用户可使用", isOn: $userInvocable)
                        Spacer()
                        Button("导入 SKILL.md / zip…") { importSkill() }
                            .lmButton(.secondary, size: .mini)
                    }
                    .font(.caption)
                    TextField("正文：给模型的指南（支持 SKILL.md frontmatter 写法）", text: $content, axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.plain).settingsFieldBackground()
                    HStack {
                        Spacer()
                        Button("添加 Skill") {
                            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            if store.addCustomSkill(name: trimmedName, content: content, summary: summary, purpose: purpose, references: [], modelInvocable: modelInvocable, userInvocable: userInvocable) {
                                message = "已添加 Skill「\(trimmedName)」。"
                                name = ""; content = ""; summary = ""; purpose = "card"; modelInvocable = true; userInvocable = true
                            } else if let banner = store.statusBanner {
                                message = banner
                            }
                        }
                        .lmButton(.primary, size: .mini)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(10).background(panelBox)

                VStack(alignment: .leading, spacing: 8) {
                    Text("世界书 Skill（当前会话可见：\(store.worldbookSkills(for: store.currentSession).count)）")
                        .font(.system(size: 12, weight: .semibold))
                    Text("在世界书条目标题里写「[skill] 名称」即可成为 Skill；「[skill-ref:父名称] 参考名」会挂到同名 Skill 的参考文件。它们默认作为写作 Skill 注入本局主对话，也可在下方逐项关闭。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    let wbSkills = store.worldbookSkills(for: store.currentSession)
                    if wbSkills.isEmpty {
                        Text("当前角色卡 / 预设 / 绑定世界书里没有 [skill] 条目。").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(wbSkills) { s in
                            HStack {
                                Image(systemName: "book.pages.fill").font(.system(size: 10)).foregroundStyle(Brand.accent)
                                Text(s.name).font(.system(size: 12, weight: .semibold))
                                SettingsTag(text: "世界书", color: .orange)
                                if !s.references.isEmpty { SettingsTag(text: "\(s.references.count) 个参考文件", color: .gray) }
                                Spacer()
                                writingToggle(s)
                            }
                            .padding(9).background(panelBox)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("内置指南（\(Store.builtinSkillGuides.count)）")
                        .font(.system(size: 12, weight: .semibold))
                    ForEach(Store.builtinSkillGuides.keys.sorted(), id: \.self) { key in
                        DisclosureGroup {
                            Text(Store.builtinSkillGuides[key] ?? "")
                                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "book.closed.fill").font(.system(size: 10)).foregroundStyle(Brand.accent)
                                Text(key).font(.system(size: 12, weight: .medium))
                                if let d = Store.builtinSkillSummaries[key] {
                                    Text(d).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        .padding(9).background(panelBox)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("自定义 Skill（\(store.customSkills.count)）")
                        .font(.system(size: 12, weight: .semibold))
                    if store.customSkills.isEmpty {
                        Text("还没有自定义 Skill。").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(store.customSkills) { s in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(s.name).font(.system(size: 12, weight: .semibold))
                                    SettingsTag(text: s.purposeLabel, color: s.purpose == "writing" ? .purple : (s.purpose == "background" ? .indigo : .teal))
                                    SettingsTag(text: s.sourceLabel, color: .gray)
                                    if !s.modelInvocable { SettingsTag(text: "关闭模型调用", color: .gray) }
                                    if !s.userInvocable { SettingsTag(text: "用户不可用", color: .gray) }
                                    Spacer()
                                    if s.purpose == "writing" { writingToggle(s) }
                                    Button("删除") { store.deleteCustomSkill(s.id) }
                                        .lmButton(.danger, size: .mini)
                                }
                                HStack(spacing: 4) {
                                    Text("分配 Agent：").font(.caption2).foregroundStyle(.secondary)
                                    ForEach(["card", "foreground", "background"], id: \.self) { role in
                                        let assigned = s.effectiveAgents.contains(role)
                                        Button {
                                            var next = s.effectiveAgents
                                            if assigned {
                                                guard next.count > 1 else { message = "至少保留一个 Agent 分配；如需停用请在「本局开关」或关闭模型调用。"; return }
                                                next.removeAll { $0 == role }
                                            } else {
                                                next.append(role)
                                            }
                                            next = CustomSkill.normalizeAgents(next)
                                            store.updateCustomSkill(s.id) { $0.agents = next }
                                            message = "Skill「\(s.name)」已分配给：" + CustomSkill(id: "", name: "", content: "", createdAt: "", purpose: "card", agents: next).agentLabels
                                        } label: {
                                            Text(role == "card" ? "改卡" : (role == "foreground" ? "主对话写作" : "后台/调试"))
                                                .font(.caption2)
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(RoundedRectangle(cornerRadius: 5).fill(assigned ? Brand.accent.opacity(0.22) : Color.secondary.opacity(0.10)))
                                                .foregroundStyle(assigned ? Brand.accent : .secondary)
                                        }.buttonStyle(.plain)
                                    }
                                }
                                if !s.summary.isEmpty {
                                    Text(s.summary).font(.caption).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Text(s.content).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                                    .fixedSize(horizontal: false, vertical: true)
                                if !s.references.isEmpty {
                                    Text("参考文件：" + s.references.map(\.path).joined(separator: "、"))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                HStack(spacing: 6) {
                                    TextField("references/note.md", text: Binding(
                                        get: { refSkillId == s.id ? refPath : "" },
                                        set: { refSkillId = s.id; refPath = $0 }
                                    ))
                                    .textFieldStyle(.plain).font(.caption).settingsFieldBackground()
                                    .frame(maxWidth: 190)
                                    TextField("参考文件内容", text: Binding(
                                        get: { refSkillId == s.id ? refContent : "" },
                                        set: { refSkillId = s.id; refContent = $0 }
                                    ))
                                    .textFieldStyle(.plain).font(.caption).settingsFieldBackground()
                                    Button("添加参考") {
                                        if store.upsertSkillReference(skillId: s.id, path: refPath, content: refContent) {
                                            message = "已保存参考文件「\(refPath)」。"
                                            refPath = ""; refContent = ""; refSkillId = ""
                                        } else if let banner = store.statusBanner { message = banner }
                                    }.lmButton(.secondary, size: .mini)
                                    if !s.references.isEmpty {
                                        Menu("删除参考") {
                                            ForEach(s.references, id: \.path) { r in
                                                Button(r.path) {
                                                    store.deleteSkillReference(skillId: s.id, path: r.path)
                                                    message = "已删除参考文件「\(r.path)」。"
                                                }
                                            }
                                        }.menuStyle(.borderlessButton).font(.caption).fixedSize()
                                    }
                                }
                            }
                            .padding(9).background(panelBox)
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private func writingToggle(_ s: CustomSkill) -> some View {
        let enabled = !(store.currentSession?.disabledWritingSkillIds.contains(s.id) ?? false)
        Toggle("本局启用", isOn: Binding(
            get: { enabled },
            set: { on in
                guard let key = store.currentSession?.key else { return }
                store.mutateSession(key: key) { sess in
                    if on { sess.disabledWritingSkillIds.removeAll { $0 == s.id } }
                    else if !sess.disabledWritingSkillIds.contains(s.id) { sess.disabledWritingSkillIds.append(s.id) }
                }
            }
        ))
        .toggleStyle(.switch).controlSize(.mini).font(.caption)
    }

    private func importSkill() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "md")!, .zip].compactMap { $0 }
        panel.allowsOtherFileTypes = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择 SKILL.md 或包含 SKILL.md 的 Skill 文件夹压缩包"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if store.importSkill(from: url) {
            message = store.statusBanner ?? "已导入 Skill。"
        } else {
            message = store.statusBanner ?? "导入 Skill 失败。"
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
