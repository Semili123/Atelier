import SwiftUI

// MARK: - P1-3 小手机模拟面板（Tool Panel）

/// 模拟「小手机」手机聊天界面的原生面板：在独立的手机外框里以紧凑气泡浏览当前会话消息，
/// 并可填写草稿发送（草稿与主输入框共享 `store.draftText`，发送复用 `store.sendCurrentDraft()`）。
/// 数据全部来自当前会话，不引入任何远程资源。
struct PhoneSimulatorPanel: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var draft: ComposerDraft
    @State private var showEmojiBar = true
    @State private var openedCardPage: CardFrontendPage?

    private var charName: String {
        store.currentGroup?.name ?? store.currentCharacter?.name ?? "未选择角色"
    }

    private var messages: [ChatMessage] {
        Array(store.messagesForCurrent().suffix(40))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                phoneFrame
                quickActions
            }
            .padding(14)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $openedCardPage) { page in
            CardFrontendPageSheet(page: page)
                .environmentObject(store)
                .environmentObject(store.composerDraft)
        }
    }

    // MARK: 手机外框

    private var phoneFrame: some View {
        VStack(spacing: 0) {
            // 状态栏
            HStack {
                Text(Self.clockText())
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "cellularbars").font(.system(size: 9))
                    Image(systemName: "wifi").font(.system(size: 9))
                    Image(systemName: "battery.75percent").font(.system(size: 11))
                }
                .foregroundStyle(.primary.opacity(0.8))
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 4)

            // 顶栏（联系人）
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(Brand.accent.opacity(0.18))
                    Text(String(charName.prefix(1)))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Brand.accent)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(charName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(store.isGenerating ? "对方正在输入…" : "在线")
                        .font(.system(size: 10))
                        .foregroundStyle(store.isGenerating ? Brand.accent : .secondary)
                }
                Spacer()
                Image(systemName: "phone.fill").font(.system(size: 12)).foregroundStyle(.secondary)
                Image(systemName: "ellipsis.circle.fill").font(.system(size: 14)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(0.035))
            .overlay(alignment: .bottom) { Divider().opacity(0.5) }

            // 消息区
            ScrollViewReader { proxy in
                ScrollView {
                    if messages.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 22)).foregroundStyle(.tertiary)
                            Text("还没有手机消息").font(.caption).foregroundStyle(.secondary)
                            Text("在下方输入框写一句话点发送，即可开始手机聊天。")
                                .font(.caption2).foregroundStyle(.tertiary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else {
                        LazyVStack(spacing: 8) {
                            dayHeader
                            ForEach(messages) { m in
                                bubble(m).id(m.id)
                            }
                            if store.isGenerating && !store.streamingText.isEmpty {
                                bubble(streamingBubble).id("streaming")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                    }
                }
                .frame(height: 330)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.9))
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }

            // 表情快捷栏
            if showEmojiBar {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(["😊", "🌸", "❤️", "…", "？", "！", "🌙", "☕️"], id: \.self) { e in
                            Button(e) { draft.text += e }
                                .buttonStyle(.plain)
                                .font(.system(size: 15))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                }
                .background(Color.primary.opacity(0.03))
            }

            // 输入栏
            HStack(spacing: 8) {
                Image(systemName: "smiley")
                    .font(.system(size: 14)).foregroundStyle(.secondary)
                    .onTapGesture { showEmojiBar.toggle() }
                TextField("发消息…", text: $draft.text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .onSubmit { store.sendCurrentDraft() }
                Button {
                    store.sendCurrentDraft()
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Brand.accent.opacity(store.canSendDraft ? 1 : 0.35)))
                }
                .buttonStyle(.plain)
                .disabled(!store.canSendDraft)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.035))
            .overlay(alignment: .top) { Divider().opacity(0.5) }

            // 底部横条
            Capsule()
                .fill(Color.primary.opacity(0.22))
                .frame(width: 90, height: 4)
                .padding(.vertical, 6)
        }
        .frame(width: 300)
        .background(
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .stroke(Color.primary.opacity(0.16), lineWidth: 1.2)
        )
        .shadow(color: .black.opacity(0.14), radius: 14, x: 0, y: 6)
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
    }

    private var dayHeader: some View {
        Text(Self.dayText())
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
    }

    private var streamingBubble: ChatMessage {
        ChatMessage(id: "streaming", role: "assistant", content: store.streamingText, createdAt: "")
    }

    @ViewBuilder
    private func bubble(_ m: ChatMessage) -> some View {
        let isUser = m.role == "user"
        let segments = displaySegments(m)
        let hasText = segments.contains { seg in
            if case .text(let t) = seg { return !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return false
        }
        let hasCard = segments.contains { seg in
            if case .cardFrontend = seg { return true }
            return false
        }
        let msgIndex = store.messagesForCurrent().firstIndex(where: { $0.id == m.id }) ?? 0
        HStack(alignment: .bottom, spacing: 5) {
            if isUser { Spacer(minLength: 28) }
            if !isUser {
                Text(String((m.speakerName.isEmpty ? charName : m.speakerName).prefix(1)))
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Brand.accent)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Brand.accent.opacity(0.16)))
            }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 2) {
                VStack(alignment: isUser ? .trailing : .leading, spacing: 5) {
                    if !hasText && !hasCard {
                        Text("（空消息）")
                            .font(.system(size: 12))
                            .foregroundStyle(isUser ? Color.white : Color.primary)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(isUser ? Brand.accent : Color.primary.opacity(0.07))
                            )
                    }
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        switch segment {
                        case .text(let t):
                            let shown = t.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !shown.isEmpty {
                                Text(Self.cleanForBubble(shown))
                                    .font(.system(size: 12))
                                    .foregroundStyle(isUser ? Color.white : Color.primary)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(isUser ? Brand.accent : Color.primary.opacity(0.07))
                                    )
                                    .textSelection(.enabled)
                            }
                        case .cardFrontend(let block):
                            Button {
                                openedCardPage = CardFrontendPage(
                                    title: charName + " · 角色卡互动页面",
                                    hosts: block.hosts,
                                    html: block.html,
                                    messageId: m.id,
                                    messageIndex: msgIndex
                                )
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "rectangle.on.rectangle.angled")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text("打开角色卡互动页面")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundStyle(isUser ? Color.white : Brand.accent)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isUser ? Color.white.opacity(0.18) : Brand.accent.opacity(0.12))
                                )
                            }
                            .buttonStyle(.plain)
                            .help("在隔离互动窗口里打开这个角色卡页面（开场页 / 选项 / 状态栏）")
                        }
                    }
                }
                if !m.createdAt.isEmpty {
                    Text(Self.shortTime(m.createdAt))
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            if !isUser { Spacer(minLength: 28) }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }

    // MARK: 快捷操作

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("小手机说明")
                .font(.caption.bold())
            Text("同一个会话的另一种呈现：顶部为状态栏与联系人，消息以左（角色）/右（你）气泡显示，底部输入栏与主界面共享草稿。面板仅用于换种方式查看与发送消息，不改动消息数据。")
                .font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button {
                    if store.currentSession != nil { store.refreshPromptDiagnostics() }
                } label: { Label("刷新诊断", systemImage: "stethoscope") }
                    .lmButton(.soft, size: .mini)
                Button {
                    draft.text = ""
                } label: { Label("清空草稿", systemImage: "trash") }
                    .lmButton(.ghost, size: .mini)
                    .disabled(draft.text.isEmpty)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.03)))
    }

    private func displaySegments(_ m: ChatMessage) -> [MessageTextSanitizer.DisplaySegment] {
        let raw = MessageTextSanitizer.displayText(m.content, renderOptions: true, preserveCardBlocks: true)
        let identity = MacroEngine.resolveIdentity(raw, charName: charName, userName: store.personaName)
        let all = store.messagesForCurrent()
        let idx = all.firstIndex(where: { $0.id == m.id })
        let depth = m.id == "streaming" ? 0 : max(0, all.count - 1 - (idx ?? 0))
        let ruled = RegexTextEngine.applyDisplay(
            identity,
            rules: store.resolvedRegexRules(for: store.currentSession),
            role: m.role,
            depth: depth,
            charName: charName,
            userName: store.personaName
        )
        return MessageTextSanitizer.displaySegmentsAfterRules(ruled)
    }

    private static func cleanForBubble(_ text: String) -> String {
        let t = text.replacingOccurrences(of: "\n\n", with: "\n")
        return t.count > 600 ? String(t.prefix(600)) + "…" : t
    }

    private static func clockText() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date())
    }

    private static func dayText() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEE"
        return f.string(from: Date())
    }

    private static func shortTime(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var d = f.date(from: iso)
        if d == nil {
            f.formatOptions = [.withInternetDateTime]
            d = f.date(from: iso)
        }
        guard let date = d else { return "" }
        let out = DateFormatter()
        out.dateFormat = "HH:mm"
        return out.string(from: date)
    }
}