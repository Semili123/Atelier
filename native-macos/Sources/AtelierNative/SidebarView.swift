import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var store: Store
    @State private var expandedGroups: Set<String> = []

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
                    Text("原生样品")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)

                Picker("视图", selection: $store.sidebarMode) {
                    Text("游玩").tag(SidebarMode.play)
                    Text("卡片").tag(SidebarMode.cards)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Button {
                    store.sidebarMode = .cards
                    if let first = store.characters.first {
                        store.openCardDetail(first)
                    }
                } label: {
                    Label("选择人物卡 · 新开游玩", systemImage: "plus.circle")
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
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

            if store.sidebarMode == .play {
                historyList
            } else {
                cardsList
            }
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

    private var historyList: some View {
        List(selection: $store.sidebarSelection) {
            Section {
                ForEach(store.characters) { card in
                    let items = filteredSessions(for: card)
                    if !items.isEmpty {
                        DisclosureGroup(isExpanded: Binding(
                            get: { expandedGroups.contains(card.id) },
                            set: { isOpen in
                                if isOpen { expandedGroups.insert(card.id) } else { expandedGroups.remove(card.id) }
                            }
                        )) {
                            ForEach(items) { s in
                                SessionRow(session: s, localCount: store.localMessages[s.key]?.count ?? 0)
                                    .tag("sess:\(s.key)")
                                    .contextMenu {
                                        Button("打开会话") { store.selectSession(s) }
                                        Button("查看本局设置") {
                                            store.selectSession(s)
                                            store.inspectorTab = .session
                                            store.showInspector = true
                                        }
                                        Divider()
                                        Button("导出该角色卡 JSON…") { store.exportCardJSON(card) }
                                    }
                            }
                        } label: {
                            HStack {
                                Text(card.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                Spacer()
                                Text("\(items.count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("游玩历史")
                    Spacer()
                    Button("管理") {
                        store.sidebarMode = .cards
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
        }
        .listStyle(.sidebar)
        .onAppear {
            if expandedGroups.isEmpty {
                expandedGroups = Set(store.characters.map { $0.id })
            }
        }
        .onChange(of: store.sidebarSelection) { _, newVal in
            guard let newVal, newVal.hasPrefix("sess:") else { return }
            let key = String(newVal.dropFirst(5))
            if let s = store.sessions.first(where: { $0.key == key }) {
                store.selectSession(s)
            }
        }
    }

    private var cardsList: some View {
        List(selection: Binding(
            get: { store.cardDetailId.map { "card:\($0)" } },
            set: { newVal in
                guard let newVal, newVal.hasPrefix("card:") else { return }
                let id = String(newVal.dropFirst(5))
                if let card = store.characters.first(where: { $0.id == id }) {
                    store.openCardDetail(card)
                }
            }
        )) {
            Section("人物卡库 · \(filteredCards.count)") {
                ForEach(filteredCards) { card in
                    CardSidebarRow(card: card, image: store.cachedImage(for: card.avatarURL, maxPixel: 120))
                        .tag("card:\(card.id)")
                        .contextMenu {
                            Button("查看卡片详情") { store.openCardDetail(card) }
                            Button("打开当前会话") {
                                store.cardDetailId = nil
                                store.mainTab = .chat
                            }
                            Divider()
                            Button("导出角色卡 JSON…") { store.exportCardJSON(card) }
                        }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var filteredCards: [CharacterCard] {
        let q = store.sidebarQuery.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return store.characters }
        return store.characters.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.description.localizedCaseInsensitiveContains(q)
                || $0.tags.contains(where: { $0.localizedCaseInsensitiveContains(q) })
        }
    }

    private func filteredSessions(for card: CharacterCard) -> [SessionItem] {
        let all = (store.sessionsByCharacter[card.id] ?? []).sorted { $0.createdAt > $1.createdAt }
        let q = store.sidebarQuery.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return all }
        return all.filter { s in
            s.displayTitle.localizedCaseInsensitiveContains(q) || s.previewLine.localizedCaseInsensitiveContains(q) || card.name.localizedCaseInsensitiveContains(q)
        }
    }
}

struct SessionRow: View {
    let session: SessionItem
    let localCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(session.timeLabel + " 开局")
                    .font(.system(size: 12.5, weight: .medium))
                if session.isArchived {
                    Image(systemName: "archivebox")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            Text("开局 · \(session.messages.count + localCount) 条消息" + (localCount > 0 ? "（含预览）" : ""))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

struct CardSidebarRow: View {
    let card: CharacterCard
    let image: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let image = image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.secondary.opacity(0.15))
                        .overlay(Image(systemName: "person.crop.square").foregroundStyle(.secondary))
                }
            }
            .frame(width: 36, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(card.name)
                    .font(.system(size: 12.5, weight: .medium))
                Text("\(card.worldBookTitle) · \(card.alternateGreetings.count) 备选开场")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
