import AppKit
import SwiftUI

struct RootSplitView: View {
    @EnvironmentObject var store: Store
    @State private var columnVisibility: NavigationSplitViewVisibility = .doubleColumn
    @State private var galleryPreview: NSImage?

    private var windowSubtitle: String {
        guard let session = store.currentSession else { return "选择会话" }
        if store.isGenerating {
            return "\(session.messages.count) 条消息 · \(store.currentCharacter?.name ?? "角色") 正在回复…"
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
                streamingText: store.streamingText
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
        .padding(.top, 8)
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

    private func composerBox(_ session: SessionItem) -> some View {
        VStack(spacing: 0) {
            messageActionBar
            Divider().opacity(0.65)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $store.draftText)
                    .focused($editorFocused)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                    .disabled(store.isGenerating)
                if store.draftText.isEmpty {
                    Text("和 \(store.currentCharacter?.name ?? "角色") 说点什么，或写下下一步行动…")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.secondary.opacity(0.75))
                        .padding(.leading, 14)
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 44, maxHeight: 96)

            HStack(spacing: 8) {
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
                    Image(systemName: "plus.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 28)
                .disabled(store.isGenerating)
                .help("快捷短语与快捷指令（来自 library.json）")

                Spacer()

                Text("⌘↵ 发送 · ⇧↵ 换行")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Button {
                    store.sendCurrentDraft()
                } label: {
                    Image(systemName: store.isGenerating ? "ellipsis" : "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(store.canSendDraft ? Color.accentColor : Color.secondary.opacity(0.35), in: Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!store.canSendDraft)
                .help(store.isGenerating ? "正在生成回复…" : (store.canSendDraft ? "发送并请求模型回复 (⌘↵)" : "输入内容后可发送 (⌘↵)"))
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(editorFocused ? Color.accentColor.opacity(0.55) : Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }

    private var messageActionBar: some View {
        HStack(spacing: 10) {
            if store.isGenerating {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.72)
                    .frame(width: 14, height: 14)
                Text("\(store.currentCharacter?.name ?? "角色") 正在回复…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("停止生成") { store.stopGenerating() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut(".", modifiers: .command)
                    .help("停止生成并保留已生成内容 (⌘.)")
            } else {
                Button {
                    _ = store.copyLastAssistant()
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .disabled(store.lastAssistantMessage == nil)
                .help("复制最后一条角色回复")

                Button {
                    store.regenerateLast()
                } label: {
                    Label("重新生成", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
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

                Text("\(store.providerName) · \(store.currentModelForSession)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .help("回复使用的模型（来自 meta.json 与会话记录）")
            }
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.top, 7)
        .padding(.bottom, 6)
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
