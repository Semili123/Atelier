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
                .navigationSubtitle(store.currentSession.map { "\($0.messages.count) 条消息 · \($0.isArchived ? "历史归档" : "进行中")" } ?? "只读浏览")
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

            FooterView()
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
                Text("当前为只读浏览，尚未接入对话生成引擎。可以先看看这个角色的人物卡与开场白。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("查看人物卡详情") {
                    if let c = store.currentCharacter { store.openCardDetail(c) }
                }
                .buttonStyle(.bordered)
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

struct FooterView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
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
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(Color.secondary.opacity(0.08))
            }
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "lock")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Text("只读浏览 · 尚未接入对话生成引擎，不写入存档")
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
