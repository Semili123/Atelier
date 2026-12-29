import AppKit
import SwiftUI

struct InspectorPanelView: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabNamespace
    @State private var hoveredTab: InspectorTab?

    var body: some View {
        // 右栏页签内容直接替换，不使用带位移的 transition / 隐式动画：
        // 在 macOS 27 的 NavigationSplitView.inspector 中，VStack 同时布局进出场两套
        // Form / ScrollView 会触发 AppKit 约束循环（Update Constraints passes 超限闪退）。
        VStack(spacing: 0) {
            if let detailId = store.cardDetailId,
               let card = store.characters.first(where: { $0.id == detailId }) {
                CardDetailPanel(card: card)
            } else if store.activeToolPanel != nil {
                ToolPanelDetailView()
            } else {
                tabHeader
                Divider()
                Group {
                    switch store.inspectorTab {
                    case .status: StatusContextForm()
                    case .session: SessionSettingsForm()
                    case .diagnostics: PromptDiagnosticsView()
                    case .background: BackgroundTasksView()
                    case .tools: ToolPanelHomeView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(LamplitAmbientBackground())
    }

    private var tabHeader: some View {
        HStack(spacing: 4) {
            ForEach([InspectorTab.status, InspectorTab.session, InspectorTab.diagnostics, InspectorTab.background, InspectorTab.tools], id: \.self) { tab in
                let selected = store.inspectorTab == tab
                let hovered = hoveredTab == tab
                Button {
                    store.activeToolPanel = nil
                    store.inspectorTab = tab
                } label: {
                    VStack(spacing: 5) {
                        Text(tab.rawValue)
                            .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : (hovered ? Color.primary.opacity(0.82) : Color.secondary))
                        ZStack {
                            if selected {
                                LamplitTabUnderline(height: 2)
                            }
                        }
                        .frame(height: 2)
                    }
                    .frame(minWidth: tab == .tools ? 34 : 50)
                    .padding(.top, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(hovered && !selected ? 0.05 : 0))
                    )
                }
                .buttonStyle(LamplitPressableStyle())
                .onHover { inside in
                    hoveredTab = inside ? tab : (hoveredTab == tab ? nil : hoveredTab)
                }
                .animation(reduceMotion ? nil : Motion.hover, value: hovered)
            }
            Spacer(minLength: 2)
            Button {
                store.showInspector = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .lmCircleButton(.neutral, diameter: 24)
            .help("收起右侧栏 (⌘⌥V)")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .frame(height: 40)
    }
}

struct CardDetailPanel: View {
    @EnvironmentObject var store: Store
    let card: CharacterCard
    @State private var expandedInfo: Bool = true
    @State private var expandedGreetings: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    store.cardDetailId = nil
                } label: {
                    Label("返回", systemImage: "chevron.left")
                        .labelStyle(.titleAndIcon)
                        .font(.callout)
                }
                .lmButton(.ghost, size: .small)
                Spacer()
                Text(card.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button {
                    store.cardDetailId = nil
                    store.showInspector = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .lmCircleButton(.neutral, diameter: 24)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        Group {
                            if let img = store.cachedImage(for: card.portraitURL ?? card.avatarURL, maxPixel: 360) {
                                Image(nsImage: img).resizable().scaledToFill()
                            } else {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.secondary.opacity(0.15))
                                    .overlay(Image(systemName: "person").font(.title))
                            }
                        }
                        .frame(width: 78, height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 5) {
                            Text(card.name)
                                .font(.title3.bold())
                            Text("内嵌世界书 · \(card.worldBookTitle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !card.tags.isEmpty {
                                FlowTags(tags: Array(card.tags.prefix(3)))
                            }
                            let ownSession = store.sessionForCharacter(card)

                            Button {
                                if let own = ownSession {
                                    store.cardDetailId = nil
                                    store.selectSession(own)
                                    store.mainTab = .chat
                                }
                            } label: {
                                Label(ownSession == nil ? "暂无磁盘会话" : "打开会话", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .lmButton(.primary, size: .small)
                            .disabled(ownSession == nil)
                            .help(ownSession == nil ? "只读模式不新建会话" : "打开该角色在磁盘上的会话")
                        }
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))

                    HStack(spacing: 8) {
                        Button("导出 JSON…") { store.exportCardJSON(card) }
                        Button("查看世界书（\(card.loreEntries.count) 条）…") {
                            store.settingsTab = "memory"
                            openNativeSettingsWindow()
                        }
                    }
                    .buttonStyle(LamplitButtonStyle(kind: .secondary, size: .small))

                    GroupBox {
                        DisclosureGroup(isExpanded: $expandedInfo) {
                            VStack(alignment: .leading, spacing: 8) {
                                if !card.description.isEmpty {
                                    Text("角色描述")
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                    Text(card.description)
                                        .font(.caption)
                                        .lineLimit(8)
                                        .textSelection(.enabled)
                                }
                                if !card.personality.isEmpty {
                                    Text("性格")
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                    Text(card.personality)
                                        .font(.caption)
                                        .lineLimit(5)
                                        .textSelection(.enabled)
                                }
                                if card.description.isEmpty && card.personality.isEmpty && card.scenario.isEmpty && card.creatorNotes.isEmpty {
                                    Text("该人物卡未填写描述字段")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if !card.creatorNotes.isEmpty {
                                    Text("创作者说明")
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                    Text(card.creatorNotes)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(5)
                                        .textSelection(.enabled)
                                }
                                if !card.scenario.isEmpty {
                                    Text("背景场景")
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                    Text(card.scenario)
                                        .font(.caption)
                                        .lineLimit(6)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            Label("基本信息", systemImage: "info.circle")
                                .font(.callout.weight(.medium))
                        }
                    }

                    GroupBox {
                        DisclosureGroup(isExpanded: $expandedGreetings) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(Array(card.allGreetings.enumerated()), id: \.offset) { idx, g in
                                    let own = store.sessionForCharacter(card)
                                    let canReuseEmpty = own != nil && own?.isArchived == false && own?.messages.isEmpty == true
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(idx == 0 ? "默认开场白" : "备选开场白 #\(idx)")
                                                .font(.caption.weight(.semibold))
                                            Spacer()
                                            Button(canReuseEmpty || own == nil ? "用此开场白开始" : "新建会话使用") {
                                                if store.startWithGreeting(g, for: card) {
                                                    store.cardDetailId = nil
                                                    store.mainTab = .chat
                                                }
                                            }
                                            .lmButton(.soft, size: .mini)
                                            .font(.caption)
                                            .help(canReuseEmpty || own == nil
                                                  ? "把这段开场白写入这个角色的会话并开始对话"
                                                  : "保留当前会话在进行中列表，新建一个以这段开场白开始的会话")
                                        }
                                        let shownGreeting = MessageTextSanitizer.displayText(g)
                                        Text(String(shownGreeting.prefix(140)) + (shownGreeting.count > 140 ? "…" : ""))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(4)
                                            .textSelection(.enabled)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                            .padding(.top, 8)
                        } label: {
                            Label("开场白 \(card.allGreetings.count)", systemImage: "text.quote")
                                .font(.callout.weight(.medium))
                        }
                    }
                }
                .padding(12)
            }
        }
    }
}

struct FlowTags: View {
    let tags: [String]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(tags, id: \.self) { t in
                    Text(t)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
            }
        }
    }
}

struct StatusContextForm: View {
    @EnvironmentObject var store: Store
    @State private var loreExpanded: Bool = false

    var body: some View {
        Form {
            if let card = store.currentCharacter {
                Section("当前档案") {
                    HStack(spacing: 10) {
                        Group {
                            if let img = store.cachedImage(for: card.avatarURL, maxPixel: 120) {
                                Image(nsImage: img).resizable().scaledToFill()
                            } else {
                                RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.2))
                            }
                        }
                        .frame(width: 42, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.name).font(.callout.weight(.semibold))
                            if let s = store.currentSession {
                                Text("\(s.timeLabel) 开局 · \(s.messages.count) 条消息")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("尚无会话").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    HStack(spacing: 16) {
                        Button("打开人物卡 ↗") { store.openCardDetail(card) }
                            .lmButton(.soft, size: .mini)
                            .font(.callout)
                        Button("打开世界书 ↗") {
                            store.settingsTab = "memory"
                            openNativeSettingsWindow()
                        }
                        .lmButton(.soft, size: .mini)
                        .font(.callout)
                    }
                    .padding(.top, 2)
                }
            }

            if let summary = store.promptSummary {
                Section("上一轮提示词") {
                    LabeledContent("模型") {
                        Text(summary.model).foregroundStyle(.secondary)
                    }
                    LabeledContent("传输") {
                        Text(summary.streamed ? "流式 SSE" : "非流式完整响应").foregroundStyle(.secondary)
                    }
                    LabeledContent("思考") {
                        Text(summary.thinking).foregroundStyle(.secondary)
                    }
                    LabeledContent("送入消息") {
                        Text("\(summary.messageCount) 条（系统提示词 \(summary.systemPromptChars) 字）").foregroundStyle(.secondary)
                    }
                    LabeledContent("命中世界书") {
                        Text(summary.matchedLoreTitles.isEmpty ? "无" : "\(summary.matchedLoreTitles.count) 条")
                            .foregroundStyle(.secondary)
                    }
                    if !summary.matchedLoreTitles.isEmpty {
                        Text(summary.matchedLoreTitles.prefix(6).joined(separator: "、"))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(3)
                    }
                    if summary.droppedHistoryCount > 0 {
                        LabeledContent("上下文裁剪") {
                            Text("省略较早 \(summary.droppedHistoryCount) 条").foregroundStyle(.secondary)
                        }
                    }
                }
            }

            let mvuVM = MvuEngine.buildStatusViewModel(statData: effectiveMvu, receipts: store.currentSession?.mvuReceipts ?? [])
            let mvuCardDetected = store.cardUsesMvu(store.currentCharacter)
            Section {
                if effectiveMvu.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(mvuCardDetected
                             ? "检测到这张角色卡声明了 MVU 状态变量，但开场白和 [InitVar] 世界书里暂未读到可初始化的数据。"
                             : "当前会话尚无已结算的状态变量。开场白里的 <UpdateVariable>/<JSONPatch>、<initvar> 或 [InitVar] 世界书会在载入时自动初始化。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if mvuCardDetected, let key = store.currentSession?.key {
                            Button("从开场白重新读取") { store.resetMvuState(sessionKey: key) }
                                .lmButton(.soft, size: .mini)
                                .font(.caption)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Label(mvuVM.timeSummary, systemImage: "clock")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            if mvuVM.changedCount > 0 {
                                Text("最近变更 \(mvuVM.changedCount) 项")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Brand.accent)
                            }
                        }
                        if !mvuVM.tags.isEmpty {
                            Text(mvuVM.tags.map { "#\($0)" }.joined(separator: "  "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let latest = store.currentSession?.mvuReceipts.last(where: { !$0.analysis.isEmpty }) {
                            Text(latest.analysis)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let notice = store.mvuNotice, !notice.isEmpty {
                            Text(notice)
                                .font(.caption2)
                                .foregroundStyle(notice.contains("失败") ? .orange : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    if mvuVM.groups.isEmpty {
                        Text("变量树为空对象，等待下一次规则结算。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(mvuVM.groups) { group in
                        MvuGroupView(group: group)
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    Text("角色状态")
                    Text(effectiveMvu.isEmpty ? "未初始化" : "已就绪")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(effectiveMvu.isEmpty ? Color.secondary : Brand.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill((effectiveMvu.isEmpty ? Color.secondary : Brand.accent).opacity(0.12)))
                    Spacer(minLength: 4)
                    if !effectiveMvu.isEmpty, let key = store.currentSession?.key {
                        Button("重读") { store.resetMvuState(sessionKey: key) }
                            .buttonStyle(.plain)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help("清除当前状态变量，并从开场白 / [InitVar] 重新读取")
                    }
                }
            }

            Section("世界书与词条") {
                DisclosureGroup("内嵌世界书（\(store.currentCharacter?.loreEntries.count ?? 0) 条）", isExpanded: $loreExpanded) {
                    ForEach(Array((store.currentCharacter?.loreEntries ?? []).prefix(8))) { entry in
                        LabeledContent {
                            Text(entry.enabled ? "启用" : "停用")
                                .font(.caption2)
                                .foregroundStyle(entry.enabled ? .green : .secondary)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(entry.title).font(.caption).lineLimit(1)
                                if !entry.keys.isEmpty {
                                    Text(entry.keys.prefix(3).joined(separator: ", "))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    if let card = store.currentCharacter, card.loreEntries.count > 8 {
                        Button("在设置中查看全部 \(card.loreEntries.count) 条…") {
                            store.settingsTab = "memory"
                            openNativeSettingsWindow()
                        }
                        .lmButton(.soft, size: .mini)
                        .font(.caption)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var effectiveMvu: [String: Any] {
        store.currentSession?.mvuStatData ?? [:]
    }
}

/// 原生 SwiftUI 变量状态卡分组（MVU 结算结果，替代旧版 HTML 状态栏）。
struct MvuGroupView: View {
    let group: MvuEngine.GroupCard
    @State private var expanded: Bool = true

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                if !group.rows.isEmpty {
                    ForEach(group.rows) { row in
                        MvuRowView(row: row)
                    }
                }
                ForEach(group.subgroups) { sub in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(sub.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(sub.rows) { row in
                            MvuRowView(row: row, indented: true)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.vertical, 2)
        } label: {
            HStack(spacing: 5) {
                Text(group.icon).font(.caption)
                Text(group.title)
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 4)
                Text("\(group.rows.count + group.subgroups.reduce(0) { $0 + $1.rows.count })")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

struct MvuRowView: View {
    let row: MvuEngine.Row
    var indented: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Text(row.label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, indented ? 8 : 0)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let boolValue = row.boolValue {
                Text(row.valueText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(boolValue ? Brand.accent : Color.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill((boolValue ? Brand.accent : Color.secondary).opacity(0.12)))
            } else if !row.tags.isEmpty {
                Text(row.tags.prefix(4).map { "#\($0)" }.joined(separator: " "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            } else if let progress = row.progress {
                HStack(spacing: 5) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.16))
                        .frame(width: 42, height: 5)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Brand.accent)
                                .frame(width: max(3, 42 * CGFloat(min(1, max(0, progress)))), height: 5)
                        }
                    Text(row.valueText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.86))
                        .lineLimit(1)
                }
            } else {
                Text(row.valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.86))
                    .lineLimit(3)
                    .multilineTextAlignment(.trailing)
            }
            if let delta = row.delta {
                Text(delta)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(deltaColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(deltaColor.opacity(0.14)))
            }
        }
    }

    private var deltaColor: Color {
        switch row.deltaTone {
        case "pos": return .green
        case "neg": return .orange
        default: return .secondary
        }
    }
}

struct SessionSettingsForm: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            if let s = store.currentSession {
                Section("当前会话") {
                    LabeledContent("角色") {
                        Text(store.currentCharacter?.name ?? "—").foregroundStyle(.secondary)
                    }
                    LabeledContent("会话") {
                        Text("\(s.displayTitle) · \(s.timeLabel)").foregroundStyle(.secondary)
                    }
                    LabeledContent("磁盘消息") {
                        Text("\(s.messages.count) 条").foregroundStyle(.secondary)
                    }
                    LabeledContent("状态") {
                        Text(s.isArchived ? "已归档" : "进行中").foregroundStyle(.secondary)
                    }
                }

                Section("预设与模型（来自存档）") {
                    LabeledContent("预设") {
                        Text(store.currentPreset?.name ?? (s.presetId.isEmpty ? "未记录" : s.presetId))
                            .foregroundStyle(.secondary)
                    }
                    if let preset = store.currentPreset {
                        LabeledContent("默认温度") {
                            Text(String(format: "%.2f", preset.temperature)).foregroundStyle(.secondary)
                        }
                        LabeledContent("系统提示词") {
                            Text("\(preset.systemPrompt.count) 字").foregroundStyle(.secondary)
                        }
                        if !preset.authorNote.isEmpty {
                            LabeledContent("作者注") {
                                Text(String(preset.authorNote.prefix(40)) + (preset.authorNote.count > 40 ? "…" : ""))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    LabeledContent("存档记录模型") {
                        Text(s.modelId.isEmpty ? "未记录" : s.modelId).foregroundStyle(.secondary)
                    }
                    LabeledContent("本轮会话模型") {
                        Text(store.currentModelForSession).foregroundStyle(.secondary)
                    }
                    LabeledContent("API 通道") {
                        Text(store.selectedProvider?.name ?? store.providerName).foregroundStyle(.secondary)
                    }
                    LabeledContent("对话写入") {
                        Text(s.isArchived ? "归档只读" : "写回当前会话分片")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("阅读外观（即时生效）") {
                    Picker("外观模式", selection: $store.appearanceChoice) {
                        Text("跟随系统").tag("跟随系统")
                        Text("浅色").tag("浅色")
                        Text("深色").tag("深色")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: store.appearanceChoice) { _, _ in store.applyAppearance() }
                    HStack {
                        Text("正文字号")
                        Slider(value: $store.fontSize, in: 12...22, step: 1)
                        Text("\(Int(store.fontSize)) pt").monospacedDigit().frame(width: 40)
                    }
                    Toggle("宋体衬线排版", isOn: $store.useSerifFont)
                }

                Section("模型与预设入口") {
                    Button("打开后台任务中心（MVU 结算 / 压缩 / 检定 / 剧情指引）") {
                        store.inspectorTab = .background
                    }
                    .lmButton(.soft, size: .mini)
                    Button("编辑 API 通道与模型显示…") {
                        store.settingsTab = "model"
                        openNativeSettingsWindow()
                    }
                    .lmButton(.soft, size: .mini)
                    Button("查看预设提示词…") {
                        store.settingsTab = "prompts"
                        openNativeSettingsWindow()
                    }
                    .lmButton(.soft, size: .mini)
                    Button("查看世界书…") {
                        store.settingsTab = "memory"
                        openNativeSettingsWindow()
                    }
                    .lmButton(.soft, size: .mini)
                }
            } else {
                Section {
                    Text("尚未选择会话")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
