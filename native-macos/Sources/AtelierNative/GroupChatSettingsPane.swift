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
        SettingsCard("已有群聊", subtitle: "可调整发言方式、自动续写、成员顺序/权重/人设补充，或直接打开群聊会话。", icon: "bubble.left.and.bubble.right.fill") {
            VStack(alignment: .leading, spacing: 8) {
                if store.groups.isEmpty {
                    Text("还没有群聊。填写群聊名称并选择至少 2 名角色即可创建。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ForEach(store.groups) { g in
                            groupCard(g)
                        }
                    }
                }
            }
        }
    }

    private func memberName(_ id: String) -> String {
        store.characters.first(where: { $0.id == id })?.name ?? id
    }

    @ViewBuilder
    private func groupCard(_ g: GroupInfo) -> some View {
        let orderedIds = GroupChatEngine.orderedMembers(g, memberIds: g.memberIds)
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
                    Text("自动（权重随机）").tag("auto")
                    Text("手动点名").tag("manual")
                }
                .labelsHidden()
                .frame(width: 170)
                Toggle("合并世界书", isOn: Binding(
                    get: { g.combinedWorldBook },
                    set: { v in var ng = g; ng.combinedWorldBook = v; store.updateGroup(ng) }
                ))
                .font(.caption)
                Toggle("自动续写", isOn: Binding(
                    get: { g.autoChain },
                    set: { v in var ng = g; ng.autoChain = v; store.updateGroup(ng) }
                ))
                .font(.caption)
                Spacer()
            }
            if g.autoChain {
                HStack(spacing: 8) {
                    Text("续写轮数")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Stepper("\(g.autoChainReplies) 轮", value: Binding(
                        get: { g.autoChainReplies },
                        set: { v in var ng = g; ng.autoChainReplies = max(1, min(8, v)); store.updateGroup(ng) }
                    ), in: 1...8)
                    .font(.caption)
                    Spacer()
                }
            }
            if !orderedIds.isEmpty {
                Divider().opacity(0.5)
                Text("成员顺序 · 权重（0 不参与随机）· 人设补充")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(Array(orderedIds.enumerated()), id: \.element) { idx, mid in
                    HStack(spacing: 6) {
                        Text(memberName(mid))
                            .font(.caption.weight(.medium))
                            .frame(width: 74, alignment: .leading)
                            .lineLimit(1)
                        Button { moveMember(g, orderedIds, idx, -1) } label: { Image(systemName: "arrow.up") }
                            .lmButton(.soft, size: .mini)
                            .disabled(idx == 0)
                        Button { moveMember(g, orderedIds, idx, 1) } label: { Image(systemName: "arrow.down") }
                            .lmButton(.soft, size: .mini)
                            .disabled(idx >= orderedIds.count - 1)
                        Stepper("权重 \(g.memberWeights[mid] ?? 100)", value: Binding(
                            get: { g.memberWeights[mid] ?? 100 },
                            set: { v in var ng = g; ng.memberWeights[mid] = max(0, min(100, v)); store.updateGroup(ng) }
                        ), in: 0...100, step: 10)
                        .font(.caption)
                        .frame(width: 132)
                        TextField("人设补充（可选）", text: Binding(
                            get: { g.memberPersonas[mid] ?? "" },
                            set: { v in var ng = g; ng.memberPersonas[mid] = v; store.updateGroup(ng) }
                        ))
                        .textFieldStyle(.plain)
                        .font(.caption)
                        .settingsFieldBackground()
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
    }

    private func moveMember(_ g: GroupInfo, _ orderedIds: [String], _ idx: Int, _ delta: Int) {
        let target = idx + delta
        guard target >= 0, target < orderedIds.count else { return }
        var ids = orderedIds
        ids.swapAt(idx, target)
        var ng = g
        ng.replyOrder = ids
        store.updateGroup(ng)
    }
}
