import SwiftUI

private let wbPanelBox = RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.6))

// MARK: - 独立卡片工作台聊天区（三栏：历史 / 聊天与提案 / 目标卡上下文）

struct CardWorkbenchWorkspaceView: View {
    @EnvironmentObject var store: Store
    @State private var input: String = ""
    @State private var renameTarget: CardWorkbenchConversation? = nil
    @State private var renameText: String = ""
    @State private var showCardEditor: Bool = false
    @FocusState private var composerFocused: Bool

    private let quickPrompts: [String] = [
        "读取当前角色卡，总结人设并指出 3 个可优化点",
        "帮我补全角色卡世界书（先读现有条目，避免重复）",
        "检查角色卡的 MVU 变量表和状态栏是否一致",
        "审查这张卡的正则规则有没有冲突"
    ]

    var body: some View {
        HStack(spacing: 0) {
            historySidebar
                .frame(width: 246)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.42))
            Divider()
            chatColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            contextSidebar
                .frame(width: 262)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.38))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showCardEditor) {
            CardEditorSheet()
                .environmentObject(store)
        }
        .alert("重命名改卡对话", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("对话标题", text: $renameText)
            Button("保存") {
                if let target = renameTarget { store.renameCardWorkbenchConversation(target.id, title: renameText) }
                renameTarget = nil
            }
            Button("取消", role: .cancel) { renameTarget = nil }
        } message: {
            Text("只修改历史列表中的显示名称，不影响消息内容。")
        }
    }

    // MARK: 左栏：对话历史

    private var historySidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.3.group.bubble.left.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("卡片工作台")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("独立改卡聊天区 · 历史已持久化")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                Button {
                    store.exitCardWorkbench()
                } label: {
                    Label("返回游玩", systemImage: "chevron.left")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .lmButton(.ghost, size: .small, fullWidth: true)

                Button {
                    store.newCardWorkbenchConversation()
                } label: {
                    Label("新建改卡对话", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .lmButton(.primary, size: .small, fullWidth: true)
                .disabled(store.isCardWorkbenchRunning)
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()
            if store.cardWorkbenchConversations.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.text.bubble.right")
                        .font(.system(size: 20)).foregroundStyle(.tertiary)
                    Text("还没有改卡对话")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Text("点上方「新建改卡对话」，Agent 会先读取卡片，再给出需要你确认的修改提案。")
                        .font(.caption2).foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(store.sortedCardWorkbenchConversations) { conv in
                            conversationRow(conv)
                        }
                    }
                    .padding(8)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: "internaldrive").font(.system(size: 9)).foregroundStyle(.tertiary)
                    Text("历史自动保存到本机 card-workbench.json")
                        .font(.system(size: 9.5)).foregroundStyle(.tertiary)
                }
                Text("共 \(store.cardWorkbenchConversations.count) 条对话 · 提案需你确认后才会写入卡片")
                    .font(.system(size: 9.5)).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
    }

    private func conversationRow(_ conv: CardWorkbenchConversation) -> some View {
        let active = conv.id == store.cardWorkbenchActiveId
        let cardName = store.characters.first(where: { $0.id == conv.targetCardId })?.name
        return Button {
            store.selectCardWorkbenchConversation(conv.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(conv.displayTitle)
                        .font(.system(size: 12, weight: active ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 2)
                    if !conv.proposals.isEmpty {
                        Text("\(conv.proposals.count) 待确认")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(Brand.accent)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Capsule().fill(Brand.accent.opacity(0.12)))
                    }
                }
                HStack(spacing: 4) {
                    Image(systemName: "person.text.rectangle").font(.system(size: 8.5))
                    Text(cardName ?? "未绑定角色卡").lineLimit(1)
                    Spacer(minLength: 0)
                    Text(shortStamp(conv.updatedAt))
                }
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? Brand.accent.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(active ? Brand.accent.opacity(0.32) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isCardWorkbenchRunning)
        .contextMenu {
            Button("重命名…") {
                renameTarget = conv
                renameText = conv.title
            }
            Button("删除这条对话", role: .destructive) {
                store.deleteCardWorkbenchConversation(conv.id)
            }
        }
        .help(cardName.map { "目标卡：\($0) · \(conv.messages.count) 条消息" } ?? "未绑定角色卡")
    }

    // MARK: 中栏：聊天与提案

    private var chatColumn: some View {
        VStack(spacing: 0) {
            chatHeader
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
            Divider()
            if !store.cardWorkbenchNotice.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    SettingsNotice(text: store.cardWorkbenchNotice, isError: true)
                    Button {
                        store.cardWorkbenchNotice = ""
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16).padding(.vertical, 7)
                .background(Color.red.opacity(0.06))
                Divider()
            }
            messageList
            Divider()
            composer
        }
    }

    private var chatHeader: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(currentConversation?.displayTitle ?? "新改卡对话")
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                Text("改卡 Agent · 先读取，再提案；确认后才会修改卡片")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if store.isCardWorkbenchRunning {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Agent 读取/思考中…").font(.caption2).foregroundStyle(.secondary)
                }
            }
            targetCardMenu
            if let card = store.cardWorkbenchTargetCard() {
                Button {
                    store.cardEditorId = card.id
                    showCardEditor = true
                } label: {
                    Label("打开卡片编辑器", systemImage: "person.text.rectangle")
                }
                .lmButton(.soft, size: .mini)
                .help("在人物卡编辑器里查看/手动调整目标卡；工作台对话历史会保留")
            }
        }
    }

    private var currentConversation: CardWorkbenchConversation? {
        store.cardWorkbenchConversations.first(where: { $0.id == store.cardWorkbenchActiveId })
    }

    private var targetCardMenu: some View {
        Menu {
            if store.characters.isEmpty {
                Text("还没有人物卡")
            } else {
                ForEach(store.characters) { card in
                    Button {
                        store.setCardWorkbenchTargetCard(card.id)
                    } label: {
                        if card.id == store.cardWorkbenchTargetCard()?.id {
                            Label(card.name, systemImage: "checkmark")
                        } else {
                            Text(card.name)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "person.text.rectangle")
                    .font(.system(size: 10))
                Text("目标卡：\(store.cardWorkbenchTargetCard()?.name ?? "未选择")")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(store.isCardWorkbenchRunning)
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if store.cardWorkbenchMessages.isEmpty && store.cardWorkbenchProposals.isEmpty {
                        emptyState
                    }
                    ForEach(store.cardWorkbenchMessages) { m in
                        WorkbenchMessageRow(message: m)
                            .id(m.id)
                    }
                    if !store.cardWorkbenchProposals.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 5) {
                                Image(systemName: "checklist").font(.system(size: 10, weight: .semibold)).foregroundStyle(Brand.accent)
                                Text("待确认提案（\(store.cardWorkbenchProposals.count)）")
                                    .font(.caption.weight(.semibold))
                                Text("确认后才会写入当前卡片/资料库")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            ForEach(store.cardWorkbenchProposals) { action in
                                WorkbenchProposalCard(
                                    action: action,
                                    onConfirm: { _ = store.confirmCardWorkbenchAction(action) },
                                    onDismiss: { store.dismissCardWorkbenchAction(action) }
                                )
                            }
                        }
                        .id("wb-proposals")
                    }
                    if store.isCardWorkbenchRunning {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("改卡 Agent 正在读取资料并规划工具…").font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    Color.clear.frame(height: 1).id("wb-bottom")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: store.cardWorkbenchMessages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("wb-bottom", anchor: .bottom) }
            }
            .onChange(of: store.cardWorkbenchProposals.count) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("wb-bottom", anchor: .bottom) }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Brand.accent)
                Text("和改卡 Agent 聊聊这张卡")
                    .font(.system(size: 14, weight: .semibold))
            }
            Text("工作台是独立聊天区：每轮先读取角色卡 / 世界书 / 正则 / 会话资料，再输出修改提案。你点击「确认应用」前，任何内容都不会写入卡片；对话历史会按会话保存，关闭窗口或返回游玩后仍可继续。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("可以试试")
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(quickPrompts, id: \.self) { q in
                    Button {
                        input = q
                        composerFocused = true
                    } label: {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "sparkles").font(.system(size: 9)).foregroundStyle(Brand.accent).padding(.top, 2)
                            Text(q).font(.caption)
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.accent.opacity(0.12), lineWidth: 1))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !store.cardWorkbenchMessages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(quickPrompts.prefix(2), id: \.self) { q in
                            Button(q) {
                                input = q
                                composerFocused = true
                            }
                            .font(.caption2)
                            .lmButton(.soft, size: .mini)
                            .disabled(store.isCardWorkbenchRunning)
                        }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("告诉改卡 Agent 你想改什么…（⌘↵ 发送，Enter 换行）", text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(2...6)
                    .focused($composerFocused)
                    .settingsFieldBackground(focused: composerFocused)
                    .onSubmit { send() }
                Button {
                    send()
                } label: {
                    Label("发送", systemImage: "paperplane.fill")
                }
                .lmButton(.primary, size: .small)
                .disabled(store.isCardWorkbenchRunning || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            }
            HStack(spacing: 5) {
                Image(systemName: "lock.shield").font(.system(size: 9)).foregroundStyle(.tertiary)
                Text("只读调查直接执行；任何写入只生成提案，点击「确认应用」后才会落盘。")
                    .font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Text("\(store.cardWorkbenchMessages.count) 条消息")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.3))
    }

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !store.isCardWorkbenchRunning else { return }
        input = ""
        Task { @MainActor in
            await store.sendCardWorkbenchMessage(text)
        }
    }

    // MARK: 右栏：目标卡上下文与能力

    private var contextSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                targetCardInfoCard
                capabilityCard
                safetyCard
            }
            .padding(12)
        }
    }

    private var targetCardInfoCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "person.text.rectangle.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.accent)
                Text("目标角色卡").font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 0)
            }
            if let card = store.cardWorkbenchTargetCard() {
                HStack(spacing: 8) {
                    ZStack {
                        Circle().fill(Brand.accent.opacity(0.16))
                        Text(String(card.name.prefix(1)))
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(Brand.accent)
                    }
                    .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(card.name).font(.callout.weight(.semibold)).lineLimit(1)
                        Text(card.tags.isEmpty ? "无标签" : card.tags.prefix(3).joined(separator: " · "))
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if !card.description.isEmpty {
                    Text(card.description)
                        .font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 5) {
                    statPill("\(card.loreEntries.count) 世界书")
                    statPill("\(card.regexScripts.count) 正则")
                    statPill("\(card.allGreetings.count) 开场")
                }
                Button {
                    store.cardEditorId = card.id
                    showCardEditor = true
                } label: {
                    Label("在人物卡编辑器打开", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .lmButton(.soft, size: .mini, fullWidth: true)
            } else {
                Text("还没有人物卡。可先返回游玩导入或新建一张人物卡，再回到工作台。")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(wbPanelBox)
    }

    private var capabilityCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.accent)
                Text("改卡 Agent 能力").font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 0)
            }
            capabilityRow("eye", "只读调查", "角色卡、会话历史与变量、世界书、预设、正则、诊断")
            capabilityRow("checklist", "修改提案", "角色卡补丁、角色世界书、资料库世界书、预设提示词、正则规则")
            capabilityRow("books.vertical", "Skill", "按需加载写作 Skill / 卡片造卡工具，生成新 Skill 需确认")
            if let s = store.cardWorkbenchTargetSession() {
                Divider()
                HStack(spacing: 5) {
                    Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 9)).foregroundStyle(.secondary)
                    Text("关联会话：\(s.displayTitle) · \(s.messages.count) 条消息")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            } else {
                Divider()
                Text("目标卡还没有游玩会话：仍可读写卡片资料，历史/变量类只读工具会返回空。")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(wbPanelBox)
    }

    private var safetyCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.accent)
                Text("工作方式").font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 0)
            }
            bullet("先读后改：每轮最多 8 次工具调用、4 轮推理迭代。")
            bullet("写入隔离：所有修改先进入待确认提案，不直接改卡。")
            bullet("独立历史：每条对话、消息、提案与目标卡绑定，保存在本机。")
            bullet("当前改卡模型：\(store.backgroundPreferences.enabled ? "后台模型设置" : "未启用后台模型，将跟随当前模型")")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(wbPanelBox)
    }

    private func statPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Color.primary.opacity(0.05), in: Capsule())
    }

    private func capabilityRow(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 9.5)).foregroundStyle(Brand.accent)
                .frame(width: 14).padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.semibold))
                Text(detail).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Text("•").font(.caption2).foregroundStyle(.tertiary)
            Text(text).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func shortStamp(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = f.date(from: iso)
        if date == nil {
            f.formatOptions = [.withInternetDateTime]
            date = f.date(from: iso)
        }
        guard let date else { return String(iso.suffix(5)) }
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return df.string(from: date)
    }
}
