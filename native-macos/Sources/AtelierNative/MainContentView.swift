import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RootSplitView: View {
    @EnvironmentObject var store: Store
    @State private var columnVisibility: NavigationSplitViewVisibility =
        UserDefaults.standard.bool(forKey: Store.sidebarCollapsedDefaultsKey) ? .detailOnly : .doubleColumn
    @State private var galleryPreview: GalleryPreviewItem?

    private var windowSubtitle: String {
        guard let session = store.currentSession else { return "选择会话" }
        if store.isGenerating {
            let phase = store.promptSummary?.streamed == false ? "正在等待完整回复…" : "正在回复…"
            return "\(session.messages.count) 条消息 · \(store.pendingSpeakerName ?? store.currentGroup?.name ?? store.currentCharacter?.name ?? "角色") \(phase)"
        }
        return "\(session.messages.count) 条消息 · \(session.isArchived ? "历史归档" : "进行中")"
    }

    /// 侧栏收起后的 46pt 图标栏：保留品牌/展开、人物卡库与设置入口。
    private var collapsedSidebarRail: some View {
        VStack(spacing: 12) {
            Button {
                columnVisibility = .doubleColumn
                store.setSidebarCollapsed(false)
            } label: {
                BrandMark(size: 28)
                    .frame(width: 34, height: 34)
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("打开侧边栏 (⌥⌘B)")
            .accessibilityLabel("打开侧边栏")

            Button {
                store.showCardLibrary = true
            } label: {
                Image(systemName: "rectangle.stack.badge.plus")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .lmCircleButton(.neutral, diameter: 30)
            .help("人物卡库（选择 / 新建 / 导入）")
            .accessibilityLabel("人物卡库")

            Spacer(minLength: 0)

            Button {
                openNativeSettingsWindow()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .lmCircleButton(.neutral, diameter: 30)
            .help("打开设置 (⌘,)")
            .accessibilityLabel("打开设置")
        }
        .padding(.vertical, 10)
        .frame(width: 46)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.55))
    }

    var body: some View {
        Group {
            if store.workspaceMode == .cardWorkbench {
                CardWorkbenchWorkspaceView()
            } else {
                playView
            }
        }
    }

    private var playView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 256, max: 300)
        } detail: {
            HStack(spacing: 0) {
                if columnVisibility == .detailOnly && !store.focusMode {
                    collapsedSidebarRail
                    Divider()
                }
                MainContentView(openImagePreview: { galleryPreview = $0 })
            }
                .navigationTitle(store.currentGroup?.name ?? store.currentCharacter?.name ?? Brand.chineseName)
                .navigationSubtitle(windowSubtitle)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            ReaderTextViewRegistry.openFindBar()
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .help("在对话正文中查找 (⌥⌘F)")
                        .disabled(store.mainTab != .chat)

                        Button {
                            store.showGlobalSearch = true
                        } label: {
                            Image(systemName: "magnifyingglass.circle")
                        }
                        .help("全局消息搜索（跨会话）")

                        Button {
                            store.showCommandPalette = true
                        } label: {
                            Image(systemName: "command")
                        }
                        .help("命令面板与快速跳转 (⌘K)")

                        Button {
                            store.focusMode.toggle()
                        } label: {
                            Image(systemName: store.focusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        }
                        .help(store.focusMode ? "退出专注阅读模式 (⌃⌘F)" : "专注阅读模式 (⌃⌘F)")

                        Button {
                            store.showInspector.toggle()
                        } label: {
                            Image(systemName: "sidebar.right")
                        }
                        .help(store.showInspector ? "隐藏右侧栏 (⌥⌘V)" : "显示右侧栏 (⌥⌘V)")

                        Menu {
                            Button("在访达中打开数据目录") { store.openDataFolderInFinder() }
                            Button("重新读取磁盘分片") { store.reloadFromDisk() }
                            Divider()
                            Button("会话管理 / 时间线检查点…") { store.showSessionManager = true }
                            Button("导入人物卡（PNG / JSON）…") { importCardFromPanel() }
                            Divider()
                            Button("全局消息搜索…") { store.showGlobalSearch = true }
                            Button(store.hasActiveTemporarySession ? "退出临时聊天" : "开启临时聊天") {
                                if store.hasActiveTemporarySession { store.exitTemporaryChat() } else { store.startTemporaryChat() }
                            }
                            Button("导出当前会话为 SillyTavern JSON…") { store.exportCurrentSessionAsST(jsonl: false) }
                            Button("导出当前会话为 SillyTavern JSONL…") { store.exportCurrentSessionAsST(jsonl: true) }
                            Button("导入 SillyTavern 会话（.json / .jsonl）…") { importSTChatFromPanel() }
                            if let card = store.currentCharacter {
                                Button("打开「\(card.name)」卡片详情") { store.openCardDetail(card) }
                                Button("编辑「\(card.name)」人物卡…") { store.cardEditorId = card.id; store.showCardEditor = true }
                                Button("导出当前人物卡 JSON…") { store.exportCardJSON(card) }
                                Button("导出当前人物卡 PNG（内嵌角色卡）…") { exportCardPNG(card) }
                            } else {
                                Button("新建空白人物卡…") { store.cardEditorId = nil; store.showCardEditor = true }
                            }
                            Divider()
                            Button("命运骰子检定… (⌘D)") { store.showDiceSheet = true }
                            Button("快速跳转与命令 (⌘K)") { store.showCommandPalette = true }
                            Divider()
                            Picker("外观模式", selection: $store.appearanceChoice) {
                                Text("跟随系统").tag("跟随系统")
                                Text("浅色").tag("浅色")
                                Text("深色").tag("深色")
                            }
                            .onChange(of: store.appearanceChoice) { _, _ in store.applyAppearance() }
                            Toggle("使用宋体衬线排版阅读", isOn: $store.useSerifFont)
                            Divider()
                            Toggle("专注阅读模式", isOn: $store.focusMode)
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .help("更多操作")
                    }
                }
                .inspector(isPresented: $store.showInspector) {
                    InspectorPanelView()
                        .inspectorColumnWidth(min: 290, ideal: 320, max: 400)
                }
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            store.applyAppearance()
            let target: NavigationSplitViewVisibility = (store.focusMode || store.sidebarCollapsed) ? .detailOnly : .doubleColumn
            if columnVisibility != target { columnVisibility = target }
        }
        .onChange(of: store.focusMode) { _, focused in
            // 直接切换分栏显隐，不用 SwiftUI 弹簧插值驱动窗口级 SplitView 约束。
            if focused {
                store.showInspector = false
                columnVisibility = .detailOnly
            } else {
                columnVisibility = store.sidebarCollapsed ? .detailOnly : .doubleColumn
            }
        }
        .onChange(of: store.sidebarCollapsed) { _, collapsed in
            guard !store.focusMode else { return }
            let target: NavigationSplitViewVisibility = collapsed ? .detailOnly : .doubleColumn
            if columnVisibility != target { columnVisibility = target }
        }
        .onChange(of: columnVisibility) { _, newValue in
            guard !store.focusMode else { return }
            store.setSidebarCollapsed(newValue == .detailOnly)
        }
        .sheet(isPresented: $store.showCommandPalette) {
            CommandPaletteView()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showDiceSheet) {
            DiceSheetView()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showSessionManager) {
            SessionManagerSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showGlobalSearch) {
            GlobalSearchSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showCardEditor) {
            CardEditorSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showCardLibrary) {
            CardLibrarySheet()
                .environmentObject(store)
        }
        .sheet(item: $galleryPreview) { item in
            VStack(alignment: .leading, spacing: 12) {
                Image(nsImage: item.image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 760, maxHeight: 560)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.headline)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let prompt = item.prompt, !prompt.isEmpty {
                        ScrollView {
                            Text(prompt)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 72)
                        .padding(8)
                        .background(Color.secondary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(.horizontal, 4)
                HStack(spacing: 10) {
                    Button("关闭") { galleryPreview = nil }
                        .lmButton(.ghost, size: .small)
                    Spacer()
                    if let prompt = item.prompt, !prompt.isEmpty {
                        Button("复制提示词") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(prompt, forType: .string)
                            store.galleryNotice = "已复制生图提示词。"
                        }
                        .lmButton(.secondary, size: .small)
                    }
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    }
                    .lmButton(.secondary, size: .small)
                    Button("导出原图…") { exportGalleryImage(item) }
                        .lmButton(.primary, size: .small)
                }
            }
            .padding(16)
            .frame(minWidth: 600)
        }
    }

    private func importSTChatFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, UTType(filenameExtension: "jsonl") ?? .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.importSillyTavernChat(from: url)
    }

    private func importCardFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = CardImportPanel.contentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            _ = store.importCharacterCard(from: url)
        }
    }

    private func exportCardPNG(_ card: CharacterCard) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(card.name).png"
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            _ = store.exportCardPNGToFile(card, to: url)
        }
    }

    private func exportGalleryImage(_ item: GalleryPreviewItem) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.url.lastPathComponent
        if let type = UTType(filenameExtension: item.url.pathExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: item.url)
            try data.write(to: url, options: .atomic)
            store.statusBanner = "已导出原图：\(item.url.lastPathComponent)"
        } catch {
            store.statusBanner = "导出原图失败：\(error.localizedDescription)"
        }
    }
}

struct GalleryPreviewItem: Identifiable {
    let id = UUID()
    let url: URL
    let image: NSImage
    let title: String
    let subtitle: String
    let prompt: String?
}

struct GalleryItem: Identifiable {
    let id: String
    let messageId: String
    let title: String
    let subtitle: String
    let url: URL
    let prompt: String
    let model: String
    let size: String
}

struct MainContentView: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let openImagePreview: (GalleryPreviewItem) -> Void
    @State private var showGalleryStylePopover = false
    @Namespace private var mainTabNamespace
    @State private var hoveredTab: MainContentTab?
    @StateObject private var readingViewport = ReadingViewportModel()
    @State private var messageHoverController = MessageHoverController()
    @State private var hoveredMessage: MessageHoverState?
    @State private var editingMessage: ChatMessage?
    @State private var openedCardPage: CardFrontendPage?

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Group {
                if store.mainTab == .chat {
                    VStack(spacing: 0) {
                        chatPane
                        StatusHUDView()
                        ComposerFooter()
                    }
                } else {
                    galleryPane
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            .overlay(alignment: .top) {
                ZStack {
                    if let toast = store.statusToast {
                        StatusToastView(toast: toast) {
                            store.dismissCurrentStatusToast()
                        }
                        .padding(.top, 10)
                        .padding(.horizontal, 20)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .zIndex(20)
                    }
                }
                .animation(reduceMotion ? nil : Motion.fade, value: store.statusToast?.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .background(LamplitAmbientBackground())
        .sheet(isPresented: $store.showProseRefineSheet) {
            ProseRefineSheet()
                .environmentObject(store)
        }
        .sheet(item: $editingMessage) { msg in
            MessageEditSheet(message: msg)
                .environmentObject(store)
        }
        .sheet(item: $openedCardPage) { page in
            CardFrontendPageSheet(page: page)
                .environmentObject(store)
                .environmentObject(store.composerDraft)
        }
        .onChange(of: store.selectedSessionKey) { _, _ in
            hoveredMessage = nil
        }
    }

    // DSH 式下划线双页签：对话 / 画廊；右侧保留当前人物卡入口
    private var tabBar: some View {
        HStack(spacing: 8) {
            ForEach(MainContentTab.allCases, id: \.self) { tab in
                let selected = store.mainTab == tab
                let hovered = hoveredTab == tab
                Button {
                    store.mainTab = tab
                } label: {
                    VStack(spacing: 5) {
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : (hovered ? Color.primary.opacity(0.82) : Color.secondary))
                        ZStack {
                            if selected {
                                LamplitTabUnderline()
                            }
                        }
                        .frame(height: 2.5)
                    }
                    .frame(width: 64)
                    .padding(.top, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(hovered && !selected ? 0.05 : 0))
                    )
                }
                .buttonStyle(LamplitPressableStyle())
                .onHover { inside in
                    hoveredTab = inside ? tab : (hoveredTab == tab ? nil : hoveredTab)
                }
                .animation(reduceMotion ? nil : Motion.hover, value: hovered)
            }
            Spacer()
            Menu {
                Button {
                    store.generateWithSTContext(regenerate: false)
                } label: {
                    Label("生成下一楼（完整可见历史）", systemImage: "arrow.forward.circle.fill")
                }
                .disabled(store.isGenerating || store.currentSession == nil || store.currentSession?.isArchived == true)
                Button {
                    store.generateWithSTContext(regenerate: true)
                } label: {
                    Label("重生成最后一楼（完整可见历史）", systemImage: "arrow.clockwise.circle.fill")
                }
                .disabled(store.isGenerating || store.currentSession == nil || store.currentSession?.isArchived == true)
                Divider()
                Button("预览 STcontext 提示词") { store.refreshSTContextPreview() }
                Button("打开 STcontext 工具面板") { store.openToolPanel("stcontext") }
                Button("STcontext 引擎设置…") {
                    store.settingsTab = "stcontext"
                    openNativeSettingsWindow()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "text.append").font(.system(size: 10.5, weight: .semibold))
                    Text("STcontext").font(.system(size: 11, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .semibold))
                }
                .foregroundStyle(store.stContextConfig.enabled ? Brand.accent : .secondary)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: true, vertical: false)
            .help("STcontext 独立预设引擎：独立预设库、可选独立模型、完整可见历史生成/重生成")
        }
        .padding(.horizontal, 16)
        .padding(.top, 5)
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private var chatPane: some View {
        let msgs = store.messagesForCurrent()
        if msgs.isEmpty && !store.isGenerating {
            VStack(spacing: 12) {
                Spacer()
                BrandMark(size: 54)
                    .padding(.bottom, 2)
                Text("开始你们的故事")
                    .font(.headline)
                if let group = store.currentGroup {
                    Text("在下方输入第一句话，开始和群聊「\(group.name)」的对话。可用 @成员名 点名。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else if let card = store.currentCharacter {
                    Text("在下方输入第一句话，开始和 \(card.name) 的对话。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                HStack(spacing: 10) {
                    if let card = store.currentCharacter,
                       !card.allGreetings.isEmpty,
                       store.currentSession?.isArchived != true {
                        Button {
                            _ = store.startWithGreeting(nil, for: card)
                        } label: {
                            Label("载入默认开场白", systemImage: "sparkles")
                        }
                        .lmButton(.primary, size: .regular)
                        .help("把人物卡的第一条可用开场白写入当前会话（没有会话时会自动新建），然后就可以开始对话")
                    }
                    if let card = store.currentCharacter {
                        Button("查看人物卡详情") {
                            store.openCardDetail(card)
                        }
                        .lmButton(.secondary, size: .regular)
                    }
                }
                Spacer()
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LamplitAmbientBackground())
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
            .motion(Motion.gentle, value: msgs.isEmpty)
        } else {
            NativeReadingView(
                character: store.currentCharacter,
                groupName: store.currentGroup?.name,
                pendingSpeakerName: store.pendingSpeakerName,
                displayRules: store.resolvedRegexRules(for: store.currentSession),
                personaName: store.resolvedPersonaName(for: store.currentSession),
                messages: msgs,
                sessionKey: store.selectedSessionKey ?? "",
                fontSize: store.fontSize,
                useSerifFont: store.useSerifFont,
                accentColor: NSColor.controlAccentColor,
                dialogueHighlight: store.dialogueHighlight,
                dialogueHighlightColor: DialogueHighlightPalette.nsColor(for: store.dialogueHighlightStyle),
                isGenerating: store.isGenerating,
                streamingText: store.streamingText,
                isStreaming: store.promptSummary?.streamed ?? store.streamEnabled,
                viewport: readingViewport,
                hoverController: messageHoverController,
                onMessageHover: { state in
                    hoveredMessage = state
                },
                onOpenCardPage: { page in
                    openedCardPage = page
                }
            )
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    messageHoverController.updatePointer(at: location)
                case .ended:
                    messageHoverController.pointerExited()
                }
            }
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [Color(nsColor: .textBackgroundColor).opacity(0), Color(nsColor: .textBackgroundColor).opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 22)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                if let hover = hoveredMessage {
                    MessageHoverBar(hover: hover) { msg in
                        messageHoverController.setBarHovered(false)
                        hoveredMessage = nil
                        editingMessage = msg
                    }
                    .padding(.trailing, 16)
                    .offset(y: max(4, hover.anchorY))
                    .transition(.opacity)
                    .onHover { inside in
                        messageHoverController.setBarHovered(inside)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !readingViewport.isAtBottom {
                    Button {
                        readingViewport.scrollToBottom()
                    } label: {
                        Label("回到最新", systemImage: "arrow.down")
                    }
                    .lmButton(.secondary, size: .small)
                    .help("回到底部并恢复自动跟随新消息")
                    .padding(.trailing, 18)
                    .padding(.bottom, 18)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(reduceMotion ? nil : Motion.fade, value: hoveredMessage?.id)
            .animation(reduceMotion ? nil : Motion.gentle, value: readingViewport.isAtBottom)
            .transition(.opacity)
            .motion(Motion.gentle, value: msgs.isEmpty)
        }
    }

    // MARK: - AI 绘画画廊（仅聚合当前会话由 API 生成的配图，最新在前）

    private var galleryItems: [GalleryItem] {
        guard let session = store.currentSession else { return [] }
        var items: [GalleryItem] = []
        for msg in session.messages.reversed() {
            guard !msg.imageURLs.isEmpty else { continue }
            let isGenerated = msg.imageMeta != nil || msg.excludeFromContext || !msg.imageRefs.isEmpty
            guard isGenerated else { continue }
            let meta = msg.imageMeta
            let caption = (meta?.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                ? (msg.content.replacingOccurrences(of: "🎨", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "AI 配图"
                    : msg.content.replacingOccurrences(of: "🎨", with: "").trimmingCharacters(in: .whitespacesAndNewlines))
                : (meta?.caption ?? "AI 配图")
            let model = meta?.model ?? ""
            let size = meta?.size ?? ""
            let subtitleParts = [model, size].filter { !$0.isEmpty }
            let subtitle = subtitleParts.isEmpty ? "API 绘画" : subtitleParts.joined(separator: " · ")
            let prompt = meta?.prompt ?? ""
            for url in msg.imageURLs {
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                items.append(GalleryItem(
                    id: "\(msg.id)-\(url.lastPathComponent)",
                    messageId: msg.id,
                    title: caption,
                    subtitle: subtitle,
                    url: url,
                    prompt: prompt,
                    model: model,
                    size: size
                ))
            }
        }
        return items
    }

    private var galleryPane: some View {
        let items = galleryItems
        return VStack(spacing: 0) {
            galleryControls
            Divider()
            if items.isEmpty {
                VStack(spacing: 10) {
                    BrandMark(size: 46)
                        .padding(.bottom, 2)
                    Text("还没有 AI 配图")
                        .font(.headline)
                    Text("在对话中聊到想定格的画面后，点击上方「生成配图」。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("\(Brand.chineseName) 会调用所选生图模型为当前会话作画，并保存到本地 media 目录。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(LamplitAmbientBackground())
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 16)], spacing: 16) {
                        ForEach(items) { item in
                            GalleryTile(item: item, store: store, openPreview: openImagePreview)
                        }
                    }
                    .padding(20)
                }
                .background(LamplitAmbientBackground())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .motion(Motion.gentle, value: items.count)
    }

    private var galleryControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "paintbrush.pointed")
                    .foregroundStyle(.secondary)
                Text("AI 绘画")
                    .font(.system(size: 13, weight: .semibold))
                if let card = store.currentCharacter {
                    Text("为「\(card.name)」的当前会话生成配图")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    Motion.animate(Motion.snappy) { showGalleryStylePopover.toggle() }
                } label: {
                    Label(showGalleryStylePopover ? "收起画风与反向词" : "画风与反向词", systemImage: "slider.horizontal.3")
                        .font(.caption)
                }
                .lmButton(showGalleryStylePopover ? .soft : .ghost, size: .small)
                .help("展开设置全局画风提示词与反向词")
            }

            HStack(spacing: 10) {
                Text("生图模型")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if store.galleryModelChoices.isEmpty {
                    Text("没有可用模型，请先在设置 → 模型与 API 添加")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("生图模型", selection: Binding(
                        get: { store.galleryModel },
                        set: { store.selectGalleryModel($0) }
                    )) {
                        ForEach(store.galleryModelChoices, id: \.provider.id) { group in
                            Section(group.provider.name) {
                                ForEach(group.models, id: \.self) { m in
                                    Text(GalleryEngine.isImageModel(m) ? "\(m)  · 生图" : m).tag(m)
                                }
                            }
                        }
                        if !store.galleryModel.isEmpty && !store.models.contains(store.galleryModel) {
                            Text("\(store.galleryModel)（已不在模型列表）").tag(store.galleryModel)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(minWidth: 180, maxWidth: 250, alignment: .leading)
                }

                Text("尺寸")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("尺寸", selection: $store.gallerySize) {
                    ForEach(GalleryEngine.sizes, id: \.self) { size in
                        Text(size == "auto" ? "自动" : size).tag(size)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 110, alignment: .leading)

                Text("画质")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("画质", selection: $store.galleryQuality) {
                    ForEach(GalleryEngine.qualities, id: \.self) { q in
                        Text(q).tag(q)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 90, alignment: .leading)

                Spacer(minLength: 0)

                Toggle("每轮自动配图", isOn: $store.galleryAutoIllustrate)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help("每次角色回复完成后，自动使用所选生图模型为这一段剧情生成一张配图")
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField("", text: $store.galleryPrompt, prompt: Text("画面提示词（可留空：自动取当前会话最新剧情，交由聊天模型规划画面）"), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                    .font(.callout)

                Button {
                    store.startGalleryGeneration()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: store.isGeneratingImage ? "text.badge.plus" : "sparkles")
                        Text(store.isGeneratingImage ? "加入队列" : "生成配图")
                    }
                    .frame(minWidth: 84)
                }
                .lmButton(.primary, size: .regular)
                .disabled(store.galleryModelChoices.isEmpty || store.currentSession == nil || store.currentSession?.isArchived == true)
                .help(store.isGeneratingImage ? "当前有配图正在绘制，点击后将按顺序排队执行" : "调用所选模型 /images/generations 生成一张配图并保存到当前会话")

                if store.isGeneratingImage {
                    Button {
                        store.cancelGalleryGeneration()
                    } label: {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("停止绘制")
                        }
                        .frame(minWidth: 84)
                    }
                    .lmButton(.secondary, size: .regular)
                    .accessibilityLabel("停止绘制")
                    .help("取消正在进行的配图请求，可稍后重新生成")
                }
            }

            if !store.galleryJobs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("配图队列：\(store.galleryPendingCount) 项等待" + (store.galleryRunningJob != nil ? " · 1 项绘制中" : ""))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("清理已完成") { store.clearFinishedGalleryJobs() }
                            .buttonStyle(.plain)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(store.galleryJobs.prefix(5))) { job in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(job.status == .running ? Color.accentColor : (job.status == .failed ? Color.orange : Color.secondary.opacity(0.5)))
                                .frame(width: 6, height: 6)
                            Text(job.status.label)
                                .font(.caption2)
                                .foregroundStyle(job.status == .failed ? .orange : .secondary)
                                .frame(width: 44, alignment: .leading)
                            Text(job.displayPrompt)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let err = job.error, !err.isEmpty {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if job.status == .failed || job.status == .cancelled {
                                Button("重试") { store.retryGalleryJob(job.id) }
                                    .buttonStyle(.plain)
                                    .font(.caption2)
                                    .foregroundStyle(Color.accentColor)
                            }
                            if job.status != .running {
                                Button {
                                    store.removeGalleryJob(job.id)
                                } label: {
                                    Image(systemName: "xmark")
                                }
                                .buttonStyle(.plain)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.03)))
            }

            if showGalleryStylePopover {
                GalleryStyleSection()
                    .environmentObject(store)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .top)),
                        removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .top))
                    ))
            }

            if let err = store.galleryError, !err.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button {
                        store.galleryError = nil
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .lmCircleButton(.neutral, diameter: 22)
                }
            } else if let notice = store.galleryNotice, !notice.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: store.isGeneratingImage ? "hourglass" : "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(LamplitAmbientBackground())
        .motion(Motion.snappy, value: showGalleryStylePopover)
    }
}

private struct GalleryStyleSection: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("画风提示词会追加到每次生图提示词前，适合固定统一画风；反向词用于排除不想要的画面元素。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack(spacing: 10) {
                Text("生图渠道").font(.caption).foregroundStyle(.secondary)
                Picker("生图渠道", selection: Binding(
                    get: { store.galleryProviderKind },
                    set: { store.galleryProviderKind = $0; _ = store.persistMetaSettings() }
                )) {
                    ForEach(ImageProviderKind.allCases) { k in Text(k.label).tag(k.rawValue) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 170)
                if store.galleryProviderKind != ImageProviderKind.openai.rawValue {
                    Text(store.galleryProviderKind == ImageProviderKind.comfyui.rawValue ? "ComfyUI 地址与工作流 JSON 可在下方填写" : "接口地址 / API Key（当前模型与 API 通道）")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            if store.galleryProviderKind == ImageProviderKind.comfyui.rawValue {
                HStack(spacing: 8) {
                    TextField("", text: $store.galleryComfyEndpoint, prompt: Text("ComfyUI 地址，如 http://127.0.0.1:8188/prompt"))
                        .textFieldStyle(.roundedBorder).font(.caption)
                    TextField("", text: $store.galleryComfyModel, prompt: Text("ckpt_name"))
                        .textFieldStyle(.roundedBorder).font(.caption).frame(width: 130)
                }
                TextField("", text: $store.galleryComfyWorkflow, prompt: Text("工作流 JSON（可含 {{prompt}} {{negative}} {{width}} {{height}} {{reference_image}} {{lora_name}} {{lora_strength}} 占位；留空用默认 txt2img）"), axis: .vertical)
                    .textFieldStyle(.roundedBorder).font(.caption).lineLimit(1...3)
                HStack(spacing: 8) {
                    TextField("", text: $store.galleryComfyReferenceImagePath, prompt: Text("参考图路径（ComfyUI LoadImage，可选）"))
                        .textFieldStyle(.roundedBorder).font(.caption)
                    Button("选择…") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.image]
                        panel.allowsMultipleSelection = false
                        panel.canChooseDirectories = false
                        if panel.runModal() == .OK, let url = panel.url {
                            store.galleryComfyReferenceImagePath = url.path
                            _ = store.persistMetaSettings()
                        }
                    }
                    .font(.caption)
                    if !store.galleryComfyReferenceImagePath.isEmpty {
                        Button("清除") {
                            store.galleryComfyReferenceImagePath = ""
                            _ = store.persistMetaSettings()
                        }
                        .font(.caption)
                    }
                }
                HStack(spacing: 8) {
                    TextField("", text: $store.galleryComfyLoRAName, prompt: Text("LoRA 文件名（可选，如 styles/anime.safetensors）"))
                        .textFieldStyle(.roundedBorder).font(.caption)
                    Text(String(format: "%.2f", store.galleryComfyLoRAStrength))
                        .font(.caption2).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                    Slider(value: $store.galleryComfyLoRAStrength, in: 0...2, step: 0.05)
                        .frame(width: 110)
                        .help("LoRA 强度（strength_model / strength_clip）")
                }
            } else if store.galleryProviderKind == ImageProviderKind.novelai.rawValue || store.galleryProviderKind == ImageProviderKind.gemini.rawValue || store.galleryProviderKind == ImageProviderKind.customHTTP.rawValue {
                TextField("", text: Binding(
                    get: {
                        if store.galleryProviderKind == ImageProviderKind.novelai.rawValue { return store.galleryNovelAIEndpoint }
                        if store.galleryProviderKind == ImageProviderKind.gemini.rawValue { return store.galleryGeminiEndpoint }
                        return store.galleryImageCustomEndpoint
                    },
                    set: { v in
                        if store.galleryProviderKind == ImageProviderKind.novelai.rawValue { store.galleryNovelAIEndpoint = v }
                        else if store.galleryProviderKind == ImageProviderKind.gemini.rawValue { store.galleryGeminiEndpoint = v }
                        else { store.galleryImageCustomEndpoint = v }
                    }
                ), prompt: Text("接口地址 URL"))
                .textFieldStyle(.roundedBorder).font(.caption)
                if store.galleryProviderKind == ImageProviderKind.customHTTP.rawValue {
                    TextField("", text: $store.galleryImageCustomBody, prompt: Text("自定义 JSON 请求体模板（支持 {{prompt}} {{negative}} {{size}} {{model}}），留空用默认"), axis: .vertical)
                        .textFieldStyle(.roundedBorder).font(.caption).lineLimit(1...2)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("画风提示词")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("", text: $store.galleryStylePrompt, prompt: Text("如 anime illustration, soft lighting, film grain"), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...2)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("反向词（negative prompt）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("", text: $store.galleryNegativePrompt, prompt: Text("如 lowres, bad anatomy, extra fingers, watermark"), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...2)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onChange(of: store.galleryComfyReferenceImagePath) { _, _ in _ = store.persistMetaSettings() }
        .onChange(of: store.galleryComfyLoRAName) { _, _ in _ = store.persistMetaSettings() }
        .onChange(of: store.galleryComfyLoRAStrength) { _, _ in _ = store.persistMetaSettings() }
        .onChange(of: store.galleryComfyWorkflow) { _, _ in _ = store.persistMetaSettings() }
        .onChange(of: store.galleryComfyEndpoint) { _, _ in _ = store.persistMetaSettings() }
    }
}

struct GalleryTile: View {
    let item: GalleryItem
    let store: Store
    let openPreview: (GalleryPreviewItem) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var isRedrawing: Bool {
        store.galleryRedrawingId == item.messageId
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                Color.secondary.opacity(0.08)
                if let img = store.cachedImage(for: item.url, maxPixel: 800) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(hovered && !reduceMotion ? 1.035 : 1)
                } else {
                    Text("图片无法读取").font(.caption).foregroundStyle(.secondary)
                }
                if isRedrawing {
                    Color.black.opacity(0.48)
                    VStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("重绘中…").font(.caption).foregroundStyle(.white)
                    }
                    .transition(.opacity)
                }
                if hovered && !isRedrawing {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        Spacer()
                    }
                    .padding(8)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 220)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(hovered ? Brand.accent.opacity(0.38) : Color.black.opacity(0.06), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                if let img = store.cachedImage(for: item.url, maxPixel: 1600) {
                    openPreview(GalleryPreviewItem(
                        url: item.url,
                        image: img,
                        title: item.title,
                        subtitle: item.subtitle,
                        prompt: item.prompt
                    ))
                }
            }

            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.callout)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    store.startGalleryGeneration(reusePrompt: item.prompt, replaceMessageId: item.messageId)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .lmCircleButton(.neutral, diameter: 24)
                .disabled(store.isGeneratingImage || item.prompt.isEmpty)
                .help("用原提示词重新生成并替换这张配图")
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(hovered ? 0.055 : 0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(hovered ? 0.10 : 0.04), lineWidth: 1)
        )
        .shadow(color: .black.opacity(hovered ? 0.10 : 0.045), radius: 5, x: 0, y: 2)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovered)
        .motion(Motion.fade, value: isRedrawing)
        .help("点击预览 \(item.url.lastPathComponent)；标题：\(item.title)")
        .contextMenu {
            Button("预览大图") {
                if let img = store.cachedImage(for: item.url, maxPixel: 1600) {
                    openPreview(GalleryPreviewItem(
                        url: item.url,
                        image: img,
                        title: item.title,
                        subtitle: item.subtitle,
                        prompt: item.prompt
                    ))
                }
            }
            Button("在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
            Button("复制原提示词") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.prompt, forType: .string)
                store.galleryNotice = "已复制生图提示词。"
            }
            .disabled(item.prompt.isEmpty)
            Divider()
            Button("用原提示词重绘并替换") {
                store.startGalleryGeneration(reusePrompt: item.prompt, replaceMessageId: item.messageId)
            }
            .disabled(store.isGeneratingImage || item.prompt.isEmpty)
        }
    }
}

struct ComposerFooter: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editorFocused: Bool
    @State private var hoverQuick = false

    var body: some View {
        Group {
            if let session = store.currentSession {
                if session.isArchived {
                    archivedNotice
                } else {
                    composerBox(session)
                }
            } else {
                noSessionNotice
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .background(Color.clear)
        .motion(Motion.snappy, value: store.currentSession?.isArchived ?? false)
    }

    private var archivedNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "archivebox").foregroundStyle(.secondary)
            Text("归档会话只读 · 请选择进行中的会话再继续对话")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
        )
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var noSessionNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.bubble").foregroundStyle(.secondary)
            Text("当前角色没有会话，请在左栏选择其他会话。")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
        )
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    // MARK: - 对话框

    private func composerBox(_ session: SessionItem) -> some View {
        VStack(spacing: 5) {
            CharacterOptionsBar()
            QuickReplyBarView()
            if store.isGenerating { generatingStatusBar }
            PreSendGateBanner()
            StructuredCandidatePanel()

            VStack(spacing: 0) {
                ComposerTextArea(
                    placeholder: "和 \(store.currentCharacter?.name ?? "角色") 说点什么，或写下下一步行动…",
                    isDisabled: store.isGenerating,
                    focus: $editorFocused
                )

                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.45))
                    .frame(height: 1)
                    .padding(.horizontal, 12)

                composerToolbar
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.regularMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        editorFocused ? Brand.accent.opacity(0.82) : Color(nsColor: .separatorColor).opacity(0.55),
                        lineWidth: editorFocused ? 1.5 : 1
                    )
            )
            .shadow(
                color: editorFocused ? Brand.accent.opacity(0.20) : Color.black.opacity(0.10),
                radius: editorFocused ? 16 : 10,
                x: 0,
                y: editorFocused ? 6 : 4
            )
            .motion(Motion.hover, value: editorFocused)
        }
    }

    @ViewBuilder
    private var candidateBar: some View {
        if !store.candidateReplies.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .font(.caption)
                        .foregroundStyle(Brand.accent)
                    Text("候选发言")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("点击任意一条填入输入框，可继续修改")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("清空") { store.clearCandidateReplies() }
                        .lmButton(.ghost, size: .mini)
                }
                ForEach(Array(store.candidateReplies.enumerated()), id: \.offset) { idx, text in
                    Button {
                        store.applyCandidate(idx)
                        editorFocused = true
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(idx + 1)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Brand.accent)
                                .frame(width: 18, height: 18)
                                .background(Brand.accent.opacity(0.14), in: Circle())
                            Text(text)
                                .font(.system(size: 13))
                                .foregroundStyle(.primary)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.75)
            )
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private var composerToolbar: some View {
        HStack(spacing: 6) {
            quickMenuButton
            modelMenu
            thinkingMenu
            streamToggleButton
            EnhancePromptControls(focus: $editorFocused)
            Spacer(minLength: 4)
            ComposerSendButton(focus: $editorFocused)
        }
    }

    private var quickMenuButton: some View {
        Menu {
            if !store.quickPhrases.isEmpty {
                Section("快捷短语") {
                    ForEach(store.quickPhrases) { phrase in
                        Button(phrase.name == phrase.text ? phrase.name : phrase.name + "  " + phrase.text) {
                            store.applyQuickPhrase(phrase)
                            editorFocused = true
                        }
                    }
                }
            }
            if !store.runnableQuickCommands.isEmpty {
                Section("快捷指令") {
                    ForEach(store.runnableQuickCommands) { cmd in
                        Button(cmd.name + (cmd.rewrite ? "（重写上一条）" : "")) {
                            store.applyQuickCommand(cmd)
                            if !cmd.rewrite { editorFocused = true }
                        }
                    }
                }
            }
            Section("创作工具") {
                Button {
                    store.showProseRefineSheet = true
                } label: {
                    Label("精修…", systemImage: "text.magnifyingglass")
                }
                .disabled(store.isGenerating || store.currentSession == nil)
                Button {
                    store.cardDetailId = nil
                    store.openToolPanel("script")
                } label: {
                    Label("剧本", systemImage: "book.closed")
                }
                Button {
                    store.cardDetailId = nil
                    store.openToolPanel("compass")
                } label: {
                    Label("罗盘", systemImage: "safari")
                }
                Button {
                    store.cardDetailId = nil
                    store.openToolPanel("cardFoundry")
                } label: {
                    Label("造卡", systemImage: "person.text.rectangle")
                }
            }
            Divider()
            Button("清空输入草稿") { store.draftText = "" }
                .disabled(store.isGenerating)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hoverQuick ? Color.primary : Color.secondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(hoverQuick ? 0.10 : 0.055)))
                .overlay(
                    Circle().stroke(
                        hoverQuick ? Brand.accent.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.40),
                        lineWidth: 0.75
                    )
                )
                .contentShape(Circle())
                .scaleEffect(hoverQuick && !reduceMotion ? 1.06 : 1)
                .rotationEffect(.degrees(hoverQuick ? 90 : 0))
                .onHover { hoverQuick = $0 }
                .animation(reduceMotion ? nil : Motion.hover, value: hoverQuick)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(store.isGenerating)
        .help("快捷短语、快捷指令与创作工具（精修 / 剧本 / 罗盘 / 造卡）")
    }

    private var orderedProviders: [ProviderConfig] {
        let active = store.providers.filter { $0.id == store.activeProviderId }
        return active + store.providers.filter { $0.id != store.activeProviderId }
    }

    /// 模型菜单只展示通道中已勾选“显示”的模型，并保持通道配置的原始顺序。
    /// 如果当前会话正在使用一个后来被隐藏的模型，仍然保留它以免菜单失去当前项。
    private func displayModels(for p: ProviderConfig) -> [String] {
        var list = p.visibleModels
        let current = store.currentModelForSession
        if p.models.contains(current), p.hiddenModelSet.contains(current), !list.contains(current) {
            list.append(current)
        }
        return list
    }

    private var modelMenu: some View {
        Menu {
            if store.models.isEmpty {
                Button("没有可用模型") {}
                    .disabled(true)
            } else {
                ForEach(orderedProviders) { p in
                    let models = displayModels(for: p)
                    Section(p.id == store.activeProviderId ? "\(p.name)（当前通道）" : p.name) {
                        if models.isEmpty {
                            Button("未显示任何模型") {
                                store.settingsTab = "model"
                                openNativeSettingsWindow()
                            }
                            .help("在设置 → 模型与 API 中勾选要显示的模型")
                        } else {
                            ForEach(models, id: \.self) { model in
                                Button {
                                    store.selectModel(model, providerId: p.id)
                                    editorFocused = true
                                } label: {
                                    let suffix = p.hiddenModelSet.contains(model) ? "（已隐藏）" : ""
                                    Text((model == store.currentModelForSession ? "✓ " : "") + model + suffix)
                                }
                            }
                        }
                    }
                }
            }
        } label: {
            pillLabel(icon: "cpu", text: store.currentModelForSession, active: true, chevron: true)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(store.isGenerating)
        .help("选择本轮请求使用的模型（接口：\(store.selectedProvider?.name ?? store.providerName)）。显示/隐藏模型请在 设置 → 模型与 API 中勾选。")
    }

    private var thinkingMenu: some View {
        Menu {
            Section("思考等级") {
                ForEach(ThinkingLevel.allCases) { level in
                    Button {
                        store.setThinkingLevel(level)
                        editorFocused = true
                    } label: {
                        Text(level == store.thinkingLevel ? "✓ \(level.rawValue)" : level.rawValue)
                    }
                }
            }
        } label: {
            let active = store.thinkingLevel != .off
            pillLabel(
                icon: active ? "brain.fill" : "brain",
                text: active ? "思考 · \(store.thinkingLevel.rawValue)" : "不思考",
                active: active,
                chevron: true
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(store.isGenerating)
        .help(thinkingHelpText)
    }

    private var thinkingHelpText: String {
        switch store.thinkingLevel {
        case .off:
            return "思考关闭：按预设温度与采样参数发送。"
        case .low:
            return "思考等级：低（OpenAI reasoning_effort=low；Anthropic 预算 1024 tokens；Ollama think=low）。"
        case .medium:
            return "思考等级：中（OpenAI reasoning_effort=medium；Anthropic 预算 4096 tokens；Ollama think=medium）。"
        case .high:
            return "思考等级：高（OpenAI reasoning_effort=high；Anthropic 预算 8192 tokens；Ollama think=high）。"
        }
    }

    private var streamToggleButton: some View {
        Button {
            store.setStreamEnabled(!store.streamEnabled)
            editorFocused = true
        } label: {
            pillLabel(
                icon: store.streamEnabled ? "bolt.fill" : "bolt.slash",
                text: store.streamEnabled ? "流式" : "非流式",
                active: store.streamEnabled,
                chevron: false
            )
        }
        .buttonStyle(LamplitPressableStyle())
        .fixedSize(horizontal: true, vertical: false)
        .disabled(store.isGenerating)
        .help(store.streamEnabled
              ? "当前为流式 SSE，逐字显示回复。点击切换为非流式（等待完整 JSON 后一次显示）。"
              : "当前为非流式，等待完整响应后一次显示。点击切换为流式 SSE（逐字显示）。")
    }

    private func pillLabel(icon: String, text: String, active: Bool, chevron: Bool) -> some View {
        LamplitPillLabel(icon: icon, text: text, active: active, chevron: chevron, interactive: true)
    }

    /// 生成中只显示一条轻量状态栏；复制 / 编辑 / 重生成已移到每条消息的 hover 操作条。
    private var generatingStatusBar: some View {
        HStack(spacing: 8) {
            LamplitBreathingGlyph(icon: "sparkles", tint: Brand.accent, size: 12)
            Text(generatingStatusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .contentTransition(.opacity)
            Spacer()
            Text("⌘. 停止")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
        .motion(Motion.fade, value: generatingStatusText)
    }

    private var generatingStatusText: String {
        let name = store.currentCharacter?.name ?? "角色"
        guard let summary = store.promptSummary else { return "\(name) 正在回复…" }
        let transport = summary.streamed ? "流式" : "非流式"
        let thinkLevel = summary.thinking.split(separator: "（").first.map(String.init) ?? summary.thinking
        let think = summary.thinking == "关闭" ? "" : " · 思考 \(thinkLevel)"
        let phase = summary.streamed ? "正在回复" : "正在等待完整回复"
        return "\(name) \(phase)…（\(transport)\(think)）"
    }
}

/// 输入框正文：只观察独立草稿模型，逐字输入不会触发主窗口 Store/侧栏/正文视图重算。
struct ComposerTextArea: View {
    @EnvironmentObject var draft: ComposerDraft
    let placeholder: String
    let isDisabled: Bool
    let focus: FocusState<Bool>.Binding

    /// 输入区从单行高度起步，随文本行数增长，最多 6 行后内部滚动。
    private var editorHeight: CGFloat {
        let text = draft.text
        if text.isEmpty { return 44 }
        let explicitLines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let estimated = explicitLines.reduce(0) { partial, line in
            partial + max(1, Int(ceil(Double(line.count) / 44.0)))
        }
        let lines = min(max(estimated, 1), 6)
        return CGFloat(22 + lines * 19)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $draft.text)
                .focused(focus)
                .font(.system(size: 14.5))
                .lineSpacing(4)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .disabled(isDisabled)
            // 中文输入法拼写过程中 SwiftUI 绑定尚未更新，草稿为空时若继续显示占位文字会与预编辑文字重叠；
            // 因此焦点在输入框内时隐藏占位文字。
            if draft.text.isEmpty && !focus.wrappedValue {
                Text(placeholder)
                    .font(.system(size: 14.5))
                    .foregroundStyle(Color.secondary.opacity(0.72))
                    .padding(.leading, 15)
                    .padding(.top, 11)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .frame(height: editorHeight)
        .motion(Motion.fade, value: draft.text.isEmpty)
    }
}

/// 增强提示词与撤销控件：随草稿状态即时更新，但不牵动整条工具栏与其他面板。
struct EnhancePromptControls: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var draft: ComposerDraft
    let focus: FocusState<Bool>.Binding
    @State private var pendingEnhanceOriginal: String? = nil
    @State private var enhanceUndoOriginal: String? = nil
    @State private var enhanceResultText: String? = nil

    private var canEnhanceDraft: Bool {
        !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !store.isGenerating
            && !store.isEnhancingPrompt
            && store.currentSession != nil
            && store.currentSession?.isArchived != true
    }

    private var canUndoEnhance: Bool {
        guard let original = enhanceUndoOriginal, let result = enhanceResultText else { return false }
        return !store.isEnhancingPrompt && draft.text == result && original != result
    }

    var body: some View {
        HStack(spacing: 6) {
            enhancePromptButton
            if canUndoEnhance {
                Button("恢复原文") {
                    if let original = enhanceUndoOriginal { draft.text = original }
                    enhanceUndoOriginal = nil
                    enhanceResultText = nil
                    focus.wrappedValue = true
                }
                .lmButton(.ghost, size: .mini)
                .help("撤销刚才的提示词增强，恢复输入框原文")
            }
        }
        .onChange(of: store.isEnhancingPrompt) { was, now in
            guard was && !now else { return }
            guard let original = pendingEnhanceOriginal else { return }
            pendingEnhanceOriginal = nil
            if draft.text != original, !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                enhanceUndoOriginal = original
                enhanceResultText = draft.text
            } else {
                enhanceUndoOriginal = nil
                enhanceResultText = nil
            }
        }
        .onChange(of: store.selectedSessionKey) { _, _ in
            pendingEnhanceOriginal = nil
            enhanceUndoOriginal = nil
            enhanceResultText = nil
        }
    }

    private var enhancePromptButton: some View {
        Button {
            guard canEnhanceDraft else { return }
            pendingEnhanceOriginal = draft.text
            enhanceUndoOriginal = nil
            enhanceResultText = nil
            store.enhanceDraftPrompt()
        } label: {
            HStack(spacing: 4) {
                if store.isEnhancingPrompt {
                    LamplitBreathingGlyph(icon: "sparkles", tint: Brand.accent, size: 10.5)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(canEnhanceDraft ? Brand.accent : Color.secondary)
                }
                Text(store.isEnhancingPrompt ? "增强中…" : "增强提示词")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(canEnhanceDraft || store.isEnhancingPrompt ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(canEnhanceDraft || store.isEnhancingPrompt ? Brand.accent.opacity(0.11) : Color.primary.opacity(0.045))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        canEnhanceDraft || store.isEnhancingPrompt ? Brand.accent.opacity(0.34) : Color(nsColor: .separatorColor).opacity(0.38),
                        lineWidth: 0.75
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canEnhanceDraft)
        .help("把输入框里的文字改写得更生动、更贴近你的原意，结果填回输入框供你继续修改")
        .motion(Motion.fade, value: store.isEnhancingPrompt)
    }
}

/// 发送 / 停止按钮：只观察草稿与生成状态，保证输入时按钮随内容即时可用。
struct ComposerSendButton: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var draft: ComposerDraft
    let focus: FocusState<Bool>.Binding

    private var canSendDraft: Bool {
        guard let session = store.currentSession, !session.isArchived, !store.isGenerating else { return false }
        return !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Group {
            if store.isGenerating {
                Button {
                    store.stopGenerating()
                } label: {
                    Image(systemName: "stop.fill")
                }
                .lmCircleButton(.stop, diameter: 32)
                .keyboardShortcut(".", modifiers: .command)
                .help("停止生成并保留已生成内容 (⌘.)")
            } else {
                Button {
                    Motion.animate(Motion.bouncy) { store.sendCurrentDraft() }
                    focus.wrappedValue = true
                } label: {
                    Image(systemName: "arrow.up")
                }
                .lmCircleButton(.primary, diameter: 32)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSendDraft)
                .help(canSendDraft ? "发送并请求模型回复 (⌘↵)" : "输入内容后可发送 (⌘↵)")
            }
        }
        .motion(Motion.snappy, value: store.isGenerating)
    }
}

/// 无感状态提示：悬浮在内容顶部，不占据布局高度、不推动对话区；由 Store 队列负责去重、排队与自动淡出。
struct StatusToastView: View {
    let toast: StatusToastItem
    let onClose: () -> Void

    private var tint: Color {
        switch toast.kind {
        case .failure: return .orange
        case .success: return Brand.accent
        case .progress, .info: return Brand.accent
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if toast.kind == .progress {
                LamplitBreathingGlyph(icon: toast.kind.icon, tint: tint, size: 11.5)
            } else {
                Image(systemName: toast.kind.icon)
                    .font(.caption)
                    .foregroundStyle(tint)
            }
            Text(toast.text)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.86))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("关闭提示")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor).opacity(0.42), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.08), radius: 7, y: 2)
        .frame(maxWidth: 460)
        .accessibilityElement(children: .combine)
    }
}
