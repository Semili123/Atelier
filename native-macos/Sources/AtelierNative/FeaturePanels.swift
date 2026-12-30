import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 共用小组件

private struct FeatureSectionCard<Content: View>: View {
    let title: String
    let systemImage: String
    let content: Content

    init(title: String, systemImage: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage).font(.subheadline.weight(.semibold))
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - A1 剧本模式面板

struct ScriptModePanel: View {
    @EnvironmentObject var store: Store
    @State private var pasteText: String = ""
    @State private var pasteTitle: String = ""
    @State private var sliceMode: String = "auto"
    @State private var showPasteImporter: Bool = false

    private var activeBinding: ScriptSessionState? { store.currentSession?.scriptState }
    private var boundBook: ScriptBook? {
        guard let st = activeBinding else { return nil }
        return store.scriptBook(for: st.scriptId)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                FeatureSectionCard(title: "当前会话剧本模式", systemImage: "book.closed") {
                    if let st = activeBinding, let book = boundBook {
                        HStack {
                            Text("《\(book.name)》").font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(min(st.currentBeatIndex + 1, book.beats.count)) / \(book.beats.count) 片段")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        ProgressView(value: Double(st.currentBeatIndex + 1) / Double(max(1, book.beats.count)))

                        if book.beats.indices.contains(st.currentBeatIndex) {
                            let beat = book.beats[st.currentBeatIndex]
                            VStack(alignment: .leading, spacing: 4) {
                                Text("当前片段：\(beat.title)").font(.caption.weight(.semibold))
                                Text("关键事件：\(beat.keyEvent)").font(.caption).foregroundStyle(.secondary)
                                Text(String(beat.content.prefix(320)) + (beat.content.count > 320 ? "…" : ""))
                                    .font(.caption2).foregroundStyle(.secondary)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }

                        HStack(spacing: 6) {
                            Button("上一段") { store.stepScriptBeat(-1) }
                                .buttonStyle(.bordered).controlSize(.small)
                                .disabled(st.currentBeatIndex <= 0)
                            Button("下一段") { store.stepScriptBeat(1) }
                                .buttonStyle(.bordered).controlSize(.small)
                                .disabled(st.currentBeatIndex >= book.beats.count - 1)
                            Spacer()
                            Button("解绑剧本", role: .destructive) { store.bindScriptToCurrentSession(nil) }
                                .buttonStyle(.borderless).font(.caption)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("严格按剧本推进（自动纠偏拉回主线）", isOn: Binding(
                                get: { st.strictMode },
                                set: { v in guard let key = store.currentSession?.key else { return }; store.updateScriptState(for: key) { $0.strictMode = v } }
                            ))
                            Toggle("防剧透约束（禁止提前写出后续未发生剧情）", isOn: Binding(
                                get: { st.antiSpoiler },
                                set: { v in guard let key = store.currentSession?.key else { return }; store.updateScriptState(for: key) { $0.antiSpoiler = v } }
                            ))
                            Toggle("回复后自动核对进度并推进片段", isOn: Binding(
                                get: { st.autoAdvance },
                                set: { v in guard let key = store.currentSession?.key else { return }; store.updateScriptState(for: key) { $0.autoAdvance = v } }
                            ))
                        }
                        .font(.caption)
                        .toggleStyle(.checkbox)

                        Divider()
                        HStack {
                            Text("偏离判定：").font(.caption.weight(.medium))
                            Text(st.deviationStatus == "onTrack" ? "贴合剧本" : (st.deviationStatus == "mild" ? "轻微偏离" : "明显偏离"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(st.deviationStatus == "onTrack" ? .green : (st.deviationStatus == "mild" ? .orange : .red))
                            Spacer()
                        }
                        if !st.lastDeviationNote.isEmpty {
                            Text(st.lastDeviationNote).font(.caption2).foregroundStyle(.secondary)
                        }
                        if !st.lastAdvanceReason.isEmpty {
                            Text(st.lastAdvanceReason).font(.caption2).foregroundStyle(.secondary)
                        }

                        Text("跳转片段：").font(.caption2).foregroundStyle(.secondary)
                        Picker("跳转片段", selection: Binding(
                            get: { st.currentBeatIndex },
                            set: { store.jumpScriptBeat(to: $0) }
                        )) {
                            ForEach(book.beats) { b in
                                Text("\(b.index + 1). \(b.title)").tag(b.index)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    } else if let st = activeBinding, boundBook == nil {
                        Text("绑定的剧本（\(st.scriptTitle)）已从剧本库删除。请重新绑定或解绑。")
                            .font(.caption).foregroundStyle(.orange)
                        Button("解绑失效剧本") { store.bindScriptToCurrentSession(nil) }
                            .buttonStyle(.bordered).controlSize(.small)
                    } else {
                        Text("当前会话尚未开启剧本模式。从下方剧本库选择一个剧本点击「绑定本局」，即可每轮注入当前片段、关键事件与防剧透约束，并进行偏离判定。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                FeatureSectionCard(title: "导入与剧本库", systemImage: "tray.and.arrow.down") {
                    HStack(spacing: 8) {
                        Button {
                            store.chooseScriptFile()
                        } label: {
                            Label("选择 .txt / .md 文件", systemImage: "doc.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        Button("粘贴文本导入") { showPasteImporter.toggle() }
                            .buttonStyle(.bordered)
                        Spacer()
                    }

                    if showPasteImporter {
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("剧本名称", text: $pasteTitle).textFieldStyle(.roundedBorder)
                            TextEditor(text: $pasteText)
                                .font(.caption)
                                .frame(minHeight: 110)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                            HStack {
                                Picker("切片方式", selection: $sliceMode) {
                                    Text("自动识别章节").tag("auto")
                                    Text("按章节标题切").tag("chapter")
                                    Text("按篇幅切分").tag("size")
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(width: 160)
                                Spacer()
                                Button("导入切片") {
                                    let title = pasteTitle.isEmpty ? "粘贴剧本" : pasteTitle
                                    if let b = store.importScriptFromText(title: title, rawText: pasteText, mode: sliceMode) {
                                        pasteText = ""
                                        pasteTitle = ""
                                        showPasteImporter = false
                                        _ = b
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(pasteText.trimmingCharacters(in: .whitespacesAndNewlines).count < 80)
                            }
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if store.scriptLibrary.isEmpty {
                        Text("剧本库为空。支持整本小说导入，自动按「第X章 / Chapter / Markdown 标题」切片；无章节标题时按段落篇幅切片。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(store.scriptLibrary) { book in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("《\(book.name)》").font(.caption.weight(.semibold))
                                    Text("\(book.beats.count) 个片段 · \(book.totalChars) 字 · \(book.sliceMode == "chapter" ? "章节切片" : "篇幅切片")")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if activeBinding?.scriptId == book.id {
                                    Text("当前已绑定").font(.caption2).foregroundStyle(.green)
                                } else {
                                    Button("绑定本局") { store.bindScriptToCurrentSession(book.id) }
                                        .buttonStyle(.bordered).controlSize(.small)
                                }
                                Button(role: .destructive) {
                                    store.deleteScriptBook(book.id)
                                } label: {
                                    Image(systemName: "trash").font(.caption2)
                                }
                                .buttonStyle(.borderless)
                            }
                            HStack {
                                Button {
                                    store.refineScriptKeyEvents(scriptId: book.id)
                                } label: {
                                    if store.isScriptRefining && activeBinding?.scriptId == book.id {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Label("AI 整理关键事件", systemImage: "sparkles")
                                    }
                                }
                                .buttonStyle(.borderless).font(.caption2)
                                .disabled(store.isScriptRefining)
                                Spacer()
                            }
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                }

                FeatureSectionCard(title: "剧本模式如何工作", systemImage: "info.circle") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("• 正文提示词：每轮注入当前片段切片、关键事件锚点、后续未发生边界防剧透硬约束，以及偏离修正提示。")
                        Text("• 候选提示词：生成候选项时额外要求至少一条候选推进当前片段关键事件，且不得跳到后续片段剧透。")
                        Text("• 偏离与进度：回复后本地核对关键词命中率（零额外 API 成本），判定贴合/轻微偏离/明显偏离；命中大量后续线索时自动推进片段。")
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(12)
        }
    }
}

// MARK: - A2 剧情罗盘面板

struct StoryCompassPanel: View {
    @EnvironmentObject var store: Store
    @State private var title: String = ""
    @State private var detail: String = ""
    @State private var horizon: String = "near"
    @State private var kind: String = "open"
    @State private var plannedBeats: Int = 6

    private var compass: CompassState { store.currentSession?.compassState ?? CompassState() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                FeatureSectionCard(title: "本局剧情罗盘", systemImage: "safari") {
                    if store.currentSession == nil {
                        Text("请先打开一个会话以查看与编辑剧情罗盘。").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Toggle("每轮回复后自动进行本地节拍核对（零 API 成本）", isOn: Binding(
                            get: { compass.autoAudit },
                            set: { v in store.updateCompassState { $0.autoAudit = v } }
                        ))
                        .font(.caption).toggleStyle(.checkbox)
                        Toggle("在候选项上显示罗盘联动角标", isOn: Binding(
                            get: { compass.showCandidateBadges },
                            set: { v in store.updateCompassState { $0.showCandidateBadges = v } }
                        ))
                        .font(.caption).toggleStyle(.checkbox)

                        HStack(spacing: 6) {
                            Button("生成路线方向候选") {
                                let items = store.compassDirectionCandidates().map { kind, title, text in
                                    var c = StructuredCandidate(kind: kind, title: title, text: text)
                                    let (rid, badge) = StoryCompassEngine.badge(for: c.text + " " + c.title, kind: c.kind, in: compass)
                                    c.badge = badge; c.routeId = rid
                                    return c
                                }
                                if let key = store.currentSession?.key, !items.isEmpty {
                                    store.publishStructuredCandidates(items, sessionKey: key)
                                    store.statusBanner = "已按罗盘路线生成 \(items.count) 条方向候选。"
                                }
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                            Button("AI 后台核对节拍") { store.enqueueCompassModelAudit(manual: true) }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                        if !compass.lastAuditSummary.isEmpty {
                            Text(compass.lastAuditSummary).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }

                FeatureSectionCard(title: "新增路线目标（近 / 中 / 远期）", systemImage: "plus.circle") {
                    TextField("路线标题（如：查明灯塔熄灭的真相）", text: $title).textFieldStyle(.roundedBorder).font(.caption)
                    TextField("路线详情 / 阶段目标（可选）", text: $detail).textFieldStyle(.roundedBorder).font(.caption)
                    HStack(spacing: 8) {
                        Picker("周期", selection: $horizon) {
                            Text("近期").tag("near")
                            Text("中期").tag("mid")
                            Text("远期").tag("far")
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 75)
                        Picker("类型", selection: $kind) {
                            Text("明线").tag("open")
                            Text("暗线盲盒").tag("hidden")
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 95)
                        HStack(spacing: 2) {
                            Text("节拍").font(.caption2).foregroundStyle(.secondary)
                            Stepper("\(plannedBeats)", value: $plannedBeats, in: 2...30)
                                .font(.caption2).frame(width: 85)
                        }
                        Spacer()
                    }
                    Button {
                        store.addCompassRoute(title: title, detail: detail, horizon: horizon, kind: kind, plannedBeats: plannedBeats)
                        title = ""
                        detail = ""
                    } label: {
                        Label("添加路线", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.currentSession == nil)

                    Button("导入旧版 JS 剧情罗盘路线") {
                        store.importLegacyCompassIntoCurrentSession()
                    }
                    .buttonStyle(.borderless).font(.caption2)
                    .disabled(store.currentSession == nil)
                }

                if !compass.routes.isEmpty {
                    FeatureSectionCard(title: "路线清单（\(compass.routes.filter { $0.status == "active" }.count) 条进行中）", systemImage: "map") {
                        ForEach(compass.routes) { route in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Text(route.horizonLabel)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color.blue.opacity(0.14), in: Capsule())
                                    Text(route.kind == "hidden" && route.status == "active" ? "暗线盲盒" : (route.kind == "hidden" ? "暗线·已揭晓" : "明线"))
                                        .font(.caption2)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background((route.kind == "hidden" && route.status == "active" ? Color.orange : Color.green).opacity(0.15), in: Capsule())
                                    Text(route.title).font(.caption.weight(.semibold)).lineLimit(2)
                                    Spacer()
                                    Text("\(route.progress)%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                ProgressView(value: Double(route.progress) / 100.0).controlSize(.small)
                                if route.status != "active" {
                                    Text(route.status == "done" ? "已收束" : "已归档").font(.caption2).foregroundStyle(.secondary)
                                } else if route.kind != "hidden" && !route.detail.isEmpty {
                                    Text(route.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(3)
                                } else if route.kind == "hidden" {
                                    Text("未揭晓前只给模型模糊伏笔提示，不注入具体内容。").font(.caption2).foregroundStyle(.secondary)
                                }
                                HStack(spacing: 8) {
                                    Text("节拍 \(route.completedBeats)/约 \(route.plannedBeats)").font(.caption2).foregroundStyle(.secondary)
                                    Spacer()
                                    if route.kind == "hidden" {
                                        Button("揭晓为明线") { store.revealCompassRoute(route.id) }
                                            .buttonStyle(.borderless).font(.caption2)
                                    }
                                    Button("分叉试玩") { store.startCompassTrialBranch(routeId: route.id) }
                                        .buttonStyle(.borderless).font(.caption2.weight(.semibold))
                                        .help("复制当前会话为分支并重点探索这条路线")
                                    Button("删除", role: .destructive) { store.removeCompassRoute(route.id) }
                                        .buttonStyle(.borderless).font(.caption2)
                                }
                            }
                            .padding(8)
                            .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - A4 精修与带意见重写页（Sheet）

struct ProseRefineSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedMessageId: String = ""
    @State private var mode: String = "patch"
    @State private var opinion: String = ""
    @State private var viewMode: String = "diff" // diff / sideBySide

    private let quickOpinions = [
        "加强氛围细节与感官描写", "节奏再紧凑一些，删掉铺垫套话", "让角色语气更符合人设",
        "增加对话张力与潜台词", "情绪更克制，避免俗套形容词", "保留剧情走向，只润色文字"
    ]

    private var assistantMessages: [(id: String, label: String)] {
        guard let session = store.currentSession else { return [] }
        return session.messages.enumerated().compactMap { idx, m in
            guard m.role == "assistant", !m.excludeFromContext else { return nil }
            let clean = MessageTextSanitizer.displayText(m.content).replacingOccurrences(of: "\n", with: " ")
            return (m.id, "#\(idx + 1) \(String(clean.prefix(42)))…")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("精修与带意见重写", systemImage: "slider.horizontal.3")
                    .font(.headline)
                Spacer()
                if store.lastProseRefineUndo != nil {
                    Button {
                        _ = store.undoProseRefine()
                    } label: {
                        Label("撤销上次应用", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)
                }
                Button("完成") {
                    store.cancelProseRefine()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            if let session = store.currentSession {
                HStack(spacing: 10) {
                    Text("目标正文：").font(.caption)
                    Picker("目标正文", selection: $selectedMessageId) {
                        ForEach(assistantMessages, id: \.id) { item in
                            Text(item.label).tag(item.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    Spacer()
                    Picker("模式", selection: $mode) {
                        Text("锚点精修（只改指定处）").tag("patch")
                        Text("带意见重写（整段重写）").tag("rewrite")
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 185)
                    .disabled(store.proseRefinePreview?.status == "running")
                }

                TextEditor(text: $opinion)
                    .font(.body)
                    .frame(minHeight: 62, maxHeight: 96)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.3)))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(quickOpinions, id: \.self) { chip in
                            Button(chip) { opinion = chip }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        store.startProseRefine(messageId: selectedMessageId, opinion: opinion, mode: mode)
                    } label: {
                        Label("生成前后对比预览", systemImage: "doc.text.magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(opinion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedMessageId.isEmpty || store.proseRefinePreview?.status == "running")

                    Button {
                        // 直接走流式生成写入多版本（会立即应用到消息，可用原有左右版本箭头切换）
                        let opinionText = opinion.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !opinionText.isEmpty, !selectedMessageId.isEmpty else { return }
                        let extra = ProseRefineEngine.rewriteExtraInstruction(opinion: opinionText)
                        if let session = store.currentSession, let idx = session.messages.firstIndex(where: { $0.id == selectedMessageId }) {
                            if store.isLastMessageAssistant && session.messages.last?.id == selectedMessageId {
                                store.regenerateLast(extraInstruction: extra)
                            } else {
                                store.regenerateAssistantMessage(at: idx, extraInstruction: extra)
                            }
                            dismiss()
                        }
                    } label: {
                        Label("直接流式重写为多版本", systemImage: "play.fill")
                    }
                    .buttonStyle(.bordered)
                    .disabled(opinion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedMessageId.isEmpty || store.isGenerating || session.isArchived)

                    Spacer()
                }
            } else {
                Text("请先选择一个会话。").foregroundStyle(.secondary)
            }

            Divider()

            if let preview = store.proseRefinePreview {
                previewSection(preview)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "text.badge.checkmark").font(.largeTitle).foregroundStyle(.secondary)
                    Text("输入修改意见后点击「生成前后对比预览」。精修只会替换能唯一定位的原文锚点，重写会生成整段新版本；确认无误后再应用，应用后可一键撤销。")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18)
        .frame(minWidth: 780, maxWidth: .infinity, minHeight: 560, maxHeight: .infinity)
        .onAppear {
            if selectedMessageId.isEmpty {
                selectedMessageId = store.currentSession?.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })?.id ?? ""
            }
            // 若已有同消息正在运行的预览则沿用，否则避免旧预览串台
            if let p = store.proseRefinePreview, p.sessionKey != store.currentSession?.key {
                store.proseRefinePreview = nil
            }
        }
    }

    @ViewBuilder
    private func previewSection(_ preview: ProseRefinePreviewState) -> some View {
        if preview.status == "running" {
            VStack(spacing: 12) {
                ProgressView("正在后台生成精修方案，请稍候…")
                Button("取消任务") { store.cancelProseRefine() }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if preview.status == "failed" {
            VStack(alignment: .leading, spacing: 10) {
                Label("未能生成可应用的精修结果", systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
                Text(preview.errorMessage).font(.caption).foregroundStyle(.secondary)
                if !preview.skippedPatches.isEmpty {
                    Text("跳过原因：").font(.caption.weight(.semibold))
                    ForEach(Array(preview.skippedPatches.enumerated()), id: \.offset) { _, item in
                        Text("• \(item.anchor.prefix(24))…：\(item.reason)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(preview.status == "applied" ? "已应用为新版本" : "待确认预览")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(preview.status == "applied" ? .green : .blue)
                    if let v = preview.verification {
                        Text("原文保留率 \(Int((v.preservationRatio * 100).rounded()))% · 应用 \(v.appliedCount) 处 / 跳过 \(v.skippedCount) 处 · \(v.originalChars) → \(v.refinedChars) 字")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("对比视图", selection: $viewMode) {
                        Text("行内差异").tag("diff")
                        Text("左右并排").tag("sideBySide")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 170)

                    if preview.status != "applied" {
                        Button("放弃") { store.proseRefinePreview = nil }
                            .buttonStyle(.bordered).controlSize(.small)
                        Button("应用为新版本") {
                            _ = store.applyProseRefinePreview()
                        }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                    }
                }

                if let v = preview.verification, !v.notes.isEmpty {
                    ForEach(v.notes, id: \.self) { note in
                        Text("• \(note)").font(.caption2).foregroundStyle(.secondary)
                    }
                }

                if viewMode == "diff" {
                    ScrollView {
                        diffRichText(preview.segments)
                            .font(.body)
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading) {
                            Text("修改前原文").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ScrollView { Text(preview.originalText).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading).padding(8) }
                                .background(Color.red.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        }
                        VStack(alignment: .leading) {
                            Text("修改后精修").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ScrollView { Text(preview.refinedText).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading).padding(8) }
                                .background(Color.green.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if !preview.appliedPatches.isEmpty || !preview.skippedPatches.isEmpty {
                    DisclosureGroup("查看补丁明细（已应用 \(preview.appliedPatches.count) / 跳过 \(preview.skippedPatches.count)）") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(preview.appliedPatches.enumerated()), id: \.offset) { _, p in
                                Text("✓ \(p.anchor.prefix(28))… → \(p.replacement.prefix(28))…\(p.reason.isEmpty ? "" : "（\(p.reason)）")")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            ForEach(Array(preview.skippedPatches.enumerated()), id: \.offset) { _, p in
                                Text("✗ \(p.anchor.prefix(28))…：\(p.reason)")
                                    .font(.caption2).foregroundStyle(.orange)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption)
                }
            }
        }
    }

    private func diffRichText(_ segments: [ProseDiffSegment]) -> Text {
        var result = Text("")
        for seg in segments {
            switch seg.kind {
            case "insert":
                result = result + Text(seg.text).foregroundColor(.green).fontWeight(.medium).underline()
            case "delete":
                result = result + Text(seg.text).foregroundColor(.red).strikethrough()
            default:
                result = result + Text(seg.text).foregroundColor(.primary)
            }
        }
        return result
    }
}

// MARK: - A8 造卡与卡转 MVU 面板

struct CardFoundryPanel: View {
    @EnvironmentObject var store: Store
    @State private var tab: String = "forge"
    @State private var sourceText: String = ""
    @State private var ideaHint: String = ""
    @State private var styleText: String = ""
    @State private var avoidSpoilers: Bool = true
    @State private var sourceName: String = ""

    var body: some View {
        VStack(spacing: 0) {
            Picker("工作台模式", selection: $tab) {
                Text("小说/想法造卡").tag("forge")
                Text("卡转 MVU 版").tag("mvu")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)

            if tab == "forge" { forgeTab } else { mvuTab }
        }
    }

    private var forgeTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                FeatureSectionCard(title: "1. 导入小说片段或填写创意想法", systemImage: "text.book.closed") {
                    HStack {
                        Button("从 .txt 文件导入片段") {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .plainText]
                            panel.allowsMultipleSelection = false
                            if panel.runModal() == .OK, let url = panel.url, let content = try? String(contentsOf: url, encoding: .utf8) {
                                sourceText = String(content.prefix(60000))
                                sourceName = url.lastPathComponent
                            }
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        if !sourceName.isEmpty { Text(sourceName).font(.caption2).foregroundStyle(.secondary) }
                        Spacer()
                        if !sourceText.isEmpty { Button("清空原文") { sourceText = ""; sourceName = "" }.font(.caption2).buttonStyle(.borderless) }
                    }
                    TextEditor(text: $sourceText)
                        .font(.caption)
                        .frame(minHeight: 110)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                    Text("可直接粘贴小说原文，也可只在下方写创意想法（想法不为空即可不填原文）。")
                        .font(.caption2).foregroundStyle(.secondary)
                    TextField("创意想法补充（例如：想重点突出外冷内热、随身带着旧怀表）", text: $ideaHint)
                        .textFieldStyle(.roundedBorder).font(.caption)
                    TextField("风格（可选，如：古风权谋 / 现代悬疑 / 赛博朋克）", text: $styleText)
                        .textFieldStyle(.roundedBorder).font(.caption)
                    Toggle("避免在开场白泄露原作后期剧透", isOn: $avoidSpoilers)
                        .font(.caption).toggleStyle(.checkbox)
                    Button {
                        store.runCardFoundryExtraction(sourceText: sourceText, ideaHint: ideaHint, style: styleText, avoidSpoilers: avoidSpoilers, sourceName: sourceName)
                    } label: {
                        if store.cardFoundryBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("抽取设定并生成角色卡草稿", systemImage: "wand.and.stars")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.cardFoundryBusy)

                    if !store.cardFoundryNotice.isEmpty {
                        Text(store.cardFoundryNotice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }

                if store.cardFoundryDraft != nil {
                    FeatureSectionCard(title: "2. 草稿预览、编辑与体检", systemImage: "person.text.rectangle") {
                        if let card = store.cardFoundryPreviewCard() {
                            let issues = CardTools.audit(card)
                            draftEditorFields(card: card, issues: issues)
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private var defaultCardFoundryValue: CardFoundryDraft {
        CardFoundryDraft(name: "", description: "", personality: "", scenario: "", firstMessage: "", alternateGreetings: [], tags: [], exampleDialogues: "", creatorNotes: "", lore: [])
    }

    private func bindingFor<K>(_ keyPath: WritableKeyPath<CardFoundryDraft, K>) -> Binding<K> {
        Binding(
            get: { store.cardFoundryDraft?[keyPath: keyPath] ?? defaultCardFoundryValue[keyPath: keyPath] },
            set: { v in
                guard store.cardFoundryDraft != nil else { return }
                store.cardFoundryDraft?[keyPath: keyPath] = v
            }
        )
    }

    @ViewBuilder
    private func draftEditorFields(card: CharacterCard, issues: [CardAuditIssue]) -> some View {
        TextField("角色名", text: bindingFor(\.name)).textFieldStyle(.roundedBorder)
        Text("角色描述").font(.caption.weight(.semibold))
        TextEditor(text: bindingFor(\.description)).frame(minHeight: 85).font(.caption)
        Text("性格设定").font(.caption.weight(.semibold))
        TextEditor(text: bindingFor(\.personality)).frame(minHeight: 60).font(.caption)
        Text("当前情境").font(.caption.weight(.semibold))
        TextEditor(text: bindingFor(\.scenario)).frame(minHeight: 55).font(.caption)
        Text("开场白").font(.caption.weight(.semibold))
        TextEditor(text: bindingFor(\.firstMessage)).frame(minHeight: 95).font(.caption)
        Text("世界书设定 \(store.cardFoundryDraft?.lore.count ?? 0) 条 · 额外开场白 \(store.cardFoundryDraft?.alternateGreetings.count ?? 0) 条")
            .font(.caption2).foregroundStyle(.secondary)
        if let lore = store.cardFoundryDraft?.lore {
            ForEach(Array(lore.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title + (item.keys.isEmpty ? "（常驻）" : " ｜ 触发词：\(item.keys.joined(separator: "、"))"))
                        .font(.caption2.weight(.semibold))
                    Text(String(item.content.prefix(90)) + "…").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("角色卡体检：\(issues.isEmpty ? "通过（0 项问题）" : "\(issues.count) 项提示")")
                .font(.caption.weight(.semibold))
                .foregroundStyle(issues.contains(where: { $0.severity == "严重" }) ? .red : .green)
            ForEach(issues.prefix(6)) { issue in
                Text("[\(issue.severity)] \(issue.message)").font(.caption2).foregroundStyle(.secondary)
            }
        }
        Button {
            _ = store.saveCardFoundryDraft()
        } label: {
            Label("保存为新角色卡并打开详情", systemImage: "square.and.arrow.down")
        }
        .buttonStyle(.borderedProminent)
    }

    private var mvuTargetCard: CharacterCard? {
        store.characters.first(where: { $0.id == store.mvuKitTargetCardId })
    }

    private var mvuTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                FeatureSectionCard(title: "卡转 MVU 版", systemImage: "cube.transparent") {
                    Picker("目标角色卡", selection: Binding(
                        get: { store.mvuKitTargetCardId },
                        set: { store.mvuKitTargetCardId = $0 }
                    )) {
                        Text("请选择角色卡").tag("")
                        ForEach(store.characters) { c in
                            Text(c.name).tag(c.id)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu)
                    .onAppear {
                        if store.mvuKitTargetCardId.isEmpty {
                            store.mvuKitTargetCardId = store.currentSession?.characterId ?? store.characters.first?.id ?? ""
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            store.runMVUConversion(cardId: store.mvuKitTargetCardId)
                        } label: {
                            if store.mvuConvertBusy { ProgressView().controlSize(.small) }
                            else { Label("AI 定制 MVU 套件", systemImage: "sparkles") }
                        }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(store.mvuConvertBusy || store.mvuKitTargetCardId.isEmpty)

                        Button("本地模板快速生成") {
                            store.generateLocalMVUKitTemplate(for: store.mvuKitTargetCardId)
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(store.mvuKitTargetCardId.isEmpty)
                    }

                    if !store.mvuConvertNotice.isEmpty {
                        Text(store.mvuConvertNotice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }

                    if let kit = store.mvuKitDraft, let target = mvuTargetCard {
                        let report = CardFoundryEngine.validateMVUKit(kit, card: target)
                        VStack(alignment: .leading, spacing: 5) {
                            Label(report.passed ? "已通过现有 MVU 写入校验" : "MVU 校验未全部通过", systemImage: report.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(report.passed ? .green : .orange)
                            ForEach(report.details, id: \.self) { line in
                                Text("• \(line)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .padding(8)
                        .background((report.passed ? Color.green : Color.orange).opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

                        Text("InitVar 初始变量（JSON 对象）").font(.caption.weight(.semibold))
                        TextEditor(text: Binding(
                            get: { store.mvuKitDraft?.initVarJSON ?? "" },
                            set: { store.mvuKitDraft?.initVarJSON = $0 }
                        ))
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 120)

                        Text("世界书更新规则 [mvu_update]").font(.caption.weight(.semibold))
                        TextEditor(text: Binding(
                            get: { store.mvuKitDraft?.updateRules ?? "" },
                            set: { store.mvuKitDraft?.updateRules = $0 }
                        ))
                        .font(.caption).frame(minHeight: 130)

                        Text("状态栏模板 [mvu_code]（使用 {{stat_data.xxx}}）").font(.caption.weight(.semibold))
                        TextEditor(text: Binding(
                            get: { store.mvuKitDraft?.statusBarTemplate ?? "" },
                            set: { store.mvuKitDraft?.statusBarTemplate = $0 }
                        ))
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 80)

                        HStack(spacing: 8) {
                            Button {
                                _ = store.applyMVUKitDraft(saveAsNew: true)
                            } label: {
                                Label("另存为 MVU 新卡（保留原卡）", systemImage: "plus.rectangle.on.folder")
                            }
                            .buttonStyle(.borderedProminent)

                            Button("写入覆盖当前卡") {
                                _ = store.applyMVUKitDraft(saveAsNew: false)
                            }
                            .buttonStyle(.bordered)
                        }
                        Text("写入覆盖前 saveCharacterCard 会自动把原卡快照存入「改卡记忆」，可随时恢复。初始变量按 MVU 约定存为禁用的 [InitVar] 条目（MvuStore 开局时读取，不进正文提示词）。")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - A6 长局记忆升级面板（嵌入设置-记忆页 与 状态星盘/后台页）

struct MemoryUpgradePanel: View {
    @EnvironmentObject var store: Store
    @State private var searchQuery: String = ""
    @State private var searchResults: [MemoryUpgradeResultRow] = []
    @State private var locatedMessageId: String? = nil
    @State private var editingFactId: String? = nil
    @State private var editDraft: String = ""
    @State private var editCategory: String = "fact"

    struct MemoryUpgradeResultRow: Identifiable {
        let id: String
        let roundIndex: Int
        let role: String
        let score: Double
        let snippet: String
        let isCompacted: Bool
    }

    var body: some View {
        let metrics = store.compactionMetrics(for: store.currentSession)
        VStack(alignment: .leading, spacing: 12) {
            // 1. 压缩质量指标
            VStack(alignment: .leading, spacing: 6) {
                Text("上下文压缩质量指标").font(.caption.bold())
                if let metrics {
                    Text(metrics.summaryLine).font(.caption)
                    ForEach(metrics.notes, id: \.self) { note in
                        Text("• \(note)").font(.caption2).foregroundStyle(.secondary)
                    }
                } else {
                    Text("尚未记录压缩指标。执行一次「压缩上下文」任务后会在此显示压缩比、关键线索保留率与质量评分。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }

            Divider()

            // 2. 按轮记忆快照
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("记忆簿按轮快照（\(store.currentSession?.memorySnapshots.count ?? 0) 条）").font(.caption.bold())
                    Spacer()
                    Button("手动存快照") {
                        store.recordMemorySnapshot(label: "手动快照", force: true)
                        store.memoryNotice = "已保存当前记忆簿快照。"
                    }
                    .buttonStyle(.bordered).controlSize(.mini)
                    .disabled(store.currentSession == nil)
                }
                Text("每轮回复完成后自动留存（最多 30 轮）。还原只恢复记忆簿与剧情摘要、不动正文；还原前会自动存「还原前备份」供反悔。")
                    .font(.caption2).foregroundStyle(.secondary)
                if let snaps = store.currentSession?.memorySnapshots, !snaps.isEmpty {
                    ForEach(Array(snaps.reversed().prefix(6))) { snap in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(snap.label) · \(snap.facts.count) 条事实").font(.caption2.weight(.medium))
                                Text("摘要 \(snap.summary.count) 字 · 消息位 \(snap.messageCount)").font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("还原到此刻") {
                                _ = store.restoreMemorySnapshot(snap.id)
                            }
                            .buttonStyle(.bordered).controlSize(.mini)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Divider()

            // 3. BM25 长局检索（覆盖已被压缩折叠的原文）
            VStack(alignment: .leading, spacing: 6) {
                Text("长局历史 BM25 检索（含已压缩原文）").font(.caption.bold())
                HStack(spacing: 6) {
                    TextField("输入关键词/人物/事件，如：海港城 怀表", text: $searchQuery)
                        .textFieldStyle(.roundedBorder).font(.caption)
                        .onSubmit { runBM25Search() }
                    Button("检索") { runBM25Search() }
                        .buttonStyle(.bordered).controlSize(.small)
                }
                ForEach(searchResults) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("第 \(row.roundIndex) 条 · \(row.role == "user" ? "玩家" : "角色")").font(.caption2.weight(.semibold))
                            if row.isCompacted {
                                Text("已压缩折叠").font(.caption2).padding(.horizontal, 4).background(Color.orange.opacity(0.15), in: Capsule())
                            }
                            Spacer()
                            Text("BM25 \(String(format: "%.2f", row.score))").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Text(row.snippet).font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(5)
                    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                }
            }

            Divider()

            // 4. 出处定位与编辑入口
            if let session = store.currentSession, !session.memoryBook.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("出处定位与事实编辑").font(.caption.bold())
                    ForEach(session.memoryBook.prefix(20)) { fact in
                        VStack(alignment: .leading, spacing: 4) {
                            if editingFactId == fact.id {
                                TextEditor(text: $editDraft).font(.caption).frame(minHeight: 52)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
                                HStack {
                                    Picker("分类", selection: $editCategory) {
                                        ForEach(["fact", "relationship", "promise", "item", "event", "preference"], id: \.self) { c in
                                            Text(c).tag(c)
                                        }
                                    }
                                    .labelsHidden().pickerStyle(.menu).frame(width: 120)
                                    Spacer()
                                    Button("取消") { editingFactId = nil }.font(.caption2).buttonStyle(.borderless)
                                    Button("保存") {
                                        if store.editMemoryFact(fact.id, content: editDraft, category: editCategory) {
                                            editingFactId = nil
                                        }
                                    }
                                    .buttonStyle(.borderedProminent).controlSize(.mini)
                                }
                            } else {
                                Text("• \(fact.content)").font(.caption)
                                    .foregroundStyle(fact.enabled ? .primary : .secondary)
                            }
                            HStack(spacing: 10) {
                                Button("编辑") {
                                    editingFactId = fact.id
                                    editDraft = fact.content
                                    editCategory = fact.category
                                }
                                .buttonStyle(.borderless).font(.caption2)
                                Button("定位出处") {
                                    if let loc = MemoryUpgradeEngine.locateSource(fact: fact, in: session.messages) {
                                        locatedMessageId = (locatedMessageId == loc.messageId ? nil : loc.messageId)
                                    } else {
                                        store.memoryNotice = "未能在历史消息中找到该事实的明确出处。"
                                    }
                                }
                                .buttonStyle(.borderless).font(.caption2)
                                if let loc = MemoryUpgradeEngine.locateSource(fact: fact, in: session.messages) {
                                    Text(loc.sourceLabel).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            if locatedMessageId != nil,
                               let loc = MemoryUpgradeEngine.locateSource(fact: fact, in: session.messages),
                               loc.messageId == locatedMessageId {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(store.sourceContextMessages(messageId: loc.messageId)) { m in
                                        Text("\(m.role == "user" ? "玩家" : "角色")：\(MessageTextSanitizer.displayText(m.content).prefix(220))")
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(6)
                                .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private func runBM25Search() {
        guard let session = store.currentSession else { return }
        let hits = MemoryUpgradeEngine.searchLongTermHistory(query: searchQuery, messages: session.messages, limit: 6)
        let cutoffIndex = session.compactedThroughMessageId.isEmpty ? -1 : session.messages.firstIndex(where: { $0.id == session.compactedThroughMessageId }) ?? -1
        searchResults = hits.map { hit in
            let origIndex = session.messages.firstIndex(where: { $0.id == hit.message.id }) ?? 0
            return MemoryUpgradeResultRow(
                id: hit.message.id, roundIndex: hit.roundIndex, role: hit.message.role,
                score: hit.score, snippet: hit.snippet,
                isCompacted: cutoffIndex >= 0 && origIndex <= cutoffIndex
            )
        }
        if searchResults.isEmpty {
            store.memoryNotice = "BM25 未在会话全量历史中检索到相关内容。"
        }
    }
}



/// 输入框上方的快捷入口条：精修、剧本、罗盘、造卡与候选显示模式切换。
struct FeatureQuickBar: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        HStack(spacing: 8) {
            Button { store.showProseRefineSheet = true } label: {
                Label("精修", systemImage: "text.magnifyingglass")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .help("锚点补丁精修与意见重写：只改指定片段，预览对比后可一键撤销")
            .disabled(store.isGenerating || store.currentSession == nil)

            Button { store.cardDetailId = nil; store.openToolPanel("script") } label: {
                Label("剧本", systemImage: "book.closed")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .help("剧本模式：小说按章/按量切片、逐拍推进、防剧透与偏离度报告")

            Button { store.cardDetailId = nil; store.openToolPanel("compass") } label: {
                Label("罗盘", systemImage: "safari")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .help("剧情罗盘 2.0：明线暗线盲盒、候选角标联动与分叉试玩")

            Button { store.cardDetailId = nil; store.openToolPanel("cardFoundry") } label: {
                Label("造卡", systemImage: "person.text.rectangle")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .help("小说/想法造卡与现有角色卡转 MVU 工作台")

            Spacer()

            Picker("候选模式", selection: Binding(
                get: { store.candidateDisplayMode },
                set: { v in store.candidateDisplayMode = v; store.persistMetaSettings() }
            )) {
                Text("候选·固定5条").tag("small")
                Text("候选·丰富15").tag("rich")
                Text("候选·旧版3条").tag("legacy")
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 122)
            .font(.caption2)
        }
        .padding(.horizontal, 2)
    }
}
