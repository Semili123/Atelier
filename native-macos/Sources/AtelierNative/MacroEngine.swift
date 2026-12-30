import Foundation

struct MacroContext {
    var charName: String = "角色"
    var userName: String = "玩家"
    var description: String = ""
    var personality: String = ""
    var scenario: String = ""
    var persona: String = ""
    var systemPrompt: String = ""
    var postHistory: String = ""
    var examples: String = ""
    var charVersion: String = ""
    var creatorNotes: String = ""
    var lastMessage: String = ""
    var lastUserMessage: String = ""
    var lastCharMessage: String = ""
    var variables: [String: String] = [:]
    var now: Date = Date()
    var randomProvider: ([String]) -> String = { options in options.randomElement() ?? "" }
    var firstMessage: String = ""
    var lastMessageId: Int = 0
    var messageCount: Int = 0
    var userPersona: String = ""
    var idleDurationSeconds: Int = 0
    var isGroup: Bool = false
}

enum MacroEngine {
    /// 仅替换玩家/角色称呼类宏（`{{user}}`、`<user>`、`<USER>`、`{{char}}`、`<char>`、`<BOT>`），
    /// 不执行 EJS/变量/条件宏。用于开场白落盘、历史消息送入提示词、正文渲染与模型输出兜底，
    /// 避免角色卡里小写 `<user>` 占位符以原文残留在对话或回复中。
    static func resolveIdentity(_ input: String, charName: String, userName: String) -> String {
        guard !input.isEmpty else { return input }
        let c = charName.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let charNameSafe = c.isEmpty ? "角色" : c
        let userNameSafe = u.isEmpty ? "玩家" : u
        var out = input
        for key in ["{{user}}", "<USER>", "<user>"] {
            out = out.replacingOccurrences(of: key, with: userNameSafe, options: [.caseInsensitive])
        }
        for key in ["{{char}}", "<BOT>", "<CHAR>", "<char>"] {
            out = out.replacingOccurrences(of: key, with: charNameSafe, options: [.caseInsensitive])
        }
        return out
    }

    static func resolve(_ input: String, context: inout MacroContext) -> String {
        var text = applyVariableDirectives(input, context: &context)
        for _ in 0..<8 {
            let next = replaceOnce(text, context: &context)
            if next == text { break }
            text = next
        }
        return text
    }

    private static func replaceOnce(_ input: String, context: inout MacroContext) -> String {
        var out = input
        // 惰性/注释宏：{{// ...}} 与 {{/* ... */}}
        out = replaceRegex(out, pattern: #"\{\{//[\s\S]*?\}\}"#, with: "")
        out = replaceRegex(out, pattern: #"\{\{/\*[\s\S]*?\*/\}\}"#, with: "")

        // 条件块 {{#if cond}}...{{else}}...{{/if}}（非嵌套）
        if let re = try? NSRegularExpression(pattern: #"\{\{#if\s+([^}]+)\}\}([\s\S]*?)(?:\{\{else\}\}([\s\S]*?))?\{\{/if\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            let matches = re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                let cond = ns.substring(with: m.range(at: 1))
                let thenPart = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
                let elsePart = m.range(at: 3).location == NSNotFound ? "" : ns.substring(with: m.range(at: 3))
                let chosen = evaluateCondition(cond, context: context) ? thenPart : elsePart
                let range = m.range(at: 0)
                if range.location != NSNotFound { out = (out as NSString).replacingCharacters(in: range, with: chosen) }
            }
        }

        // {{if::cond::then::else}}
        if let re = try? NSRegularExpression(pattern: #"\{\{if::([^}]*)::([\s\S]*?)\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            let matches = re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                let body = ns.substring(with: m.range(at: 1))
                let parts = splitTopLevel(body, by: "::")
                guard parts.count >= 2 else { continue }
                let cond = parts[0], thenPart = parts[1], elsePart = parts.count > 2 ? parts[2] : ""
                let chosen = evaluateCondition(cond, context: context) ? thenPart : elsePart
                let range = m.range(at: 0)
                if range.location != NSNotFound { out = (out as NSString).replacingCharacters(in: range, with: chosen) }
            }
        }

        // {{random::a,b,c}} / {{pick::...}} / {{roll:1d20+2}}
        if let re = try? NSRegularExpression(pattern: #"\{\{(?:random|pick)::([\s\S]*?)\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let body = ns.substring(with: m.range(at: 1))
                let options = splitTopLevel(body, by: ",")
                let chosen = context.randomProvider(options.isEmpty ? [""] : options)
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: chosen)
            }
        }
        if let re = try? NSRegularExpression(pattern: #"\{\{roll:([^}]+)\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let spec = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: String(rollDice(spec)))
            }
        }

        // 变量指令
        out = replaceRegex(out, pattern: #"\{\{setvar::([^:}]+)::([\s\S]*?)\}\}"#, with: "", handler: { body, context in
            let parts = body.components(separatedBy: "::")
            if parts.count >= 2 { context.variables[parts[0].trimmingCharacters(in: .whitespaces)] = parts.dropFirst().joined(separator: "::") }
            return ""
        })
        out = replaceRegex(out, pattern: #"\{\{addvar::([^}]+)\}\}"#, with: "", handler: { body, context in
            let parts = body.components(separatedBy: "::")
            guard parts.count >= 2 else { return "" }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let delta = parts.dropFirst().joined(separator: "::")
            let old = context.variables[key] ?? "0"
            context.variables[key] = "\(old)\(delta)"
            return ""
        })
        out = replaceRegex(out, pattern: #"\{\{incvar::([^}]+)\}\}"#, with: "", handler: { body, context in
            let key = body.trimmingCharacters(in: .whitespaces)
            let n = Int(context.variables[key] ?? "0") ?? 0
            context.variables[key] = String(n + 1)
            return String(n + 1)
        })
        out = replaceRegex(out, pattern: #"\{\{decvar::([^}]+)\}\}"#, with: "", handler: { body, context in
            let key = body.trimmingCharacters(in: .whitespaces)
            let n = Int(context.variables[key] ?? "0") ?? 0
            context.variables[key] = String(n - 1)
            return String(n - 1)
        })
        out = replaceRegex(out, pattern: #"\{\{getvar::([^}]+)\}\}"#, with: "", handler: { body, context in context.variables[body.trimmingCharacters(in: .whitespaces)] ?? "" })
        out = replaceRegex(out, pattern: #"\{\{var:([^}]+)\}\}"#, with: "", handler: { body, context in context.variables[body.trimmingCharacters(in: .whitespaces)] ?? "" })

        // 扩展宏（B2）：无参 random / pick、newline::、reverse:、weekday、isotime、idle_duration、time_UTC±n、userPersona、firstMessage、lastMessageId
        if let re = try? NSRegularExpression(pattern: #"\{\{random\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let v = Int.random(in: 0...99)
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: String(v))
            }
        }
        if let re = try? NSRegularExpression(pattern: #"\{\{pick\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let pick = context.randomProvider(["0", "1"])
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: pick)
            }
        }
        if let re = try? NSRegularExpression(pattern: #"\{\{newline::([^}]*)\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let n = max(1, min(10, Int(ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)) ?? 1))
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: String(repeating: "\n", count: n))
            }
        }
        if let re = try? NSRegularExpression(pattern: #"\{\{reverse:([^}]*)\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let body = ns.substring(with: m.range(at: 1))
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: String(body.reversed()))
            }
        }
        if let re = try? NSRegularExpression(pattern: #"\{\{time_UTC([+-]\d{1,2})\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let offStr = ns.substring(with: m.range(at: 1))
                let offset = Int(offStr) ?? 0
                let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "HH:mm"
                f.timeZone = TimeZone(secondsFromGMT: offset * 3600)
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: f.string(from: context.now))
            }
        }
        // 时间日期
        let dfDate = DateFormatter(); dfDate.locale = Locale(identifier: "zh_CN"); dfDate.dateFormat = "yyyy-MM-dd"
        let dfTime = DateFormatter(); dfTime.locale = Locale(identifier: "zh_CN"); dfTime.dateFormat = "HH:mm"
        let dfWeekday = DateFormatter(); dfWeekday.locale = Locale(identifier: "zh_CN"); dfWeekday.dateFormat = "EEEE"
        let dfISO = ISO8601DateFormatter(); dfISO.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var idleH = 0, idleM = 0, idleS = 0
        if context.idleDurationSeconds > 0 { idleH = context.idleDurationSeconds / 3600; idleM = (context.idleDurationSeconds % 3600) / 60; idleS = context.idleDurationSeconds % 60 }
        let simple: [(String, String)] = [
            ("{{weekday}}", dfWeekday.string(from: context.now)),
            ("{{isotime}}", dfISO.string(from: context.now)),
            ("{{idle_duration}}", String(format: "%02d:%02d:%02d", idleH, idleM, idleS)),
            ("{{firstMessage}}", context.firstMessage),
            ("{{lastMessageId}}", String(context.lastMessageId)),
            ("{{messageCount}}", String(context.messageCount)),
            ("{{lastMessageCount}}", String(context.messageCount)),
            ("{{userPersona}}", context.userPersona),
            ("{{char}}", context.charName), ("{{user}}", context.userName),
            ("<BOT>", context.charName), ("<USER>", context.userName), ("<CHAR>", context.charName),
            ("{{description}}", context.description), ("{{personality}}", context.personality),
            ("{{scenario}}", context.scenario), ("{{persona}}", context.persona),
            ("{{charPrompt}}", context.systemPrompt), ("{{charInstruction}}", context.postHistory),
            ("{{examples}}", context.examples), ("{{mesExamples}}", context.examples),
            ("{{charVersion}}", context.charVersion), ("{{creatorNotes}}", context.creatorNotes),
            ("{{lastMessage}}", context.lastMessage), ("{{lastUserMessage}}", context.lastUserMessage),
            ("{{lastCharMessage}}", context.lastCharMessage),
            ("{{time}}", dfTime.string(from: context.now)), ("{{date}}", dfDate.string(from: context.now)),
            ("{{newline}}", "\n"), ("{{noop}}", ""), ("{{trim}}", "")
        ]
        for (key, value) in simple { out = out.replacingOccurrences(of: key, with: value, options: [.caseInsensitive]) }
        out = out.replacingOccurrences(of: "{{trim}}", with: "")
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        return out
    }

    private static func replaceRegex(_ input: String, pattern: String, with: String, handler: ((String, inout MacroContext) -> String)? = nil) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return input }
        let ns = input as NSString
        let matches = re.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        var out = input
        for m in matches.reversed() {
            let body = m.numberOfRanges > 1 ? ns.substring(with: m.range(at: 1)) : ""
            var tmp = MacroContext()
            let replacement = handler?(body, &tmp) ?? with
            // handler 对 context 的修改需回传，这里通过 inout wrapper 的特殊约定在外部处理；见 resolve 中的变量宏分支。
            out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: replacement)
        }
        return out
    }

    // 用于保留 inout context 的变量宏处理：独立实现避免临时副本问题。
    static func applyVariableDirectives(_ input: String, context: inout MacroContext) -> String {
        var out = input
        if let re = try? NSRegularExpression(pattern: #"\{\{setvar::([^:}]+)::([\s\S]*?)\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                if m.numberOfRanges >= 3 {
                    let key = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                    let value = ns.substring(with: m.range(at: 2))
                    context.variables[key] = value
                }
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: "")
            }
        }
        func numeric(_ pattern: String, _ op: (Int) -> Int) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let key = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let n = Int(context.variables[key] ?? "0") ?? 0
                let v = op(n)
                context.variables[key] = String(v)
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: String(v))
            }
        }
        numeric(#"\{\{incvar::([^}]+)\}\}"#) { $0 + 1 }
        numeric(#"\{\{decvar::([^}]+)\}\}"#) { $0 - 1 }
        if let re = try? NSRegularExpression(pattern: #"\{\{getvar::([^}]+)\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let key = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: context.variables[key] ?? "")
            }
        }
        if let re = try? NSRegularExpression(pattern: #"\{\{var:([^}]+)\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let key = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: context.variables[key] ?? "")
            }
        }
        if let re = try? NSRegularExpression(pattern: #"\{\{addvar::([^}]+)\}\}"#, options: [.caseInsensitive]) {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let parts = ns.substring(with: m.range(at: 1)).components(separatedBy: "::")
                if parts.count >= 2 {
                    let key = parts[0].trimmingCharacters(in: .whitespaces)
                    context.variables[key] = (context.variables[key] ?? "0") + parts.dropFirst().joined(separator: "::")
                }
                out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: "")
            }
        }
        return out
    }

    static func splitTopLevel(_ s: String, by sep: String) -> [String] {
        // 仅按分隔符切分（支持 {{...}} 内部不切）
        var out: [String] = [], cur = "", depth = 0
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            if i + 1 < chars.count && chars[i] == "{" && chars[i + 1] == "{" { depth += 1; cur.append(chars[i]); cur.append(chars[i + 1]); i += 2; continue }
            if i + 1 < chars.count && chars[i] == "}" && chars[i + 1] == "}" { depth = max(0, depth - 1); cur.append(chars[i]); cur.append(chars[i + 1]); i += 2; continue }
            if depth == 0 && i + sep.count <= chars.count && String(chars[i..<(i + sep.count)]) == sep {
                out.append(cur); cur = ""; i += sep.count; continue
            }
            cur.append(chars[i]); i += 1
        }
        out.append(cur)
        return out
    }

    static func evaluateCondition(_ raw: String, context: MacroContext) -> Bool {
        let expr = raw.trimmingCharacters(in: .whitespaces)
        guard !expr.isEmpty else { return false }
        // 支持 == != >= <= > <
        for op in ["==", "!=", ">=", "<=", ">", "<"] {
            if let r = expr.range(of: op) {
                let left = String(expr[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                let right = String(expr[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                let lv = resolveValue(left, context: context), rv = resolveValue(right, context: context)
                switch op {
                case "==": return lv == rv
                case "!=": return lv != rv
                default:
                    let ln = Double(lv) ?? 0, rn = Double(rv) ?? 0
                    if op == ">=" { return ln >= rn }
                    if op == "<=" { return ln <= rn }
                    if op == ">" { return ln > rn }
                    return ln < rn
                }
            }
        }
        let v = resolveValue(expr, context: context)
        return !(v.isEmpty || v == "false" || v == "0" || v == "null" || v == "nil")
    }

    private static func resolveValue(_ s: String, context: MacroContext) -> String {
        let key = s.trimmingCharacters(in: .whitespaces)
        if let v = context.variables[key] { return v }
        var ctx = context
        return resolve(s, context: &ctx).trimmingCharacters(in: .whitespaces)
    }

    static func rollDice(_ spec: String) -> Int {
        let clean = spec.lowercased().replacingOccurrences(of: " ", with: "")
        // 1d6 / 1d20+2 / 2d6-1 / 20
        if let dRange = clean.range(of: "d") {
            let count = max(1, min(100, Int(clean[..<dRange.lowerBound]) ?? 1))
            let rest = clean[dRange.upperBound...]
            var sides = 6, modifier = 0
            var numPart = ""
            var modPart = ""
            var inMod = false
            for ch in rest {
                if ch == "+" || ch == "-" { inMod = true }
                if inMod { modPart.append(ch) } else { numPart.append(ch) }
            }
            sides = max(1, Int(numPart) ?? 6)
            modifier = Int(modPart) ?? 0
            var total = 0
            for _ in 0..<count { total += Int.random(in: 1...sides) }
            return max(0, total + modifier)
        }
        return Int(clean) ?? 0
    }
}

struct InjectionBlock {
    let content: String
    let depth: Int
    let role: String
    let name: String
    /// P1-08：世界书深度注入（position 4）在 ST 中对应 placement 5，覆盖按角色映射的默认 placement。
    var regexPlacement: Int? = nil
}

struct ResolvedWorld {
    var selected: [LoreEntry] = []
    var skipped: [LoreSkipDiag] = []
    var atDepth: [InjectionBlock] = []
    /// P3-01：position 7（outlet）词条，按标题/别名登记，供 `{{outlet::名称}}` 宏取用。
    var outlets: [String: String] = [:]
}

struct WorldEngine {
    static func resolve(
        entries: [LoreEntry],
        scanText: String,
        vectorQuery: String,
        vectorEnabled: Bool,
        tokenBudget: Int,
        maxEntries: Int = 24,
        messageCount: Int = 0,
        generationType: String = "normal",
        queryEmbedding: [Double]? = nil,
        entryEmbeddings: [String: [Double]] = [:],
        /// MVU 协议条目（变量规则/输出指令），预算内优先保留。
        protocolFormatIDs: Set<String> = [],
        protocolRuleIDs: Set<String> = [],
        /// 依赖当前状态变量渲染的 EJS 条目，优先于普通风味常驻。
        dynamicIDs: Set<String> = [],
        /// B2：ST automationId 过滤（非空时仅当集合包含才激活）
        automationIds: Set<String> = [],
        /// B2：同组加权评分的确定性种子（通常为扫描文本）
        groupScoringSeed: String = "",
        /// B1：按模型族校准 Token 估算
        model: String = "",
        /// P1-03：按历史消息回放 sticky/cooldown 状态（每条为一条历史消息的纯文本）
        historyTexts: [String] = [],
        scanDepth: Int = 2,
        /// P1-04：酒馆全局 recursive 开关（默认关）；关闭时只执行第一轮关键词扫描。
        recursive: Bool = false
    ) -> ResolvedWorld {
        var result = ResolvedWorld()
        var pool: [LoreEntry] = []
        var seen = Set<String>()
        for e in entries where e.enabled {
            // P1-04：去重按词条 id，避免同名或同内容的不同条目被错误合并。
            if seen.contains(e.id) { continue }
            seen.insert(e.id)
            pool.append(e)
        }
        guard !pool.isEmpty else { return result }

        // P1-03/07：sticky / cooldown / delay 统一按历史消息逐条回放。
        // 触发于 i：sticky 覆盖 [i, i+sticky]；cooldown 覆盖随后 cooldown 条；delay 从首次命中起等待 N 条。
        var forcedActive = Set<String>()
        var cooldownBlocked = Set<String>()
        var delayBlocked = Set<String>()
        if !historyTexts.isEmpty {
            let n = historyTexts.count
            for e in pool where !e.constant && (e.sticky > 0 || e.cooldown > 0 || e.delay > 0) {
                var activeUntil = -1
                var cooldownUntil = -1
                var pendingSince: Int? = nil
                var everActivated = false
                for i in 0..<n {
                    if i <= activeUntil { continue }
                    let hit = matchesKeys(e, in: historyTexts[i])
                    if i <= cooldownUntil {
                        // 冷却期间命中不触发、不排队 pending。
                        if hit { pendingSince = nil }
                        continue
                    }
                    if hit {
                        if pendingSince == nil { pendingSince = i }
                        let delay = max(0, e.delay)
                        if i - (pendingSince ?? i) >= delay {
                            activeUntil = i + max(0, e.sticky)
                            cooldownUntil = activeUntil + max(0, e.cooldown)
                            pendingSince = nil
                            everActivated = true
                        }
                    }
                }
                let last = n - 1
                if everActivated && last <= activeUntil {
                    forcedActive.insert(e.id)
                } else if everActivated && last <= cooldownUntil {
                    cooldownBlocked.insert(e.id)
                } else if pendingSince != nil {
                    delayBlocked.insert(e.id)
                }
            }
        } else if pool.contains(where: { !$0.constant && $0.delay > 0 }) {
            for e in pool where !e.constant && e.delay > 0 && matchesKeys(e, in: scanText) {
                delayBlocked.insert(e.id)
            }
        }
        var matching: [(LoreEntry, Int)] = []
        var checked = Set<Int>()
        var currentScan = scanText
        let maxDelayPass = pool.map { max(0, min(12, $0.delayUntilRecursion)) }.max() ?? 0
        let lastPass = recursive ? max(2, maxDelayPass) : 0
        for pass in 0...lastPass {
            var newMatches: [(LoreEntry, Int)] = []
            for (idx, e) in pool.enumerated() where !checked.contains(idx) {
                // P1-04：excludeRecursion 只阻止该条目在递归轮被激活；preventRecursion 改为阻断其内容进入递归扫描源。
                if pass > 0 && e.excludeRecursion { checked.insert(idx); continue }
                let content = e.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !content.isEmpty else { result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: "内容为空")); checked.insert(idx); continue }
                if !e.automationId.isEmpty && !automationIds.contains(e.automationId) {
                    if pass == 0 { result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: "自动化标签未激活（\(e.automationId)）")) }
                    checked.insert(idx); continue
                }
                if e.delayUntilRecursion > 0 && pass < e.delayUntilRecursion {
                    if pass == 0 { result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: "等待递归第 \(e.delayUntilRecursion) 层")) }
                    continue
                }
                if !matchesGeneration(e, generationType: generationType) {
                    if pass == 0 { result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: "触发类型不匹配（\(generationType)）")) }
                    checked.insert(idx); continue
                }
                if e.delay > 0 {
                    let blocked: Bool = e.constant ? (messageCount < e.delay) : delayBlocked.contains(e.id)
                    if blocked {
                        if pass == 0 {
                            let why = e.constant ? "延迟触发（需至少 \(e.delay) 条消息）" : "延迟效果（首次触发后需等待 \(e.delay) 条消息）"
                            result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: why))
                        }
                        checked.insert(idx); continue
                    }
                }
                if e.position == 7 {
                    // P3-01：outlet 词条不直接注入，登记到 outlet 表供 {{outlet::名称}} 按需展开。
                    let value = e.content
                    if !e.title.isEmpty { result.outlets[e.title] = value }
                    if let alias = e.title.split(separator: "/").first.map(String.init)?.trimmingCharacters(in: .whitespaces), !alias.isEmpty, alias != e.title {
                        result.outlets[alias] = value
                    }
                    for k in e.keys where !k.isEmpty { result.outlets[k] = value }
                    checked.insert(idx); continue
                }
                if (cooldownBlocked.contains(e.id) || delayBlocked.contains(e.id)) && !forcedActive.contains(e.id) {
                    if pass == 0 {
                        let why = cooldownBlocked.contains(e.id) ? "冷却中（cooldown \(e.cooldown)）" : "延迟效果（首次触发后需等待 \(e.delay) 条消息）"
                        result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: why))
                    }
                    checked.insert(idx); continue
                }
                let matchedKey = matchesKeys(e, in: currentScan) || forcedActive.contains(e.id)
                let vecHit: Bool = (e.vectorized && vectorEnabled) ? {
                    if let q = queryEmbedding, let ev = entryEmbeddings[e.id], ev.count == q.count {
                        return VectorWorldEngine.cosine(q, ev) >= 0.30
                    }
                    return VectorWorldEngine.isRelevant(query: vectorQuery, text: e.content, threshold: 0.26)
                }() : false
                let isConstant = e.constant
                guard isConstant || matchedKey || vecHit else {
                    if pass == 0 { result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: "关键词未命中")) }
                    continue
                }
                // 次级关键词
                if !e.secondaryKeys.isEmpty {
                    let hits = e.secondaryKeys.map { matchesOne($0, in: currentScan, entry: e) }
                    let any = hits.contains(true), all = !hits.isEmpty && hits.allSatisfy { $0 }
                    let passed: Bool
                    switch e.selectiveLogic {
                    case 1: passed = !any
                    case 2: passed = !all
                    case 3: passed = all
                    default: passed = any
                    }
                    if !passed {
                        result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: "次级关键词条件不满足"))
                        checked.insert(idx); continue
                    }
                }
                // P1-05：尊重 useProbability 开关，并使用真正的每次随机（不再用稳定哈希导致结果固定）。
                if e.useProbability && e.probability < 100 {
                    if Int.random(in: 0..<100) >= max(0, e.probability) {
                        result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: "概率未命中（\(e.probability)%）"))
                        checked.insert(idx); continue
                    }
                }
                checked.insert(idx)
                newMatches.append((e, idx))
            }
            if newMatches.isEmpty && pass >= maxDelayPass { break }
            if newMatches.isEmpty { continue }
            matching.append(contentsOf: newMatches)
            // P1-04：只有未设置 preventRecursion 的条目内容进入后续递归扫描；excludeRecursion 仅限制自身不被递归激活。
            let newly = newMatches.filter { !$0.0.preventRecursion }.map { "【\($0.0.title)】\($0.0.content)" }.joined(separator: "\n")
            if !newly.isEmpty { currentScan += "\n" + newly }
        }
        // 同组选择（B2）：groupOverride 强制胜出 > 评分/加权随机 > 权重最高（平局取靠前）
        var grouped: [String: [(LoreEntry, Int)]] = [:]
        var ungrouped: [(LoreEntry, Int)] = []
        for item in matching {
            if item.0.group.isEmpty { ungrouped.append(item); continue }
            grouped[item.0.group, default: []].append(item)
        }
        var groupBest: [String: (LoreEntry, Int)] = [:]
        // 使用稳定 FNV-1a 哈希，避免 Swift String.hashValue 每次进程启动随机化导致同种子结果漂移。
        func stableHash(_ text: String) -> UInt64 {
            var h: UInt64 = 1469598103934665603
            for b in text.utf8 { h ^= UInt64(b); h = h &* 1099511628211 }
            return h
        }
        let seedBase = stableHash(String((groupScoringSeed.isEmpty ? scanText : groupScoringSeed).prefix(128)))
        for (grp, items) in grouped {
            if let forced = items.first(where: { $0.0.groupOverride }) {
                groupBest[grp] = forced
                continue
            }
            let useScoring = items.contains(where: { $0.0.useGroupScoring || !$0.0.groupScoring.isEmpty })
            if useScoring {
                // 确定性加权抽取（模拟 ST 的概率型分组评分），权重为 groupWeight
                let sortedItems = items.sorted { $0.1 < $1.1 }
                let weights = sortedItems.map { max(1, $0.0.groupWeight) }
                let total = weights.reduce(0, +)
                let draw = Int((seedBase &+ stableHash(grp)) % UInt64(max(1, total)))
                var acc = 0
                var picked = sortedItems[0]
                for (i, it) in sortedItems.enumerated() {
                    acc += weights[i]
                    if draw < acc { picked = it; break }
                }
                groupBest[grp] = picked
            } else {
                var best = items[0]
                for it in items.dropFirst() where it.0.groupWeight > best.0.groupWeight { best = it }
                groupBest[grp] = best
            }
        }
        for (grp, best) in groupBest {
            for item in matching where item.0.group == grp && item.0.id != best.0.id {
                result.skipped.append(LoreSkipDiag(id: item.0.id, title: item.0.title, reason: "同组「\(grp)」未选中"))
            }
        }
        var selected = ungrouped + groupBest.values
        // 优先级：MVU 输出指令 → MVU 变量规则 → EJS 状态分支 → 深度注入常驻 → 普通常驻/关键词；
        // 同优先级按作者 order 升序，避免低优先级风味常驻挤掉状态协议与阶段指引。
        func priorityRank(_ e: LoreEntry) -> Int {
            if protocolFormatIDs.contains(e.id) { return 0 }
            if protocolRuleIDs.contains(e.id) { return 1 }
            if dynamicIDs.contains(e.id) { return 2 }
            if e.position == 4 { return 3 }
            if e.constant { return 4 }
            return 5
        }
        var originalIndex: [String: Int] = [:]
        for (i, e) in entries.enumerated() where originalIndex[e.id] == nil { originalIndex[e.id] = i }
        selected.sort { a, b in
            let ra = priorityRank(a.0), rb = priorityRank(b.0)
            if ra != rb { return ra < rb }
            if a.0.order != b.0.order { return a.0.order > b.0.order }
            return (originalIndex[a.0.id] ?? a.1) < (originalIndex[b.0.id] ?? b.1)
        }
        var used = 0
        for (entry, _) in selected {
            if result.selected.count >= max(1, maxEntries) {
                result.skipped.append(LoreSkipDiag(id: entry.id, title: entry.title, reason: "超过最多 \(max(1, maxEntries)) 条上限"))
                continue
            }
            let cost = TokenEstimator.estimate(entry.content, model: model)
            if used + cost > tokenBudget {
                result.skipped.append(LoreSkipDiag(id: entry.id, title: entry.title, reason: "超出世界书 Token 预算（\(tokenBudget)）"))
                continue
            }
            used += cost
            result.selected.append(entry)
            if entry.position == 4 {
                result.atDepth.append(InjectionBlock(content: entry.content, depth: max(0, entry.depth), role: roleName(entry.role), name: entry.title, regexPlacement: 5))
            }
        }
        return result
    }

    static func roleName(_ role: Int) -> String {
        switch role { case 1: return "user"; case 2: return "assistant"; default: return "system" }
    }

    static func matchesGeneration(_ entry: LoreEntry, generationType: String) -> Bool {
        guard !entry.triggers.isEmpty else { return true }
        let normalized = generationType.lowercased()
        let map = ["normal": "0", "continue": "1", "impersonate": "2", "swipe": "3", "regenerate": "4", "quiet": "5"]
        let needle = map[normalized] ?? normalized
        return entry.triggers.contains { raw in
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return t == needle || t == normalized
        }
    }

    static func matchesKeys(_ entry: LoreEntry, in text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if entry.keys.contains(where: { matchesOne($0, in: text, entry: entry) }) { return true }
        return false
    }

    static func matchesOne(_ rawKey: String, in text: String, entry: LoreEntry) -> Bool {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        // /regex/flags 形式正则键
        if key.hasPrefix("/"), key.count >= 3, let last = key.last, last == "/" || last.isLetter {
            let parts = key.dropFirst().split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 {
                let pattern = String(parts[0]), rawFlags = String(parts[1])
                var opts: NSRegularExpression.Options = []
                if rawFlags.contains("i") { opts.insert(.caseInsensitive) }
                if rawFlags.contains("m") { opts.insert(.anchorsMatchLines) }
                if let re = try? NSRegularExpression(pattern: pattern, options: opts),
                   re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil { return true }
            }
        }
        let hay = entry.caseSensitive ? text : text.lowercased()
        let needle = entry.caseSensitive ? key : key.lowercased()
        if entry.wholeWord {
            let escaped = NSRegularExpression.escapedPattern(for: needle)
            if let re = try? NSRegularExpression(pattern: "\\b\(escaped)\\b", options: entry.caseSensitive ? [] : [.caseInsensitive]),
               re.firstMatch(in: hay, range: NSRange(location: 0, length: (hay as NSString).length)) != nil { return true }
            return false
        }
        return hay.contains(needle)
    }
}
