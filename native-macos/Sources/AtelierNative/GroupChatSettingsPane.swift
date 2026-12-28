import SwiftUI

// MARK: - 群聊设置（多角色轮流 / 点名发言）

struct GroupChatSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var groupName = ""
    @State private var groupMembers: Set<String> = []

    var body: some View {
        SettingsPageScaffold("群聊", subtitle: "多角色轮流或点名发言：每条回复会记录发言成员，侧栏与正文显示【成员名】；输入中 @成员名 可指定本轮发言者。可从侧栏「新建群聊」或下方创建并直接打开。") {
            createCard
            existingCard
        }
    }

    private var createCard: some View {
        SettingsCard("创建群聊", subtitle: "选择至少 2 名角色并命名，创建后会直接打开群聊会话。", icon: "person.3.fill") {
            VStack(alignment: .leading, spacing: 10) {
                if store.characters.isEmpty {
                    Text("还没有人物卡，无法创建群聊。请先导入或新建至少两名角色。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        TextField("群聊名称", text: $groupName)
                            .textFieldStyle(.plain)
                            .settingsFieldBackground()
                        Button("创建群聊并打开") {
                            let ordered = store.characters.map { $0.id }.filter { groupMembers.contains($0) }
                            if let g = store.createGroup(name: groupName, memberIds: ordered) {
                                groupName = ""; groupMembers = []
                                store.openGroupSession(g)
                                store.statusBanner = "已打开群聊「\(g.name)」。在对话输入框发送消息，可用 @角色名 点名。"
                            }
                        }
                        .lmButton(.primary, size: .small)
                        .disabled(groupMembers.count < 2 || groupName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("选择成员（至少 2 名）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 6) {
                            ForEach(store.characters) { c in
                                Toggle(c.name, isOn: Binding(
                                    get: { groupMembers.contains(c.id) },
                                    set: { v in if v { groupMembers.insert(c.id) } else { groupMembers.remove(c.id) } }
                                ))
                                .toggleStyle(.checkbox)
                                .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
    }

    private var existingCard: some View {
        SettingsCard("已有群聊", subtitle: "可调整发言方式、是否合并各成员世界书，或直接打开群聊会话。", icon: "bubble.left.and.bubble.right.fill") {
            VStack(alignment: .leading, spacing: 8) {
                if store.groups.isEmpty {
                    Text("还没有群聊。填写群聊名称并选择至少 2 名角色即可创建。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ForEach(store.groups) { g in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: "bubble.left.and.bubble.right.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Brand.accent)
                                    Text(g.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text("\(g.memberIds.count) 人")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("打开") { store.openGroupSession(g) }
                                        .lmButton(.soft, size: .mini)
                                    Button("删除", role: .destructive) { store.deleteGroup(g) }
                                        .lmButton(.danger, size: .mini)
                                }
                                HStack(spacing: 10) {
                                    Text("发言方式")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Picker("", selection: Binding(
                                        get: { g.speakingMode },
                                        set: { mode in var ng = g; ng.speakingMode = mode; store.updateGroup(ng) }
                                    )) {
                                        Text("轮流").tag("roundRobin")
                                        Text("手动点名").tag("manual")
                                    }
                                    .labelsHidden()
                                    .frame(width: 140)
                                    Toggle("合并世界书", isOn: Binding(
                                        get: { g.combinedWorldBook },
                                        set: { v in var ng = g; ng.combinedWorldBook = v; store.updateGroup(ng) }
                                    ))
                                    .font(.caption)
                                    Spacer()
                                }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                        }
                    }
                }
            }
        }
    }
}
