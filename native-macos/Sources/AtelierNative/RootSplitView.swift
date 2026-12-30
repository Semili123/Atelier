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
