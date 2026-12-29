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
        HStack(spacing: 2) {
            ForEach(InspectorTab.primaryTabs, id: \.self) { tab in
                let selected = store.inspectorTab == tab && store.activeToolPanel == nil
                let hovered = hoveredTab == tab
                Button {
                    store.activeToolPanel = nil
                    store.inspectorTab = tab
                } label: {
                    VStack(spacing: 5) {
                        Text(tab.rawValue)
                            .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : (hovered ? Color.primary.opacity(0.82) : Color.secondary))
                            .lineLimit(1)
                        ZStack {
                            if selected {
                                LamplitTabUnderline(height: 2)
                            }
                        }
                        .frame(height: 2)
                    }
                    .frame(minWidth: 62)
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

            // 诊断 / 后台 / 工具统一收纳到「更多」，避免 5 个页签挤在窄栏里截断文字。
            let moreSelected = store.activeToolPanel == nil && !store.inspectorTab.isPrimary
            Menu {
                ForEach(InspectorTab.moreTabs, id: \.self) { tab in
                    Button {
                        store.activeToolPanel = nil
                        store.inspectorTab = tab
                    } label: {
                        Label(tab.rawValue, systemImage: store.inspectorTab == tab ? "checkmark" : tab.symbolName)
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(moreSelected ? store.inspectorTab.compactLabel : "更多")
                        .font(.system(size: 12.5, weight: moreSelected ? .semibold : .regular))
                        .foregroundStyle(moreSelected ? Brand.accent : Color.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .semibold))
                        .foregroundStyle(moreSelected ? Brand.accent.opacity(0.9) : Color.secondary.opacity(0.65))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(moreSelected ? Brand.accent.opacity(0.11) : Color.clear)
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize(horizontal: true, vertical: false)
            .help("提示词诊断、后台任务与工具面板")

            Spacer(minLength: 2)
            Button {
                store.showInspector = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .lmCircleButton(.neutral, diameter: 24)
            .help("收起右侧栏 (⌥⌘V)")
        }
        .padding(.horizontal, 10)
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

    private var ownSession: SessionItem? {
        store.sessionForCharacter(card)
    }

    private var greetingCount: Int {
        card.allGreetings.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    private var sessionCount: Int {
        (store.sessionsByCharacter[card.id] ?? []).count
    }

    private var heroImage: NSImage? {
        store.cachedImage(for: card.portraitURL ?? card.avatarURL, maxPixel: 720)
    }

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
                VStack(alignment: .leading, spacing: 12) {
                    heroHeader
                    actionRow
                    infoSection
                    greetingsSection
                }
                .padding(12)
            }
        }
    }

    // MARK: 封面与元信息

    private var heroHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomLeading) {
                if let img = heroImage {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 168)
                        .clipped()
                } else {
                    ZStack {
                        LinearGradient(colors: [Brand.nightTop, Brand.nightBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "flame.fill")
                            .font(.system(size: 38, weight: .semibold))
                            .foregroundStyle(Brand.emberLight.opacity(0.85))
                    }
                    .frame(height: 168)
                }
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
                    .frame(height: 92)
                    .frame(maxWidth: .infinity, alignment: .bottom)
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.name)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                    if !card.tags.isEmpty {
                        Text(card.tags.prefix(4).map { "#\($0)" }.joined(separator: "  "))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 168)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
            )

            HStack(spacing: 5) {
                metaChip("\(sessionCount) 游玩", symbol: "bubble.left.and.bubble.right")
                metaChip("\(greetingCount) 开场", symbol: "text.quote")
                if !card.loreEntries.isEmpty {
                    metaChip("\(card.loreEntries.count) 词条", symbol: "books.vertical")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !card.description.isEmpty {
                Text(card.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                startOrContinue()
            } label: {
                Label(ownSession == nil ? "开始游玩" : "继续游玩", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .lmButton(.primary, size: .small)
            .help(ownSession == nil ? "用默认开场白创建会话并开始" : "打开该角色在磁盘上的会话")
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.32), lineWidth: 0.75)
        )
    }

    private func metaChip(_ text: String, symbol: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary.opacity(0.82))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.055)))
        .overlay(Capsule(style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.30), lineWidth: 0.6))
    }

    private var actionRow: some View {
        HStack(spacing: 6) {
            Button {
                store.cardEditorId = card.id
                store.showCardEditor = true
            } label: {
                Label("编辑", systemImage: "pencil")
                    .frame(maxWidth: .infinity)
            }
            .lmButton(.ghost, size: .mini)
            .help("编辑人物卡")

            Button {
                store.exportCardJSON(card)
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .lmButton(.ghost, size: .mini)
            .help("导出人物卡 JSON")

            Button {
                store.settingsTab = "memory"
                openNativeSettingsWindow()
            } label: {
                Label("世界书", systemImage: "books.vertical")
                    .frame(maxWidth: .infinity)
            }
            .lmButton(.ghost, size: .mini)
            .help("在设置中查看世界书与记忆（\(card.loreEntries.count) 条内嵌词条）")
        }
    }

    // MARK: 基本信息（折叠卡）

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup(isExpanded: $expandedInfo) {
                VStack(alignment: .leading, spacing: 9) {
                    infoBlock("角色描述", text: card.description, lineLimit: 8)
                    infoBlock("性格", text: card.personality, lineLimit: 5)
                    infoBlock("背景场景", text: card.scenario, lineLimit: 6)
                    infoBlock("创作者说明", text: card.creatorNotes, lineLimit: 5, secondary: true)
                    if card.description.isEmpty && card.personality.isEmpty && card.scenario.isEmpty && card.creatorNotes.isEmpty {
                        Text("该人物卡未填写描述字段")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                sectionLabel("基本信息", symbol: "info.circle")
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.32), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private func infoBlock(_ title: String, text: String, lineLimit: Int, secondary: Bool = false) -> some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(text)
                    .font(.caption)
                    .foregroundStyle(secondary ? Color.secondary : Color.primary.opacity(0.86))
                    .lineLimit(lineLimit)
                    .textSelection(.enabled)
            }
        }
    }

    private func sectionLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
        }
    }

    // MARK: 开场白列表

    private var greetingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup(isExpanded: $expandedGreetings) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(card.allGreetings.enumerated()), id: \.offset) { idx, g in
                        let own = ownSession
                        let canReuseEmpty = own != nil && own?.isArchived == false && own?.messages.isEmpty == true
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(idx == 0 ? "默认开场白" : "备选开场白 #\(idx)")
                                    .font(.caption.weight(.semibold))
                                Spacer(minLength: 2)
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
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.25), lineWidth: 0.6)
                        )
                    }
                }
                .padding(.top, 8)
            } label: {
                HStack(spacing: 5) {
                    sectionLabel("开场白", symbol: "text.quote")
                    Text("\(greetingCount)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.055)))
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.32), lineWidth: 0.75)
        )
    }

    private func startOrContinue() {
        if let own = ownSession, !own.isArchived {
            store.cardDetailId = nil
            store.selectSession(own)
            store.mainTab = .chat
            return
        }
        let greeting = card.allGreetings.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? card.firstMessage
        if store.startWithGreeting(greeting, for: card) {
            store.cardDetailId = nil
            store.mainTab = .chat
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
    @State private var showMvuEditor: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let card = store.currentCharacter {
                    archiveCard(card)
                }
                roleStatusCard
                worldBookCard
            }
            .padding(12)
        }
        .sheet(isPresented: $showMvuEditor) {
            if let key = store.currentSession?.key {
                MvuVariableEditorSheet(sessionKey: key).environmentObject(store)
            }
        }
    }

    // MARK: 当前档案（卡册头部）

    private func archiveCard(_ card: CharacterCard) -> some View {
        let session = store.currentSession
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if let img = store.cachedImage(for: card.portraitURL ?? card.avatarURL, maxPixel: 220) {
                        Image(nsImage: img).resizable().scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(LinearGradient(colors: [Brand.nightTop, Brand.nightBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(
                                Text(String(card.name.prefix(1)))
                                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Brand.emberLight.opacity(0.9))
                            )
                    }
                }
                .frame(width: 66, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.16), radius: 6, y: 3)

                VStack(alignment: .leading, spacing: 5) {
                    Text(card.name)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(2)
                    if let s = session {
                        HStack(spacing: 4) {
                            statusChip("\(s.messages.count) 条消息", symbol: "bubble.left.and.bubble.right")
                            statusChip(s.isArchived ? "历史归档" : "进行中", symbol: s.isArchived ? "archivebox" : "circle.fill", tint: s.isArchived ? nil : Brand.accent)
                        }
                        Text("\(s.timeLabel) 开局")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("尚无会话 · 选择一张开场白开始")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !card.tags.isEmpty {
                        Text(card.tags.prefix(2).map { "#\($0)" }.joined(separator: "  ")
                             + (card.tags.count > 2 ? "  +\(card.tags.count - 2)" : ""))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 4)

            HStack(spacing: 8) {
                Button {
                    store.openCardDetail(card)
                } label: {
                    Label("打开人物卡", systemImage: "person.text.rectangle")
                }
                .lmButton(.soft, size: .small)
                Button {
                    store.settingsTab = "memory"
                    openNativeSettingsWindow()
                } label: {
                    Label("世界书", systemImage: "books.vertical")
                }
                .lmButton(.ghost, size: .small)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Brand.accent.opacity(0.12), Color(nsColor: .controlBackgroundColor).opacity(0.76)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(alignment: .topTrailing) {
            Image(systemName: "circle.grid.3x3.fill")
                .font(.system(size: 48))
                .foregroundStyle(Brand.accent.opacity(0.11))
                .padding(10)
                .allowsHitTesting(false)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Brand.accent.opacity(0.20), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func statusChip(_ text: String, symbol: String, tint: Color? = nil) -> some View {
        let neutral = tint == nil
        let resolved = tint ?? .primary
        return HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 7.5, weight: .semibold))
                .foregroundStyle(neutral ? Color.secondary : resolved)
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(neutral ? Color.secondary : Color.primary.opacity(0.86))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule(style: .continuous).fill((neutral ? Color.primary : resolved).opacity(0.075)))
        .overlay(Capsule(style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.32), lineWidth: 0.6))
    }

    // MARK: 角色状态（分组折叠卡）

    @ViewBuilder
    private var roleStatusCard: some View {
        let rawMvuReceipts = store.currentSession?.mvuReceipts ?? []
        let mvuDshExt = store.currentCharacter?.parsedDshTavernExtension()
        let mvuVM = MvuEngine.buildStatusViewModel(
            statData: MvuRules.maskForDisplay(effectiveMvu, external: mvuDshExt),
            receipts: MvuRules.maskReceipts(rawMvuReceipts, statData: effectiveMvu, external: mvuDshExt)
        )
        let mvuCardDetected = store.cardUsesMvu(store.currentCharacter)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label("角色状态", systemImage: "chart.bar.doc.horizontal")
                    .font(.system(size: 13, weight: .semibold))
                Text(effectiveMvu.isEmpty ? "未初始化" : "已就绪")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(effectiveMvu.isEmpty ? Color.secondary : Brand.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill((effectiveMvu.isEmpty ? Color.secondary : Brand.accent).opacity(0.11)))
                Spacer(minLength: 4)
                if !effectiveMvu.isEmpty, let key = store.currentSession?.key {
                    Button("编辑") { showMvuEditor = true }
                        .lmButton(.ghost, size: .mini)
                        .help("手动编辑状态变量（隐藏字段与只读字段不可改，受 limits 约束）")
                    Button("重读") { store.resetMvuState(sessionKey: key) }
                        .lmButton(.ghost, size: .mini)
                        .help("清除当前状态变量，并从开场白 / [InitVar] 重新读取")
                }
            }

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
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Brand.accent.opacity(0.10)))
                        }
                    }
                    if !mvuVM.tags.isEmpty {
                        FlowTags(tags: mvuVM.tags.map { "#\($0)" })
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
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.28), lineWidth: 0.6)
                )

                if mvuVM.groups.isEmpty {
                    Text("变量树为空对象，等待下一次规则结算。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 7) {
                        ForEach(mvuVM.groups) { group in
                            MvuGroupView(group: group)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.34), lineWidth: 0.75)
        )
    }

    // MARK: 世界书与词条

    private var worldBookCard: some View {
        let entries = store.currentCharacter?.loreEntries ?? []
        let enabledCount = entries.filter(\.enabled).count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label("世界书与词条", systemImage: "books.vertical")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if !entries.isEmpty {
                    Text("\(enabledCount)/\(entries.count)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                Spacer(minLength: 4)
                Button("打开 ↗") {
                    store.settingsTab = "memory"
                    openNativeSettingsWindow()
                }
                .lmButton(.ghost, size: .mini)
                .help("在设置中打开世界书与记忆")
            }

            DisclosureGroup(isExpanded: $loreExpanded) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.prefix(8))) { entry in
                        HStack(alignment: .top, spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).font(.caption).lineLimit(1)
                                if !entry.keys.isEmpty {
                                    Text(entry.keys.prefix(3).joined(separator: ", "))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            Text(entry.enabled ? "启用" : "停用")
                                .font(.caption2)
                                .foregroundStyle(entry.enabled ? Brand.accent : .secondary)
                        }
                        .padding(.vertical, 5)
                        if entry.id != entries.prefix(8).last?.id { Divider().opacity(0.5) }
                    }
                    if let card = store.currentCharacter, card.loreEntries.count > 8 {
                        Button("在设置中查看全部 \(card.loreEntries.count) 条…") {
                            store.settingsTab = "memory"
                            openNativeSettingsWindow()
                        }
                        .lmButton(.soft, size: .mini)
                        .font(.caption)
                        .padding(.top, 6)
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("内嵌世界书（\(entries.count) 条）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.85))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.34), lineWidth: 0.75)
        )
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
            .padding(.horizontal, 8)
        } label: {
            HStack(spacing: 5) {
                Text(group.icon).font(.caption)
                Text(group.title)
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 4)
                Text("\(group.rows.count + group.subgroups.reduce(0) { $0 + $1.rows.count })")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.055)))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .padding(.vertical, 1)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.24), lineWidth: 0.6)
        )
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

                Section("预设与模型") {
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

                Section("相关设置") {
                    Button("提示词预设…") {
                        store.settingsTab = "prompts"
                        openNativeSettingsWindow()
                    }
                    .lmButton(.soft, size: .mini)
                    Button("模型与 API 通道…") {
                        store.settingsTab = "model"
                        openNativeSettingsWindow()
                    }
                    .lmButton(.soft, size: .mini)
                    Button("世界书与记忆…") {
                        store.settingsTab = "memory"
                        openNativeSettingsWindow()
                    }
                    .lmButton(.soft, size: .mini)
                    Button("外观与阅读…") {
                        store.settingsTab = "appearance"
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
