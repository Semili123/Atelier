import Foundation
import Security

// MARK: - 后台任务模型

enum BackgroundTaskStatus: String, Codable {
    case pending, running, succeeded, failed, cancelled

    var label: String {
        switch self {
        case .pending: return "等待中"
        case .running: return "执行中"
        case .succeeded: return "已完成"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
    }
}

enum BackgroundTaskKind: String, Codable, CaseIterable {
    case mvuSettlement
    case contextCompaction
    case autoCheck
    case custom
    case compassAudit
    case candidateGen

    var label: String {
        switch self {
        case .mvuSettlement: return "变量结算"
        case .contextCompaction: return "上下文压缩"
        case .autoCheck: return "自动检定"
        case .custom: return "自定义"
        case .compassAudit: return "罗盘节拍核对"
        case .candidateGen: return "结构化候选"
        }
    }
}

struct BackgroundTaskRecord: Identifiable, Codable, Hashable {
    let id: String
    var kind: BackgroundTaskKind
    var sessionKey: String
    var title: String
    var detail: String
    var status: BackgroundTaskStatus
    var attempts: Int
    var createdAt: String
    var updatedAt: String
    var error: String
    var messageId: String
    var summary: String
    /// 自动检定任务完成后是否自动续写正文。
    var continueAfter: Bool = false

    init(
        id: String = "bg-\(UUID().uuidString.lowercased())",
        kind: BackgroundTaskKind,
        sessionKey: String,
        title: String,
        detail: String = "",
        status: BackgroundTaskStatus = .pending,
        attempts: Int = 0,
        createdAt: String = isoNowString(),
        updatedAt: String = isoNowString(),
        error: String = "",
        messageId: String = "",
        summary: String = "",
        continueAfter: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.sessionKey = sessionKey
        self.title = title
        self.detail = detail
        self.status = status
        self.attempts = attempts
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.error = error
        self.messageId = messageId
        self.summary = summary
        self.continueAfter = continueAfter
    }

    func toDict() -> [String: Any] {
        var d: [String: Any] = [
            "id": id, "kind": kind.rawValue, "sessionKey": sessionKey, "title": title,
            "detail": detail, "status": status.rawValue, "attempts": attempts,
            "createdAt": createdAt, "updatedAt": updatedAt, "error": error,
            "messageId": messageId, "summary": summary, "continueAfter": continueAfter
        ]
        if detail.isEmpty { d.removeValue(forKey: "detail") }
        if error.isEmpty { d.removeValue(forKey: "error") }
        if summary.isEmpty { d.removeValue(forKey: "summary") }
        if messageId.isEmpty { d.removeValue(forKey: "messageId") }
        return d
    }

    static func parseList(_ raw: Any?) -> [BackgroundTaskRecord] {
        JSONField.list(raw).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let id = JSONField.string(d["id"])
            guard !id.isEmpty else { return nil }
            let kindRaw = JSONField.string(d["kind"], default: "custom")
            let statusRaw = JSONField.string(d["status"], default: "succeeded")
            return BackgroundTaskRecord(
                id: id,
                kind: BackgroundTaskKind(rawValue: kindRaw) ?? .custom,
                sessionKey: JSONField.string(d["sessionKey"]),
                title: JSONField.string(d["title"], default: "后台任务"),
                detail: JSONField.string(d["detail"]),
                status: BackgroundTaskStatus(rawValue: statusRaw) ?? .succeeded,
                attempts: JSONField.int(d["attempts"], default: 1),
                createdAt: JSONField.string(d["createdAt"], default: isoNowString()),
                updatedAt: JSONField.string(d["updatedAt"], default: isoNowString()),
                error: JSONField.string(d["error"]),
                messageId: JSONField.string(d["messageId"]),
                summary: JSONField.string(d["summary"]),
                continueAfter: JSONField.bool(d["continueAfter"])
            )
        }
    }
}

struct BackgroundPreferences: Codable, Equatable {
    var enabled: Bool = true
    /// follow = 跟随当前会话通道与模型；custom = 使用独立后台通道/模型
    var modelMode: String = "follow"
    var providerId: String = ""
    var model: String = ""
    var maxTokens: Int = 900
    var temperature: Double = 0.2
    var timeoutSeconds: Double = 60
    var autoMvuSettle: Bool = true
    var autoContextCompact: Bool = true
    var autoCompactKeepTurns: Int = 10
    var autoCompactThresholdRatio: Double = 0.7
    var autoCheckEnabled: Bool = true
    var autoCheckContinue: Bool = true

    func toDict() -> [String: Any] {
        [
            "enabled": enabled, "modelMode": modelMode, "providerId": providerId, "model": model,
            "maxTokens": maxTokens, "temperature": temperature, "timeoutSeconds": timeoutSeconds,
            "autoMvuSettle": autoMvuSettle, "autoContextCompact": autoContextCompact,
            "autoCompactKeepTurns": autoCompactKeepTurns, "autoCompactThresholdRatio": autoCompactThresholdRatio,
            "autoCheckEnabled": autoCheckEnabled, "autoCheckContinue": autoCheckContinue
        ]
    }

    static func parse(_ raw: Any?) -> BackgroundPreferences {
        var p = BackgroundPreferences()
        guard let d = raw as? [String: Any] else { return p }
        p.enabled = JSONField.bool(d["enabled"], default: p.enabled)
        p.modelMode = JSONField.string(d["modelMode"], default: p.modelMode) == "custom" ? "custom" : "follow"
        p.providerId = JSONField.string(d["providerId"])
        p.model = JSONField.string(d["model"])
        p.maxTokens = max(128, min(4096, JSONField.int(d["maxTokens"], default: p.maxTokens)))
        p.temperature = max(0, min(2, JSONField.double(d["temperature"], default: p.temperature)))
        p.timeoutSeconds = max(10, min(240, JSONField.double(d["timeoutSeconds"], default: p.timeoutSeconds)))
        p.autoMvuSettle = JSONField.bool(d["autoMvuSettle"], default: p.autoMvuSettle)
        p.autoContextCompact = JSONField.bool(d["autoContextCompact"], default: p.autoContextCompact)
        p.autoCompactKeepTurns = max(2, min(40, JSONField.int(d["autoCompactKeepTurns"], default: p.autoCompactKeepTurns)))
        p.autoCompactThresholdRatio = max(0.3, min(0.95, JSONField.double(d["autoCompactThresholdRatio"], default: p.autoCompactThresholdRatio)))
        p.autoCheckEnabled = JSONField.bool(d["autoCheckEnabled"], default: p.autoCheckEnabled)
        p.autoCheckContinue = JSONField.bool(d["autoCheckContinue"], default: p.autoCheckContinue)
        return p
    }
}

// MARK: - 剧情指引（故事导演 Guide 队列）

struct GuideItem: Identifiable, Hashable, Codable {
    let id: String
    var text: String
    var remainingTurns: Int
    let createdAt: String

    init(id: String = "guide-\(UUID().uuidString.lowercased())", text: String, remainingTurns: Int = 1, createdAt: String = isoNowString()) {
        self.id = id
        self.text = text
        self.remainingTurns = remainingTurns
        self.createdAt = createdAt
    }

    func toDict() -> [String: Any] {
        ["id": id, "text": text, "remainingTurns": remainingTurns, "createdAt": createdAt]
    }

    static func parseList(_ raw: Any?) -> [GuideItem] {
        JSONField.list(raw).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let text = JSONField.string(d["text"])
            guard !text.isEmpty else { return nil }
            return GuideItem(
                id: JSONField.string(d["id"], default: "guide-\(UUID().uuidString.lowercased())"),
                text: text,
                remainingTurns: max(1, JSONField.int(d["remainingTurns"], default: 1)),
                createdAt: JSONField.string(d["createdAt"], default: isoNowString())
            )
        }
    }
}

// MARK: - 自动检定

struct AutoCheckRequest: Equatable {
    var ability: String
    var target: Int?
    var difficulty: String
    var dice: String
    var modifier: Int
    var note: String
    /// 可选骰制（2d6 / d10 / d20 / d100）；给出时走 FateDiceEngine 五档规则，缺省保持旧 d100 语义。
    var rule: String? = nil
}

struct AutoCheckResult: Identifiable, Hashable, Codable {
    let id: String
    let at: String
    let messageId: String
    let ability: String
    let target: Int
    let roll: Int
    let modifier: Int
    let total: Int
    let success: Bool
    let outcome: String
    let difficulty: String
    let detail: String
    let source: String

    var displayLine: String {
        "\(ability)：骰出 \(roll)\(modifier == 0 ? "" : (modifier > 0 ? "+\(modifier)" : "\(modifier)")) → 合计 \(total) / 目标 \(target) → \(outcome)"
    }

    func toDict() -> [String: Any] {
        [
            "id": id, "at": at, "messageId": messageId, "ability": ability, "target": target,
            "roll": roll, "modifier": modifier, "total": total, "success": success,
            "outcome": outcome, "difficulty": difficulty, "detail": detail, "source": source
        ]
    }

    static func parseList(_ raw: Any?) -> [AutoCheckResult] {
        JSONField.list(raw).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let ability = JSONField.string(d["ability"])
            guard !ability.isEmpty else { return nil }
            return AutoCheckResult(
                id: JSONField.string(d["id"], default: "chk-\(UUID().uuidString.lowercased())"),
                at: JSONField.string(d["at"], default: isoNowString()),
                messageId: JSONField.string(d["messageId"]),
                ability: ability,
                target: JSONField.int(d["target"], default: 50),
                roll: JSONField.int(d["roll"], default: 0),
                modifier: JSONField.int(d["modifier"], default: 0),
                total: JSONField.int(d["total"], default: 0),
                success: JSONField.bool(d["success"]),
                outcome: JSONField.string(d["outcome"], default: "失败"),
                difficulty: JSONField.string(d["difficulty"], default: "普通"),
                detail: JSONField.string(d["detail"]),
                source: JSONField.string(d["source"], default: "tag")
            )
        }
    }
}

struct AutoCheckProfile: Equatable {
    var ability: String
    var target: Int
    var difficulty: String
    var reason: String
}

enum AutoCheckEngine {
    /// 解析正文里的 `<Check ability="侦查" difficulty="困难" target="60" dice="1d100" modifier="0">说明</Check>`。
    static func extractChecks(from text: String) -> [AutoCheckRequest] {
        let pattern = "<\\s*Check\\b([^>]*)>([\\s\\S]*?)<\\s*/\\s*Check\\s*>"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        var out: [AutoCheckRequest] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let attrs = m.numberOfRanges > 1 ? ns.substring(with: m.range(at: 1)) : ""
            let note = m.numberOfRanges > 2 ? ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            var map: [String: String] = [:]
            let attrRe = try? NSRegularExpression(pattern: "([A-Za-z_][A-Za-z0-9_-]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))")
            if let attrRe {
                let ans = attrs as NSString
                for am in attrRe.matches(in: attrs, range: NSRange(location: 0, length: ans.length)) {
                    let key = ans.substring(with: am.range(at: 1)).lowercased()
                    var val = ""
                    for idx in 2..<am.numberOfRanges where am.range(at: idx).location != NSNotFound {
                        val = ans.substring(with: am.range(at: idx))
                        break
                    }
                    map[key] = val.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            let ability = map["ability"] ?? map["skill"] ?? map["attr"] ?? map["name"] ?? "检定"
            let target = map["target"].flatMap { Int($0) } ?? map["dc"].flatMap { Int($0) }
            let difficulty = map["difficulty"] ?? map["level"] ?? "普通"
            let dice = map["dice"] ?? "1d100"
            let modifier = map["modifier"].flatMap { Int($0) } ?? map["mod"].flatMap { Int($0) } ?? 0
            let ruleRaw = (map["rule"] ?? "").lowercased()
            let rule = FateDiceEngine.rules.contains(ruleRaw) ? ruleRaw : nil
            out.append(AutoCheckRequest(ability: ability, target: target, difficulty: difficulty, dice: dice, modifier: modifier, note: note.isEmpty ? (map["reason"] ?? "") : note, rule: rule))
            if out.count >= 3 { break }
        }
        return out
    }

    /// 把难度标签折算为目标值（没有显式 target 时的兜底）。
    static func fallbackTarget(difficulty: String) -> Int {
        let d = difficulty.lowercased()
        if d.contains("极难") || d.contains("very hard") { return 30 }
        if d.contains("困难") || d.contains("hard") { return 40 }
        if d.contains("简单") || d.contains("easy") { return 70 }
        if d.contains("史诗") || d.contains("legend") { return 20 }
        return 55
    }

    /// 检定推演提示词：角色卡 / 世界书 / MVU 变量 / 正文 四源。
    static func profilePrompt(request: AutoCheckRequest, card: CharacterCard?, worldContext: String, mvuSnapshot: String, prose: String) -> [ChatTurnMessage] {
        let sys = "你是桌面角色扮演游戏的检定裁判。根据角色卡设定、世界书规则、当前状态变量与最新正文，为这次检定推演合理的能力名称与目标值（1-95）。只输出 JSON：{\"ability\":\"能力名\",\"target\":45,\"difficulty\":\"普通/困难/极难/简单\",\"reason\":\"一句话依据\"}，不要 markdown 或额外文字。目标值是 d100 掷骰小于等于它即成功的阈值。"
        var user = "【申请检定】\(request.ability)\n"
        if !request.note.isEmpty { user += "说明：\(request.note)\n" }
        if !request.difficulty.isEmpty { user += "难度提示：\(request.difficulty)\n" }
        if let t = request.target { user += "显式目标值：\(t)\n" }
        if let card {
            user += "\n【角色卡】\(card.name)\n\(String(card.description.prefix(1200)))\n\(String(card.personality.prefix(500)))\n"
        }
        if !worldContext.isEmpty { user += "\n【世界书/规则】\n\(String(worldContext.prefix(1800)))\n" }
        if !mvuSnapshot.isEmpty { user += "\n【当前状态变量】\n\(String(mvuSnapshot.prefix(1600)))\n" }
        if !prose.isEmpty { user += "\n【最新正文】\n\(String(prose.prefix(2400)))\n" }
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    static func parseProfile(_ raw: String, fallback: AutoCheckRequest) -> AutoCheckProfile {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}"), s < e { text = String(text[s...e]) }
        if let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let ability = JSONField.string(obj["ability"]).trimmingCharacters(in: .whitespaces)
            let target = JSONField.int(obj["target"], default: requestTarget(fallback))
            return AutoCheckProfile(
                ability: ability.isEmpty ? fallback.ability : ability,
                target: max(1, min(99, target)),
                difficulty: JSONField.string(obj["difficulty"], default: fallback.difficulty),
                reason: JSONField.string(obj["reason"])
            )
        }
        return AutoCheckProfile(ability: fallback.ability, target: requestTarget(fallback), difficulty: fallback.difficulty, reason: "")
    }

    private static func requestTarget(_ r: AutoCheckRequest) -> Int {
        if let t = r.target { return max(1, min(99, t)) }
        return fallbackTarget(difficulty: r.difficulty)
    }

    /// 解析骰子式（如 1d100、2d6+2），并用系统 CSPRNG 掷真骰。
    static func rollDice(spec: String) -> (total: Int, rolls: [Int], sides: Int) {
        let clean = spec.lowercased().replacingOccurrences(of: " ", with: "")
        let parts = clean.split(separator: "d", maxSplits: 1)
        let count = max(1, min(10, Int(parts.first ?? "") ?? 1))
        let after = parts.count > 1 ? String(parts[1]) : "100"
        var numPart = ""
        var modPart = ""
        for ch in after {
            if ch == "+" || ch == "-" || !modPart.isEmpty { modPart.append(ch) }
            else if ch.isNumber { numPart.append(ch) }
        }
        let sides = max(2, min(1000, Int(numPart) ?? 100))
        let modifier = Int(modPart) ?? 0
        var rolls: [Int] = []
        for _ in 0..<count { rolls.append(secureRandomInt(upper: sides) + 1) }
        return (rolls.reduce(0, +) + modifier, rolls, sides)
    }

    static func resolve(request: AutoCheckRequest, profile: AutoCheckProfile, messageId: String, source: String) -> AutoCheckResult {
        // 新版四骰制（2d6 / d10 / d20 / d100）五档裁定：<Check rule="2d6" ...>
        if let rule = request.rule, FateDiceEngine.rules.contains(rule) {
            let diffKey = FateDiceEngine.normalizeDifficultyLabel(profile.difficulty.isEmpty ? request.difficulty : profile.difficulty)
            let ruleDice = FateDiceEngine.drawRuleDice(rule: rule)
            let ev = FateDiceEngine.evaluateOutcome(rule: rule, dice: ruleDice, skillBonus: 0, modifier: Double(request.modifier), difficulty: diffKey, customTarget: request.target.map { Double($0) })
            let outcome = FateDiceEngine.outcomeLabels[ev.tier] ?? "失败"
            let success = ev.tier == "critical" || ev.tier == "success"
            let modText = request.modifier == 0 ? "" : (request.modifier > 0 ? "+\(request.modifier)" : "\(request.modifier)")
            let detail = "\(profile.ability) \(FateDiceEngine.ruleLabel(rule)) 骰面 [\(ruleDice.map(String.init).joined(separator: ", "))]\(modText) → \(ev.total) / 目标 \(ev.target)（\(FateDiceEngine.difficultyLabels[diffKey] ?? "中等")）\(profile.reason.isEmpty ? "" : " · \(profile.reason)")"
            return AutoCheckResult(
                id: "chk-\(UUID().uuidString.lowercased())",
                at: isoNowString(),
                messageId: messageId,
                ability: profile.ability,
                target: ev.target,
                roll: ruleDice.first ?? ev.rawTotal,
                modifier: request.modifier,
                total: ev.total,
                success: success,
                outcome: outcome,
                difficulty: profile.difficulty,
                detail: detail,
                source: source
            )
        }
        let dice = rollDice(spec: request.dice)
        let target = max(1, min(99, profile.target))
        let total = dice.total + request.modifier
        let scaledTarget = Int((Double(target) / 100.0 * Double(dice.sides)).rounded())
        var success = total <= scaledTarget
        var outcome = success ? "成功" : "失败"
        if dice.sides == 100 && request.modifier == 0 {
            if dice.rolls.first == 1 { success = true; outcome = "大成功" }
            else if let r = dice.rolls.first, r >= 96 { success = false; outcome = "大失败" }
        }
        let detail = "\(request.ability) d\(dice.sides)×\(dice.rolls.count) = \(dice.total)\(request.modifier == 0 ? "" : (request.modifier > 0 ? "+\(request.modifier)" : "\(request.modifier)"))；目标 \(target)（\(profile.difficulty)）\(profile.reason.isEmpty ? "" : " · \(profile.reason)")"
        return AutoCheckResult(
            id: "chk-\(UUID().uuidString.lowercased())",
            at: isoNowString(),
            messageId: messageId,
            ability: profile.ability,
            target: target,
            roll: dice.rolls.first ?? dice.total,
            modifier: request.modifier,
            total: total,
            success: success,
            outcome: outcome,
            difficulty: profile.difficulty,
            detail: detail,
            source: source
        )
    }

    static func authoritativeInstruction(results: [AutoCheckResult]) -> String {
        guard !results.isEmpty else { return "" }
        var lines = ["[权威检定结果] 以下数值由系统真骰生成，不得重掷、修改或忽略，请据此结果继续书写正文："]
        for r in results { lines.append("• " + r.displayLine + (r.detail.isEmpty ? "" : "（\(r.detail)）")) }
        return lines.joined(separator: "\n")
    }

    static func secureRandomInt(upper: Int) -> Int {
        guard upper > 0 else { return 0 }
        let maxVal = UInt64(upper)
        let limit = UInt64.max - (UInt64.max % maxVal)
        var value: UInt64 = 0
        repeat {
            let status = SecRandomCopyBytes(kSecRandomDefault, 8, &value)
            if status != errSecSuccess { return Int.random(in: 0..<upper) }
        } while value >= limit
        return Int(value % maxVal)
    }
}

// MARK: - 提示词段落注入 API

struct PromptInjection: Identifiable, Hashable {
    let id: String
    let title: String
    let content: String
    /// 数字越大越优先；预算不足时先保留高优先级注入。
    let priority: Int
    /// system = 进入系统提示词；depth = 按深度插入聊天历史。
    let position: String
    let depth: Int
    let role: String
    let maxTokens: Int

    init(id: String, title: String, content: String, priority: Int = 50, position: String = "system", depth: Int = 0, role: String = "system", maxTokens: Int = 400) {
        self.id = id
        self.title = title
        self.content = content
        self.priority = priority
        self.position = position
        self.depth = depth
        self.role = role
        self.maxTokens = maxTokens
    }
}

enum TimelineEventKind: String {
    case rollback, undoRollback, regenerate, edit, fork, delete
}

enum BackgroundEngineError: LocalizedError {
    case disabled
    case noConfig(String)
    case timeout
    case skipped(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .disabled: return "后台任务已停用。"
        case .noConfig(let msg): return msg
        case .timeout: return "后台任务超时。"
        case .skipped(let msg): return msg
        case .failed(let msg): return msg
        }
    }
}

// MARK: - Store 后台任务中心

extension Store {
    // MARK: 模型与偏好

    /// 独立后台模型配置：跟随当前会话通道/模型或使用自定义通道。
    func backgroundModelConfig(maxTokens: Int? = nil, temperature: Double? = nil) -> ChatStreamConfig? {
        let prefs = backgroundPreferences
        let cfgMax = maxTokens ?? prefs.maxTokens
        let cfgTemp = temperature ?? prefs.temperature
        if prefs.modelMode == "custom" && !prefs.model.trimmingCharacters(in: .whitespaces).isEmpty {
            let pid = prefs.providerId
            let provider = providers.first(where: { $0.id == pid }) ?? providerForModel(prefs.model)
            guard let provider else { return nil }
            let key = resolveAPIKey(for: provider)
            if provider.protocolName.lowercased() != "ollama" && key.isEmpty && !isLocalBaseURL(provider.baseURL) { return nil }
            return ChatStreamConfig(provider: provider, apiKey: key, model: prefs.model.trimmingCharacters(in: .whitespaces), temperature: cfgTemp, topP: 0.9, maxTokens: cfgMax, stream: false, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil)
        }
        let model = currentModelForSession
        guard let provider = providerForModel(model) else { return nil }
        let key = resolveAPIKey(for: provider)
        if provider.protocolName.lowercased() != "ollama" && key.isEmpty && !isLocalBaseURL(provider.baseURL) { return nil }
        return ChatStreamConfig(provider: provider, apiKey: key, model: model, temperature: cfgTemp, topP: 0.9, maxTokens: cfgMax, stream: false, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil)
    }

    func saveBackgroundPreferences() {
        _ = persistMetaSettings()
    }

    func ensureBackgroundTaskQueues(_ key: String) -> Int {
        backgroundSessionEpoch[key] ?? 0
    }

    func bumpBackgroundEpoch(_ key: String) {
        backgroundSessionEpoch[key] = (backgroundSessionEpoch[key] ?? 0) + 1
    }

    // MARK: 时间线事件

    /// 时间线变更钩子：版本号递增使在途结果失效，并取消受影响的待执行/运行中后台任务。
    func emitTimelineEvent(_ kind: TimelineEventKind, sessionKey: String) {
        bumpBackgroundEpoch(sessionKey)
        if kind == .fork { return }
        cancelBackgroundTasks(for: sessionKey, reason: "时间线变更（\(kind.rawValue)）")
    }

    func cancelBackgroundTasks(for sessionKey: String, reason: String) {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }) else { return }
        var changed = false
        let activeIds = Set(activeBackgroundRuns.keys)
        for i in sessions[idx].backgroundTasks.indices {
            let st = sessions[idx].backgroundTasks[i].status
            if st == .pending || st == .running {
                sessions[idx].backgroundTasks[i].status = .cancelled
                sessions[idx].backgroundTasks[i].error = reason
                sessions[idx].backgroundTasks[i].updatedAt = isoNowString()
                let id = sessions[idx].backgroundTasks[i].id
                if activeIds.contains(id) {
                    activeBackgroundRuns[id]?.cancel()
                    activeBackgroundRuns.removeValue(forKey: id)
                }
                changed = true
            }
        }
        if changed { _ = persistSession(key: sessionKey) }
    }

    // MARK: 入队与重试

    @discardableResult
    func enqueueBackgroundTask(kind: BackgroundTaskKind, sessionKey: String, title: String, detail: String = "", messageId: String = "", continueAfter: Bool = false, manual: Bool = false) -> String? {
        if !manual && !backgroundPreferences.enabled { return nil }
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }) else { return nil }
        // 同类型同消息已有待执行/执行中任务时不重复入队；已完成/失败则允许再次入队（重试走 retryBackgroundTask）。
        if sessions[idx].backgroundTasks.contains(where: {
            $0.kind == kind && $0.messageId == messageId && ($0.status == .pending || $0.status == .running)
        }) { return nil }
        let record = BackgroundTaskRecord(kind: kind, sessionKey: sessionKey, title: title, detail: detail, messageId: messageId, continueAfter: continueAfter)
        sessions[idx].backgroundTasks.append(record)
        if sessions[idx].backgroundTasks.count > 40 {
            sessions[idx].backgroundTasks.removeFirst(sessions[idx].backgroundTasks.count - 40)
        }
        _ = persistSession(key: sessionKey)
        startBackgroundTask(recordId: record.id)
        return record.id
    }

    func retryBackgroundTask(_ recordId: String) {
        guard let found = findBackgroundTask(recordId) else { return }
        let record = found.record
        guard record.status == .failed || record.status == .cancelled else { return }
        updateBackgroundRecord(recordId, sessionKey: found.sessionKey) { r in
            r.status = .pending
            r.error = ""
            r.updatedAt = isoNowString()
        }
        _ = persistSession(key: found.sessionKey)
        startBackgroundTask(recordId: recordId)
    }

    func retryAllFailedBackgroundTasks() {
        guard let session = currentSession else { return }
        for r in session.backgroundTasks where r.status == .failed || r.status == .cancelled {
            retryBackgroundTask(r.id)
        }
    }

    func clearFinishedBackgroundTasks() {
        guard let session = currentSession else { return }
        let key = session.key
        mutateSession(key: key) { s in
            s.backgroundTasks.removeAll { $0.status == .succeeded || $0.status == .cancelled || ($0.status == .failed) }
        }
        _ = persistSession(key: key)
    }

    private func findBackgroundTask(_ id: String) -> (sessionKey: String, record: BackgroundTaskRecord)? {
        for s in sessions {
            if let r = s.backgroundTasks.first(where: { $0.id == id }) { return (s.key, r) }
        }
        return nil
    }

    private func updateBackgroundRecord(_ id: String, sessionKey: String, _ body: (inout BackgroundTaskRecord) -> Void) {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }) else { return }
        guard let ridx = sessions[idx].backgroundTasks.firstIndex(where: { $0.id == id }) else { return }
        body(&sessions[idx].backgroundTasks[ridx])
    }

    private func startBackgroundTask(recordId: String) {
        guard let found = findBackgroundTask(recordId) else { return }
        let sessionKey = found.sessionKey
        let epoch = ensureBackgroundTaskQueues(sessionKey)
        if activeBackgroundRuns[recordId] != nil { return }
        updateBackgroundRecord(recordId, sessionKey: sessionKey) { r in
            r.status = .running
            r.attempts += 1
            r.updatedAt = isoNowString()
            r.error = ""
        }
        _ = persistSession(key: sessionKey)
        let kind = found.record.kind
        let messageId = found.record.messageId
        let timeout = max(5, backgroundPreferences.timeoutSeconds)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let summary = try await self.runWithTimeout(seconds: timeout) {
                    try await self.executeBackgroundTask(kind: kind, sessionKey: sessionKey, messageId: messageId, recordId: recordId)
                }
                guard !Task.isCancelled else { throw CancellationError() }
                guard self.ensureBackgroundTaskQueues(sessionKey) == epoch else {
                    self.updateBackgroundRecord(recordId, sessionKey: sessionKey) { r in
                        r.status = .cancelled
                        r.error = "时间线已变化，丢弃过期结果"
                        r.updatedAt = isoNowString()
                    }
                    self.activeBackgroundRuns.removeValue(forKey: recordId)
                    _ = self.persistSession(key: sessionKey)
                    return
                }
                self.updateBackgroundRecord(recordId, sessionKey: sessionKey) { r in
                    r.status = .succeeded
                    r.summary = summary
                    r.updatedAt = isoNowString()
                }
                self.activeBackgroundRuns.removeValue(forKey: recordId)
                _ = self.persistSession(key: sessionKey)
                if kind == .candidateGen {
                    self.isGeneratingCandidates = false
                    if self.currentSession?.key == sessionKey { self.statusBanner = summary }
                }
                let rec = self.findBackgroundTask(recordId)?.record
                if kind == .autoCheck, let rec, rec.continueAfter,
                   !self.isGenerating, self.autoCheckContinuationDepth == 0,
                   self.currentSession?.key == sessionKey {
                    let results = (self.sessions.first(where: { $0.key == sessionKey })?.autoCheckResults ?? []).filter { $0.messageId == rec.messageId }
                    let instruction = AutoCheckEngine.authoritativeInstruction(results: results)
                    if !instruction.isEmpty {
                        self.autoCheckContinuationDepth += 1
                        self.continueLastMessage(extraInstruction: instruction)
                    }
                }
            } catch is CancellationError {
                if kind == .candidateGen { self.isGeneratingCandidates = false }
                self.updateBackgroundRecord(recordId, sessionKey: sessionKey) { r in
                    if r.status == .running { r.status = .cancelled; r.error = r.error.isEmpty ? "已取消" : r.error; r.updatedAt = isoNowString() }
                }
                self.activeBackgroundRuns.removeValue(forKey: recordId)
                _ = self.persistSession(key: sessionKey)
            } catch {
                if kind == .candidateGen { self.isGeneratingCandidates = false }
                let isTimeout: Bool = {
                    if case BackgroundEngineError.timeout = error { return true }
                    return false
                }()
                let msg = isTimeout ? "后台任务超时（>\(Int(timeout)) 秒）" : error.localizedDescription
                self.updateBackgroundRecord(recordId, sessionKey: sessionKey) { r in
                    if r.status == .running {
                        r.status = .failed
                        r.error = msg
                        r.updatedAt = isoNowString()
                    }
                }
                self.activeBackgroundRuns.removeValue(forKey: recordId)
                _ = self.persistSession(key: sessionKey)
            }
        }
        activeBackgroundRuns[recordId] = task
    }

    private func runWithTimeout<T: Sendable>(seconds: Double, _ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { @MainActor in try await operation() }
            group.addTask { @MainActor in
                try await Task.sleep(nanoseconds: UInt64(max(1, seconds) * 1_000_000_000))
                throw BackgroundEngineError.timeout
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw BackgroundEngineError.timeout }
            return first
        }
    }

    // MARK: 任务执行分发

    private func executeBackgroundTask(kind: BackgroundTaskKind, sessionKey: String, messageId: String, recordId: String) async throws -> String {
        switch kind {
        case .mvuSettlement:
            return try await performMvuBackgroundSettlement(sessionKey: sessionKey, messageId: messageId)
        case .contextCompaction:
            return try await performContextCompaction(sessionKey: sessionKey)
        case .autoCheck:
            return try await performAutoCheck(sessionKey: sessionKey, messageId: messageId)
        case .compassAudit:
            return try await performCompassAuditTask(sessionKey: sessionKey)
        case .candidateGen:
            let detail = (self.sessions.first(where: { $0.key == sessionKey })?.backgroundTasks.first(where: { $0.id == recordId })?.detail) ?? "small"
            return try await performCandidateGenTask(sessionKey: sessionKey, mode: detail)
        case .custom:
            throw BackgroundEngineError.skipped("没有可执行的自定义任务")
        }
    }

    // MARK: 后台 MVU 结算

    private func performMvuBackgroundSettlement(sessionKey: String, messageId: String) async throws -> String {
        guard let session = sessions.first(where: { $0.key == sessionKey }) else { throw BackgroundEngineError.skipped("会话已不存在") }
        guard let msg = session.messages.first(where: { $0.id == messageId }) ?? session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
            throw BackgroundEngineError.skipped("找不到待结算的回复")
        }
        if !msg.id.isEmpty, session.mvuReceipts.contains(where: { $0.messageId == msg.id }) {
            return "本条回复已由本地标签结算，后台检查通过"
        }
        guard let config = backgroundModelConfig(maxTokens: min(backgroundPreferences.maxTokens, 1200), temperature: 0.1) else {
            throw BackgroundEngineError.noConfig("没有可用的后台模型配置，无法执行变量结算（请在后台页配置后台模型或 API 通道）")
        }
        let card = characters.first(where: { $0.id == session.characterId })
        let ruleText = mvuUpdateRuleText(for: session, card: card)
        let dshExt = card?.parsedDshTavernExtension()
        let projected = MvuRules.pruneForBackground(session.mvuStatData, external: dshExt)
        let statJSON = Self.jsonString(projected.pruned)
        let prose = MessageTextSanitizer.displayText(msg.content)
        let sys = "你是 SillyTavern MVU 变量结算器。根据本轮正文与当前变量树，判断哪些状态需要变化，只输出 <UpdateVariable> 标签，不要解释别的内容。标签格式：<UpdateVariable><Analysis>简要分析</Analysis><JSONPatch>[{\"op\":\"replace\"或\"add\"或\"remove\",\"path\":\"/stat_data/键\",\"value\":新值}]</JSONPatch></UpdateVariable>。没有变化时输出 <UpdateVariable><JSONPatch>[]</JSONPatch></UpdateVariable>。只修改有必要更新的变量，不要编造未出现的重大变化。"
        var user = "【当前变量树 JSON】\n\(statJSON)\n\n【本轮正文】\n\(String(prose.prefix(6000)))\n"
        if !projected.hints.isEmpty { user += "\n【协同管理变量约束】\n" + projected.hints.prefix(12).joined(separator: "\n") + "\n" }
        if !ruleText.isEmpty { user += "\n【变量更新规则（角色卡/预设/绑定世界书）】\n\(String(ruleText.prefix(3600)))\n" }
        let messages = [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
        let reply = try await ChatEngine.complete(config: config, messages: messages)
        switch MvuEngine.parsePatches(inMessage: reply) {
        case .none:
            return "后台模型未返回可解析的变量补丁"
        case .failure(let m):
            throw BackgroundEngineError.failed("变量补丁解析失败：\(m)")
        case .success(let analysis, let operations):
            guard !operations.isEmpty else { return "后台结算完成：本轮变量无变化" }
            guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].isArchived else {
                throw BackgroundEngineError.skipped("会话已归档或已删除")
            }
            if !msg.id.isEmpty, sessions[idx].mvuReceipts.contains(where: { $0.messageId == msg.id }) {
                return "本条回复已结算，跳过重复写入"
            }
            let result = MvuRules.applyLLMPatches(state: sessions[idx].mvuStatData, operations: operations, external: dshExt)
            switch result {
            case .failure(let error):
                throw BackgroundEngineError.failed("变量补丁应用失败：\(error.localizedDescription)")
            case .success(let payload):
                sessions[idx].mvuStatData = payload.next
                if !msg.id.isEmpty {
                    sessions[idx].mvuReceipts.append(MvuReceipt(
                        id: "mvu-\(UUID().uuidString.lowercased())",
                        at: FormattingHelpers.nowISO(),
                        messageId: msg.id,
                        analysis: analysis ?? "后台结算",
                        changes: payload.changes
                    ))
                    trimMvuReceipts(&sessions[idx])
                }
                mvuNotice = payload.changes.isEmpty ? "后台结算：本轮变量没有实际变化" : "后台已结算状态变量：\(payload.changes.count) 项变更"
                return payload.changes.isEmpty ? "后台结算完成：本轮变量无变化" : "后台已结算状态变量：\(payload.changes.count) 项变更"
            }
        }
    }

    /// [mvu_update] 条目只给后台变量结算读取（角色卡 + 当前预设 + 会话绑定世界书）；[mvu_code] 与 [InitVar] 永不进入任何提示词。
    func mvuUpdateRuleText(for session: SessionItem, card: CharacterCard?) -> String {
        var pool: [LoreEntry] = []
        if let card { pool.append(contentsOf: card.loreEntries) }
        let presetId = session.presetId.isEmpty ? activePresetId : session.presetId
        if let preset = presets.first(where: { $0.id == presetId }) { pool.append(contentsOf: preset.worldEntries) }
        let boundIds = session.contextBinding?.worldBookIds ?? []
        for wb in worldBooks where boundIds.contains(wb.id) { pool.append(contentsOf: wb.entries) }
        let entries = pool.filter { e in
            guard e.enabled else { return false }
            if MvuEntryRouter.isMvuCodeEntry(e.title) || MvuEntryRouter.isInitVarEntry(e.title) { return false }
            if MvuEntryRouter.isMvuUpdateEntry(e.title) { return true }
            let c = e.content
            return c.contains("变量更新规则") || c.contains("UpdateVariable") || c.contains("JSONPatch") || e.title.lowercased().contains("mvu")
        }
        return entries.map { "【\($0.title)】\n\($0.content)" }.joined(separator: "\n\n")
    }

    private static func jsonString(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    // MARK: 上下文压缩

    func activeHistoryMessages(for session: SessionItem) -> [ChatMessage] {
        let messages = session.messages.filter { !$0.excludeFromContext && ($0.role == "user" || $0.role == "assistant") }
        guard !session.compactedThroughMessageId.isEmpty,
              let idx = messages.firstIndex(where: { $0.id == session.compactedThroughMessageId }) else { return messages }
        return Array(messages.suffix(from: idx + 1))
    }

    /// 手动触发上下文压缩（进入后台任务队列，可重试）。
    func compactContextNow() {
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "当前没有可压缩的会话。"
            return
        }
        let keep = max(2, backgroundPreferences.autoCompactKeepTurns * 2)
        let active = activeHistoryMessages(for: session)
        guard active.count > keep + 1 else {
            statusBanner = "较早消息不足，至少需要 \(keep + 2) 条有效消息才值得压缩。"
            return
        }
        let queued = enqueueBackgroundTask(kind: .contextCompaction, sessionKey: session.key, title: "上下文压缩", detail: "保留最近 \(keep) 条原文", manual: true)
        if queued != nil { statusBanner = "已提交上下文压缩任务，完成后较早剧情会合并进记忆总结。" }
    }

    private func performContextCompaction(sessionKey: String) async throws -> String {
        guard let session = sessions.first(where: { $0.key == sessionKey }) else { throw BackgroundEngineError.skipped("会话已不存在") }
        let keep = max(2, backgroundPreferences.autoCompactKeepTurns * 2)
        let active = activeHistoryMessages(for: session)
        guard active.count > keep + 1 else { throw BackgroundEngineError.skipped("较早消息不足，无需压缩") }
        let compactable = Array(active.dropLast(keep))
        guard let cutoff = compactable.last else { throw BackgroundEngineError.skipped("没有可压缩的消息") }
        guard let config = backgroundModelConfig(maxTokens: 1400, temperature: 0.25) else {
            throw BackgroundEngineError.noConfig("没有可用的后台模型配置，无法压缩上下文")
        }
        let transcript = compactable.map { m in
            "\(m.role == "user" ? "玩家" : "角色")：\(MessageTextSanitizer.displayText(m.content))"
        }.joined(separator: "\n")
        let sys = "你是长对话上下文压缩器。把较早的剧情记录压缩成可长期使用的事实摘要：保留人物关系与状态变化、关键事件及后果、承诺与未解决伏笔、重要物品与地点；删除寒暄与重复描写；不要编造。直接输出摘要正文，不要 markdown 标题。"
        var user = ""
        if !session.memorySummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            user += "【已有摘要（请合并更新，不要简单覆盖丢失信息）】\n\(session.memorySummary)\n\n"
        }
        user += "【本次要压缩的较早剧情】\n\(String(transcript.prefix(14000)))\n\n要求：合并为新摘要，控制在 1500 字以内。"
        let summary = try await ChatEngine.complete(config: config, messages: [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else { throw BackgroundEngineError.failed("压缩模型没有返回摘要") }
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].isArchived else {
            throw BackgroundEngineError.skipped("会话已归档或已删除")
        }
        let previousSummary = sessions[idx].memorySummary
        let metrics = MemoryUpgradeEngine.evaluateCompaction(compactable: compactable, keptCount: keep, previousSummary: previousSummary, newSummary: summary)
        sessions[idx].memorySummary = summary
        sessions[idx].compactedThroughMessageId = cutoff.id
        sessions[idx].updatedAt = isoNowString()
        if let data = try? JSONSerialization.data(withJSONObject: metrics.toDict()) {
            sessions[idx].compactionMetricsJSON = String(data: data, encoding: .utf8) ?? ""
        }
        _ = persistSession(key: sessionKey)
        return "已压缩 \(compactable.count) 条较早消息进剧情摘要（\(summary.count) 字），保留最近 \(keep) 条原文。质量指标：\(metrics.summaryLine)"
    }

    // MARK: 自动检定

    private func performAutoCheck(sessionKey: String, messageId: String) async throws -> String {
        guard let session = sessions.first(where: { $0.key == sessionKey }) else { throw BackgroundEngineError.skipped("会话已不存在") }
        guard let msg = session.messages.first(where: { $0.id == messageId }) ?? session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
            throw BackgroundEngineError.skipped("找不到需要检定的回复")
        }
        let requests = AutoCheckEngine.extractChecks(from: msg.content)
        guard !requests.isEmpty else { return "未发现需要检定的 <Check> 标记" }
        if session.autoCheckResults.contains(where: { $0.messageId == msg.id }) {
            return "本条回复已经完成自动检定"
        }
        let card = characters.first(where: { $0.id == session.characterId })
        let worldCtx = ((card?.loreEntries ?? []).filter { $0.enabled }.map { "【\($0.title)】\($0.content)" }.joined(separator: "\n"))
        let mvu = MvuEngine.buildContextPrompt(statData: session.mvuStatData, external: card?.parsedDshTavernExtension())
        let prose = MessageTextSanitizer.displayText(msg.content)
        let config = backgroundModelConfig(maxTokens: 360, temperature: 0.2)
        var results: [AutoCheckResult] = []
        for req in requests {
            var profile: AutoCheckProfile
            var source = "tag"
            if let config {
                let prompt = AutoCheckEngine.profilePrompt(request: req, card: card, worldContext: worldCtx, mvuSnapshot: mvu, prose: prose)
                if let raw = try? await ChatEngine.complete(config: config, messages: prompt) {
                    let parsed = AutoCheckEngine.parseProfile(raw, fallback: req)
                    profile = parsed
                    source = "bg"
                } else {
                    profile = AutoCheckProfile(ability: req.ability, target: req.target ?? AutoCheckEngine.fallbackTarget(difficulty: req.difficulty), difficulty: req.difficulty, reason: "")
                }
            } else {
                profile = AutoCheckProfile(ability: req.ability, target: req.target ?? AutoCheckEngine.fallbackTarget(difficulty: req.difficulty), difficulty: req.difficulty, reason: "")
            }
            // 显式 target 优先，防止模型擅自改目标值。
            if let t = req.target { profile.target = max(1, min(99, t)) }
            results.append(AutoCheckEngine.resolve(request: req, profile: profile, messageId: msg.id, source: source))
        }
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].isArchived else {
            throw BackgroundEngineError.skipped("会话已归档或已删除")
        }
        if !sessions[idx].autoCheckResults.contains(where: { $0.messageId == msg.id }) {
            sessions[idx].autoCheckResults.append(contentsOf: results)
            if sessions[idx].autoCheckResults.count > 30 {
                sessions[idx].autoCheckResults.removeFirst(sessions[idx].autoCheckResults.count - 30)
            }
            _ = persistSession(key: sessionKey)
        }
        return results.map(\.displayLine).joined(separator: "；")
    }

    // MARK: 回复落盘后的自动入队

    func maybeEnqueuePostReplyTasks(sessionKey: String, messageId: String?, allowAutoCheckContinue: Bool) {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].isArchived else { return }
        let session = sessions[idx]
        let prefs = backgroundPreferences
        guard prefs.enabled else { return }
        if let mid = messageId, !mid.isEmpty {
            if prefs.autoMvuSettle, cardUsesMvu(characters.first(where: { $0.id == session.characterId })),
               !session.mvuReceipts.contains(where: { $0.messageId == mid }),
               session.messages.contains(where: { $0.id == mid }) {
                _ = enqueueBackgroundTask(kind: .mvuSettlement, sessionKey: sessionKey, title: "后台变量结算", detail: "对最新回复执行 MVU 结算", messageId: mid)
            }
            if prefs.autoCheckEnabled, let msg = session.messages.first(where: { $0.id == mid }),
               !AutoCheckEngine.extractChecks(from: msg.content).isEmpty,
               !session.autoCheckResults.contains(where: { $0.messageId == mid }) {
                _ = enqueueBackgroundTask(
                    kind: .autoCheck, sessionKey: sessionKey, title: "自动检定", detail: "解析 <Check> 标记并真骰结算",
                    messageId: mid, continueAfter: allowAutoCheckContinue && prefs.autoCheckContinue
                )
            }
        }
        if prefs.autoContextCompact {
            let keep = max(2, prefs.autoCompactKeepTurns * 2)
            let active = activeHistoryMessages(for: session)
            if active.count > keep + 4 {
                let tokens = active.reduce(0) { $0 + TokenEstimator.estimate(MessageTextSanitizer.displayText($1.content)) }
                if Double(tokens) > Double(contextLength) * prefs.autoCompactThresholdRatio {
                    _ = enqueueBackgroundTask(kind: .contextCompaction, sessionKey: sessionKey, title: "自动上下文压缩", detail: "较早消息 \(active.count - keep) 条")
                }
            }
        }
    }

    // MARK: Guide 队列

    @discardableResult
    func addGuide(_ text: String, turns: Int = 1) -> Bool {
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "当前没有可写入指引的进行中会话。"
            return false
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let item = GuideItem(text: trimmed, remainingTurns: max(1, min(99, turns)))
        mutateSession(key: session.key) { s in s.guideQueue.append(item) }
        _ = persistSession(key: session.key)
        statusBanner = "已添加剧情指引，将在接下来的 \(item.remainingTurns) 轮回复中生效。"
        return true
    }

    func removeGuide(_ id: String) {
        guard let session = currentSession, !session.isArchived else { return }
        mutateSession(key: session.key) { s in s.guideQueue.removeAll { $0.id == id } }
        _ = persistSession(key: session.key)
    }

    func updateGuideTurns(_ id: String, turns: Int) {
        guard let session = currentSession, !session.isArchived else { return }
        mutateSession(key: session.key) { s in
            if let i = s.guideQueue.firstIndex(where: { $0.id == id }) {
                s.guideQueue[i].remainingTurns = max(1, min(99, turns))
            }
        }
        _ = persistSession(key: session.key)
    }

    /// 每完成一条角色回复，消耗一次 Guide 轮次。
    func consumeGuidesAfterReply(sessionKey: String) {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].guideQueue.isEmpty else { return }
        var changed = false
        for i in sessions[idx].guideQueue.indices {
            sessions[idx].guideQueue[i].remainingTurns -= 1
            changed = true
        }
        if changed {
            sessions[idx].guideQueue.removeAll { $0.remainingTurns <= 0 }
        }
    }

    // MARK: 提示词注入汇总

    /// 汇总当前会话所有模块对提示词的注入（Guide、权威检定结果等）。
    func activePromptInjections(for session: SessionItem?) -> [PromptInjection] {
        guard let session else { return [] }
        var out: [PromptInjection] = []
        for g in session.guideQueue where g.remainingTurns > 0 {
            out.append(PromptInjection(
                id: "guide-\(g.id)",
                title: "剧情指引（剩余 \(g.remainingTurns) 轮）",
                content: g.text + "\n请在本轮正文中自然落实这条指引，不要直接暴露指引元信息。",
                priority: 85,
                position: "system",
                depth: 0,
                role: "system",
                maxTokens: 300
            ))
        }
        if let last = session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext }) {
            let results = session.autoCheckResults.filter { $0.messageId == last.id }
            if !results.isEmpty {
                out.append(PromptInjection(
                    id: "auto-check-\(last.id)",
                    title: "权威检定结果",
                    content: AutoCheckEngine.authoritativeInstruction(results: results),
                    priority: 95,
                    position: "system",
                    depth: 0,
                    role: "system",
                    maxTokens: 320
                ))
            }
        }
        out.append(contentsOf: scriptPromptInjections(for: session))
        out.append(contentsOf: compassPromptInjections(for: session))
        if npcProfileInjection, !session.npcProfiles.isEmpty {
            let recent = session.messages.suffix(4).map { MessageTextSanitizer.displayText($0.content) }.joined(separator: "\n")
            let block = NPCProfileEngine.injectionBlock(profiles: session.npcProfiles, recentText: recent)
            if !block.isEmpty {
                out.append(PromptInjection(id: "npc-profiles", title: "人物档案", content: block, priority: 70, position: "system", depth: 0, role: "system", maxTokens: 400))
            }
        }
        return out
    }

    // MARK: 工具用辅助读取

    func lastAssistantMessageFor(sessionKey: String) -> ChatMessage? {
        sessions.first(where: { $0.key == sessionKey })?.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })
    }
}