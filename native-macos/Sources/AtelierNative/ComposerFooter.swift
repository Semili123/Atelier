import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ComposerFooter: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editorFocused: Bool
    @State private var hoverQuick = false

    var body: some View {
        Group {
            if let session = store.currentSession {
                if session.isArchived {
                    archivedNotice
                } else {
                    composerBox(session)
                }
            } else {
                noSessionNotice
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .background(Color.clear)
        .motion(Motion.snappy, value: store.currentSession?.isArchived ?? false)
    }

    private var archivedNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "archivebox").foregroundStyle(.secondary)
            Text("归档会话只读 · 请选择进行中的会话再继续对话")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
        )
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var noSessionNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.bubble").foregroundStyle(.secondary)
            Text("当前角色没有会话，请在左栏选择其他会话。")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
        )
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    // MARK: - 对话框

    private func composerBox(_ session: SessionItem) -> some View {
        VStack(spacing: 5) {
            CharacterOptionsBar()
            QuickReplyBarView()
            if store.isGenerating { generatingStatusBar }
            PreSendGateBanner()
            StructuredCandidatePanel()

            VStack(spacing: 0) {
                if !store.pendingUserImages.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(store.pendingUserImages) { img in
                                ZStack(alignment: .topTrailing) {
                                    if let ns = NSImage(contentsOf: img.url) {
                                        Image(nsImage: ns)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 58, height: 58)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    } else {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color.primary.opacity(0.06))
                                            .frame(width: 58, height: 58)
                                    }
                                    Button {
                                        store.removePendingUserImage(id: img.id)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 13))
                                            .foregroundStyle(.white, Color.black.opacity(0.65))
                                    }
                                    .buttonStyle(.plain)
                                    .offset(x: 4, y: -4)
                                    .help("移除这张图片")
                                }
                                .padding(.top, 4)
                                .padding(.trailing, 4)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                        .padding(.bottom, 2)
                    }
                }
                ComposerTextArea(
                    placeholder: "和 \(store.currentCharacter?.name ?? "角色") 说点什么，或写下下一步行动…",
                    isDisabled: store.isGenerating,
                    focus: $editorFocused
                )

                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.45))
                    .frame(height: 1)
                    .padding(.horizontal, 12)

                composerToolbar
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.regularMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        editorFocused ? Brand.accent.opacity(0.82) : Color(nsColor: .separatorColor).opacity(0.55),
                        lineWidth: editorFocused ? 1.5 : 1
                    )
            )
            .shadow(
                color: editorFocused ? Brand.accent.opacity(0.20) : Color.black.opacity(0.10),
                radius: editorFocused ? 16 : 10,
                x: 0,
                y: editorFocused ? 6 : 4
            )
            .motion(Motion.hover, value: editorFocused)
        }
    }

    @ViewBuilder
    private var candidateBar: some View {
        if !store.candidateReplies.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .font(.caption)
                        .foregroundStyle(Brand.accent)
                    Text("候选发言")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("点击任意一条填入输入框，可继续修改")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("清空") { store.clearCandidateReplies() }
                        .lmButton(.ghost, size: .mini)
                }
                ForEach(Array(store.candidateReplies.enumerated()), id: \.offset) { idx, text in
                    Button {
                        store.applyCandidate(idx)
                        editorFocused = true
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(idx + 1)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Brand.accent)
                                .frame(width: 18, height: 18)
                                .background(Brand.accent.opacity(0.14), in: Circle())
                            Text(text)
                                .font(.system(size: 13))
                                .foregroundStyle(.primary)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.75)
            )
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private var composerToolbar: some View {
        HStack(spacing: 6) {
            quickMenuButton
            Button {
                pickUserImages()
            } label: {
                Image(systemName: "photo.badge.plus")
                    .font(.system(size: 11, weight: .medium))
            }
            .lmCircleButton(.neutral, diameter: 26)
            .disabled(store.isGenerating)
            .help("添加图片（随当前消息作为多模态附件发送，单张 ≤ 12MB）")
            modelMenu
            thinkingMenu
            streamToggleButton
            EnhancePromptControls(focus: $editorFocused)
            Spacer(minLength: 4)
            ComposerSendButton(focus: $editorFocused)
        }
    }

    private func pickUserImages() {
        let panel = NSOpenPanel()
        panel.title = "添加图片"
        panel.prompt = "添加"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK else { return }
        _ = store.attachUserImages(from: panel.urls)
    }

    private var quickMenuButton: some View {
        Menu {
            if !store.quickPhrases.isEmpty {
                Section("快捷短语") {
                    ForEach(store.quickPhrases) { phrase in
                        Button(phrase.name == phrase.text ? phrase.name : phrase.name + "  " + phrase.text) {
                            store.applyQuickPhrase(phrase)
                            editorFocused = true
                        }
                    }
                }
            }
            if !store.runnableQuickCommands.isEmpty {
                Section("快捷指令") {
                    ForEach(store.runnableQuickCommands) { cmd in
                        Button(cmd.name + (cmd.rewrite ? "（重写上一条）" : "")) {
                            store.applyQuickCommand(cmd)
                            if !cmd.rewrite { editorFocused = true }
                        }
                    }
                }
            }
            Section("创作工具") {
                Button {
                    store.showProseRefineSheet = true
                } label: {
                    Label("精修…", systemImage: "text.magnifyingglass")
                }
                .disabled(store.isGenerating || store.currentSession == nil)
                Button {
                    store.cardDetailId = nil
                    store.openToolPanel("script")
                } label: {
                    Label("剧本", systemImage: "book.closed")
                }
                Button {
                    store.cardDetailId = nil
                    store.openToolPanel("compass")
                } label: {
                    Label("罗盘", systemImage: "safari")
                }
                Button {
                    store.cardDetailId = nil
                    store.openToolPanel("cardFoundry")
                } label: {
                    Label("造卡", systemImage: "person.text.rectangle")
                }
            }
            Divider()
            Button("清空输入草稿") { store.draftText = "" }
                .disabled(store.isGenerating)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hoverQuick ? Color.primary : Color.secondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(hoverQuick ? 0.10 : 0.055)))
                .overlay(
                    Circle().stroke(
                        hoverQuick ? Brand.accent.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.40),
                        lineWidth: 0.75
                    )
                )
                .contentShape(Circle())
                .scaleEffect(hoverQuick && !reduceMotion ? 1.06 : 1)
                .rotationEffect(.degrees(hoverQuick ? 90 : 0))
                .onHover { hoverQuick = $0 }
                .animation(reduceMotion ? nil : Motion.hover, value: hoverQuick)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(store.isGenerating)
        .help("快捷短语、快捷指令与创作工具（精修 / 剧本 / 罗盘 / 造卡）")
    }

    private var orderedProviders: [ProviderConfig] {
        let active = store.providers.filter { $0.id == store.activeProviderId }
        return active + store.providers.filter { $0.id != store.activeProviderId }
    }

    /// 模型菜单只展示通道中已勾选“显示”的模型，并保持通道配置的原始顺序。
    /// 如果当前会话正在使用一个后来被隐藏的模型，仍然保留它以免菜单失去当前项。
    private func displayModels(for p: ProviderConfig) -> [String] {
        var list = p.visibleModels
        let current = store.currentModelForSession
        if p.models.contains(current), p.hiddenModelSet.contains(current), !list.contains(current) {
            list.append(current)
        }
        return list
    }

    private var modelMenu: some View {
        Menu {
            if store.models.isEmpty {
                Button("没有可用模型") {}
                    .disabled(true)
            } else {
                ForEach(orderedProviders) { p in
                    let models = displayModels(for: p)
                    Section(p.id == store.activeProviderId ? "\(p.name)（当前通道）" : p.name) {
                        if models.isEmpty {
                            Button("未显示任何模型") {
                                store.settingsTab = "model"
                                openNativeSettingsWindow()
                            }
                            .help("在设置 → 模型与 API 中勾选要显示的模型")
                        } else {
                            ForEach(models, id: \.self) { model in
                                Button {
                                    store.selectModel(model, providerId: p.id)
                                    editorFocused = true
                                } label: {
                                    let suffix = p.hiddenModelSet.contains(model) ? "（已隐藏）" : ""
                                    Text((model == store.currentModelForSession ? "✓ " : "") + model + suffix)
                                }
                            }
                        }
                    }
                }
            }
        } label: {
            pillLabel(icon: "cpu", text: store.currentModelForSession, active: true, chevron: true)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(store.isGenerating)
        .help("选择本轮请求使用的模型（接口：\(store.selectedProvider?.name ?? store.providerName)）。显示/隐藏模型请在 设置 → 模型与 API 中勾选。")
    }

    private var thinkingMenu: some View {
        Menu {
            Section("思考等级") {
                ForEach(ThinkingLevel.allCases) { level in
                    Button {
                        store.setThinkingLevel(level)
                        editorFocused = true
                    } label: {
                        Text(level == store.thinkingLevel ? "✓ \(level.rawValue)" : level.rawValue)
                    }
                }
            }
        } label: {
            let active = store.thinkingLevel != .off
            pillLabel(
                icon: active ? "brain.fill" : "brain",
                text: active ? "思考 · \(store.thinkingLevel.rawValue)" : "不思考",
                active: active,
                chevron: true
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(store.isGenerating)
        .help(thinkingHelpText)
    }

    private var thinkingHelpText: String {
        switch store.thinkingLevel {
        case .off:
            return "思考关闭：按预设温度与采样参数发送。"
        case .low:
            return "思考等级：低（OpenAI reasoning_effort=low；Anthropic 预算 1024 tokens；Ollama think=low）。"
        case .medium:
            return "思考等级：中（OpenAI reasoning_effort=medium；Anthropic 预算 4096 tokens；Ollama think=medium）。"
        case .high:
            return "思考等级：高（OpenAI reasoning_effort=high；Anthropic 预算 8192 tokens；Ollama think=high）。"
        }
    }

    private var streamToggleButton: some View {
        Button {
            store.setStreamEnabled(!store.streamEnabled)
            editorFocused = true
        } label: {
            pillLabel(
                icon: store.streamEnabled ? "bolt.fill" : "bolt.slash",
                text: store.streamEnabled ? "流式" : "非流式",
                active: store.streamEnabled,
                chevron: false
            )
        }
        .buttonStyle(LamplitPressableStyle())
        .fixedSize(horizontal: true, vertical: false)
        .disabled(store.isGenerating)
        .help(store.streamEnabled
              ? "当前为流式 SSE，逐字显示回复。点击切换为非流式（等待完整 JSON 后一次显示）。"
              : "当前为非流式，等待完整响应后一次显示。点击切换为流式 SSE（逐字显示）。")
    }

    private func pillLabel(icon: String, text: String, active: Bool, chevron: Bool) -> some View {
        LamplitPillLabel(icon: icon, text: text, active: active, chevron: chevron, interactive: true)
    }

    /// 生成中只显示一条轻量状态栏；复制 / 编辑 / 重生成已移到每条消息的 hover 操作条。
    private var generatingStatusBar: some View {
        HStack(spacing: 8) {
            LamplitBreathingGlyph(icon: "sparkles", tint: Brand.accent, size: 12)
            Text(generatingStatusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .contentTransition(.opacity)
            Spacer()
            Text("⌘. 停止")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
        .motion(Motion.fade, value: generatingStatusText)
    }

    private var generatingStatusText: String {
        let name = store.currentCharacter?.name ?? "角色"
        guard let summary = store.promptSummary else { return "\(name) 正在回复…" }
        let transport = summary.streamed ? "流式" : "非流式"
        let thinkLevel = summary.thinking.split(separator: "（").first.map(String.init) ?? summary.thinking
        let think = summary.thinking == "关闭" ? "" : " · 思考 \(thinkLevel)"
        let phase = summary.streamed ? "正在回复" : "正在等待完整回复"
        return "\(name) \(phase)…（\(transport)\(think)）"
    }
}

/// 输入框正文：只观察独立草稿模型，逐字输入不会触发主窗口 Store/侧栏/正文视图重算。
struct ComposerTextArea: View {
    @EnvironmentObject var draft: ComposerDraft
    let placeholder: String
    let isDisabled: Bool
    let focus: FocusState<Bool>.Binding

    /// 输入区从单行高度起步，随文本行数增长，最多 6 行后内部滚动。
    private var editorHeight: CGFloat {
        let text = draft.text
        if text.isEmpty { return 44 }
        let explicitLines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let estimated = explicitLines.reduce(0) { partial, line in
            partial + max(1, Int(ceil(Double(line.count) / 44.0)))
        }
        let lines = min(max(estimated, 1), 6)
        return CGFloat(22 + lines * 19)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $draft.text)
                .focused(focus)
                .font(.system(size: 14.5))
                .lineSpacing(4)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .disabled(isDisabled)
            // 中文输入法拼写过程中 SwiftUI 绑定尚未更新，草稿为空时若继续显示占位文字会与预编辑文字重叠；
            // 因此焦点在输入框内时隐藏占位文字。
            if draft.text.isEmpty && !focus.wrappedValue {
                Text(placeholder)
                    .font(.system(size: 14.5))
                    .foregroundStyle(Color.secondary.opacity(0.72))
                    .padding(.leading, 15)
                    .padding(.top, 11)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .frame(height: editorHeight)
        .motion(Motion.fade, value: draft.text.isEmpty)
    }
}

/// 增强提示词与撤销控件：随草稿状态即时更新，但不牵动整条工具栏与其他面板。
struct EnhancePromptControls: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var draft: ComposerDraft
    let focus: FocusState<Bool>.Binding
    @State private var pendingEnhanceOriginal: String? = nil
    @State private var enhanceUndoOriginal: String? = nil
    @State private var enhanceResultText: String? = nil

    private var canEnhanceDraft: Bool {
        !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !store.isGenerating
            && !store.isEnhancingPrompt
            && store.currentSession != nil
            && store.currentSession?.isArchived != true
    }

    private var canUndoEnhance: Bool {
        guard let original = enhanceUndoOriginal, let result = enhanceResultText else { return false }
        return !store.isEnhancingPrompt && draft.text == result && original != result
    }

    var body: some View {
        HStack(spacing: 6) {
            enhancePromptButton
            if canUndoEnhance {
                Button("恢复原文") {
                    if let original = enhanceUndoOriginal { draft.text = original }
                    enhanceUndoOriginal = nil
                    enhanceResultText = nil
                    focus.wrappedValue = true
                }
                .lmButton(.ghost, size: .mini)
                .help("撤销刚才的提示词增强，恢复输入框原文")
            }
        }
        .onChange(of: store.isEnhancingPrompt) { was, now in
            guard was && !now else { return }
            guard let original = pendingEnhanceOriginal else { return }
            pendingEnhanceOriginal = nil
            if draft.text != original, !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                enhanceUndoOriginal = original
                enhanceResultText = draft.text
            } else {
                enhanceUndoOriginal = nil
                enhanceResultText = nil
            }
        }
        .onChange(of: store.selectedSessionKey) { _, _ in
            pendingEnhanceOriginal = nil
            enhanceUndoOriginal = nil
            enhanceResultText = nil
        }
    }

    private var enhancePromptButton: some View {
        Button {
            guard canEnhanceDraft else { return }
            pendingEnhanceOriginal = draft.text
            enhanceUndoOriginal = nil
            enhanceResultText = nil
            store.enhanceDraftPrompt()
        } label: {
            HStack(spacing: 4) {
                if store.isEnhancingPrompt {
                    LamplitBreathingGlyph(icon: "sparkles", tint: Brand.accent, size: 10.5)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(canEnhanceDraft ? Brand.accent : Color.secondary)
                }
                Text(store.isEnhancingPrompt ? "增强中…" : "增强提示词")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(canEnhanceDraft || store.isEnhancingPrompt ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(canEnhanceDraft || store.isEnhancingPrompt ? Brand.accent.opacity(0.11) : Color.primary.opacity(0.045))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        canEnhanceDraft || store.isEnhancingPrompt ? Brand.accent.opacity(0.34) : Color(nsColor: .separatorColor).opacity(0.38),
                        lineWidth: 0.75
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canEnhanceDraft)
        .help("把输入框里的文字改写得更生动、更贴近你的原意，结果填回输入框供你继续修改")
        .motion(Motion.fade, value: store.isEnhancingPrompt)
    }
}

/// 发送 / 停止按钮：只观察草稿与生成状态，保证输入时按钮随内容即时可用。
struct ComposerSendButton: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var draft: ComposerDraft
    let focus: FocusState<Bool>.Binding

    private var canSendDraft: Bool {
        guard let session = store.currentSession, !session.isArchived, !store.isGenerating else { return false }
        return !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Group {
            if store.isGenerating {
                Button {
                    store.stopGenerating()
                } label: {
                    Image(systemName: "stop.fill")
                }
                .lmCircleButton(.stop, diameter: 32)
                .keyboardShortcut(".", modifiers: .command)
                .help("停止生成并保留已生成内容 (⌘.)")
            } else {
                Button {
                    Motion.animate(Motion.bouncy) { store.sendCurrentDraft() }
                    focus.wrappedValue = true
                } label: {
                    Image(systemName: "arrow.up")
                }
                .lmCircleButton(.primary, diameter: 32)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSendDraft)
                .help(canSendDraft ? "发送并请求模型回复 (⌘↵)" : "输入内容后可发送 (⌘↵)")
            }
        }
        .motion(Motion.snappy, value: store.isGenerating)
    }
}

/// 无感状态提示：悬浮在内容顶部，不占据布局高度、不推动对话区；由 Store 队列负责去重、排队与自动淡出。
struct StatusToastView: View {
    let toast: StatusToastItem
    let onClose: () -> Void

    private var tint: Color {
        switch toast.kind {
        case .failure: return .orange
        case .success: return Brand.accent
        case .progress, .info: return Brand.accent
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if toast.kind == .progress {
                LamplitBreathingGlyph(icon: toast.kind.icon, tint: tint, size: 11.5)
            } else {
                Image(systemName: toast.kind.icon)
                    .font(.caption)
                    .foregroundStyle(tint)
            }
            Text(toast.text)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.86))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("关闭提示")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor).opacity(0.42), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.08), radius: 7, y: 2)
        .frame(maxWidth: 460)
        .accessibilityElement(children: .combine)
    }
}
