import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MainContentView: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let openImagePreview: (GalleryPreviewItem) -> Void
    @State private var showGalleryStylePopover = false
    @Namespace private var mainTabNamespace
    @State private var hoveredTab: MainContentTab?
    @StateObject private var readingViewport = ReadingViewportModel()
    @State private var messageHoverController = MessageHoverController()
    @State private var hoveredMessage: MessageHoverState?
    @State private var editingMessage: ChatMessage?
    @State private var openedCardPage: CardFrontendPage?
    @State private var showAuthorNoteSheet = false
    @State private var authorNoteDraft = ""

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Group {
                if store.mainTab == .chat {
                    VStack(spacing: 0) {
                        chatPane
                        StatusHUDView()
                        ComposerFooter()
                    }
                } else {
                    galleryPane
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            .overlay(alignment: .top) {
                ZStack {
                    if let toast = store.statusToast {
                        StatusToastView(toast: toast) {
                            store.dismissCurrentStatusToast()
                        }
                        .padding(.top, 10)
                        .padding(.horizontal, 20)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .zIndex(20)
                    }
                }
                .animation(reduceMotion ? nil : Motion.fade, value: store.statusToast?.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .background(LamplitAmbientBackground())
        .sheet(isPresented: $store.showProseRefineSheet) {
            ProseRefineSheet()
                .environmentObject(store)
        }
        .sheet(item: $editingMessage) { msg in
            MessageEditSheet(message: msg)
                .environmentObject(store)
        }
        .sheet(item: $openedCardPage) { page in
            CardFrontendPageSheet(page: page)
                .environmentObject(store)
                .environmentObject(store.composerDraft)
        }
        .sheet(isPresented: $showAuthorNoteSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text("本局作者注")
                    .font(.headline)
                Text("仅覆盖当前会话的作者注；留空则沿用当前预设的作者注。插入深度与角色在提示词设置中调整。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $authorNoteDraft)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minWidth: 440, minHeight: 150)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1))
                HStack(spacing: 8) {
                    Button("恢复使用预设") {
                        store.setSessionAuthorNote("")
                        showAuthorNoteSheet = false
                    }
                    .lmButton(.ghost, size: .small)
                    Spacer()
                    Button("取消") { showAuthorNoteSheet = false }
                        .lmButton(.secondary, size: .small)
                    Button("保存") {
                        store.setSessionAuthorNote(authorNoteDraft)
                        showAuthorNoteSheet = false
                    }
                    .lmButton(.primary, size: .small)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 500)
        }
        .onChange(of: store.selectedSessionKey) { _, _ in
            hoveredMessage = nil
        }
    }

    // DSH 式下划线双页签：对话 / 画廊；右侧保留当前人物卡入口
    private var tabBar: some View {
        HStack(spacing: 8) {
            ForEach(MainContentTab.allCases, id: \.self) { tab in
                let selected = store.mainTab == tab
                let hovered = hoveredTab == tab
                Button {
                    store.mainTab = tab
                } label: {
                    VStack(spacing: 5) {
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : (hovered ? Color.primary.opacity(0.82) : Color.secondary))
                        ZStack {
                            if selected {
                                LamplitTabUnderline()
                            }
                        }
                        .frame(height: 2.5)
                    }
                    .frame(width: 64)
                    .padding(.top, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(hovered && !selected ? 0.05 : 0))
                    )
                }
                .buttonStyle(LamplitPressableStyle())
                .onHover { inside in
                    hoveredTab = inside ? tab : (hoveredTab == tab ? nil : hoveredTab)
                }
                .animation(reduceMotion ? nil : Motion.hover, value: hovered)
            }
            Spacer()
            Menu {
                Button {
                    store.generateWithSTContext(regenerate: false)
                } label: {
                    Label("生成下一楼（完整可见历史）", systemImage: "arrow.forward.circle.fill")
                }
                .disabled(store.isGenerating || store.currentSession == nil || store.currentSession?.isArchived == true)
                Button {
                    store.generateWithSTContext(regenerate: true)
                } label: {
                    Label("重生成最后一楼（完整可见历史）", systemImage: "arrow.clockwise.circle.fill")
                }
                .disabled(store.isGenerating || store.currentSession == nil || store.currentSession?.isArchived == true)
                Divider()
                Button("本局作者注…") {
                    authorNoteDraft = store.currentSession?.authorNoteOverride ?? ""
                    showAuthorNoteSheet = true
                }
                .disabled(store.currentSession == nil || store.currentSession?.isArchived == true)
                Divider()
                Button("预览 STcontext 提示词") { store.refreshSTContextPreview() }
                Button("打开 STcontext 工具面板") { store.openToolPanel("stcontext") }
                Button("STcontext 引擎设置…") {
                    store.settingsTab = "stcontext"
                    openNativeSettingsWindow()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "text.append").font(.system(size: 10.5, weight: .semibold))
                    Text("STcontext").font(.system(size: 11, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .semibold))
                }
                .foregroundStyle(store.stContextConfig.enabled ? Brand.accent : .secondary)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: true, vertical: false)
            .help("STcontext 独立预设引擎：独立预设库、可选独立模型、完整可见历史生成/重生成")
        }
        .padding(.horizontal, 16)
        .padding(.top, 5)
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private var chatPane: some View {
        let msgs = store.messagesForCurrent()
        if msgs.isEmpty && !store.isGenerating {
            VStack(spacing: 12) {
                Spacer()
                BrandMark(size: 54)
                    .padding(.bottom, 2)
                Text("开始你们的故事")
                    .font(.headline)
                if let group = store.currentGroup {
                    Text("在下方输入第一句话，开始和群聊「\(group.name)」的对话。可用 @成员名 点名。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else if let card = store.currentCharacter {
                    Text("在下方输入第一句话，开始和 \(card.name) 的对话。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                HStack(spacing: 10) {
                    if let card = store.currentCharacter,
                       !card.allGreetings.isEmpty,
                       store.currentSession?.isArchived != true {
                        Button {
                            _ = store.startWithGreeting(nil, for: card)
                        } label: {
                            Label("载入默认开场白", systemImage: "sparkles")
                        }
                        .lmButton(.primary, size: .regular)
                        .help("把人物卡的第一条可用开场白写入当前会话（没有会话时会自动新建），然后就可以开始对话")
                    }
                    if let card = store.currentCharacter {
                        Button("查看人物卡详情") {
                            store.openCardDetail(card)
                        }
                        .lmButton(.secondary, size: .regular)
                    }
                }
                Spacer()
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LamplitAmbientBackground())
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
            .motion(Motion.gentle, value: msgs.isEmpty)
        } else {
            NativeReadingView(
                character: store.currentCharacter,
                groupName: store.currentGroup?.name,
                pendingSpeakerName: store.pendingSpeakerName,
                displayRules: store.resolvedRegexRules(for: store.currentSession),
                personaName: store.resolvedPersonaName(for: store.currentSession),
                messages: msgs,
                sessionKey: store.selectedSessionKey ?? "",
                fontSize: store.fontSize,
                useSerifFont: store.useSerifFont,
                accentColor: NSColor.controlAccentColor,
                dialogueHighlight: store.dialogueHighlight,
                dialogueHighlightColor: DialogueHighlightPalette.nsColor(for: store.dialogueHighlightStyle),
                isGenerating: store.isGenerating,
                streamingText: store.streamingText,
                streamingReasoning: store.streamingReasoning,
                isStreaming: store.promptSummary?.streamed ?? store.streamEnabled,
                viewport: readingViewport,
                hoverController: messageHoverController,
                onMessageHover: { state in
                    hoveredMessage = state
                },
                onOpenCardPage: { page in
                    openedCardPage = page
                }
            )
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    messageHoverController.updatePointer(at: location)
                case .ended:
                    messageHoverController.pointerExited()
                }
            }
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [Color(nsColor: .textBackgroundColor).opacity(0), Color(nsColor: .textBackgroundColor).opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 22)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                if let hover = hoveredMessage {
                    MessageHoverBar(hover: hover) { msg in
                        messageHoverController.setBarHovered(false)
                        hoveredMessage = nil
                        editingMessage = msg
                    }
                    .padding(.trailing, 16)
                    .offset(y: max(4, hover.anchorY))
                    .transition(.opacity)
                    .onHover { inside in
                        messageHoverController.setBarHovered(inside)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !readingViewport.isAtBottom {
                    Button {
                        readingViewport.scrollToBottom()
                    } label: {
                        Label("回到最新", systemImage: "arrow.down")
                    }
                    .lmButton(.secondary, size: .small)
                    .help("回到底部并恢复自动跟随新消息")
                    .padding(.trailing, 18)
                    .padding(.bottom, 18)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(reduceMotion ? nil : Motion.fade, value: hoveredMessage?.id)
            .animation(reduceMotion ? nil : Motion.gentle, value: readingViewport.isAtBottom)
            .transition(.opacity)
            .motion(Motion.gentle, value: msgs.isEmpty)
        }
    }

    // MARK: - AI 绘画画廊（仅聚合当前会话由 API 生成的配图，最新在前）

    private var galleryItems: [GalleryItem] {
        guard let session = store.currentSession else { return [] }
        var items: [GalleryItem] = []
        for msg in session.messages.reversed() {
            guard !msg.imageURLs.isEmpty else { continue }
            let isGenerated = msg.imageMeta != nil || msg.excludeFromContext || !msg.imageRefs.isEmpty
            guard isGenerated else { continue }
            let meta = msg.imageMeta
            let caption = (meta?.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                ? (msg.content.replacingOccurrences(of: "🎨", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "AI 配图"
                    : msg.content.replacingOccurrences(of: "🎨", with: "").trimmingCharacters(in: .whitespacesAndNewlines))
                : (meta?.caption ?? "AI 配图")
            let model = meta?.model ?? ""
            let size = meta?.size ?? ""
            let subtitleParts = [model, size].filter { !$0.isEmpty }
            let subtitle = subtitleParts.isEmpty ? "API 绘画" : subtitleParts.joined(separator: " · ")
            let prompt = meta?.prompt ?? ""
            for url in msg.imageURLs {
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                items.append(GalleryItem(
                    id: "\(msg.id)-\(url.lastPathComponent)",
                    messageId: msg.id,
                    title: caption,
                    subtitle: subtitle,
                    url: url,
                    prompt: prompt,
                    model: model,
                    size: size
                ))
            }
        }
        return items
    }

    private var galleryPane: some View {
        let items = galleryItems
        return VStack(spacing: 0) {
            galleryControls
            Divider()
            if items.isEmpty {
                VStack(spacing: 10) {
                    BrandMark(size: 46)
                        .padding(.bottom, 2)
                    Text("还没有 AI 配图")
                        .font(.headline)
                    Text("在对话中聊到想定格的画面后，点击上方「生成配图」。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("\(Brand.chineseName) 会调用所选生图模型为当前会话作画，并保存到本地 media 目录。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(LamplitAmbientBackground())
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 16)], spacing: 16) {
                        ForEach(items) { item in
                            GalleryTile(item: item, store: store, openPreview: openImagePreview)
                        }
                    }
                    .padding(20)
                }
                .background(LamplitAmbientBackground())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .motion(Motion.gentle, value: items.count)
    }

    private var galleryControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "paintbrush.pointed")
                    .foregroundStyle(.secondary)
                Text("AI 绘画")
                    .font(.system(size: 13, weight: .semibold))
                if let card = store.currentCharacter {
                    Text("为「\(card.name)」的当前会话生成配图")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    Motion.animate(Motion.snappy) { showGalleryStylePopover.toggle() }
                } label: {
                    Label(showGalleryStylePopover ? "收起画风与反向词" : "画风与反向词", systemImage: "slider.horizontal.3")
                        .font(.caption)
                }
                .lmButton(showGalleryStylePopover ? .soft : .ghost, size: .small)
                .help("展开设置全局画风提示词与反向词")
            }

            HStack(spacing: 10) {
                Text("生图模型")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if store.galleryModelChoices.isEmpty {
                    Text("没有可用模型，请先在设置 → 模型与 API 添加")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("生图模型", selection: Binding(
                        get: { store.galleryModel },
                        set: { store.selectGalleryModel($0) }
                    )) {
                        ForEach(store.galleryModelChoices, id: \.provider.id) { group in
                            Section(group.provider.name) {
                                ForEach(group.models, id: \.self) { m in
                                    Text(GalleryEngine.isImageModel(m) ? "\(m)  · 生图" : m).tag(m)
                                }
                            }
                        }
                        if !store.galleryModel.isEmpty && !store.models.contains(store.galleryModel) {
                            Text("\(store.galleryModel)（已不在模型列表）").tag(store.galleryModel)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(minWidth: 180, maxWidth: 250, alignment: .leading)
                }

                Text("尺寸")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("尺寸", selection: $store.gallerySize) {
                    ForEach(GalleryEngine.sizes, id: \.self) { size in
                        Text(size == "auto" ? "自动" : size).tag(size)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 110, alignment: .leading)

                Text("画质")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("画质", selection: $store.galleryQuality) {
                    ForEach(GalleryEngine.qualities, id: \.self) { q in
                        Text(q).tag(q)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 90, alignment: .leading)

                Spacer(minLength: 0)

                Toggle("每轮自动配图", isOn: $store.galleryAutoIllustrate)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help("每次角色回复完成后，自动使用所选生图模型为这一段剧情生成一张配图")
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField("", text: $store.galleryPrompt, prompt: Text("画面提示词（可留空：自动取当前会话最新剧情，交由聊天模型规划画面）"), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                    .font(.callout)

                Button {
                    store.startGalleryGeneration()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: store.isGeneratingImage ? "text.badge.plus" : "sparkles")
                        Text(store.isGeneratingImage ? "加入队列" : "生成配图")
                    }
                    .frame(minWidth: 84)
                }
                .lmButton(.primary, size: .regular)
                .disabled(store.galleryModelChoices.isEmpty || store.currentSession == nil || store.currentSession?.isArchived == true)
                .help(store.isGeneratingImage ? "当前有配图正在绘制，点击后将按顺序排队执行" : "调用所选模型 /images/generations 生成一张配图并保存到当前会话")

                if store.isGeneratingImage {
                    Button {
                        store.cancelGalleryGeneration()
                    } label: {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("停止绘制")
                        }
                        .frame(minWidth: 84)
                    }
                    .lmButton(.secondary, size: .regular)
                    .accessibilityLabel("停止绘制")
                    .help("取消正在进行的配图请求，可稍后重新生成")
                }
            }

            if !store.galleryJobs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("配图队列：\(store.galleryPendingCount) 项等待" + (store.galleryRunningJob != nil ? " · 1 项绘制中" : ""))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("清理已完成") { store.clearFinishedGalleryJobs() }
                            .buttonStyle(.plain)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(store.galleryJobs.prefix(5))) { job in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(job.status == .running ? Color.accentColor : (job.status == .failed ? Color.orange : Color.secondary.opacity(0.5)))
                                .frame(width: 6, height: 6)
                            Text(job.status.label)
                                .font(.caption2)
                                .foregroundStyle(job.status == .failed ? .orange : .secondary)
                                .frame(width: 44, alignment: .leading)
                            Text(job.displayPrompt)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let err = job.error, !err.isEmpty {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if job.status == .failed || job.status == .cancelled {
                                Button("重试") { store.retryGalleryJob(job.id) }
                                    .buttonStyle(.plain)
                                    .font(.caption2)
                                    .foregroundStyle(Color.accentColor)
                            }
                            if job.status != .running {
                                Button {
                                    store.removeGalleryJob(job.id)
                                } label: {
                                    Image(systemName: "xmark")
                                }
                                .buttonStyle(.plain)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.03)))
            }

            if showGalleryStylePopover {
                GalleryStyleSection()
                    .environmentObject(store)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .top)),
                        removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .top))
                    ))
            }

            if let err = store.galleryError, !err.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button {
                        store.galleryError = nil
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .lmCircleButton(.neutral, diameter: 22)
                }
            } else if let notice = store.galleryNotice, !notice.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: store.isGeneratingImage ? "hourglass" : "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(LamplitAmbientBackground())
        .motion(Motion.snappy, value: showGalleryStylePopover)
    }
}
