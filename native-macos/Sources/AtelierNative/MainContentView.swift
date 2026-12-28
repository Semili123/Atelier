import AppKit
import SwiftUI

struct RootSplitView: View {
    @EnvironmentObject var store: Store
    @State private var columnVisibility: NavigationSplitViewVisibility = .doubleColumn
    @State private var galleryPreview: NSImage?

    private var windowSubtitle: String {
        guard let session = store.currentSession else { return "选择会话" }
        if store.isGenerating {
            let phase = store.promptSummary?.streamed == false ? "正在等待完整回复…" : "正在回复…"
            return "\(session.messages.count) 条消息 · \(store.currentCharacter?.name ?? "角色") \(phase)"
        }
        return "\(session.messages.count) 条消息 · \(session.isArchived ? "历史归档" : "进行中")"
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 256, max: 300)
        } detail: {
            MainContentView(openImagePreview: { galleryPreview = $0 })
                .navigationTitle(store.currentCharacter?.name ?? "Atelier")
                .navigationSubtitle(windowSubtitle)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            ReaderTextViewRegistry.openFindBar()
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .help("查找正文 (⌘F)")
                        .disabled(store.mainTab != .chat)

                        Button {
                            withAnimation {
                                store.focusMode.toggle()
                            }
                            if store.focusMode {
                                store.showInspector = false
                                columnVisibility = .detailOnly
                            } else {
                                columnVisibility = .doubleColumn
                            }
                        } label: {
                            Image(systemName: store.focusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        }
                        .help(store.focusMode ? "退出专注模式" : "专注阅读模式")

                        Menu {
                            Button("重新读取磁盘分片") { store.reloadFromDisk() }
                            if let card = store.currentCharacter {
                                Button("导出当前人物卡 JSON…") { store.exportCardJSON(card) }
                            }
                            Button("在访达中打开数据目录") { store.openDataFolderInFinder() }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .help("更多操作")
                    }
                }
                .inspector(isPresented: $store.showInspector) {
                    InspectorPanelView()
                        .inspectorColumnWidth(min: 280, ideal: 310, max: 380)
                }
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            store.applyAppearance()
        }
        .sheet(isPresented: $store.showCommandPalette) {
            CommandPaletteView()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.showDiceSheet) {
            DiceSheetView()
                .environmentObject(store)
        }
        .sheet(item: Binding(
            get: { galleryPreview.map { PreviewImageBox(image: $0) } },
            set: { galleryPreview = $0?.image }
        )) { box in
            VStack(spacing: 12) {
                Image(nsImage: box.image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 640, maxHeight: 560)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                HStack {
                    Button("关闭") { galleryPreview = nil }
                    Spacer()
                    Button("导出原图…") { saveImage(box.image) }
                        .buttonStyle(.borderedProminent)
                }
                .padding(.horizontal, 16)
            }
            .padding()
            .frame(minWidth: 520)
        }
    }

    private func saveImage(_ image: NSImage) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "atelier-image.png"
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}

struct PreviewImageBox: Identifiable {
    let id = UUID()
    let image: NSImage
}

struct MainContentView: View {
    @EnvironmentObject var store: Store
    var openImagePreview: (NSImage) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // DSH 式下划线双页签：对话 / 画廊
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

            if store.mainTab == .chat {
                chatPane
                ComposerFooter()
            } else {
                galleryPane
            }

            FooterView()
        }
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
                if let card = store.currentCharacter {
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
                    Button("查看人物卡详情") {
                        if let c = store.currentCharacter { store.openCardDetail(c) }
                    }
                    .buttonStyle(.bordered)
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

    private var galleryPane: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 16)], spacing: 16) {
                if let card = store.currentCharacter {
                    GalleryTile(title: "角色立绘 · \(card.name)", subtitle: "来自当前人物卡", url: card.portraitURL, store: store, openPreview: openImagePreview)
                    GalleryTile(title: "角色头像 · \(card.name)", subtitle: "头像原图", url: card.avatarURL, store: store, openPreview: openImagePreview)
                    ForEach(otherPortraits(for: card)) { item in
                        GalleryTile(title: item.title, subtitle: item.subtitle, url: item.url, store: store, openPreview: openImagePreview)
                    }
                }
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func otherPortraits(for current: CharacterCard) -> [PortraitRef] {
        var refs: [PortraitRef] = []
        for c in store.characters where c.id != current.id {
            refs.append(PortraitRef(id: c.id, title: "角色立绘 · \(c.name)", subtitle: "人物卡立绘", url: c.portraitURL))
        }
        return refs
    }
}

struct PortraitRef: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let url: URL?
}

struct GalleryTile: View {
    let title: String
    let subtitle: String
    let url: URL?
    let store: Store
    let openPreview: (NSImage) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.secondary.opacity(0.08)
                if let img = store.cachedImage(for: url, maxPixel: 800) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    Text("暂无图片").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 260)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture {
                if let img = store.cachedImage(for: url, maxPixel: 800) {
                    openPreview(img)
                }
            }

            Text(title)
                .font(.callout)
                .lineLimit(1)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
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
            Text("当前角色没有会话，可在左栏选择其他会话或人物卡。")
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
                        Button(phrase.name + "  " + phrase.text) {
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

    private var modelMenu: some View {
        Menu {
            if store.models.isEmpty {
                Button("没有可用模型") {}
                    .disabled(true)
            } else {
                Section("当前会话模型（只影响此会话）") {
                    ForEach(store.models, id: \.self) { model in
                        Button {
                            store.setModelForCurrentSession(model)
                            editorFocused = true
                        } label: {
                            Text(model == store.currentModelForSession ? "✓ \(model)" : model)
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
        .help("选择本轮请求使用的模型（接口：\(store.selectedProvider?.name ?? store.providerName)）。切换会写回当前会话，不会改动其他会话。")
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
