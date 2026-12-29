import AppKit
import UniformTypeIdentifiers
import SwiftUI

/// 侧栏折叠状态的本机持久化：用字符串数组存入 UserDefaults，重启后恢复。
enum SidebarCollapseStore {
    static let collapsedCardsKey = "atelier.native.sidebar.collapsedCards.v1"
    static let expandedArchivedCardsKey = "atelier.native.sidebar.expandedArchivedCards.v1"

    static func load(key: String, defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    static func save(_ ids: Set<String>, key: String, defaults: UserDefaults = .standard) {
        defaults.set(ids.sorted(), forKey: key)
    }
}

/// 统一侧栏：以人物卡为一级分组，卡片下方直接列出属于它的游玩会话；
/// 搜索同时匹配卡名/标签/描述和会话标题/预览，不再有「游玩 / 卡片」两套并列视图。
struct SidebarView: View {
    @EnvironmentObject var store: Store
    @State private var collapsedCards: Set<String> = SidebarCollapseStore.load(key: SidebarCollapseStore.collapsedCardsKey)
    @State private var pendingDeleteCard: CharacterCard? = nil
    @State private var renameTarget: SessionItem? = nil
    @State private var renameText: String = ""
    @State private var deleteSessionTarget: SessionItem? = nil
    @State private var expandedArchivedCards: Set<String> = SidebarCollapseStore.load(key: SidebarCollapseStore.expandedArchivedCardsKey)

    var body: some View {
        VStack(spacing: 0) {
            sidebarHeader
            if let err = store.loadError {
                loadErrorRow(err)
            }
            unifiedList
        }
        .searchable(text: $store.sidebarQuery, placement: .sidebar, prompt: "搜索角色或游玩记录")
        .modifier(SidebarSessionAlertsModifier(
            pendingDeleteCard: $pendingDeleteCard,
            renameTarget: $renameTarget,
            renameText: $renameText,
            deleteSessionTarget: $deleteSessionTarget
        ))
        .safeAreaInset(edge: .bottom) { bottomBar }
    }

    private var sidebarHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                BrandMark(size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Brand.chineseName)
                        .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                    Text(Brand.englishName.uppercased())
                        .font(.system(size: 7.5, weight: .semibold, design: .rounded))
                        .tracking(1.7)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 4)
                Text("\(store.characters.count) 张卡 · \(store.sessions.count) 个游玩")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if !visibleCards.isEmpty {
                    Button {
                        Motion.animate(Motion.snappy) { toggleAllCardsCollapsed() }
                    } label: {
                        Image(systemName: allCardsCollapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.primary.opacity(0.045)))
                    }
                    .buttonStyle(.plain)
                    .help(allCardsCollapsed ? "展开全部人物卡" : "折叠全部人物卡")
                }
            }
            .padding(.horizontal, 4)

            Button {
                store.showCardLibrary = true
            } label: {
                Label("选择人物卡 · 新建 / 导入", systemImage: "plus.circle.fill")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .lmButton(.primary, size: .regular, fullWidth: true)
            .help("打开人物卡库：封面网格浏览、搜索、新建与导入 PNG/JSON")

            Button {
                store.enterCardWorkbench()
            } label: {
                Label("卡片工作台 · 独立改卡聊天", systemImage: "rectangle.3.group.bubble.left")
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .lmButton(.soft, size: .small, fullWidth: true)
            .help("进入独立三栏卡片工作台：历史对话、改卡 Agent 聊天与提案确认")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private func loadErrorRow(_ err: String) -> some View {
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

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Button {
                    openNativeSettingsWindow()
                } label: {
                    Label("设置", systemImage: "gearshape")
                        .font(.callout)
                }
                .lmButton(.ghost, size: .small)
                .help("打开系统设置窗口 (⌘,)")

                Spacer()

                Button {
                    store.settingsTab = "persona"
                    openNativeSettingsWindow()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Brand.accent.opacity(0.16))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Text(String(store.resolvedPersonaName(for: store.currentSession).prefix(1)))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Brand.accent)
                            )
                        Text(store.resolvedPersonaName(for: store.currentSession))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .help("设置玩家名字与身份")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .background(.bar)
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
                                Button("重命名…") { renameTarget = s; renameText = s.title }
                                Button(s.isArchived ? "恢复到进行中" : "归档（只读保留）") { _ = store.toggleArchive(s) }
                                Menu("移动到角色…") {
                                    ForEach(store.characters.filter { $0.id != s.characterId }) { c in
                                        Button(c.name) { _ = store.moveSession(s, toCharacterId: c.id) }
                                    }
                                }
                                Button("删除会话…", role: .destructive) { deleteSessionTarget = s }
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
                let allItems = filteredSessions(for: card)
                let activeItems = allItems.filter { !$0.isArchived }
                let archivedItems = allItems.filter { $0.isArchived }
                let isCollapsed = collapsedCards.contains(card.id)
                let total = (store.sessionsByCharacter[card.id] ?? []).count
                let showArchived = !archivedItems.isEmpty && (query.isEmpty ? expandedArchivedCards.contains(card.id) : true)

                CardGroupRow(
                    card: card,
                    image: store.cachedImage(for: card.avatarURL, maxPixel: 120),
                    sessionCount: total,
                    isDetailActive: store.cardDetailId == card.id,
                    isCollapsed: isCollapsed,
                    onOpen: { store.openCardDetail(card) },
                    onToggleCollapse: { Motion.animate(Motion.snappy) { toggle(card.id) } }
                )
                .selectionDisabled(true)
                .contextMenu {
                    Button("打开人物卡详情与开场白") { store.openCardDetail(card) }
                    if let own = store.sessionForCharacter(card) {
                        Button("打开最近游玩") { store.selectSession(own) }
                    }
                    Button("新建空白会话") { _ = store.createNewSession(for: card.id) }
                    Button(isCollapsed ? "展开游玩记录" : "折叠游玩记录") {
                        Motion.animate(Motion.snappy) { toggle(card.id) }
                    }
                    if !archivedItems.isEmpty {
                        Button(showArchived ? "折叠已归档会话" : "展开已归档会话（\(archivedItems.count)）") {
                            Motion.animate(Motion.snappy) { toggleArchived(card.id) }
                        }
                    }
                    Divider()
                    Button("编辑人物卡…") { store.cardEditorId = card.id; store.showCardEditor = true }
                    Button("导入人物卡（PNG/JSON）…") { importCardFromSidebar() }
                    Button("导出该角色卡 JSON…") { store.exportCardJSON(card) }
                    Button("导出该角色卡 PNG（内嵌角色卡）…") { exportCardPNGFromSidebar(card) }
                    Divider()
                    Button("删除人物卡…", role: .destructive) { pendingDeleteCard = card }
                }

                if !isCollapsed {
                    if activeItems.isEmpty && archivedItems.isEmpty {
                        Text("暂无游玩记录 · 点按卡片选择开场白开始")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 42)
                            .selectionDisabled(true)
                    } else {
                        ForEach(activeItems) { s in
                            SessionRow(session: s)
                                .padding(.leading, 42)
                                .tag("sess:\(s.key)")
                                .contextMenu { sessionContextMenu(s, card: card) }
                        }
                        if activeItems.isEmpty {
                            Text("暂无进行中的游玩记录")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 42)
                                .selectionDisabled(true)
                        }
                        if !archivedItems.isEmpty {
                            Button {
                                Motion.animate(Motion.snappy) { toggleArchived(card.id) }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .rotationEffect(.degrees(showArchived ? 90 : 0))
                                        .animation(Motion.snappy, value: showArchived)
                                    Text("已归档 \(archivedItems.count)")
                                        .font(.caption2.weight(.medium))
                                        .monospacedDigit()
                                    Spacer(minLength: 0)
                                }
                                .foregroundStyle(.secondary)
                                .padding(.leading, 42)
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .selectionDisabled(true)
                            .help(showArchived ? "折叠已归档会话" : "展开已归档会话")
                            if showArchived {
                                ForEach(archivedItems) { s in
                                    SessionRow(session: s)
                                        .padding(.leading, 42)
                                        .tag("sess:\(s.key)")
                                        .contextMenu { sessionContextMenu(s, card: card) }
                                }
                            }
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
            if let id = newId, collapsedCards.remove(id) != nil {
                persistCollapsedCards()
            }
        }
    }

    @ViewBuilder
    private func sessionContextMenu(_ s: SessionItem, card: CharacterCard) -> some View {
        Button("打开会话") { store.selectSession(s) }
        Button("查看本局设置") {
            store.selectSession(s)
            store.inspectorTab = .session
            store.showInspector = true
        }
        Divider()
        Button("会话管理与检查点…") { store.selectSession(s); store.showSessionManager = true }
        Button("重命名…") { renameTarget = s; renameText = s.title }
        Button(s.isArchived ? "恢复到进行中" : "归档（只读保留）") { _ = store.toggleArchive(s) }
        Menu("移动到角色…") {
            ForEach(store.characters.filter { $0.id != s.characterId }) { c in
                Button(c.name) { _ = store.moveSession(s, toCharacterId: c.id) }
            }
        }
        Button("删除会话…", role: .destructive) { deleteSessionTarget = s }
        Divider()
        Button("打开人物卡详情") { store.openCardDetail(card) }
        Button("编辑人物卡…") { store.cardEditorId = card.id; store.showCardEditor = true }
        Button("导出该角色卡 JSON…") { store.exportCardJSON(card) }
        Button("导出该角色卡 PNG…") { exportCardPNGFromSidebar(card) }
        Divider()
        Button("删除人物卡…", role: .destructive) { pendingDeleteCard = card }
    }

    private var allCardsCollapsed: Bool {
        !visibleCards.isEmpty && visibleCards.allSatisfy { collapsedCards.contains($0.id) }
    }

    private func toggleAllCardsCollapsed() {
        let visibleIDs = Set(visibleCards.map(\.id))
        if allCardsCollapsed {
            collapsedCards.subtract(visibleIDs)
        } else {
            collapsedCards.formUnion(visibleIDs)
        }
        persistCollapsedCards()
    }

    private func toggleArchived(_ cardId: String) {
        if expandedArchivedCards.contains(cardId) {
            expandedArchivedCards.remove(cardId)
        } else {
            expandedArchivedCards.insert(cardId)
        }
        persistExpandedArchivedCards()
    }

    private func persistCollapsedCards() {
        SidebarCollapseStore.save(collapsedCards, key: SidebarCollapseStore.collapsedCardsKey)
    }

    private func persistExpandedArchivedCards() {
        SidebarCollapseStore.save(expandedArchivedCards, key: SidebarCollapseStore.expandedArchivedCardsKey)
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
        panel.allowedContentTypes = CardImportPanel.contentTypes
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
        persistCollapsedCards()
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
        let all = (store.sessionsByCharacter[card.id] ?? []).sorted { a, b in
            if a.isArchived != b.isArchived { return !a.isArchived }
            return a.updatedAt > b.updatedAt
        }
        let q = store.sidebarQuery.trimmingCharacters(in: .whitespaces)
        if q.isEmpty || cardMatches(card, q: q) { return all }
        return all.filter { s in
            s.displayTitle.localizedCaseInsensitiveContains(q) || s.previewLine.localizedCaseInsensitiveContains(q)
        }
    }
}

/// 侧栏的人物卡删除 / 会话重命名 / 会话删除确认弹窗，拆成独立 Modifier 降低 SwiftUI 类型检查复杂度。
private struct SidebarSessionAlertsModifier: ViewModifier {
    @EnvironmentObject var store: Store
    @Binding var pendingDeleteCard: CharacterCard?
    @Binding var renameTarget: SessionItem?
    @Binding var renameText: String
    @Binding var deleteSessionTarget: SessionItem?

    private var cardDeleteBinding: Binding<Bool> {
        Binding(get: { pendingDeleteCard != nil }, set: { if !$0 { pendingDeleteCard = nil } })
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }

    private var sessionDeleteBinding: Binding<Bool> {
        Binding(get: { deleteSessionTarget != nil }, set: { if !$0 { deleteSessionTarget = nil } })
    }

    func body(content: Content) -> some View {
        content
            .alert("删除人物卡", isPresented: cardDeleteBinding, presenting: pendingDeleteCard) { card in
                Button("删除", role: .destructive) {
                    store.deleteCharacterCard(card)
                    pendingDeleteCard = nil
                }
                Button("取消", role: .cancel) { pendingDeleteCard = nil }
            } message: { card in
                let count = store.sessions.filter { $0.characterId == card.id }.count
                Text("将永久删除人物卡「\(card.name)」\(count > 0 ? "及其 \(count) 条游玩会话" : "")，并从群聊成员中移除。头像与本地图片原文件会保留不删。此操作不可撤销。")
            }
            .alert("重命名会话", isPresented: renameBinding) {
                TextField("会话标题", text: $renameText)
                Button("保存") {
                    if let target = renameTarget {
                        _ = store.renameSession(target, title: renameText)
                    }
                    renameTarget = nil
                }
                Button("取消", role: .cancel) { renameTarget = nil }
            } message: {
                Text("留空则恢复为默认的「日期 开局」标题。")
            }
            .alert("删除会话", isPresented: sessionDeleteBinding, presenting: deleteSessionTarget) { target in
                Button("删除", role: .destructive) {
                    _ = store.deleteSession(target)
                    deleteSessionTarget = nil
                }
                Button("取消", role: .cancel) { deleteSessionTarget = nil }
            } message: { target in
                Text("将永久删除会话「\(target.displayTitle)」及其 \(target.messages.count) 条消息，此操作不可撤销。")
            }
    }
}

struct SessionRow: View {
    let session: SessionItem
    @EnvironmentObject var store: Store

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
            Text(MacroEngine.resolveIdentity(session.previewLine, charName: store.resolvedCharacterName(for: session), userName: store.resolvedPersonaName(for: session)))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

/// 人物卡分组头：头像、名字、游玩/世界书计数；主体点按进入右栏人物卡详情，
/// 右侧独立的折叠按钮用于展开/收起该角色的游玩记录（不再只能通过右键菜单折叠）。
struct CardGroupRow: View {
    let card: CharacterCard
    let image: NSImage?
    let sessionCount: Int
    let isDetailActive: Bool
    let isCollapsed: Bool
    let onOpen: () -> Void
    let onToggleCollapse: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onOpen) {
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
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.white.opacity(hovered ? 0.22 : 0.08), lineWidth: 0.6)
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(card.name)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                            if isDetailActive {
                                Image(systemName: "info.circle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Brand.accent)
                            }
                        }
                        Text("\(sessionCount) 个游玩 · \(card.loreEntries.count) 条世界书")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onToggleCollapse) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(hovered ? .secondary : .tertiary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .animation(reduceMotion ? nil : Motion.snappy, value: isCollapsed)
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isCollapsed ? "展开游玩记录" : "折叠游玩记录")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isDetailActive ? Brand.accent.opacity(0.09) : Color.primary.opacity(hovered ? 0.045 : 0))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isDetailActive ? Brand.accent.opacity(0.28) : Color.clear, lineWidth: 0.75)
        )
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovered)
        .animation(reduceMotion ? nil : Motion.snappy, value: isDetailActive)
    }
}
