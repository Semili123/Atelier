import Foundation

// MARK: - 命运之骰规则内核（移植自 dsh-tavern-fate-dice / dice-engine.js，MIT）
// 四种检定骰制：2d6 叙事渐进 / 1d10 技能阶梯 / 1d20 经典阶梯 / 1d100 百分阈值
// 五档结果：大成功 / 成功 / 代价成功 / 失败 / 大失败；支持实力碾压免骰、交锋对抗、自由骰表达式与宿命序列骰带。

struct FateRollOutcome: Equatable {
    var rule: String
    var difficulty: String
    var dice: [Int]
    var rawTotal: Int
    var total: Int
    var target: Int
    var tier: String
    var skillBonus: Int
    var modifier: Int
    var modifierEffect: Int
}

struct FateCheckResult: Equatable {
    var rule: String
    var sides: Int
    var checkName: String
    var skillBonus: Int
    var modifier: Int
    var modifierEffect: Int
    var difficulty: String
    var difficultyLabel: String
    var dice: [Int]
    var rawTotal: Int
    var total: Int
    var target: Int
    var tier: String
    var tierLabel: String
    var checkType: String
    var autoSuccess: Bool
    var reason: String
    var rivalDice: [Int] = []
    var rivalBonus: Int = 0
    var rivalTotal: Int = 0
    var margin: Int? = nil
    var counterAttack: Bool = false
    var hidden: Bool = false
    var tapeSymbol: String = ""

    var displayLine: String {
        let faces = dice.isEmpty ? "免骰" : "[" + dice.map(String.init).joined(separator: ", ") + "]"
        let modText = modifierEffect == 0 ? "" : (modifierEffect > 0 ? "+\(modifierEffect)" : "\(modifierEffect)")
        var line = "\(checkName)（\(FateDiceEngine.ruleLabel(rule)) · \(difficultyLabel)）：\(faces)\(modText) → 合计 \(total) / 目标 \(target) → \(tierLabel)"
        if checkType == "contest", margin != nil {
            line += "（对抗：对手 \(rivalDice.map(String.init).joined(separator: "+"))\(rivalBonus >= 0 ? "+" : "")\(rivalBonus)=\(rivalTotal)，差值 \(margin ?? 0)）"
        }
        if autoSuccess { line = "\(checkName)（\(FateDiceEngine.ruleLabel(rule)) · \(difficultyLabel)）：稳妥达成（能力稳压免骰）" }
        return line
    }

    func toDict() -> [String: Any] {
        var d: [String: Any] = [
            "ok": true, "rule": rule, "sides": sides, "checkName": checkName, "skillBonus": skillBonus,
            "modifier": modifier, "modifierEffect": modifierEffect, "difficulty": difficulty, "difficultyLabel": difficultyLabel,
            "dice": dice, "rawTotal": rawTotal, "total": total, "target": target, "tier": tier, "tierLabel": tierLabel,
            "checkType": checkType, "autoSuccess": autoSuccess, "reason": reason, "detail": displayLine
        ]
        if !rivalDice.isEmpty { d["rivalDice"] = rivalDice; d["rivalBonus"] = rivalBonus; d["rivalTotal"] = rivalTotal }
        if let margin { d["margin"] = margin }
        d["counterAttack"] = counterAttack
        if !tapeSymbol.isEmpty { d["tapeSymbol"] = tapeSymbol }
        return d
    }
}

struct FateTapeSlot: Equatable {
    var index: Int
    var symbol: String
    var dice: [Int]
    var rawTotal: Int
}

struct FateTape: Equatable {
    var rule: String
    var sides: Int
    var startIndex: Int
    var slots: [FateTapeSlot]
}

struct FateExpressionResult: Equatable {
    var expression: String
    var count: Int
    var sides: Int
    var dice: [Int]
    var bonus: Int
    var total: Int
}

enum FateDiceEngine {
    static let rules = ["2d6", "d10", "d20", "d100"]
    static let difficultyTiers = ["trivial", "easy", "moderate", "hard", "extreme"]
    static let outcomeTiers = ["critical", "success", "costly", "failure", "fumble"]

    static let difficultyLabels: [String: String] = ["trivial": "极易", "easy": "容易", "moderate": "中等", "hard": "困难", "extreme": "极难"]
    static let outcomeLabels: [String: String] = ["critical": "大成功", "success": "成功", "costly": "代价成功", "failure": "失败", "fumble": "大失败"]
    static let ruleLabels: [String: String] = ["2d6": "2d6 叙事渐进", "d10": "1d10 技能阶梯", "d20": "1d20 经典阶梯", "d100": "1d100 百分阈值"]

    static let ruleTargets: [String: [String: Int]] = [
        "2d6": ["trivial": 5, "easy": 6, "moderate": 7, "hard": 8, "extreme": 10],
        "d10": ["trivial": 3, "easy": 5, "moderate": 7, "hard": 9, "extreme": 11],
        "d20": ["trivial": 5, "easy": 10, "moderate": 15, "hard": 20, "extreme": 25],
        "d100": ["trivial": 95, "easy": 80, "moderate": 60, "hard": 40, "extreme": 20]
    ]

    static let skillBudget: [String: (min: Int, max: Int)] = [
        "2d6": (-2, 4), "d10": (-2, 10), "d20": (-4, 20), "d100": (-20, 100)
    ]
    static let sidesByRule: [String: Int] = ["2d6": 6, "d10": 10, "d20": 20, "d100": 100]
    static let rivalBonusByRule: [String: [String: Int]] = [
        "2d6": ["trivial": -2, "easy": -1, "moderate": 0, "hard": 2, "extreme": 4],
        "d10": ["trivial": -2, "easy": -1, "moderate": 0, "hard": 2, "extreme": 4],
        "d20": ["trivial": -3, "easy": -1, "moderate": 0, "hard": 3, "extreme": 6],
        "d100": ["trivial": -15, "easy": -8, "moderate": 0, "hard": 12, "extreme": 25]
    ]
    static let tapeSymbols = ["①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧"]

    static func ruleLabel(_ rule: String) -> String { ruleLabels[normalizeRule(rule)] ?? "2d6 叙事渐进" }
    static func normalizeRule(_ rule: String) -> String { rules.contains(rule) ? rule : "2d6" }
    static func normalizeDifficulty(_ difficulty: String) -> String { difficultyTiers.contains(difficulty) ? difficulty : "moderate" }
    static func ruleSides(_ rule: String) -> Int { sidesByRule[normalizeRule(rule)] ?? 6 }
    static func clamp(_ value: Double, _ mn: Double, _ mx: Double) -> Double { max(mn, min(mx, value.isFinite ? value : 0)) }
    static func clampModifier(_ value: Double) -> Int { Int(clamp(value, -8, 8).rounded(.towardZero)) }
    static func clampSkillBonus(_ value: Double, rule: String) -> Int {
        let spec = skillBudget[normalizeRule(rule)] ?? (-2, 4)
        return Int(clamp(value, Double(spec.min), Double(spec.max)).rounded(.towardZero))
    }

    /// 把中文 / 英文难度标签归一为五档 key。
    static func normalizeDifficultyLabel(_ raw: String) -> String {
        let d = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if difficultyTiers.contains(d) { return d }
        if d.contains("极难") || d.contains("extreme") || d.contains("史诗") { return "extreme" }
        if d.contains("困难") || d.contains("hard") { return "hard" }
        if d.contains("极易") || d.contains("trivial") { return "trivial" }
        if d.contains("容易") || d.contains("简单") || d.contains("easy") { return "easy" }
        return "moderate"
    }

    static func shiftDifficulty(_ difficulty: String, deltaSteps: Int) -> String {
        let idx = difficultyTiers.firstIndex(of: normalizeDifficulty(difficulty)) ?? 2
        return difficultyTiers[max(0, min(difficultyTiers.count - 1, idx + deltaSteps))]
    }

    static func resolveTarget(rule: String, difficulty: String, customTarget: Double?) -> Int {
        let base = ruleTargets[rule]?[difficulty] ?? 7
        guard let custom = customTarget, custom.isFinite else { return base }
        if rule == "d100" { return Int(clamp(custom, 5, 99).rounded(.towardZero)) }
        return max(1, Int(custom.rounded(.towardZero)))
    }

    private static func isNaturalCrit(_ rule: String, _ faces: [Int], _ raw: Int) -> Bool {
        if rule == "2d6" { return faces.count == 2 && faces[0] == 6 && faces[1] == 6 }
        if rule == "d100" { return raw <= 5 }
        return raw == sidesByRule[rule]
    }

    private static func isNaturalFumble(_ rule: String, _ faces: [Int], _ raw: Int) -> Bool {
        if rule == "2d6" { return faces.count == 2 && faces[0] == 1 && faces[1] == 1 }
        if rule == "d100" { return raw >= 96 }
        return raw == 1
    }

    /// 按规则投出一组骰面；draw(upper) 返回 0..<upper。
    static func drawRuleDice(rule: String, draw: (Int) -> Int = { AutoCheckEngine.secureRandomInt(upper: $0) }) -> [Int] {
        let r = normalizeRule(rule)
        if r == "2d6" { return [draw(6) + 1, draw(6) + 1] }
        let sides = sidesByRule[r] ?? 6
        return [draw(sides) + 1]
    }

    /// 纯函数裁定：不投骰，把骰面 + 技能加值 + 情景修正 + 难度换算成五档结果。
    static func evaluateOutcome(rule: String = "2d6", dice: [Int], skillBonus: Double = 0, modifier: Double = 0, difficulty: String = "moderate", customTarget: Double? = nil) -> FateRollOutcome {
        let activeRule = normalizeRule(rule)
        let diff = normalizeDifficulty(difficulty)
        let faces = dice.map { Int($0) }
        let rawTotal = faces.reduce(0, +)
        let skill = clampSkillBonus(skillBonus, rule: activeRule)
        let mod = clampModifier(modifier)
        var target = resolveTarget(rule: activeRule, difficulty: diff, customTarget: customTarget)
        var total = rawTotal + skill + mod
        var tier = "failure"

        if activeRule == "d100" {
            target = Int(clamp(Double(target + skill + mod * 5), 5, 99).rounded(.towardZero))
            total = rawTotal
            if rawTotal <= 5 { tier = "critical" }
            else if rawTotal >= 96 { tier = "fumble" }
            else if rawTotal <= target { tier = "success" }
            else if rawTotal <= min(95, target + 10) { tier = "costly" }
        } else if activeRule == "d10" || activeRule == "d20" {
            let sides = sidesByRule[activeRule] ?? 20
            let naturalMax = rawTotal == sides
            let naturalOne = rawTotal == 1
            if activeRule == "d20" && naturalMax { tier = "critical" }
            else if activeRule == "d20" && naturalOne { tier = "fumble" }
            else if (naturalMax && total >= target - 2) || total >= target + Int(ceil(Double(sides) * 0.25)) { tier = "critical" }
            else if activeRule == "d10" && naturalOne && total < target { tier = "fumble" }
            else if total >= target { tier = "success" }
            else if total >= target - 2 { tier = "costly" }
        } else {
            let shift = target - 7
            if isNaturalCrit("2d6", faces, rawTotal) || total >= 12 + max(0, shift) { tier = "critical" }
            else if isNaturalFumble("2d6", faces, rawTotal) || total <= 3 + min(0, shift) { tier = "fumble" }
            else if total >= 10 + shift { tier = "success" }
            else if total >= 7 + shift { tier = "costly" }
        }

        return FateRollOutcome(rule: activeRule, difficulty: diff, dice: faces, rawTotal: rawTotal, total: total, target: target, tier: tier, skillBonus: skill, modifier: mod, modifierEffect: activeRule == "d100" ? mod * 5 : mod)
    }

    /// 实力碾压免掷骰判断（Take-0）。
    static func canAutoSucceed(rule: String = "2d6", skillBonus: Double = 0, modifier: Double = 0, difficulty: String = "moderate", customTarget: Double? = nil, checkType: String = "normal", allowAutoSuccess: Bool = true) -> Bool {
        if !allowAutoSuccess || checkType == "contest" { return false }
        let diff = normalizeDifficulty(difficulty)
        if diff != "trivial" && diff != "easy" { return false }
        let activeRule = normalizeRule(rule)
        let skill = clampSkillBonus(skillBonus, rule: activeRule)
        let mod = clampModifier(modifier)
        let target = resolveTarget(rule: activeRule, difficulty: diff, customTarget: customTarget)
        if activeRule == "d100" {
            return Int(clamp(Double(target + skill + mod * 5), 5, 99).rounded(.towardZero)) >= 96 && skill + mod * 5 >= 10
        }
        let floorRoll = activeRule == "2d6" ? 2 : 1
        return floorRoll + skill + mod >= target
    }

    /// 交锋对抗裁定：我方与对手各掷一轮，按净差值决定压制、拼平或反击。
    static func evaluateContestOutcome(rule: String = "2d6", dice: [Int], rivalDice: [Int], skillBonus: Double = 0, modifier: Double = 0, difficulty: String = "moderate", rivalBonus: Double? = nil) -> (tier: String, allyTotal: Int, rivalTotal: Int, margin: Int, rivalBonus: Int, modifierEffect: Int) {
        let activeRule = normalizeRule(rule)
        let diff = normalizeDifficulty(difficulty)
        let allyRaw = dice.reduce(0, +)
        let rivalRaw = rivalDice.reduce(0, +)
        let skill = clampSkillBonus(skillBonus, rule: activeRule)
        let mod = clampModifier(modifier)
        let rBonus: Int
        if let rivalBonus, rivalBonus.isFinite { rBonus = Int(rivalBonus.rounded(.towardZero)) }
        else { rBonus = rivalBonusByRule[activeRule]?[diff] ?? 0 }

        var allyTotal: Int
        var rivalTotal: Int
        var margin: Int
        if activeRule == "d100" {
            allyTotal = allyRaw
            rivalTotal = rivalRaw
            let allyThreshold = Int(clamp(50 + Double(skill) + Double(mod) * 5, 10, 95).rounded(.towardZero))
            let rivalThreshold = Int(clamp(50 + Double(rBonus), 10, 95).rounded(.towardZero))
            margin = (allyThreshold - allyRaw) - (rivalThreshold - rivalRaw)
        } else {
            allyTotal = allyRaw + skill + mod
            rivalTotal = rivalRaw + rBonus
            margin = allyTotal - rivalTotal
        }

        let bigLead = activeRule == "d100" ? 25 : (activeRule == "d20" ? 7 : 4)
        var tier = "failure"
        if (isNaturalCrit(activeRule, dice, allyRaw) && margin >= 0) || margin >= bigLead { tier = "critical" }
        else if margin > 0 { tier = "success" }
        else if margin == 0 { tier = "costly" }
        else if (isNaturalFumble(activeRule, dice, allyRaw) && margin < 0) || (isNaturalCrit(activeRule, rivalDice, rivalRaw) && margin < 0) || margin <= -bigLead { tier = "fumble" }

        return (tier, allyTotal, rivalTotal, margin, rBonus, activeRule == "d100" ? mod * 5 : mod)
    }

    /// 执行一次密码学级真随机检定（支持实力碾压免骰与交锋双边对抗）。
    static func rollCheck(rule: String = "2d6", difficulty: String = "moderate", checkName: String = "行动", skillBonus: Double = 0, modifier: Double = 0, customTarget: Double? = nil, checkType: String = "normal", rivalBonus: Double? = nil, allowAutoSuccess: Bool = true, forceRoll: Bool = false, hidden: Bool = false, reason: String = "", draw: (Int) -> Int = { AutoCheckEngine.secureRandomInt(upper: $0) }) -> FateCheckResult {
        let activeRule = normalizeRule(rule)
        let diff = normalizeDifficulty(difficulty)
        let rawName = checkName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = rawName.isEmpty ? "行动" : (String(rawName.replacingOccurrences(of: "检定", with: "").prefix(16)).isEmpty ? "行动" : String(rawName.replacingOccurrences(of: "检定", with: "").prefix(16)))
        let skill = clampSkillBonus(skillBonus, rule: activeRule)
        let mod = clampModifier(modifier)
        let type = (checkType == "contest" && !hidden) ? "contest" : "normal"

        if !forceRoll && canAutoSucceed(rule: activeRule, skillBonus: skillBonus, modifier: modifier, difficulty: diff, customTarget: customTarget, checkType: type, allowAutoSuccess: allowAutoSuccess) {
            let target = resolveTarget(rule: activeRule, difficulty: diff, customTarget: customTarget)
            let floorTotal: Int
            if activeRule == "d100" { floorTotal = Int(clamp(Double(target + skill + mod * 5), 5, 99).rounded(.towardZero)) }
            else { floorTotal = (activeRule == "2d6" ? 2 : 1) + skill + mod }
            return FateCheckResult(rule: activeRule, sides: ruleSides(activeRule), checkName: name, skillBonus: skill, modifier: mod, modifierEffect: activeRule == "d100" ? mod * 5 : mod, difficulty: diff, difficultyLabel: difficultyLabels[diff] ?? "中等", dice: [], rawTotal: 0, total: floorTotal, target: target, tier: "success", tierLabel: "稳妥达成", checkType: "auto", autoSuccess: true, reason: reason.isEmpty ? "角色能力稳压当前阻力，直接达成无需掷骰" : reason + "（能力稳压 · 免骰直通）")
        }

        if type == "contest" {
            let allyDice = drawRuleDice(rule: activeRule, draw: draw)
            let rival = drawRuleDice(rule: activeRule, draw: draw)
            let ev = evaluateContestOutcome(rule: activeRule, dice: allyDice, rivalDice: rival, skillBonus: skillBonus, modifier: modifier, difficulty: diff, rivalBonus: rivalBonus)
            return FateCheckResult(rule: activeRule, sides: ruleSides(activeRule), checkName: name, skillBonus: skill, modifier: mod, modifierEffect: ev.modifierEffect, difficulty: diff, difficultyLabel: difficultyLabels[diff] ?? "中等", dice: allyDice, rawTotal: allyDice.reduce(0, +), total: ev.allyTotal, target: ev.rivalTotal, tier: ev.tier, tierLabel: outcomeLabels[ev.tier] ?? "失败", checkType: "contest", autoSuccess: false, reason: reason, rivalDice: rival, rivalBonus: ev.rivalBonus, rivalTotal: ev.rivalTotal, margin: ev.margin, counterAttack: ev.margin < 0)
        }

        let dice = drawRuleDice(rule: activeRule, draw: draw)
        let ev = evaluateOutcome(rule: activeRule, dice: dice, skillBonus: skillBonus, modifier: modifier, difficulty: diff, customTarget: customTarget)
        return FateCheckResult(rule: activeRule, sides: ruleSides(activeRule), checkName: name, skillBonus: skill, modifier: mod, modifierEffect: ev.modifierEffect, difficulty: diff, difficultyLabel: difficultyLabels[diff] ?? "中等", dice: dice, rawTotal: ev.rawTotal, total: ev.total, target: ev.target, tier: ev.tier, tierLabel: outcomeLabels[ev.tier] ?? "失败", checkType: "normal", autoSuccess: false, reason: reason)
    }

    /// 多检定档位短板聚合：只要有一项垫底就按最差项算（大失败 > 失败 > 代价成功 > 大成功）。
    static func aggregateRollTier(_ tiers: [String]) -> String {
        let list = tiers.filter { outcomeTiers.contains($0) }
        if list.isEmpty { return "success" }
        if list.count == 1 { return list[0] }
        for tier in ["fumble", "failure", "costly", "critical"] where list.contains(tier) { return tier }
        return "success"
    }

    /// 生成一轮「宿命序列」预掷密码学真骰带。
    static func generateFateTape(rule: String = "2d6", count: Int = 6, startIndex: Int = 1, draw: (Int) -> Int = { AutoCheckEngine.secureRandomInt(upper: $0) }) -> FateTape {
        let activeRule = normalizeRule(rule)
        let start = max(1, min(tapeSymbols.count, startIndex))
        let size = max(1, min(tapeSymbols.count - start + 1, count))
        var slots: [FateTapeSlot] = []
        for i in 0..<size {
            let idx = start + i
            let dice = drawRuleDice(rule: activeRule, draw: draw)
            slots.append(FateTapeSlot(index: idx, symbol: tapeSymbols[idx - 1], dice: dice, rawTotal: dice.reduce(0, +)))
        }
        return FateTape(rule: activeRule, sides: ruleSides(activeRule), startIndex: start, slots: slots)
    }

    /// 从正文里解析 `<!-- fate-dice-tape: ① check=侦查 diff=hard mod=2 -->` 使用标记，要求从 startIndex 起顺位连续取用。
    static func parseAllTapeUsagesFromText(_ text: String, tape: FateTape?, maxCount: Int? = nil) -> [FateCheckResult] {
        guard let tape, !tape.slots.isEmpty, !text.isEmpty else { return [] }
        guard let re = try? NSRegularExpression(pattern: "<!--\\s*fate-dice-tape:\\s*([^>]+?)\\s*-->", options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }
        var expected = max(1, tape.startIndex)
        let limit = max(1, min(maxCount ?? tape.slots.count, tape.slots.count))
        var out: [FateCheckResult] = []
        for m in matches {
            if out.count >= limit { break }
            let body = ns.substring(with: m.range(at: 1))
            guard let slotMatch = firstMatch(body, pattern: "([①②③④⑤⑥⑦⑧]|\\d+)") else { break }
            guard let slot = tape.slots.first(where: { $0.symbol == slotMatch || String($0.index) == slotMatch }) else { break }
            guard slot.index == expected else { break }
            expected += 1
            let checkName = (firstMatch(body, pattern: "check=([^|;,\\s]+)") ?? "宿命检定").replacingOccurrences(of: "检定", with: "")
            let diffRaw = firstMatch(body, pattern: "diff=(trivial|easy|moderate|hard|extreme)", caseInsensitive: true) ?? "moderate"
            let diff = normalizeDifficulty(diffRaw.lowercased())
            let modVal = Double(firstMatch(body, pattern: "mod=(-?\\d+)") ?? "0") ?? 0
            let skill = clampSkillBonus(modVal, rule: tape.rule)
            let ev = evaluateOutcome(rule: tape.rule, dice: slot.dice, skillBonus: Double(skill), modifier: 0, difficulty: diff, customTarget: nil)
            let name = checkName.isEmpty ? "宿命" : String(checkName.prefix(16))
            out.append(FateCheckResult(rule: tape.rule, sides: tape.sides, checkName: name, skillBonus: skill, modifier: 0, modifierEffect: ev.modifierEffect, difficulty: diff, difficultyLabel: difficultyLabels[diff] ?? "中等", dice: slot.dice, rawTotal: slot.rawTotal, total: ev.total, target: ev.target, tier: ev.tier, tierLabel: outcomeLabels[ev.tier] ?? "失败", checkType: "tape", autoSuccess: false, reason: "宿命序列 \(slot.symbol) 顺位取骰", tapeSymbol: slot.symbol))
        }
        return out
    }

    private static func firstMatch(_ s: String, pattern: String, caseInsensitive: Bool = false) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    /// 解析并投掷自由骰子表达式（如 "2d6+3"、"d20-1"、"1d100"）。
    static func rollExpression(_ expression: String, draw: (Int) -> Int = { AutoCheckEngine.secureRandomInt(upper: $0) }) -> FateExpressionResult? {
        let clean = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let re = try? NSRegularExpression(pattern: "^(\\d{0,2})d(\\d{1,4})(?:\\s*([+-])\\s*(\\d{1,4}))?$", options: [.caseInsensitive]) else { return nil }
        let ns = clean as NSString
        guard let m = re.firstMatch(in: clean, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String { m.range(at: i).location != NSNotFound ? ns.substring(with: m.range(at: i)) : "" }
        let countRaw = group(1)
        let count = max(1, min(20, Int(countRaw.isEmpty ? "1" : countRaw) ?? 1))
        let sides = max(2, min(1000, Int(group(2)) ?? 6))
        let sign = group(3)
        let bonusMag = Int(group(4)) ?? 0
        let bonus = sign == "-" ? -bonusMag : bonusMag
        let dice = (0..<count).map { _ in draw(sides) + 1 }
        let normalized = "\(count)d\(sides)" + (bonus == 0 ? "" : (bonus > 0 ? "+\(bonus)" : "\(bonus)"))
        return FateExpressionResult(expression: normalized, count: count, sides: sides, dice: dice, bonus: bonus, total: dice.reduce(0, +) + bonus)
    }
}