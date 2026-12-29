import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 人物卡库：封面网格浏览 + 搜索 + 新建 / 导入 / 导入 PNG/JSON；保留左侧统一分组侧栏。
struct CardLibrarySheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var pendingDelete: CharacterCard?

    private var filtered: [CharacterCard] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = store.characters
        guard !q.isEmpty else { return list }
        return list.filter { card in
            card.name.localizedCaseInsensitiveContains(q)
                || card.tags.joined(separator: " ").localizedCaseInsensitiveContains(q)
                || card.description.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchRow
            Divider()
            if filtered.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 156), spacing: 14, alignment: .top)], spacing: 14) {
                        ForEach(filtered) { card in
                            CardLibraryTile(
                                card: card,
                                onEdit: { openEditor(for: card) },
                                onDelete: { pendingDelete = card }
                            )
                        }
                    }
                    .padding(16)
                }
            }
            Divider()
            footer
        }
        .frame(width: 780, height: 580)
        .background(LamplitAmbientBackground())
        .alert("删除人物卡", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { card in
            Button("删除", role: .destructive) {
                store.deleteCharacterCard(card)
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { card in
            let count = store.sessions.filter { $0.characterId == card.id }.count
            Text("将永久删除人物卡「\(card.name)」\(count > 0 ? "及其 \(count) 条游玩会话" : "")，并从群聊成员中移除。头像与本地图片原文件会保留不删。此操作不可撤销。")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Label("人物卡库", systemImage: "rectangle.stack")
                .font(.headline)
            Text("\(store.characters.count) 张卡")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                importCard()
            } label: {
                Label("导入 PNG / JSON…", systemImage: "square.and.arrow.down")
            }
            .lmButton(.ghost, size: .small)
            Button {
                openEditor(for: nil)
            } label: {
                Label("新建人物卡", systemImage: "plus")
            }
            .lmButton(.soft, size: .small)
            Button("完成") { dismiss() }
                .lmButton(.primary, size: .small)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("搜索名称、标签或描述…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("清空搜索")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: query.isEmpty ? "rectangle.on.rectangle.slash" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(query.isEmpty ? "还没有人物卡" : "没有匹配「\(query)」的人物卡")
                .font(.headline)
            Text(query.isEmpty ? "从 PNG / JSON 导入一张人物卡，或新建空白人物卡开始。" : "换个关键词试试，或清空搜索查看全部卡片。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if query.isEmpty {
                Button {
                    openEditor(for: nil)
                } label: {
                    Label("新建人物卡", systemImage: "plus")
                }
                .lmButton(.primary, size: .small)
            } else {
                Button("清空搜索") { query = "" }
                    .lmButton(.ghost, size: .small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.tap")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Text("点按卡片查看详情与开场白；右键管理编辑、导出或删除。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private func importCard() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = CardImportPanel.contentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            _ = store.importCharacterCard(from: url)
        }
    }

    /// 先关闭卡库，再打开人物卡编辑器，避免同一宿主同时呈现两个 sheet。
    private func openEditor(for card: CharacterCard?) {
        store.showCardLibrary = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            store.cardEditorId = card?.id
            store.showCardEditor = true
        }
    }
}

private struct CardLibraryTile: View {
    @EnvironmentObject var store: Store
    let card: CharacterCard
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false

    private var sessionCount: Int {
        (store.sessionsByCharacter[card.id] ?? []).count
    }

    private var greetingCount: Int {
        1 + card.alternateGreetings.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    private var coverImage: NSImage? {
        store.cachedImage(for: card.avatarURL, maxPixel: 360) ?? store.cachedImage(for: card.portraitURL, maxPixel: 360)
    }

    var body: some View {
        Button {
            store.openCardDetail(card)
            store.showCardLibrary = false
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    if let image = coverImage {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 146)
                            .clipped()
                    } else {
                        ZStack {
                            LinearGradient(colors: [Brand.nightTop, Brand.nightBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                            Text(String(card.name.prefix(1)))
                                .font(.system(size: 38, weight: .semibold, design: .rounded))
                                .foregroundStyle(Brand.emberLight.opacity(0.9))
                        }
                        .frame(height: 146)
                    }
                    LinearGradient(colors: [.black.opacity(0), .black.opacity(0.62)], startPoint: .center, endPoint: .bottom)
                        .frame(height: 78)
                        .frame(maxWidth: .infinity, alignment: .bottom)
                    Text(card.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 146)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 4) {
                    Text("\(sessionCount) 游玩")
                    Text("·")
                    Text("\(greetingCount) 开场")
                    if !card.loreEntries.isEmpty {
                        Text("·")
                        Text("\(card.loreEntries.count) 词条")
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

                if card.tags.isEmpty {
                    Text(card.description.isEmpty ? "暂无简介" : card.description)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 4) {
                        ForEach(card.tags.prefix(2), id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(Color.primary.opacity(0.055), in: Capsule())
                        }
                        if card.tags.count > 2 {
                            Text("+\(card.tags.count - 2)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(hovering ? 0.96 : 0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(hovering ? Brand.accent.opacity(0.42) : Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(hovering ? 0.10 : 0.04), radius: hovering ? 9 : 4, y: hovering ? 4 : 2)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .contextMenu {
            Button("打开人物卡详情与开场白") {
                store.openCardDetail(card)
                store.showCardLibrary = false
            }
            Button("新建空白会话") { _ = store.createNewSession(for: card.id) }
            Divider()
            Button("编辑人物卡…") { onEdit() }
            Button("导出人物卡 JSON…") { store.exportCardJSON(card) }
            Divider()
            Button("删除人物卡…", role: .destructive) { onDelete() }
        }
    }
}