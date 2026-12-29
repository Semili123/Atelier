import Foundation
import SwiftUI

// MARK: - 发前闸门（A3）：大失败/失败时暂停发送，提供「命运 / 推进 / 接受」与超时自动接受

struct PreSendGateSettings: Equatable {
    var enabled: Bool = false
    var scope: String = "both" // both = 失败+大失败；fumble = 仅大失败
    var waitSec: Double = 18.0 // 范围 5...24 秒
    var rule: String = "2d6"
    var difficulty: String = "moderate" // trivial/easy/moderate/hard/extreme

    func normalized() -> PreSendGateSettings {
        var s = self
        if s.scope != "fumble" { s.scope = "both" }
        s.waitSec = min(24.0, max(5.0, (s.waitSec.isFinite ? s.waitSec : 18.0).rounded()))
        s.rule = FateDiceEngine.normalizeRule(s.rule)
        if FateDiceEngine.difficultyLabels[s.difficulty] == nil { s.difficulty = "moderate" }
        return s
    }

    func toDict() -> [String: Any] {
        ["enabled": enabled, "scope": scope, "waitSec": waitSec, "rule": rule, "difficulty": difficulty]
    }

    static func parse(_ raw: Any?) -> PreSendGateSettings {
        guard let d = raw as? [String: Any] else { return PreSendGateSettings() }
        return PreSendGateSettings(
            enabled: JSONField.bool(d["enabled"], default: false),
            scope: JSONField.string(d["scope"], default: "both"),
            waitSec: JSONField.double(d["waitSec"], default: 18.0),
            rule: JSONField.string(d["rule"], default: "2d6"),
            difficulty: JSONField.string(d["difficulty"], default: "moderate")
        ).normalized()
    }
}

struct PreSendGatePlan: Equatable {
    let pause: Bool
    let code: String
    let tier: String
    let scope: String
    let modes: [String] // 不含 accept；调用方始终提供 accept
    let acceptAction: String
    let waitMs: Int
}

struct PreSendGateResolution: Equatable {
    let action: String
    let ok: Bool
    let code: String
}

struct PreSendGateChoice: Equatable {
    let action: String // fate / push / accept / cancel
    let timedOut: Bool
}

struct ActivePreSendGate: Identifiable, Equatable {
    let id: String
    let sessionKey: String
    let originalResult: FateCheckResult
    let draftPreview: String
    let fatePoints: Int
    let modes: [String]
    let waitSec: Double
    var remainingSec: Double
    let startedAt: Date
}

enum PreSendGateEngine {
    static let scopes = ["both", "fumble"]
    static let actions = ["fate", "push", "accept"]

    /// 纯函数判定（语义对齐 pre-send 发前闸门：手动模式、turn>0、非重生成、单次回合只处理一次）。
    static func plan(settings: PreSendGateSettings, turn: Int, fatePoints: Int, tier: String, isRegen: Bool = false, alreadyRerolled: Bool = false, cancelled: Bool = false) -> PreSendGatePlan {
        let s = settings.normalized()
        let modes = ["fate", "push"]
        let waitMs = Int((s.waitSec * 1000.0).rounded())
        func noPause(_ code: String) -> PreSendGatePlan {
            PreSendGatePlan(pause: false, code: code, tier: tier, scope: s.scope, modes: modes, acceptAction: "accept", waitMs: waitMs)
        }
        guard s.enabled else { return noPause("disabled") }
        guard scopes.contains(s.scope) else { return noPause("scope_disabled") }
        guard !cancelled else { return noPause("cancelled") }
        guard turn > 0 else { return noPause("turn_zero") }
        guard !isRegen else { return noPause("is_regen") }
        guard !alreadyRerolled else { return noPause("already_rerolled") }
        let triggerTiers: Set<String> = s.scope == "fumble" ? ["fumble"] : ["failure", "fumble"]
        guard triggerTiers.contains(tier) else { return noPause("tier_not_in_scope") }
        return PreSendGatePlan(pause: true, code: "paused", tier: tier, scope: s.scope, modes: modes, acceptAction: "accept", waitMs: waitMs)
    }

    /// 裁决玩家选择：命运重投需要命运点；非法动作回落 accept。
    static func resolveAction(raw rawAction: String, fatePoints: Int, modes: [String]) -> PreSendGateResolution {
        let raw = rawAction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if raw == "accept" || raw == "timeout" {
            return PreSendGateResolution(action: "accept", ok: true, code: raw == "timeout" ? "timeout_accept" : "accepted")
        }
        if raw == "fate" {
            guard modes.contains("fate") else { return PreSendGateResolution(action: "accept", ok: false, code: "mode_not_allowed") }
            guard fatePoints > 0 else { return PreSendGateResolution(action: "accept", ok: false, code: "insufficient_fate_points") }
            return PreSendGateResolution(action: "fate", ok: true, code: "fate_reroll")
        }
        if raw == "push" {
            guard modes.contains("push") else { return PreSendGateResolution(action: "accept", ok: false, code: "mode_not_allowed") }
            return PreSendGateResolution(action: "push", ok: true, code: "push_reroll")
        }
        return PreSendGateResolution(action: "accept", ok: false, code: "invalid_action_fallback_accept")
    }

    static func rerollModifier(for action: String) -> (modifier: Double, tag: String) {
        switch action {
        case "fate": return (2, "命运眷顾（+2 修正重投）")
        case "push": return (-1, "强行推进（-1 修正硬闯）")
        default: return (0, "接受结果")
        }
    }

    static func inferCheck(for draft: String, defaultDifficulty: String) -> (name: String, difficulty: String) {
        // 若玩家在输入中显式写了 <Check 名称 ...> 或【检定：名称】，优先采用
        if let re = try? NSRegularExpression(pattern: "<Check\\s*[=：: ]?\\s*([^<>\\n]{1,24})>"), let m = re.firstMatch(in: draft, range: NSRange(location: 0, length: (draft as NSString).length)), m.range(at: 1).location != NSNotFound {
            let name = (draft as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return (name, defaultDifficulty) }
        }
        if draft.range(of: "说服|交涉|谈判|辩论|劝说", options: .regularExpression) != nil { return ("交涉检定", "hard") }
        if draft.range(of: "攻击|挥剑|开枪|迎战|突袭|制服", options: .regularExpression) != nil { return ("战斗检定", "hard") }
        if draft.range(of: "潜行|潜入|躲藏|撬锁|跟踪", options: .regularExpression) != nil { return ("潜行检定", "moderate") }
        if draft.range(of: "调查|搜索|观察|推理|阅读", options: .regularExpression) != nil { return ("洞察检定", "moderate") }
        if draft.range(of: "攀爬|跳跃|逃跑|游泳|平衡", options: .regularExpression) != nil { return ("体魄检定", "moderate") }
        return ("行动检定", defaultDifficulty)
    }

    /// 权威叙事指令（与自动检定分开注入，并带叙事阻尼联动要求，防止套话与无铺垫翻盘）。
    static func narrativeInstruction(check: FateCheckResult, original: FateCheckResult, action: String, timedOut: Bool) -> String {
        let faces = check.dice.isEmpty ? "免骰" : check.dice.map(String.init).joined(separator: "+")
        var s = "【发前命运闸门裁定 · 本轮权威事实】检定「\(check.checkName)」：\(check.displayLine)（骰面 \(faces)）。"
        switch action {
        case "fate":
            s += "玩家消耗 1 点命运点逆天改命重投（原结果：\(original.tierLabel)，修正后结果：\(check.tierLabel)）。正文写出关键一搏的宿命感与决断，但结果必须严格兑现上述新档位：若重投仍失败，不可强行逆转成成功。"
        case "push":
            s += "玩家选择强行推进硬闯（原结果：\(original.tierLabel)，硬闯后结果：\(check.tierLabel)，-1 修正）。结果必须严格兑现：若失败或大失败，后果升级且代价惨重（如受伤、暴露、资源损毁、关系裂痕），绝不无代价过关；若成功也要体现硬闯留下的明显代价或隐患。"
        default:
            if timedOut { s += "玩家在闸门倒计时内未选择，按超时自动接受原检定结果处理。" }
            s += "玩家接受发前真骰结果，不得改判。"
        }
        switch check.tier {
        case "critical":
            s += "【大成功兑现】不仅达成目标，还带来一个自然、具体且不过分的额外收益或意外优势。"
        case "success":
            s += "【成功兑现】明确达成玩家行动的核心意图，过程简洁有力。"
        case "costly":
            s += "【代价成功兑现】目标基本达成，但必须付出可见代价（体力、时间、人情、物资或小摩擦），避免零成本顺遂。"
        case "failure":
            s += "【失败兑现】行动受阻或未能达成预期，写出具体可感的失败表现与局势变化；允许留下后续补救线索，但本轮绝不靠巧合、贵人代打或敌人降智直接翻盘。"
        default:
            s += "【大失败兑现】严重失手并引发直接后果与新的麻烦（暴露行踪、关键物品损坏、误解加深或陷入险境）。让失败本身推动剧情张力，禁止立刻一笔勾销。"
        }
        // 叙事阻尼联动：避免机械套话与廉价巧合冲淡检定重量
        s += "\n【叙事阻尼联动】描写失败与代价时保持克制与具体，避免「空气凝固」「嘴角勾起」「脸色骤变」「时间仿佛静止」等高频套话，也不要为了缓冲挫败感而安排无铺垫的巧合补救。"
        return s
    }
}

// MARK: - Store：非阻塞发前闸门（continuation + 超时计时器，绝不阻塞 MainActor）

extension Store {
    func savePreSendGateSettings() {
        preSendGateSettings = preSendGateSettings.normalized()
        persistMetaSettings()
        statusBanner = preSendGateSettings.enabled ? "发前闸门已开启（\(preSendGateSettings.scope == "fumble" ? "仅大失败" : "失败与大失败")时暂停，\(Int(preSendGateSettings.waitSec)) 秒未选自动接受）。" : "发前闸门已关闭。"
    }

    func setSessionFatePoints(_ value: Int) {
        guard let session = currentSession, !session.isArchived else { return }
        let clamped = min(9, max(0, value))
        mutateSession(key: session.key) { s in
            s.fatePoints = clamped
            s.updatedAt = isoNowString()
        }
        _ = persistSession(key: session.key)
    }

    private func shouldRunPreSendGate() -> Bool {
        guard preSendGateSettings.enabled, activePreSendGate == nil, !isGenerating, autoCheckContinuationDepth == 0 else { return false }
        guard let session = currentSession, !session.isArchived, !session.characterId.hasPrefix("group:") else { return false }
        let assistantTurns = session.messages.filter { $0.role == "assistant" && !$0.excludeFromContext }.count
        return assistantTurns > 0
    }

    func runPreSendGateIfNeeded(text: String, extraInstruction: String) async -> String? {
        guard shouldRunPreSendGate(), let session = currentSession else { return nil }
        let key = session.key
        let settings = preSendGateSettings.normalized()
        let inferred = PreSendGateEngine.inferCheck(for: text, defaultDifficulty: settings.difficulty)
        let initialRoll = FateDiceEngine.rollCheck(
            rule: settings.rule, difficulty: inferred.difficulty, checkName: inferred.name,
            skillBonus: 0, modifier: 0, allowAutoSuccess: false, forceRoll: true
        )
        let gatePlan = PreSendGateEngine.plan(
            settings: settings, turn: session.messages.count, fatePoints: session.fatePoints, tier: initialRoll.tier
        )
        // 若未达到暂停阈值，失败/大失败之外的档位（如代价成功、大成功）不额外打断，只记录简短提示
        guard gatePlan.pause else {
            if ["critical", "costly"].contains(initialRoll.tier) {
                lastPreSendGateSummary = "发前检定「\(initialRoll.checkName)」\(initialRoll.tierLabel)（\(initialRoll.displayLine)）"
                if initialRoll.tier == "critical" {
                    setSessionFatePoints(min(9, session.fatePoints + 1))
                    lastPreSendGateSummary += "，奖励 1 点命运点"
                }
            }
            return nil
        }

        let gateId = "gate-\(UUID().uuidString.lowercased())"
        var active = ActivePreSendGate(
            id: gateId, sessionKey: key, originalResult: initialRoll,
            draftPreview: String(text.prefix(120)), fatePoints: session.fatePoints,
            modes: gatePlan.modes, waitSec: settings.waitSec,
            remainingSec: settings.waitSec, startedAt: Date()
        )
        preSendGateDeadline = Date().addingTimeInterval(settings.waitSec)
        activePreSendGate = active

        let choice: PreSendGateChoice = await withCheckedContinuation { continuation in
            preSendGateContinuation = continuation
            preSendGateTimerTask = Task { @MainActor [weak self] in
                // 每 0.2 秒刷新剩余秒数（异步挂起，绝不阻塞主线程）
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if Task.isCancelled { return }
                    guard let self, self.activePreSendGate?.id == gateId else { return }
                    let remain = max(0, self.preSendGateDeadline.timeIntervalSinceNow)
                    self.activePreSendGate?.remainingSec = remain
                    if remain <= 0.01 {
                        self.finishPreSendGate(action: "accept", timedOut: true)
                        return
                    }
                }
            }
        }

        activePreSendGate = nil
        preSendGateTimerTask = nil
        preSendGateContinuation = nil

        let fatePointsNow = sessions.first(where: { $0.key == key })?.fatePoints ?? session.fatePoints
        let resolution = PreSendGateEngine.resolveAction(raw: choice.action, fatePoints: fatePointsNow, modes: gatePlan.modes)
        if choice.action == "cancel" {
            statusBanner = "已取消发前闸门并继续按原检定结果发送。"
        }

        var finalResult = initialRoll
        if resolution.action == "fate" || resolution.action == "push" {
            let (modifier, _) = PreSendGateEngine.rerollModifier(for: resolution.action)
            finalResult = FateDiceEngine.rollCheck(
                rule: settings.rule, difficulty: inferred.difficulty, checkName: initialRoll.checkName,
                skillBonus: 0, modifier: modifier, allowAutoSuccess: false, forceRoll: true
            )
            if resolution.action == "fate" {
                setSessionFatePoints(max(0, fatePointsNow - 1))
            }
        }

        lastPreSendGateSummary = finalResult.displayLine + (resolution.action == "fate" ? "（命运重投，剩 \(max(0, fatePointsNow - 1)) 点）" : (resolution.action == "push" ? "（强行推进）" : (choice.timedOut ? "（超时自动接受）" : "（接受）")))

        // 若大成功也奖励 1 命运点（上限 9），给玩家逆命正反馈
        if finalResult.tier == "critical", let nowPoints = sessions.first(where: { $0.key == key })?.fatePoints {
            setSessionFatePoints(min(9, nowPoints + 1))
        }

        let instruction = PreSendGateEngine.narrativeInstruction(
            check: finalResult, original: initialRoll, action: resolution.action, timedOut: choice.timedOut
        )
        if extraInstruction.isEmpty { return instruction }
        return instruction + "\n\n" + extraInstruction
    }

    func resolvePreSendGate(action: String) {
        finishPreSendGate(action: action, timedOut: false)
    }

    private func finishPreSendGate(action: String, timedOut: Bool) {
        preSendGateTimerTask?.cancel()
        preSendGateTimerTask = nil
        let cont = preSendGateContinuation
        preSendGateContinuation = nil
        cont?.resume(returning: PreSendGateChoice(action: action, timedOut: timedOut))
    }

    /// 取消在途发前闸门（例如切换会话或停止生成时），以「取消闸门」方式安全恢复挂起协程。
    func cancelPendingPreSendGateIfAny() {
        guard preSendGateContinuation != nil || activePreSendGate != nil else { return }
        finishPreSendGate(action: "accept", timedOut: true)
        activePreSendGate = nil
    }
}

// MARK: - 发前闸门横幅 UI 与设置卡片

struct PreSendGateBanner: View {
    @EnvironmentObject var store: Store

    var body: some View {
        if let gate = store.activePreSendGate {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(gate.originalResult.tier == "fumble" ? Color.red : Color.orange)
                    Text("发前闸门 · \(gate.originalResult.checkName) \(gate.originalResult.tierLabel)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(String(format: "%.1f 秒后自动接受", max(0, gate.remainingSec)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(gate.originalResult.displayLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ProgressView(value: max(0, min(1, gate.remainingSec / gate.waitSec)))
                    .tint(gate.originalResult.tier == "fumble" ? .red : .orange)
                HStack(spacing: 8) {
                    Button {
                        store.resolvePreSendGate(action: "fate")
                    } label: {
                        Label("命运重投（剩 \(gate.fatePoints) 点）", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(gate.fatePoints <= 0)

                    Button {
                        store.resolvePreSendGate(action: "push")
                    } label: {
                        Label("推进硬闯", systemImage: "flame")
                    }
                    .buttonStyle(.bordered)
                    .help("消耗 -1 修正硬闯重投：若失败代价升级，但可强行突破当前困境")

                    Button {
                        store.resolvePreSendGate(action: "accept")
                    } label: {
                        Text("接受结果")
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.defaultAction)

                    Spacer()
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.orange.opacity(0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.orange.opacity(0.4), lineWidth: 1)
            )
            .padding(.horizontal, 18)
            .padding(.bottom, 4)
        }
    }
}

struct PreSendGateSettingsCard: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("发前闸门（命运之骰）").font(.subheadline.weight(.semibold))
                Spacer()
                Toggle("启用发前判定", isOn: Binding(
                    get: { store.preSendGateSettings.enabled },
                    set: { v in store.preSendGateSettings.enabled = v; store.savePreSendGateSettings() }
                ))
                .labelsHidden()
            }
            Text("回合开始前先掷真骰（第 1 轮开场不掷）。命中失败或大失败时暂停发送，由你选择「命运重投（消耗 1 命运点，+2 修正）」「推进硬闯（-1 修正重投、代价升级）」或「接受结果」；倒计时结束自动接受，与叙事阻尼规则联动。")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Text("触发范围").font(.caption).foregroundStyle(.secondary)
                Picker("触发范围", selection: Binding(
                    get: { store.preSendGateSettings.scope },
                    set: { store.preSendGateSettings.scope = $0; store.savePreSendGateSettings() }
                )) {
                    Text("失败 + 大失败").tag("both")
                    Text("仅大失败").tag("fumble")
                }
                .pickerStyle(.segmented)
                .frame(width: 220)

                Text("等待 \(Int(store.preSendGateSettings.waitSec)) 秒").font(.caption).foregroundStyle(.secondary)
                Stepper("", value: Binding(
                    get: { store.preSendGateSettings.waitSec },
                    set: { store.preSendGateSettings.waitSec = $0; store.savePreSendGateSettings() }
                ), in: 5...24, step: 1)
                .labelsHidden()
                .frame(width: 28)
            }

            HStack(spacing: 12) {
                Text("骰制").font(.caption).foregroundStyle(.secondary)
                Picker("骰制", selection: Binding(
                    get: { store.preSendGateSettings.rule },
                    set: { store.preSendGateSettings.rule = $0; store.savePreSendGateSettings() }
                )) {
                    Text("2d6 叙事渐进").tag("2d6")
                    Text("1d20 经典阶梯").tag("d20")
                    Text("1d10 技能阶梯").tag("d10")
                    Text("1d100 百分阈值").tag("d100")
                }
                .labelsHidden()
                .frame(width: 150)

                Text("难度").font(.caption).foregroundStyle(.secondary)
                Picker("难度", selection: Binding(
                    get: { store.preSendGateSettings.difficulty },
                    set: { store.preSendGateSettings.difficulty = $0; store.savePreSendGateSettings() }
                )) {
                    ForEach(["trivial", "easy", "moderate", "hard", "extreme"], id: \.self) { k in
                        Text(FateDiceEngine.difficultyLabels[k] ?? k).tag(k)
                    }
                }
                .labelsHidden()
                .frame(width: 90)
            }

            if let session = store.currentSession {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles").foregroundStyle(.yellow)
                    Text("本局命运点：\(session.fatePoints) / 9").font(.caption.weight(.medium))
                    Button("−") { store.setSessionFatePoints(session.fatePoints - 1) }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(session.fatePoints <= 0)
                    Button("＋") { store.setSessionFatePoints(session.fatePoints + 1) }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(session.fatePoints >= 9)
                    Text("大成功可自然恢复 1 点").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if !store.lastPreSendGateSummary.isEmpty {
                Text("最近裁定：\(store.lastPreSendGateSummary)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }
}
