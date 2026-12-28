import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RootSplitView: View {
    @EnvironmentObject var store: Store
    @State private var columnVisibility: NavigationSplitViewVisibility = .doubleColumn
    @State private var galleryPreview: GalleryPreviewItem?

    private var windowSubtitle: String {
        guard let session = store.currentSession else { return "选择会话" }
        if store.isGenerating {
            let phase = store.promptSummary?.streamed == false ? "正在等待完整回复…" : "正在回复…"
            return "\(session.messages.count) 条消息 · \(store.pendingSpeakerName ?? store.currentGroup?.name ?? store.currentCharacter?.name ?? "角色") \(phase)"
        }
        return "\(session.messages.count) 条消息 · \(session.isArchived ? "历史归档" : "进行中")"
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 256, max: 300)
        } detail: {
            MainContentView(openImagePreview: { galleryPreview = $0 })
                .navigationTitle(store.currentGroup?.name ?? store.currentCharacter?.name ?? "Atelier")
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
                            store.showCommandPalette = true
                        } label: {
                            Image(systemName: "command")
                        }
                        .help("命令面板与快速跳转 (⌘K)")

                        Button {
                            withAnimation { store.showInspector.toggle() }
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
        }
        .onChange(of: store.focusMode) { _, focused in
            if focused {
                store.showInspector = false
                columnVisibility = .detailOnly
            } else {
                columnVisibility = .doubleColumn
            }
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
        .sheet(isPresented: $store.showCardEditor) {
            CardEditorSheet()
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
                    Spacer()
                    if let prompt = item.prompt, !prompt.isEmpty {
                        Button("复制提示词") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(prompt, forType: .string)
                            store.galleryNotice = "已复制生图提示词。"
                        }
                    }
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    }
                    Button("导出原图…") { exportGalleryImage(item) }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
            .frame(minWidth: 600)
        }
    }

    private func importCardFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .json]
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
    let openImagePreview: (GalleryPreviewItem) -> Void
    @State private var showGalleryStylePopover = false

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            if store.mainTab == .chat {
                chatPane
                ComposerFooter()
            } else {
                galleryPane
            }
            FooterView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
    }

    // DSH 式下划线双页签：对话 / 画廊；右侧保留当前人物卡入口
    private var tabBar: some View {
        HStack(spacing: 24) {
            ForEach(MainContentTab.allCases, id: \.self) { tab in
                Button {
                    store.mainTab = tab
                } label: {
                    VStack(spacing: 6) {
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: store.mainTab == tab ? .semibold : .regular))
                            .foregroundStyle(store.mainTab == tab ? .primary : .secondary)
                        Rectangle()
                            .fill(store.mainTab == tab ? Color.accentColor : Color.clear)
                            .frame(height: 2)
                    }
                    .frame(width: 64)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if let card = store.currentCharacter {
                Button {
                    store.openCardDetail(card)
                } label: {
                    Label("人物卡", systemImage: "person.crop.square")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("在右栏打开 \(card.name) 的详情")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private var chatPane: some View {
        let msgs = store.messagesForCurrent()
        if msgs.isEmpty && !store.isGenerating {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "text.bubble")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.secondary)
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
                       let session = store.currentSession,
                       !session.isArchived,
                       !card.firstMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("载入默认开场白") {
                            _ = store.seedGreeting()
                        }
                        .buttonStyle(.borderedProminent)
                        .help("把人物卡的默认开场白写入当前会话，然后就可以开始对话")
                    }
                    if let card = store.currentCharacter {
                        Button("查看人物卡详情") {
                            store.openCardDetail(card)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                Spacer()
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
        } else {
            NativeReadingView(
                character: store.currentCharacter,
                groupName: store.currentGroup?.name,
                pendingSpeakerName: store.pendingSpeakerName,
                displayRules: store.textRules,
                personaName: store.personaName,
                messages: msgs,
                sessionKey: store.selectedSessionKey ?? "",
                fontSize: store.fontSize,
                useSerifFont: store.useSerifFont,
                accentColor: NSColor.controlAccentColor,
                isGenerating: store.isGenerating,
                streamingText: store.streamingText,
                isStreaming: store.promptSummary?.streamed ?? store.streamEnabled
            )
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
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("还没有 AI 配图")
                        .font(.headline)
                    Text("在对话中聊到想定格的画面后，点击上方「生成配图」。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("Atelier 会调用所选生图模型为当前会话作画，并保存到本地 media 目录。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 16)], spacing: 16) {
                        ForEach(items) { item in
                            GalleryTile(item: item, store: store, openPreview: openImagePreview)
                        }
                    }
                    .padding(20)
                }
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
                    withAnimation(.easeInOut(duration: 0.15)) { showGalleryStylePopover.toggle() }
                } label: {
                    Label(showGalleryStylePopover ? "收起画风与反向词" : "画风与反向词", systemImage: "slider.horizontal.3")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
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
                    .disabled(store.isGeneratingImage)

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
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .accessibilityLabel("停止绘制")
                    .help("取消正在进行的配图请求，可稍后重新生成")
                } else {
                    Button {
                        store.startGalleryGeneration()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                            Text("生成配图")
                        }
                        .frame(minWidth: 84)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(store.galleryModelChoices.isEmpty || store.currentSession == nil || store.currentSession?.isArchived == true)
                    .help("调用所选模型 /images/generations 生成一张配图并保存到当前会话")
                }
            }

            if showGalleryStylePopover {
                GalleryStyleSection()
                    .environmentObject(store)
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
                        Image(systemName: "xmark").font(.caption2)
                    }
                    .buttonStyle(.plain)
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
        .background(Color(nsColor: .windowBackgroundColor))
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
        .padding(10)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct GalleryTile: View {
    let item: GalleryItem
    let store: Store
    let openPreview: (GalleryPreviewItem) -> Void

    private var isRedrawing: Bool {
        store.galleryRedrawingId == item.messageId
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.secondary.opacity(0.08)
                if let img = store.cachedImage(for: item.url, maxPixel: 800) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    Text("图片无法读取").font(.caption).foregroundStyle(.secondary)
                }
                if isRedrawing {
                    Color.black.opacity(0.45)
                    VStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("重绘中…").font(.caption).foregroundStyle(.white)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 220)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .disabled(store.isGeneratingImage || item.prompt.isEmpty)
                .help("用原提示词重新生成并替换这张配图")
            }
        }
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
    @FocusState private var editorFocused: Bool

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
        .background(Color(nsColor: .windowBackgroundColor))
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
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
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
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 对话框

    /// 输入区从单行高度起步，随文本行数增长，最多 6 行后内部滚动。
    private var composerEditorHeight: CGFloat {
        let text = store.draftText
        if text.isEmpty { return 44 }
        let explicitLines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let estimated = explicitLines.reduce(0) { partial, line in
            partial + max(1, Int(ceil(Double(line.count) / 44.0)))
        }
        let lines = min(max(estimated, 1), 6)
        return CGFloat(22 + lines * 19)
    }

    private func composerBox(_ session: SessionItem) -> some View {
        VStack(spacing: 5) {
            messageActionBar

            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $store.draftText)
                        .focused($editorFocused)
                        .font(.system(size: 14.5))
                        .lineSpacing(4)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 8)
                        .padding(.top, 8)
                        .padding(.bottom, 4)
                        .disabled(store.isGenerating)
                    if store.draftText.isEmpty {
                        Text("和 \(store.currentCharacter?.name ?? "角色") 说点什么，或写下下一步行动…")
                            .font(.system(size: 14.5))
                            .foregroundStyle(Color.secondary.opacity(0.72))
                            .padding(.leading, 15)
                            .padding(.top, 11)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: composerEditorHeight)

                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.45))
                    .frame(height: 1)
                    .padding(.horizontal, 12)

                composerToolbar
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.regularMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        editorFocused ? Color.accentColor.opacity(0.80) : Color(nsColor: .separatorColor).opacity(0.60),
                        lineWidth: editorFocused ? 1.4 : 1
                    )
            )
            .shadow(color: Color.black.opacity(0.10), radius: 10, x: 0, y: 4)
        }
    }

    private var composerToolbar: some View {
        HStack(spacing: 6) {
            quickMenuButton
            modelMenu
            thinkingMenu
            streamToggleButton
            Spacer(minLength: 4)
            sendOrStopButton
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
            Divider()
            Button("清空输入草稿") { store.draftText = "" }
                .disabled(store.draftText.isEmpty || store.isGenerating)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(0.055)))
                .overlay(Circle().stroke(Color(nsColor: .separatorColor).opacity(0.40), lineWidth: 0.75))
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(store.isGenerating)
        .help("快捷短语与快捷指令（来自 library.json）")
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
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(store.isGenerating)
        .help(store.streamEnabled
              ? "当前为流式 SSE，逐字显示回复。点击切换为非流式（等待完整 JSON 后一次显示）。"
              : "当前为非流式，等待完整响应后一次显示。点击切换为流式 SSE（逐字显示）。")
    }

    private func pillLabel(icon: String, text: String, active: Bool, chevron: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.86))
                .lineLimit(1)
                .truncationMode(.middle)
            if chevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(active ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.055))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(active ? Color.accentColor.opacity(0.38) : Color(nsColor: .separatorColor).opacity(0.40), lineWidth: 0.75)
        )
        .contentShape(Capsule())
    }

    private var sendOrStopButton: some View {
        Group {
            if store.isGenerating {
                Button {
                    store.stopGenerating()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle().fill(
                                LinearGradient(colors: [Color.red.opacity(0.92), Color.red.opacity(0.76)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            )
                        )
                        .shadow(color: Color.red.opacity(0.28), radius: 4, x: 0, y: 2)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(".", modifiers: .command)
                .help("停止生成并保留已生成内容 (⌘.)")
            } else {
                Button {
                    store.sendCurrentDraft()
                    editorFocused = true
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle().fill(
                                store.canSendDraft
                                ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.78)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                : AnyShapeStyle(Color.secondary.opacity(0.30))
                            )
                        )
                        .shadow(color: store.canSendDraft ? Color.accentColor.opacity(0.32) : .clear, radius: 4, x: 0, y: 2)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!store.canSendDraft)
                .help(store.canSendDraft ? "发送并请求模型回复 (⌘↵)" : "输入内容后可发送 (⌘↵)")
            }
        }
    }

    private var messageActionBar: some View {
        HStack(spacing: 10) {
            if store.isGenerating {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.70)
                    .frame(width: 14, height: 14)
                Text(generatingStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("⌘. 停止")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                Button {
                    _ = store.copyLastAssistant()
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(store.lastAssistantMessage == nil)
                .help("复制最后一条角色回复")

                Button {
                    store.regenerateLast()
                } label: {
                    Label("重新生成", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(!store.isLastMessageAssistant)
                .help("按当前上下文重新生成最后一条角色回复（保留旧版本，可左右切换）")

                if let last = store.lastAssistantMessage, last.versionCount > 1 {
                    HStack(spacing: 4) {
                        Button {
                            store.switchAlternative(step: -1)
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .buttonStyle(.borderless)
                        .disabled(last.versionIndex <= 0)
                        .help("上一个版本")
                        Text("\(last.versionIndex + 1)/\(last.versionCount)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button {
                            store.switchAlternative(step: 1)
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .buttonStyle(.borderless)
                        .disabled(last.versionIndex >= last.versionCount - 1)
                        .help("下一个版本")
                    }
                    .padding(.leading, 2)
                }

                Spacer()

                Text("⌘↵ 发送 · ⇧↵ 换行")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.caption)
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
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

struct FooterView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            if let banner = store.statusBanner {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 1)
                    Text(banner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                    Spacer()
                    Button {
                        store.statusBanner = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.08))
            }
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Text("原生对话 · 会话分片随消息更新")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let card = store.currentCharacter {
                    Text("当前人物卡：\(card.name)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }
}
