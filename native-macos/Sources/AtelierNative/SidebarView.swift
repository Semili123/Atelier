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
                }
                .padding(.horizontal, 4)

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

            historyList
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
                                SessionRow(session: s)
                                    .tag("sess:\(s.key)")
                                    .contextMenu {
                                        Button("打开会话") { store.selectSession(s) }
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
                Text("游玩历史")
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
