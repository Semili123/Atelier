import SwiftUI

// MARK: - 后台任务中心（检查器「后台」页）

struct BackgroundTasksView: View {
    @EnvironmentObject var store: Store
    @State private var guideText: String = ""
    @State private var guideTurns: Int = 1

    private var prefs: Binding<BackgroundPreferences> { $store.backgroundPreferences }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                engineSection
                tasksSection
                autoCheckSection
                PreSendGateSettingsCard()

                compactionSection
                guideSection
            }
            .padding(12)
        }
    }

    // MARK: 引擎与独立模型

    private var engineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("后台任务引擎", systemImage: "gearshape.2")
                .font(.caption.bold())
            Toggle("启用回复后的自动后台任务", isOn: prefs.enabled)
            Toggle("后台 MVU 变量结算", isOn: prefs.autoMvuSettle)
                .disabled(!store.backgroundPreferences.enabled)
            Toggle("自动上下文压缩", isOn: prefs.autoContextCompact)
                .disabled(!store.backgroundPreferences.enabled)
            Stepper("压缩时保留最近 \(store.backgroundPreferences.autoCompactKeepTurns) 轮", value: prefs.autoCompactKeepTurns, in: 2...40)
                .disabled(!store.backgroundPreferences.autoContextCompact)
            HStack(spacing: 6) {
                Text("压缩触发阈值").font(.caption)
                Slider(value: prefs.autoCompactThresholdRatio, in: 0.4...0.9, step: 0.05)
                    .disabled(!store.backgroundPreferences.autoContextCompact)
                Text("\(Int(store.backgroundPreferences.autoCompactThresholdRatio * 100))%")
                    .font(.caption.monospacedDigit()).frame(width: 36)
            }
            Toggle("自动检定 <Check> 标记", isOn: prefs.autoCheckEnabled)
                .disabled(!store.backgroundPreferences.enabled)
            Toggle("检定完成后自动续写（最多 1 次，防循环）", isOn: prefs.autoCheckContinue)
                .disabled(!store.backgroundPreferences.autoCheckEnabled)

            Divider()

            Picker("后台模型", selection: prefs.modelMode) {
                Text("跟随当前会话").tag("follow")
                Text("独立后台通道/模型").tag("custom")
            }
            .pickerStyle(.segmented)
            if store.backgroundPreferences.modelMode == "custom" {
                Picker("后台通道", selection: prefs.providerId) {
                    Text("自动匹配模型所属通道").tag("")
                    ForEach(store.providers) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                TextField("后台模型名（例如 deepseek-chat）", text: prefs.model)
                    .textFieldStyle(.roundedBorder)
                Text("后台模型用于 MVU 结算、上下文压缩、自动检定推演、改卡与调试 Agent；需要该通道有 API Key（本地 Ollama 除外）。")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Stepper("超时 \(Int(store.backgroundPreferences.timeoutSeconds)) 秒", value: prefs.timeoutSeconds, in: 15...180, step: 15)
                Stepper("最大输出 \(store.backgroundPreferences.maxTokens) tok", value: prefs.maxTokens, in: 256...2048, step: 128)
            }
            .font(.caption)
            Button("保存后台设置") {
                store.saveBackgroundPreferences()
                store.statusBanner = "已保存后台任务设置。"
            }
            .lmButton(.soft, size: .mini)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: 剧情指引队列

    private var guideSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("剧情指引队列（故事导演 / 剧情罗盘）", systemImage: "text.badge.plus")
                .font(.caption.bold())
            Text("指引会注入接下来的每轮提示词，每完成一条角色回复消耗 1 轮；可随检查点回滚恢复。")
                .font(.caption2).foregroundStyle(.secondary)
            let guides = store.currentSession?.guideQueue ?? []
            if guides.isEmpty {
                Text("当前没有生效中的指引。").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(guides) { g in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(g.text).font(.caption).lineLimit(3)
                        HStack {
                            Stepper("剩余 \(g.remainingTurns) 轮", value: Binding(
                                get: { g.remainingTurns },
                                set: { store.updateGuideTurns(g.id, turns: $0) }
                            ), in: 1...99)
                            .font(.caption2)
                            Spacer()
                            Button("删除") { store.removeGuide(g.id) }
                                .font(.caption2)
                        }
                    }
                    .padding(6)
                    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            TextField("添加一条剧情指引（例如：让角色主动提起旧钥匙）", text: $guideText)
                .textFieldStyle(.roundedBorder)
            HStack {
                Stepper("生效 \(guideTurns) 轮", value: $guideTurns, in: 1...10).font(.caption)
                Spacer()
                Button("添加到队列") {
                    if store.addGuide(guideText, turns: guideTurns) { guideText = "" }
                }
                .disabled(guideText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.currentSession == nil)
                .lmButton(.primary, size: .mini)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: 上下文压缩

    private var compactionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("上下文压缩", systemImage: "arrow.down.right.and.arrow.up.left")
                .font(.caption.bold())
            if let s = store.currentSession {
                let active = store.activeHistoryMessages(for: s)
                let cutoffText = s.compactedThroughMessageId.isEmpty ? "无" : "已设置"
                Text("有效历史 \(active.count) 条；压缩截止点：\(cutoffText)；剧情摘要 \(s.memorySummary.count) 字。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("尚无进行中会话。").font(.caption).foregroundStyle(.secondary)
            }
            Button("立即压缩较早消息") { store.compactContextNow() }
                .disabled(store.currentSession == nil)
                .lmButton(.soft, size: .mini)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: 任务队列

    private var tasksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("当前会话后台任务", systemImage: "clock.arrow.circlepath")
                    .font(.caption.bold())
                Spacer()
                Button("重试全部失败") { store.retryAllFailedBackgroundTasks() }
                    .lmButton(.soft, size: .mini)
                Button("清理已结束") { store.clearFinishedBackgroundTasks() }
                    .lmButton(.ghost, size: .mini)
            }
            let tasks = (store.currentSession?.backgroundTasks ?? []).reversed()
            if tasks.isEmpty {
                Text("还没有后台任务。发送消息后，变量结算 / 自动检定 / 自动压缩会在这里显示。")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                ForEach(Array(tasks)) { t in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(t.kind.label).font(.caption2.bold())
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(statusColor(t.status).opacity(0.16)))
                            Text(t.title).font(.caption).lineLimit(1)
                            Spacer()
                            Text(t.status.label).font(.caption2).foregroundStyle(statusColor(t.status))
                        }
                        if !t.detail.isEmpty { Text(t.detail).font(.caption2).foregroundStyle(.secondary) }
                        if !t.summary.isEmpty { Text(t.summary).font(.caption2).foregroundStyle(.secondary).lineLimit(3) }
                        if !t.error.isEmpty { Text(t.error).font(.caption2).foregroundStyle(.orange).lineLimit(3) }
                        HStack {
                            Text("尝试 \(t.attempts) 次 · \(t.updatedAt)").font(.caption2).foregroundStyle(.tertiary)
                            Spacer()
                            if t.status == .failed || t.status == .cancelled {
                                Button("重试") { store.retryBackgroundTask(t.id) }
                                    .lmButton(.soft, size: .mini)
                            }
                        }
                    }
                    .padding(7)
                    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func statusColor(_ s: BackgroundTaskStatus) -> Color {
        switch s {
        case .pending: return .secondary
        case .running: return .blue
        case .succeeded: return .green
        case .failed: return .orange
        case .cancelled: return .secondary
        }
    }

    // MARK: 自动检定记录

    private var autoCheckSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("自动检定记录（真骰权威结果）", systemImage: "dice")
                .font(.caption.bold())
            let results = Array((store.currentSession?.autoCheckResults ?? []).reversed().prefix(8))
            if results.isEmpty {
                Text("还没有检定记录。当角色回复中出现 <Check ability=\"侦查\" difficulty=\"困难\">…</Check> 标记时，会自动推演目标并掷真骰。")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                ForEach(results) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(r.ability).font(.caption.bold())
                            Text(r.outcome).font(.caption2.bold())
                                .foregroundStyle(r.success ? .green : .orange)
                            Spacer()
                            Text(r.at).font(.caption2).foregroundStyle(.tertiary)
                        }
                        Text(r.displayLine).font(.caption2).foregroundStyle(.secondary)
                        if !r.detail.isEmpty { Text(r.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    .padding(6)
                    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - 提案 diff 卡片

struct WorkbenchProposalCard: View {
    let action: WorkbenchAction
    var onConfirm: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(action.kind.label).font(.caption2.bold())
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                Spacer()
            }
            Text(action.title).font(.caption.bold())
            if !action.summary.isEmpty {
                Text(action.summary).font(.caption2).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("修改前").font(.caption2.bold()).foregroundStyle(.secondary)
                Text(action.before.isEmpty ? "（空）" : String(action.before.prefix(600)))
                    .font(.caption2.monospaced())
                    .padding(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                Text("修改后").font(.caption2.bold()).foregroundStyle(.secondary)
                Text(action.after.isEmpty ? "（空）" : String(action.after.prefix(600)))
                    .font(.caption2.monospaced())
                    .padding(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
            }
            HStack {
                Spacer()
                Button("忽略") { onDismiss() }
                    .lmButton(.ghost, size: .mini)
                Button("确认应用") { onConfirm() }
                    .lmButton(.primary, size: .mini)
            }
        }
        .padding(9)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor.opacity(0.25), lineWidth: 1))
    }
}

// MARK: - 对话式改卡工作台 Sheet

struct CardWorkbenchSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var input: String = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("对话式改卡工作台", systemImage: "wand.and.stars")
                    .font(.headline)
                if let c = store.currentCharacter {
                    Text("《\(c.name)》").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .lmButton(.ghost, size: .small)
            }
            .padding(12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if store.cardWorkbenchMessages.isEmpty {
                        Text("告诉 Agent 你想怎么改卡，它会先调用只读工具查看角色卡 / 世界书 / 预设 / 正则，再给出带前后对比的修改提案；只有你点击「确认应用」才会真正写入。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(store.cardWorkbenchMessages) { m in
                        WorkbenchMessageRow(message: m)
                    }
                    ForEach(store.cardWorkbenchProposals) { a in
                        WorkbenchProposalCard(action: a, onConfirm: { _ = store.confirmCardWorkbenchAction(a) }, onDismiss: { store.dismissCardWorkbenchAction(a) })
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            Divider()
            HStack(alignment: .bottom, spacing: 8) {
                TextField("描述你的修改需求，例如：把开场白改得更有悬念，并补一条关于旧钥匙的世界书", text: $input, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                Button(store.isCardWorkbenchRunning ? "运行中…" : "发送") {
                    let t = input
                    input = ""
                    Task { await store.sendCardWorkbenchMessage(t) }
                }
                .disabled(store.isCardWorkbenchRunning || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .lmButton(.primary, size: .small)
            }
            .padding(12)
        }
        .frame(minWidth: 680, minHeight: 560)
    }
}

struct WorkbenchMessageRow: View {
    let message: WorkbenchMessage

    var body: some View {
        let (label, color): (String, Color) = {
            switch message.role {
            case "user": return ("你", Color.accentColor)
            case "assistant": return ("Agent", Color.green)
            case "tool": return ("工具", Color.secondary)
            default: return ("提示", Color.orange)
            }
        }()
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2.bold()).foregroundStyle(color)
            Text(message.content)
                .font(.caption)
                .textSelection(.enabled)
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

// MARK: - 调试 Agent Sheet

struct DebugAgentSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var input: String = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("调试 Agent", systemImage: "stethoscope.circle")
                    .font(.headline)
                Spacer()
                Button("关闭") { dismiss() }
                    .lmButton(.ghost, size: .small)
            }
            .padding(12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if store.debugAgentMessages.isEmpty {
                        Text("调试 Agent 会读取提示词诊断、扩展错误、角色卡、世界书、预设、正则与变量，给出问题诊断和最小修复提案；修改同样需要你确认后才会写入。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(store.debugAgentMessages) { m in
                        WorkbenchMessageRow(message: m)
                    }
                    ForEach(store.debugAgentProposals) { a in
                        WorkbenchProposalCard(action: a, onConfirm: { _ = store.confirmDebugAgentAction(a) }, onDismiss: { store.dismissDebugAgentAction(a) })
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            Divider()
            HStack(alignment: .bottom, spacing: 8) {
                TextField("描述问题，例如：世界书为什么不命中？或直接点“分析当前诊断”", text: $input, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                Button("分析当前诊断") {
                    Task { await store.sendDebugAgentMessage("请先读取当前诊断与相关配置，分析我现在最需要修复的问题，并给出最小修复提案。") }
                }
                .disabled(store.isDebugAgentRunning)
                .lmButton(.soft, size: .small)
                Button(store.isDebugAgentRunning ? "运行中…" : "发送") {
                    let t = input
                    input = ""
                    Task { await store.sendDebugAgentMessage(t) }
                }
                .disabled(store.isDebugAgentRunning || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .lmButton(.primary, size: .small)
            }
            .padding(12)
        }
        .frame(minWidth: 680, minHeight: 520)
    }
}