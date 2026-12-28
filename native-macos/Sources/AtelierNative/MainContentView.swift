import AppKit
import SwiftUI

struct RootSplitView: View {
    @EnvironmentObject var store: Store
    @State private var columnVisibility: NavigationSplitViewVisibility = .doubleColumn
    @State private var galleryPreview: NSImage?

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 256, max: 300)
        } detail: {
            MainContentView(openImagePreview: { galleryPreview = $0 })
                .navigationTitle(store.currentCharacter?.name ?? "Atelier")
                .navigationSubtitle(store.currentSession.map { "\($0.messages.count + (store.localMessages[$0.key]?.count ?? 0)) 条消息 · \($0.isArchived ? "历史归档" : "进行中")" } ?? "原生样品")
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
                            Button("在访达中打开数据目录") { store.openDataFolderInFinder() }
                            Button("重新读取磁盘分片") { store.reloadFromDisk() }
                            Divider()
                            if let card = store.currentCharacter {
                                Button("打开「\(card.name)」卡片详情") { store.openCardDetail(card) }
                                Button("导出当前人物卡 JSON…") { store.exportCardJSON(card) }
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
            // DSH 式下划线双页签：对话 / 画廊（只保留两个核心视图）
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
            } else {
                galleryPane
            }

            Divider()
            ComposerFooter()
        }
    }

    @ViewBuilder
    private var chatPane: some View {
        let msgs = store.messagesForCurrent()
        if msgs.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "text.bubble")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.secondary)
                Text("这一段还没有对话")
                    .font(.headline)
                Text("可以直接在下方输入第一句行动，或先载入角色卡的开场白看看原生排版效果。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button("载入开场白预览") { store.previewGreeting() }
                        .buttonStyle(.borderedProminent)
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
                accentColor: NSColor.controlAccentColor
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
        VStack(spacing: 8) {
            if let banner = store.statusBanner {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(banner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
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
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }

            HStack(spacing: 8) {
                Button {
                    store.statusBanner = "候选项引擎桥接将在下一阶段接入（当前位置与原生控件已按 DSH 布局就位）"
                } label: {
                    Label("生成候选项", systemImage: "list.bullet.rectangle")
                }
                Button {
                    store.statusBanner = "已收到重新生成指令；正式推理将接入 Rust chat_stream 桥接，当前不触发 API 调用"
                } label: {
                    Label("重新生成正文", systemImage: "arrow.clockwise")
                }
                Menu {
                    Button("以草稿方式输入继续指令") {
                        store.draftText = "继续剧情"
                        editorFocused = true
                    }
                    Button("代写我的下一句") {
                        store.statusBanner = "代写功能位置已整合到「更多」菜单，引擎桥接后开放真实生成"
                    }
                    Divider()
                    Button("剧情罗盘核对") {
                        store.inspectorTab = .status
                        store.showInspector = true
                        store.statusBanner = "已在右栏「酒馆状态」打开剧情状态视图"
                    }
                    Button("命运骰子检定…") { store.showDiceSheet = true }
                } label: {
                    Label("更多", systemImage: "chevron.down")
                        .labelStyle(.titleAndIcon)
                }
                .menuIndicator(.hidden)
                .menuStyle(.borderlessButton)
                .buttonStyle(.bordered)
                .fixedSize()
                Spacer()
                Text("只读分片 · 原生样品")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .font(.callout)
            .buttonStyle(.bordered)
            .controlSize(.small)

            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $store.draftText)
                        .focused($editorFocused)
                        .font(.system(size: 14))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 6)
                        .padding(.top, 4)
                    if store.draftText.isEmpty {
                        Text("下一步行动…")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.secondary.opacity(0.75))
                            .padding(.leading, 14)
                            .padding(.top, 13)
                            .allowsHitTesting(false)
                    }
                }
                .frame(minHeight: 46, maxHeight: 110)

                HStack(spacing: 8) {
                    Menu {
                        ForEach(store.quickCommands) { cmd in
                            Button(cmd.name) {
                                store.draftText = cmd.prompt.isEmpty ? cmd.name : cmd.prompt
                                editorFocused = true
                            }
                        }
                        Divider()
                        Button("在访达打开数据目录") { store.openDataFolderInFinder() }
                    } label: {
                        Image(systemName: "plus.circle")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 28)
                    .help("快捷指令与附件入口")

                    Menu {
                        Toggle("自动 MVU 结算（本局）", isOn: $store.autoMvuSettle)
                        Toggle("叙事阻尼器", isOn: $store.enableDamping)
                        Toggle("自动骰子检定", isOn: $store.autoCheckDice)
                        Divider()
                        Text("样品模式下所有改动仅存在内存")
                    } label: {
                        Label("本地预览权限", systemImage: "hand.raised")
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Spacer()

                    Menu {
                        ForEach(store.models, id: \.self) { m in
                            Button {
                                store.selectedModel = m
                            } label: {
                                if m == store.selectedModel {
                                    Label(m, systemImage: "checkmark")
                                } else {
                                    Text(m)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(store.selectedModel)
                                .font(.caption)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("选择当前前台模型（真实来自 meta.json 模型列表）")

                    Button {
                        store.appendLocalMessage(store.draftText)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.accentColor, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(store.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("发送为本地预览消息 (⌘↵)")
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            )
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
