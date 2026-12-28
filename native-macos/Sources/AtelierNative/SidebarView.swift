import AppKit
import UniformTypeIdentifiers
import SwiftUI

/// 统一侧栏：以人物卡为一级分组，卡片下方直接列出属于它的游玩会话；
/// 搜索同时匹配卡名/标签/描述和会话标题/预览，不再有「游玩 / 卡片」两套并列视图。
struct SidebarView: View {
    @EnvironmentObject var store: Store
    @State private var collapsedCards: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.secondary.opacity(0.16))
                        .frame(width: 24, height: 24)
                        .overlay(Image(systemName: "book.closed").font(.system(size: 12, weight: .semibold)))
                    Text("Atelier")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text("\(store.characters.count) 张卡 · \(store.sessions.count) 个游玩")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 4)

                Button {
                    store.cardEditorId = nil
                    store.showCardEditor = true
                } label: {
                    Label("选择人物卡 · 新建 / 导入", systemImage: "plus.circle")
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .help("打开人物卡编辑器：选择开场白、新建、导入 PNG/JSON")
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 6)

            if let err = store.loadError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text("读取数据分片失败：\(err)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12))
            }

            unifiedList
        }
        .searchable(text: $store.sidebarQuery, placement: .sidebar, prompt: "搜索角色或游玩记录")
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 8) {
                    Button {
                        openNativeSettingsWindow()
                    } label: {
                        Label("设置", systemImage: "gearshape")
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                    .help("打开系统设置窗口 (⌘,)")

                    Spacer()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.secondary.opacity(0.2))
                            .frame(width: 22, height: 22)
                            .overlay(Text(String(store.personaName.prefix(1))).font(.caption2))
                        Text(store.personaName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .help("当前用户人格")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .background(.bar)
        }
    }

    private var unifiedList: some View {
        List(selection: $store.sidebarSelection) {
            if !groupCards.isEmpty {
                ForEach(groupCards) { group in
                    let gSessions = store.sessions.filter { $0.characterId == "group:\(group.id)" }.sorted { $0.updatedAt > $1.updatedAt }
                    HStack(spacing: 9) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.accentColor.opacity(0.18))
                            .frame(width: 30, height: 30)
                            .overlay(Image(systemName: "person.3.fill").font(.caption).foregroundStyle(Color.accentColor))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                            Text("\(group.memberIds.count) 名成员 · 群聊").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { store.openGroupSession(group) }
                    .selectionDisabled(true)
                    .contextMenu {
                        Button("打开群聊") { store.openGroupSession(group) }
                        Button("在设置中管理群聊") { openNativeSettingsWindow() }
                        Button("删除群聊", role: .destructive) { store.deleteGroup(group) }
                    }
                    ForEach(gSessions.filter { sessionMatchesQuery($0) || query.isEmpty }) { s in
                        SessionRow(session: s)
                            .padding(.leading, 42)
                            .tag("sess:\(s.key)")
                            .contextMenu {
                                Button("打开会话") { store.selectSession(s) }
                                Button("会话管理与检查点…") { store.selectSession(s); store.showSessionManager = true }
                                Button("归档 / 取消归档") { _ = store.toggleArchive(s) }
                            }
                    }
                }
            }
            if visibleCards.isEmpty && groupCards.isEmpty {
                Text(store.sidebarQuery.trimmingCharacters(in: .whitespaces).isEmpty ? "还没有人物卡" : "没有匹配的人物卡或游玩记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .selectionDisabled(true)
            }
            ForEach(visibleCards) { card in
                let items = filteredSessions(for: card)
                let isCollapsed = collapsedCards.contains(card.id)
                let total = (store.sessionsByCharacter[card.id] ?? []).count

                CardGroupRow(
                    card: card,
                    image: store.cachedImage(for: card.avatarURL, maxPixel: 120),
                    sessionCount: total,
                    isDetailActive: store.cardDetailId == card.id,
                    isCollapsed: isCollapsed
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    store.openCardDetail(card)
                }
                .selectionDisabled(true)
                .contextMenu {
                    Button("打开人物卡详情与开场白") { store.openCardDetail(card) }
                    if let own = store.sessionForCharacter(card) {
                        Button("打开最近游玩") { store.selectSession(own) }
                    }
                    Button(isCollapsed ? "展开游玩记录" : "折叠游玩记录") { toggle(card.id) }
                    Divider()
                    Button("编辑人物卡…") { store.cardEditorId = card.id; store.showCardEditor = true }
                    Button("导入人物卡（PNG/JSON）…") { importCardFromSidebar() }
                    Button("导出该角色卡 JSON…") { store.exportCardJSON(card) }
                    Button("导出该角色卡 PNG（内嵌角色卡）…") { exportCardPNGFromSidebar(card) }
                }

                if !isCollapsed {
                    if items.isEmpty {
                        Text("暂无游玩记录 · 点按卡片选择开场白开始")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 42)
                            .selectionDisabled(true)
                    }
                    ForEach(items) { s in
                        SessionRow(session: s)
                            .padding(.leading, 42)
                            .tag("sess:\(s.key)")
                            .contextMenu {
                                Button("打开会话") { store.selectSession(s) }
                                Button("查看本局设置") {
                                    store.selectSession(s)
                                    store.inspectorTab = .session
                                    store.showInspector = true
                                }
                                Divider()
                                Button("会话管理与检查点…") { store.selectSession(s); store.showSessionManager = true }
                                Button("重命名…") { store.selectSession(s); store.showSessionManager = true }
                                Button("归档 / 取消归档") { _ = store.toggleArchive(s) }
                                Divider()
                                Button("打开人物卡详情") { store.openCardDetail(card) }
                                Button("编辑人物卡…") { store.cardEditorId = card.id; store.showCardEditor = true }
                                Button("导出该角色卡 JSON…") { store.exportCardJSON(card) }
                                Button("导出该角色卡 PNG…") { exportCardPNGFromSidebar(card) }
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: store.sidebarSelection) { _, newVal in
            guard let newVal, newVal.hasPrefix("sess:") else { return }
            let key = String(newVal.dropFirst(5))
            if let s = store.sessions.first(where: { $0.key == key }) {
                store.selectSession(s)
            }
        }
        .onChange(of: store.selectedCharacterId) { _, newId in
            if let id = newId { collapsedCards.remove(id) }
        }
    }

    private var query: String { store.sidebarQuery.trimmingCharacters(in: .whitespaces) }

    private var groupCards: [GroupInfo] {
        guard !store.groups.isEmpty else { return [] }
        if query.isEmpty { return store.groups }
        return store.groups.filter { g in
            g.name.localizedCaseInsensitiveContains(query) || store.sessions.contains { $0.characterId == "group:\(g.id)" && sessionMatchesQuery($0) }
        }
    }

    private func sessionMatchesQuery(_ s: SessionItem) -> Bool {
        if query.isEmpty { return true }
        return s.displayTitle.localizedCaseInsensitiveContains(query) || s.previewLine.localizedCaseInsensitiveContains(query)
    }

    private func importCardFromSidebar() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { _ = store.importCharacterCard(from: url) }
    }

    private func exportCardPNGFromSidebar(_ card: CharacterCard) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(card.name).png"
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { _ = store.exportCardPNGToFile(card, to: url) }
    }

    private func toggle(_ cardId: String) {
        if collapsedCards.contains(cardId) {
            collapsedCards.remove(cardId)
        } else {
            collapsedCards.insert(cardId)
        }
    }

    private var visibleCards: [CharacterCard] {
        let q = store.sidebarQuery.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return store.characters }
        return store.characters.filter { c in
            cardMatches(c, q: q) || !filteredSessions(for: c).isEmpty
        }
    }

    private func cardMatches(_ card: CharacterCard, q: String) -> Bool {
        card.name.localizedCaseInsensitiveContains(q)
            || card.tags.joined(separator: " ").localizedCaseInsensitiveContains(q)
            || card.description.localizedCaseInsensitiveContains(q)
    }

    private func filteredSessions(for card: CharacterCard) -> [SessionItem] {
        let all = (store.sessionsByCharacter[card.id] ?? []).sorted { $0.createdAt > $1.createdAt }
        let q = store.sidebarQuery.trimmingCharacters(in: .whitespaces)
        if q.isEmpty || cardMatches(card, q: q) { return all }
        return all.filter { s in
            s.displayTitle.localizedCaseInsensitiveContains(q) || s.previewLine.localizedCaseInsensitiveContains(q)
        }
    }
}

struct SessionRow: View {
    let session: SessionItem

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(session.displayTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                if session.isArchived {
                    Image(systemName: "archivebox")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(session.messages.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            Text(session.previewLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

/// 人物卡分组头：头像、名字、游玩/世界书计数，以及折叠指示；
/// 点按进入右栏人物卡详情（开场白、世界书、人物设定），会话行缩进列在它下方。
struct CardGroupRow: View {
    let card: CharacterCard
    let image: NSImage?
    let sessionCount: Int
    let isDetailActive: Bool
    let isCollapsed: Bool

    var body: some View {
        HStack(spacing: 9) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.secondary.opacity(0.18))
                        .overlay(Image(systemName: "person.fill").font(.caption).foregroundStyle(.secondary))
                }
            }
            .frame(width: 30, height: 30)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(card.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if isDetailActive {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.tint)
                    }
                }
                Text("\(sessionCount) 个游玩 · \(card.loreEntries.count) 条世界书")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
    }
}