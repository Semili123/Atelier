import Foundation

/// 近似 BPE Token 计数（纯 Swift、零依赖）：
/// - CJK / 假名 / 韩文按 1 字 ≈ 1 token；
/// - ASCII 按词/子词块估算（常见词 1 token、长词按 6 字符切分、连续空白合并、标点与数字单独计费），贴近 cl100k/o200k 等 BPE 词表分布；
/// - 支持按模型族做校准系数（OpenAI / DeepSeek / Gemini ≈1.0，Claude ≈1.08，Llama/Qwen 本地 ≈1.12）。
/// 对短文本保持与旧版一致的输出（"你好世界"=4，"hello world"=3），保证预算与既有自检兼容。
enum TokenEstimator {
    struct Profile: Equatable {
        let family: String
        let factor: Double
        let cjkFactor: Double
    }

    static func profile(for model: String?) -> Profile {
        let m = (model ?? "").lowercased()
        if m.contains("claude") || m.contains("anthropic") { return Profile(family: "claude", factor: 1.08, cjkFactor: 1.05) }
        if m.contains("llama") || m.contains("qwen") || m.contains("mistral") || m.contains("local") { return Profile(family: "local", factor: 1.12, cjkFactor: 1.12) }
        if m.contains("gemini") || m.contains("google") { return Profile(family: "gemini", factor: 0.98, cjkFactor: 0.95) }
        if m.contains("deepseek") { return Profile(family: "deepseek", factor: 1.0, cjkFactor: 1.0) }
        if m.contains("gpt") || m.contains("o1") || m.contains("o3") || m.contains("o4") || m.contains("openai") { return Profile(family: "openai", factor: 1.0, cjkFactor: 1.0) }
        return Profile(family: "generic", factor: 1.0, cjkFactor: 1.0)
    }

    /// 文本基础 token 数（不套模型系数）。
    static func baseCount(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjk = 0
        var other = 0
        var words: [String] = []
        var punct = 0
        var digits = 0
        var whitespaceRuns = 0
        var currentWord = ""
        var inWhitespace = false
        func flushWord() {
            if !currentWord.isEmpty {
                let len = currentWord.count
                words.append(currentWord)
                _ = len
                currentWord = ""
            }
        }
        for scalar in text.unicodeScalars {
            let v = scalar.value
            let isCJK = (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3040 && v <= 0x30FF) || (v >= 0xAC00 && v <= 0xD7AF) || (v >= 0x3400 && v <= 0x4DBF)
            if isCJK {
                flushWord(); inWhitespace = false; cjk += 1
            } else if scalar.isASCII {
                let ch = Character(scalar)
                if ch.isLetter {
                    inWhitespace = false
                    currentWord.append(ch)
                } else if ch.isNumber {
                    flushWord(); inWhitespace = false; digits += 1
                } else if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
                    flushWord()
                    if !inWhitespace { whitespaceRuns += 1; inWhitespace = true }
                } else {
                    flushWord(); inWhitespace = false; punct += 1
                }
            } else {
                flushWord(); inWhitespace = false; other += 1
            }
        }
        flushWord()
        var count = cjk + other / 2
        for w in words {
            // 常见短词 1 token；较长词按 6 字符一个子词切分（模拟 BPE 词根/子词合并）
            count += max(1, (w.count + 5) / 6)
        }
        count += (digits + 1) / 2
        count += punct
        count += max(0, (whitespaceRuns + 1) / 2)
        return max(1, count)
    }

    /// 近似 Token 估算（兼容旧签名）。
    static func estimate(_ text: String) -> Int {
        baseCount(text)
    }

    /// 带模型校准的精确估算（B1）：返回面向具体模型族的 token 预算值。
    static func estimate(_ text: String, model: String?) -> Int {
        guard !text.isEmpty else { return 0 }
        guard let model, !model.isEmpty else { return baseCount(text) }
        let p = profile(for: model)
        if p.factor == 1.0 && p.cjkFactor == 1.0 { return baseCount(text) }
        // 仅对 CJK 部分用 cjkFactor，其余用 factor，四舍五入至少 1
        var cjk = 0
        var rest = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3040 && v <= 0x30FF) || (v >= 0xAC00 && v <= 0xD7AF) || (v >= 0x3400 && v <= 0x4DBF) { cjk += 1 } else { rest += 1 }
        }
        let base = Double(baseCount(text))
        if base <= 0 { return 1 }
        let cjkShare = min(1.0, Double(cjk) / max(1.0, Double(cjk + rest)))
        let adjusted = base * ((1.0 - cjkShare) * p.factor + cjkShare * p.cjkFactor * p.factor)
        return max(1, Int(adjusted.rounded()))
    }

    static func estimate(_ messages: [ChatTurnMessage]) -> Int {
        messages.reduce(0) { $0 + 4 + estimate($1.content) }
    }

    static func estimate(_ messages: [ChatTurnMessage], model: String?) -> Int {
        messages.reduce(0) { $0 + 4 + estimate($1.content, model: model) }
    }

    /// 预算诊断：同时给基础值、模型校准值与模型族，便于在提示词诊断中展示。
    static func breakdown(_ text: String, model: String?) -> (base: Int, calibrated: Int, family: String) {
        let p = profile(for: model)
        return (baseCount(text), estimate(text, model: model), p.family)
    }
}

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

private struct InjectionBlock {
    let content: String
    let depth: Int
    let role: String
    let name: String
}

private struct ResolvedWorld {
    var selected: [LoreEntry] = []
    var skipped: [LoreSkipDiag] = []
    var atDepth: [InjectionBlock] = []
    /// P3-01：position 7（outlet）词条，按标题/别名登记，供 `{{outlet::名称}}` 宏取用。
    var outlets: [String: String] = [:]
}

private struct WorldEngine {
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
        scanDepth: Int = 2
    ) -> ResolvedWorld {
        var result = ResolvedWorld()
        var pool: [LoreEntry] = []
        var seen = Set<String>()
        for e in entries where e.enabled {
            // P1-04：按 id+完整内容去重；不再用 title|前 80 字，避免同名且开头相同、正文不同的词条被误合并。
            let key = "\(e.id)|\(e.content)"
            if seen.contains(key) { continue }
            seen.insert(key)
            pool.append(e)
        }
        guard !pool.isEmpty else { return result }

        // P1-03：sticky / cooldown 基于历史消息回放计算（不再是死字段）。
        var forcedActive = Set<String>()
        var cooldownBlocked = Set<String>()
        if !historyTexts.isEmpty && pool.contains(where: { $0.sticky > 0 || $0.cooldown > 0 }) {
            let depth = max(1, scanDepth)
            let n = historyTexts.count
            for e in pool where (e.sticky > 0 || e.cooldown > 0) && !e.constant {
                var lastActivation: Int? = nil
                for i in 0..<n {
                    let start = max(0, i - depth + 1)
                    let window = historyTexts[start...i].joined(separator: "\n")
                    let pos = i + 1
                    let inCooldown = lastActivation.map { last in pos > last && pos - last <= e.cooldown } ?? false
                    let matched = e.constant || matchesKeys(e, in: window)
                    if matched && !inCooldown && pos >= e.delay { lastActivation = pos }
                }
                if let last = lastActivation {
                    if n - last <= e.sticky { forcedActive.insert(e.id) }
                    else if n - last <= e.cooldown { cooldownBlocked.insert(e.id) }
                }
            }
        }
        var matching: [(LoreEntry, Int)] = []
        var checked = Set<Int>()
        var currentScan = scanText
        let maxDelayPass = pool.map { max(0, min(12, $0.delayUntilRecursion)) }.max() ?? 0
        for pass in 0...max(2, maxDelayPass) {
            var newMatches: [(LoreEntry, Int)] = []
            for (idx, e) in pool.enumerated() where !checked.contains(idx) {
                if pass > 0 && e.excludeRecursion { checked.insert(idx); continue }
                if pass > 0 && e.preventRecursion && matching.contains(where: { $0.0.id == e.id }) { continue }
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
                if e.delay > 0 && messageCount < e.delay {
                    if pass == 0 { result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: "延迟触发（需至少 \(e.delay) 条消息）")) }
                    checked.insert(idx); continue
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
                if cooldownBlocked.contains(e.id) && !forcedActive.contains(e.id) {
                    if pass == 0 { result.skipped.append(LoreSkipDiag(id: e.id, title: e.title, reason: "冷却中（cooldown \(e.cooldown)）")) }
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
            // P1-04：excludeRecursion 的条目只自身激活，其内容不参与后续递归扫描。
            let newly = newMatches.filter { !$0.0.excludeRecursion }.map { "【\($0.0.title)】\($0.0.content)" }.joined(separator: "\n")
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
                result.atDepth.append(InjectionBlock(content: entry.content, depth: max(0, entry.depth), role: roleName(entry.role), name: entry.title))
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

enum PromptEngine {
    struct Input {
        let card: CharacterCard?
        let preset: PresetInfo?
        let userName: String
        let userDescription: String
        let history: [ChatMessage]
        let contextLength: Int
        let extraInstruction: String
        let worldBooks: [WorldBookInfo]
        let sessionWorldBookIds: [String]
        let memorySummary: String
        let memoryBook: [MemoryFact]
        let ragDocuments: [RagDocument]
        let sessionMacroVariables: [String: String]
        let globalMacroVariables: [String: String]
        let extensions: [ExtensionInfo]
        let textRules: [TextRule]
        let model: String
        let contextBudgetRatio: Double
        let ragTopK: Int
        let vectorEnabled: Bool
        let sessionMessages: [ChatMessage]
        /// 世界书扫描最近 N 条消息。
        var loreScanDepth: Int = 12
        /// 世界书 Token 预算占上下文上限的比例。
        var loreBudgetRatio: Double = 0.25
        /// 单轮最多注入的世界书条目数。
        var loreMaxEntries: Int = 24
        /// normal / continue / impersonate / swipe / regenerate / quiet
        var generationType: String = "normal"
        /// 已结算的 MVU 变量快照（由 MvuEngine.buildContextPrompt 生成）
        var mvuSnapshot: String = ""
        /// 已结算的 MVU 原始变量树（用于 EJS 世界书条件、getvar 与变量宏展开）
        var mvuStatData: [String: Any] = [:]
        /// 真实 Embedding API 的查询向量（仅当索引与配置模型一致时提供）
        var queryEmbedding: [Double]? = nil
        /// 世界书条目 / RAG 文档的预计算向量（key 为条目或文档 id）
        var worldEmbeddings: [String: [Double]] = [:]
        var ragEmbeddings: [String: [Double]] = [:]
        /// 扩展注入的提示词段落（Guide 队列、权威检定结果等），按优先级分配预算并按 position 注入 system / depth。
        var injections: [PromptInjection] = []
        /// 本局已按需加载的前台 Skill 合并正文（自定义 foreground + 世界书 [skill] 条目）
        var writingSkillBlock: String = ""
        /// `<available_skills>` 前台 Skill 目录（只列名称/简介/参考文件，不含正文）
        var writingSkillCatalog: String = ""
        /// B3：完整可见历史（不做 Token 预算裁剪，STcontext「完整可见历史」等价开关）
        var fullVisibleHistory: Bool = false
        /// B2：生效中的 ST automationId 集合
        var activeAutomationIds: Set<String> = []
    }

    static func assemble(_ input: Input) -> PromptBuilder.Result {
        let card = input.card
        let preset = input.preset
        let model = input.model
        let cardName = card?.name ?? "角色"
        let totalBudget = max(2048, input.contextLength)
        let budgetRatio = min(0.85, max(0.15, input.contextBudgetRatio))
        let historyBudget = max(512, Int(Double(totalBudget) * budgetRatio))
        let loreBudget = max(200, min(6000, Int(Double(totalBudget) * min(0.6, max(0.05, input.loreBudgetRatio)))))

        let cleanHistory = input.history.filter { !$0.excludeFromContext && ($0.role == "user" || $0.role == "assistant") }
        // B3：ST 预设内嵌正则脚本（runOnPrompt）与全局规则合并，按 id 去重后完整参与提示词渲染
        var effectiveRules = input.textRules
        for r in (preset?.regexScripts ?? []) where r.enabled {
            if !effectiveRules.contains(where: { $0.id == r.id }) { effectiveRules.append(r) }
        }
        let latest = cleanHistory.last
        let lastUser = cleanHistory.last(where: { $0.role == "user" })?.content ?? ""
        let lastChar = cleanHistory.last(where: { $0.role == "assistant" })?.content ?? ""
        var ctx = MacroContext(
            charName: cardName,
            userName: input.userName.isEmpty ? "玩家" : input.userName,
            description: card?.description ?? "",
            personality: card?.personality ?? "",
            scenario: card?.scenario ?? "",
            persona: input.userDescription,
            systemPrompt: card?.systemPrompt ?? "",
            postHistory: card?.postHistoryInstructions ?? "",
            examples: card?.exampleDialogues ?? "",
            charVersion: card?.characterVersion ?? "",
            creatorNotes: card?.creatorNotes ?? "",
            lastMessage: latest?.content ?? "",
            lastUserMessage: lastUser,
            lastCharMessage: lastChar,
            variables: input.globalMacroVariables
                .merging(input.sessionMacroVariables) { _, new in new }
                .merging(MvuEngine.flattenStatVariables(input.mvuStatData)) { _, new in new },
            firstMessage: card?.firstMessage ?? "",
            lastMessageId: max(0, input.history.count - 1),
            messageCount: input.history.filter { !$0.excludeFromContext }.count,
            userPersona: input.userDescription,
            idleDurationSeconds: 0,
            isGroup: false
        )
        func expand(_ text: String) -> String {
            guard !text.isEmpty else { return text }
            var body = PromptTemplateEngine.renderWithFallback(text, statData: input.mvuStatData, variables: ctx.variables, charName: cardName, userName: input.userName.isEmpty ? "玩家" : input.userName)
            body = CardTemplateEngine.replaceMessageVariableMacros(body, statData: input.mvuStatData)
            body = MacroEngine.applyVariableDirectives(body, context: &ctx)
            body = MacroEngine.resolve(body, context: &ctx)
            return body
        }

        var sections: [PromptSectionDiag] = []
        func addSection(_ id: String, _ name: String, _ text: String, included: Bool = true, detail: String = "") {
            sections.append(PromptSectionDiag(id: id, name: name, chars: text.count, tokens: TokenEstimator.estimate(text, model: model), included: included && !text.isEmpty, detail: detail))
        }

        // 1) 基础系统提示词：角色卡 system_prompt 覆盖；其次酒馆式 main 提示词块；再次预设系统提示词；最后内置默认。
        let enabledPrompts = (preset?.prompts ?? []).filter { $0.enabled }
        let hasCustomPromptFlow = !enabledPrompts.isEmpty
        let mainPromptItem = enabledPrompts.first(where: { !$0.isMarker && ["main", "systemprompt"].contains($0.identifier.lowercased()) })
        let jailbreakPromptItem = enabledPrompts.first(where: { !$0.isMarker && ["jailbreak", "post_history_instructions", "posthistoryinstructions"].contains($0.identifier.lowercased()) })
        let mainPromptRaw = mainPromptItem?.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let presetBase = (preset?.systemPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cardBase = (card?.systemPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidCardOverride = mainPromptItem?.forbidOverwrite == true
        let baseRaw = (!forbidCardOverride && !cardBase.isEmpty) ? cardBase : (!mainPromptRaw.isEmpty ? mainPromptRaw : (!presetBase.isEmpty ? presetBase : PromptBuilder.defaultSystemPrompt))
        let basePrompt = expand(baseRaw)
        addSection("base", (forbidCardOverride || cardBase.isEmpty) ? "系统提示词（预设/默认）" : "系统提示词（角色卡覆盖）", basePrompt, detail: forbidCardOverride ? "预设块禁止覆盖" : "")

        // 2) 预设提示词块（旧式无 prompt 顺序的预设沿用原逻辑：全部非 marker 条目顺序加入系统提示词）
        var legacyPresetParts: [(name: String, text: String)] = []
        for item in enabledPrompts where !item.isMarker && !item.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if ["jailbreak", "post_history_instructions", "posthistoryinstructions"].contains(item.identifier.lowercased()) { continue }
            legacyPresetParts.append(("预设条目 · \(item.name)", expand(item.content)))
        }

        // 3) 世界书匹配（角色卡 + 预设 + 会话绑定世界书 + 扩展）
        var linked: [LoreEntry] = []
        if !input.sessionWorldBookIds.isEmpty {
            linked = input.worldBooks.filter { input.sessionWorldBookIds.contains($0.id) }.flatMap { $0.entries }
        }
        let extensionWorld = input.extensions.filter { $0.enabled }.flatMap { $0.worldEntries }
        // [mvu_code]（程序变量规则，0 Token）与 [mvu_update]（只给后台变量结算）永不进入前台正文提示词。
        let rawPool = ((card?.loreEntries ?? []) + (preset?.worldEntries ?? []) + linked + extensionWorld)
            .filter { !MvuEntryRouter.isForegroundExcluded($0.title) }
        let dynamicLoreIDs = Set(rawPool.filter { $0.content.contains("<%") }.map { $0.id })
        // 先按当前状态变量渲染世界书里的 EJS 条件分支，再交给世界书引擎做预算/深度注入，
        // 避免未渲染的 multi-branch 模板撑爆 Token 预算或被整条丢弃。
        let pool: [LoreEntry] = rawPool.map { entry in
            guard entry.content.contains("<%") else { return entry }
            var rendered = entry
            rendered.content = PromptTemplateEngine.renderWithFallback(entry.content, statData: input.mvuStatData, variables: ctx.variables, charName: cardName, userName: input.userName.isEmpty ? "玩家" : input.userName)
            return rendered
        }
        func lowerContent(_ e: LoreEntry) -> String { e.content.lowercased() }
        let protocolFormatIDs = Set(pool.filter { e in
            let c = lowerContent(e)
            return c.contains("<updatevariable") || c.contains("<jsonpatch") || c.contains("<status_current_variables") || c.contains("format_message_variable::")
        }.map { $0.id })
        let protocolRuleIDs = Set(pool.filter { e in
            if protocolFormatIDs.contains(e.id) { return false }
            let c = e.content
            let t = e.title.lowercased()
            return c.contains("<变量更新规则>") || c.contains("变量更新规则") || t.contains("变量更新规则") || t.contains("变量处理指令") || t.contains("mvu")
        }.map { $0.id })
        let hasMvuLore = !input.mvuStatData.isEmpty || !protocolFormatIDs.isEmpty || !protocolRuleIDs.isEmpty
        // MVU 卡的状态协议与阶段分支配件往往依赖大段规则；在不挤占历史预算的前提下放宽世界书预算，
        // 否则 25% 预算会先被低优先级风味常驻占满，导致模型收不到变量输出指令。
        let mvuLoreBudget = min(12000, max(0, totalBudget - historyBudget - 600))
        let effectiveLoreBudget = hasMvuLore ? max(loreBudget, mvuLoreBudget) : loreBudget
        let scanDepth = max(1, input.loreScanDepth)
        let scanMessages = Array(cleanHistory.suffix(scanDepth))
        let regexIdentity = RegexIdentity(charName: cardName, userName: input.userName)
        let scanText = scanMessages.map { msg -> String in
            let base = MessageTextSanitizer.displayText(msg.content)
            return applyPromptRules(base, rules: effectiveRules, role: msg.role, depth: 0, identity: regexIdentity)
        }.joined(separator: "\n")
        let world = WorldEngine.resolve(
            entries: pool, scanText: scanText, vectorQuery: scanText, vectorEnabled: input.vectorEnabled,
            tokenBudget: effectiveLoreBudget, maxEntries: max(1, input.loreMaxEntries),
            messageCount: cleanHistory.count, generationType: input.generationType,
            queryEmbedding: input.queryEmbedding, entryEmbeddings: input.worldEmbeddings,
            protocolFormatIDs: protocolFormatIDs, protocolRuleIDs: protocolRuleIDs, dynamicIDs: dynamicLoreIDs,
            automationIds: input.activeAutomationIds,
            groupScoringSeed: scanText,
            model: model,
            historyTexts: cleanHistory.map { MessageTextSanitizer.displayText($0.content) },
            scanDepth: scanDepth)
        let matchedTitles = world.selected.map { $0.title }

        func loreText(_ entries: [LoreEntry]) -> String {
            entries.map { e -> String in
                let expanded = expand(e.content)
                let ruled = RegexTextEngine.applyWorldbook(expanded, rules: effectiveRules, depth: 0, charName: cardName, userName: input.userName)
                return "【\(e.title)】\(ruled)"
            }.joined(separator: "\n")
        }
        func sortLore(_ entries: [LoreEntry]) -> [LoreEntry] {
            entries.sorted { a, b in
                if a.constant != b.constant { return a.constant && !b.constant }
                if a.order != b.order { return a.order > b.order }
                return a.title < b.title
            }
        }
        func normPos(_ e: LoreEntry) -> Int { (0...7).contains(e.position) ? e.position : 0 }
        // 酒馆 position：0 角色前 / 1 角色后 / 2 作者注顶 / 3 作者注底 / 4 深度注入 / 5 示例顶 / 6 示例底 / 7 outlet
        let loreBeforeChar = loreText(sortLore(world.selected.filter { normPos($0) == 0 }))
        let loreAfterChar = loreText(sortLore(world.selected.filter { normPos($0) == 1 }))
        let loreANTop = loreText(sortLore(world.selected.filter { normPos($0) == 2 }))
        let loreANBottom = loreText(sortLore(world.selected.filter { normPos($0) == 3 }))
        let loreExampleTop = loreText(sortLore(world.selected.filter { normPos($0) == 5 }))
        let loreExampleBottom = loreText(sortLore(world.selected.filter { normPos($0) == 6 }))
        let loreBefore = loreText(sortLore(world.selected.filter { ![4, 5, 6].contains(normPos($0)) }))

        // 4) 角色设定
        let descExpanded = expand(card?.description.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        let personalityExpanded = expand(card?.personality.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        let scenarioExpanded = expand(card?.scenario.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        var cardLines: [String] = []
        if let card {
            if !card.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { cardLines.append("角色描述：\(descExpanded)") }
            if !card.personality.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { cardLines.append("性格：\(personalityExpanded)") }
            if !card.scenario.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { cardLines.append("背景场景：\(scenarioExpanded)") }
        }
        let cardBlock = cardLines.isEmpty ? "" : "[角色设定]\n" + cardLines.joined(separator: "\n")
        addSection("card", "角色设定", cardBlock)

        // 5) 示例对话
        let exampleRaw = card?.exampleDialogues.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let exampleExpanded = exampleRaw.isEmpty ? "" : expand(exampleRaw)
        let exampleBlock = [loreExampleTop, exampleExpanded, loreExampleBottom].filter { !$0.isEmpty }.joined(separator: "\n")
        addSection("examples", "示例对话", exampleBlock)

        // 6) 玩家人格
        let personaBlock: String
        if !input.userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var p = "[玩家]\n姓名：\(input.userName)\n请称呼玩家为“\(input.userName)”。"
            if !input.userDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                p += "\n玩家设定：\(expand(input.userDescription))"
            }
            personaBlock = p
        } else { personaBlock = "" }
        addSection("persona", "玩家人格", personaBlock)

        // 7) 记忆总结 / 记忆簿 / RAG 文档 / 历史召回 / 向量世界书
        let memoryBlock: String
        do {
            var lines: [String] = []
            if !input.memorySummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("【剧情记忆总结】\n\(expand(input.memorySummary))")
            }
            let facts = MemoryEngine.recallFacts(input.memoryBook, query: scanText, limit: 8)
            if !facts.isEmpty {
                lines.append("【事实记忆簿】\n" + facts.map { "- \($0.content)" }.joined(separator: "\n"))
            }
            memoryBlock = lines.joined(separator: "\n\n")
        }
        addSection("memory", "记忆（总结+事实簿）", memoryBlock)

        let ragDocs = MemoryEngine.recallDocuments(
            input.ragDocuments, query: scanText, topK: min(4, input.ragTopK), vectorEnabled: input.vectorEnabled,
            queryEmbedding: input.queryEmbedding, docEmbeddings: input.ragEmbeddings
        )
        let ragBlock = ragDocs.isEmpty ? "" : "[知识库资料]\n" + ragDocs.map { "【\($0.title)】\(expand($0.content))" }.joined(separator: "\n")
        addSection("rag", "RAG 文档召回", ragBlock, detail: ragDocs.map { $0.title }.joined(separator: "、"))

        // 8) 作者注 / 扩展提示词 / 本轮指令
        let authorRaw = (preset?.authorNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let authorText = authorRaw.isEmpty ? "" : expand(authorRaw)
        let authorBlock = authorText.isEmpty ? "" : "[作者注]\n" + authorText
        addSection("author", "作者注", authorBlock)

        // P2-10：扩展提示词与注入段共享同一 token 预算（totalBudget 的 3%，120..2000），按顺序先到先得。
        var extBudget = max(120, min(2000, totalBudget / 100 * 3))
        var extParts: [String] = []
        for ext in input.extensions where ext.enabled && !ext.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let body = expand(ext.prompt).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            let block = "【扩展：\(ext.name)】\n" + body
            let cost = TokenEstimator.estimate(block, model: model)
            if cost > extBudget {
                addSection("ext-\(ext.id)", "扩展 · \(ext.name)", block, included: false, detail: "超出扩展提示词预算")
                continue
            }
            extBudget -= cost
            extParts.append(block)
        }
        let extText = extParts.joined(separator: "\n\n")
        addSection("extensions", "扩展提示词", extText)

        let extra = expand(input.extraInstruction.trimmingCharacters(in: .whitespacesAndNewlines))
        let extraBlock = extra.isEmpty ? "" : "[本轮指令]\n" + extra
        addSection("extra", "本轮指令", extraBlock)
        // 续写 / 扮演我：把指令作为最后一条 user 轮次发送，保证请求以 user 结尾，
        // 避免部分上游（DeepSeek 代理等）拒绝以 assistant 结尾的请求或把请求误判为续写角色台词。
        let directiveAsFinalUserTurn = ["continue", "impersonate"].contains(input.generationType.lowercased()) && !extra.isEmpty
        let extraSystemBlock = directiveAsFinalUserTurn ? "" : extraBlock

        let mvuBlock = input.mvuSnapshot.trimmingCharacters(in: .whitespacesAndNewlines)
        addSection("mvu", "当前状态变量", mvuBlock)
        let writingSkillCatalogText = input.writingSkillCatalog.trimmingCharacters(in: .whitespacesAndNewlines)
        addSection("skill-catalog", "可用写作 Skill 目录", writingSkillCatalogText)
        let writingSkillText = input.writingSkillBlock.trimmingCharacters(in: .whitespacesAndNewlines)
        addSection("writing-skills", "已加载的写作 Skill", writingSkillText)

        // 8.5) 扩展注入段落：按优先级排序分配 token 预算，position=system 进入系统提示词，position=depth 进入聊天历史深度注入
        var injectionBudget = max(120, min(2000, totalBudget / 100 * 3))
        var injectionSystemParts: [String] = []
        var injectionDepthBlocks: [InjectionBlock] = []
        for inj in input.injections.sorted(by: { $0.priority > $1.priority }).prefix(24) {
            let body = expand(inj.content).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            let maxChars = max(60, min(inj.maxTokens, 1200) * 2)
            let capped = body.count > maxChars ? String(body.prefix(maxChars)) + "…" : body
            let secText = "[\(inj.title)]\n" + capped
            let cost = TokenEstimator.estimate(secText, model: model)
            if cost > injectionBudget {
                addSection("injection-\(inj.id)", "注入 · \(inj.title)", secText, included: false, detail: "超出注入预算")
                continue
            }
            injectionBudget -= cost
            if inj.position == "depth" {
                let role = inj.role.lowercased()
                injectionDepthBlocks.append(InjectionBlock(content: secText, depth: max(0, inj.depth), role: (role == "user" || role == "assistant") ? role : "system", name: "注入 · \(inj.title)"))
            } else {
                injectionSystemParts.append(secText)
                addSection("injection-\(inj.id)", "注入 · \(inj.title)", secText, detail: "system · 优先级 \(inj.priority)")
            }
        }

        // 9) 历史窗口与长程召回：先按预算估算固定内容，再挑近聊，最后从被舍弃的旧消息里召回相关片段
        var presetTokenSource = legacyPresetParts.map { $0.text }.joined(separator: "\n")
        if hasCustomPromptFlow {
            presetTokenSource = enabledPrompts.filter { !$0.isMarker }.map { expand($0.content) }.joined(separator: "\n")
        }
        let systemPreTokens = sections.reduce(0) { $0 + $1.tokens } + TokenEstimator.estimate(presetTokenSource + "\n" + loreBefore + "\n" + cardBlock, model: model)
        let availableHistoryTokens = max(256, historyBudget - systemPreTokens)

        var keptReversed: [ChatMessage] = []
        var used = 0
        var droppedMessages: [ChatMessage] = []
        let identityChar = cardName
        let identityUser = input.userName
        for (offset, msg) in cleanHistory.reversed().enumerated() {
            let base = MacroEngine.resolveIdentity(MessageTextSanitizer.displayText(msg.content), charName: identityChar, userName: identityUser)
            let content = applyPromptRules(base, rules: effectiveRules, role: msg.role, depth: offset, identity: regexIdentity)
            guard !content.isEmpty else { continue }
            let display = msg.speakerName.isEmpty ? content : "【\(msg.speakerName)】\(content)"
            let cost = TokenEstimator.estimate(display, model: model) + 4
            if !input.fullVisibleHistory && !keptReversed.isEmpty && used + cost > availableHistoryTokens {
                droppedMessages.append(msg)
                continue
            }
            keptReversed.append(msg)
            used += cost
        }
        let keptMessages = Array(keptReversed.reversed())
        let recalledSnippets = MemoryEngine.recallHistory(droppedMessages, query: scanText, topK: 3)
        let recallBlock = recalledSnippets.isEmpty ? "" : "[更早对话的相关片段]\n" + recalledSnippets.map { "- \(expand($0))" }.joined(separator: "\n")
        addSection("history-recall", "历史原文召回", recallBlock)

        // 10) 组装 system 与聊天轮次
        var systemParts: [String] = []
        var preHistoryTurns: [ChatTurnMessage] = []
        var postHistoryTurns: [ChatTurnMessage] = []
        var depthBlocks: [InjectionBlock] = world.atDepth

        if !hasCustomPromptFlow {
            // 旧式预设：保持既有顺序与文案，保证旧分片/旧测试完全兼容
            systemParts = [basePrompt]
            systemParts.append(contentsOf: legacyPresetParts.map { $0.text })
            if !loreBefore.isEmpty { systemParts.append("[世界书设定]\n" + loreBefore) }
            if !cardBlock.isEmpty { systemParts.append(cardBlock) }
            if !exampleBlock.isEmpty { systemParts.append("[示例对话]\n" + exampleBlock) }
            if !personaBlock.isEmpty { systemParts.append(personaBlock) }
            if !memoryBlock.isEmpty { systemParts.append(memoryBlock) }
            if !ragBlock.isEmpty { systemParts.append(ragBlock) }
            if !recallBlock.isEmpty { systemParts.append(recallBlock) }
            if !authorBlock.isEmpty { systemParts.append(authorBlock) }
            if !extText.isEmpty { systemParts.append(extText) }
            if !extraSystemBlock.isEmpty { systemParts.append(extraSystemBlock) }
            if !mvuBlock.isEmpty { systemParts.append(mvuBlock) }
            if !writingSkillText.isEmpty { systemParts.append(writingSkillText) }
            systemParts.append(contentsOf: injectionSystemParts)
            for (idx, p) in legacyPresetParts.enumerated() {
                sections.append(PromptSectionDiag(id: "preset-\(idx)", name: p.name, chars: p.text.count, tokens: TokenEstimator.estimate(p.text, model: model), included: true, detail: ""))
            }
        } else {
            // 酒馆 / dsh-tavern 风格：按预设提示词块顺序组装，并按 chatHistory 标记切分前后历史。
            var historySeen = false
            var baseInserted = false
            var sawWorldBefore = false
            var sawWorldAfter = false
            var sawCard = false
            var sawExamples = false
            var sawPersona = false
            var sawAuthor = false

            func pushText(_ text: String) {
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { systemParts.append(t) }
            }
            func pushContent(_ text: String, role: String, name: String) {
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return }
                let r = role.lowercased()
                if r == "user" || r == "assistant" {
                    let turn = ChatTurnMessage(role: r, content: t)
                    if historySeen { postHistoryTurns.append(turn) } else { preHistoryTurns.append(turn) }
                } else if historySeen {
                    postHistoryTurns.append(ChatTurnMessage(role: "system", content: t))
                } else {
                    pushText(t)
                }
                sections.append(PromptSectionDiag(id: "prompt-\(name)-\(sections.count)", name: "提示词块 · \(name)", chars: t.count, tokens: TokenEstimator.estimate(t, model: model), included: true, detail: historySeen ? "历史后" : "历史前"))
            }

            for item in (preset?.prompts ?? []) where item.enabled {
                let ident = item.identifier.lowercased()
                if item.isMarker {
                    switch ident {
                    case "chathistory", "chat_history":
                        historySeen = true
                    case "main", "systemprompt", "system_prompt":
                        if !baseInserted { pushText(basePrompt); baseInserted = true }
                    case "worldinfobefore", "world_info_before":
                        sawWorldBefore = true
                        // P1-06：before 标记同时承载 position 0（角色前）与 2（作者注顶）。
                        pushText([loreBeforeChar, loreANTop].filter { !$0.isEmpty }.joined(separator: "\n"))
                    case "worldinfoafter", "world_info_after":
                        sawWorldAfter = true
                        // P1-06：after 标记同时承载 position 1（角色后）、3（作者注底）与 5/6（示例前后）。
                        pushText([loreAfterChar, loreANBottom, loreExampleTop, loreExampleBottom].filter { !$0.isEmpty }.joined(separator: "\n"))
                    case "worldinfodepth", "world_info_depth":
                        break
                    case "chardescription", "char_description":
                        sawCard = true; pushText(descExpanded)
                    case "charpersonality", "char_personality":
                        sawCard = true; pushText(personalityExpanded)
                    case "scenario":
                        sawCard = true; pushText(scenarioExpanded)
                    case "personadescription", "persona_description":
                        sawPersona = true; pushText(personaBlock)
                    case "dialogueexamples", "dialogue_examples":
                        sawExamples = true; pushText(exampleExpanded.isEmpty ? "" : "[示例对话]\n" + exampleExpanded)
                    case "authornote", "author_note", "authornotetop", "author_note_top", "authornotebottom", "author_note_bottom":
                        sawAuthor = true; pushText(authorBlock)
                    case "jailbreak":
                        break
                    default:
                        break
                    }
                    continue
                }
                if ["jailbreak", "post_history_instructions", "posthistoryinstructions"].contains(ident) { continue }
                let expanded = expand(item.content).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !expanded.isEmpty else { continue }
                if ["main", "systemprompt", "system_prompt"].contains(ident) {
                    if !baseInserted { pushText(basePrompt); baseInserted = true }
                    continue
                }
                if item.injectionPosition == 1 {
                    let role = item.role.lowercased() == "user" || item.role.lowercased() == "assistant" ? item.role.lowercased() : "system"
                    depthBlocks.append(InjectionBlock(content: expanded, depth: max(0, item.injectionDepth), role: role, name: item.name.isEmpty ? "预设块" : item.name))
                    sections.append(PromptSectionDiag(id: "prompt-\(item.id)", name: "提示词块 · \(item.name)", chars: expanded.count, tokens: TokenEstimator.estimate(expanded, model: model), included: true, detail: "深度 \(item.injectionDepth) · \(role)"))
                    continue
                }
                pushContent(expanded, role: item.role, name: item.name.isEmpty ? "未命名" : item.name)
            }
            if !baseInserted { systemParts.insert(basePrompt, at: 0) }

            // 未被提示词块标记覆盖的内置内容仍然补齐，避免自定义预设意外丢失角色卡/世界书/记忆。
            if !sawWorldBefore && !sawWorldAfter && !loreBefore.isEmpty { pushText("[世界书设定]\n" + loreBefore) }
            else {
                // 预设只含 worldInfoBefore 或 worldInfoAfter 其中一侧标记时，补齐另一侧与作者注/示例位置词条。
                if !sawWorldBefore && !loreBeforeChar.isEmpty { pushText(loreBeforeChar) }
                if !sawWorldBefore && !loreANTop.isEmpty { pushText(loreANTop) }
                if !sawWorldAfter && !loreAfterChar.isEmpty { pushText(loreAfterChar) }
                if !sawWorldAfter && !loreANBottom.isEmpty { pushText(loreANBottom) }
                if !sawWorldAfter && !loreExampleTop.isEmpty { pushText(loreExampleTop) }
                if !sawWorldAfter && !loreExampleBottom.isEmpty { pushText(loreExampleBottom) }
            }
            if !sawCard && !cardBlock.isEmpty { pushText(cardBlock) }
            if !sawExamples && !exampleExpanded.isEmpty { pushText("[示例对话]\n" + exampleExpanded) }
            if !sawPersona && !personaBlock.isEmpty { pushText(personaBlock) }
            if !memoryBlock.isEmpty { pushText(memoryBlock) }
            if !ragBlock.isEmpty { pushText(ragBlock) }
            if !recallBlock.isEmpty { pushText(recallBlock) }
            if !sawAuthor && !authorBlock.isEmpty { pushText(authorBlock) }
            if !extText.isEmpty { pushText(extText) }
            if !extraSystemBlock.isEmpty { pushText(extraSystemBlock) }
            if !mvuBlock.isEmpty { pushText(mvuBlock) }
            if !writingSkillText.isEmpty { pushText(writingSkillText) }
            for p in injectionSystemParts { pushText(p) }
        }

        addSection("lore", "世界书设定", loreBefore, detail: matchedTitles.isEmpty ? "无命中" : "命中 \(matchedTitles.count) 条：\(matchedTitles.joined(separator: "、"))")
        let system = systemParts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")

        // 聊天轮次
        var chatTurns: [ChatTurnMessage] = []
        chatTurns.append(contentsOf: preHistoryTurns)
        for (idx, msg) in keptMessages.enumerated() {
            let base = MacroEngine.resolveIdentity(MessageTextSanitizer.displayText(msg.content), charName: identityChar, userName: identityUser)
            let content = applyPromptRules(base, rules: effectiveRules, role: msg.role, depth: keptMessages.count - 1 - idx, identity: regexIdentity)
            guard !content.isEmpty else { continue }
            let display = msg.speakerName.isEmpty ? content : "【\(msg.speakerName)】\(content)"
            var turnImages: [String] = []
            if msg.role.lowercased() == "user" {
                turnImages = msg.imageURLs.compactMap { url -> String? in
                    if url.isFileURL {
                        guard let data = try? Data(contentsOf: url), data.count <= 12 * 1024 * 1024 else { return nil }
                        let ext = url.pathExtension.lowercased()
                        let mime = ext == "jpg" || ext == "jpeg" ? "image/jpeg" : (ext == "webp" ? "image/webp" : (ext == "gif" ? "image/gif" : "image/png"))
                        return "data:\(mime);base64,\(data.base64EncodedString())"
                    }
                    return url.absoluteString.isEmpty ? nil : url.absoluteString
                }
            }
            chatTurns.append(ChatTurnMessage(role: msg.role.lowercased(), content: display, images: turnImages))
        }
        chatTurns.append(contentsOf: postHistoryTurns)

        // 深度注入：世界书 position=4、预设 injection_position=1、角色卡 depth prompt、postHistoryInstructions
        var injections: [InjectionBlock] = depthBlocks + injectionDepthBlocks
        let cardDepth = card?.depthPrompt.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cardDepth.isEmpty {
            injections.append(InjectionBlock(content: expand(cardDepth), depth: max(0, card?.depthPromptDepth ?? 4), role: WorldEngine.roleName(card?.depthPromptRole ?? 0), name: "角色卡深度提示"))
        }
        let cardPostHistory = card?.postHistoryInstructions.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let presetJailbreakRaw = jailbreakPromptItem?.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let jailbreakForbid = jailbreakPromptItem?.forbidOverwrite == true
        let postHistoryText: String
        let postHistoryName: String
        if !cardPostHistory.isEmpty && !jailbreakForbid {
            postHistoryText = expand(cardPostHistory)
            postHistoryName = "角色卡后置指令"
        } else if !presetJailbreakRaw.isEmpty {
            postHistoryText = expand(presetJailbreakRaw)
            postHistoryName = jailbreakForbid ? "预设后置指令（禁止覆盖）" : "预设后置指令"
        } else if !cardPostHistory.isEmpty {
            postHistoryText = expand(cardPostHistory)
            postHistoryName = "角色卡后置指令"
        } else {
            postHistoryText = ""
            postHistoryName = ""
        }
        if !postHistoryText.isEmpty {
            injections.append(InjectionBlock(content: postHistoryText, depth: 0, role: "system", name: postHistoryName))
        }
        // P1-07：所有深度注入按下标从后往前插，位置只按原始历史长度计算，互不漂移。
        struct PendingInjection { let text: String; let role: String; let target: Int; let order: Int; let block: InjectionBlock }
        let baseTurnCount = chatTurns.count
        var pendingInjections: [PendingInjection] = []
        for (order, block) in injections.enumerated() {
            let text = applyPromptRules(expand(block.content), rules: effectiveRules, role: block.role == "user" ? "user" : "assistant", depth: block.depth, identity: regexIdentity)
            guard !text.isEmpty else { continue }
            let target = max(0, min(baseTurnCount, baseTurnCount - max(0, block.depth)))
            pendingInjections.append(PendingInjection(text: text, role: block.role, target: target, order: order, block: block))
        }
        pendingInjections.sort { a, b in
            if a.target != b.target { return a.target > b.target }
            return a.order > b.order
        }
        for item in pendingInjections {
            chatTurns.insert(ChatTurnMessage(role: item.role, content: item.text), at: max(0, min(chatTurns.count, item.target)))
            sections.append(PromptSectionDiag(id: "inject-\(item.block.name)-\(sections.count)", name: item.block.name, chars: item.text.count, tokens: TokenEstimator.estimate(item.text, model: model), included: true, detail: "深度 \(item.block.depth) · \(item.block.role)"))
        }

        if directiveAsFinalUserTurn {
            chatTurns.append(ChatTurnMessage(role: "user", content: extra))
            sections.append(PromptSectionDiag(id: "extra-final-user", name: "本轮指令（末尾 user 轮次）", chars: extra.count, tokens: TokenEstimator.estimate(extra, model: model), included: true, detail: "续写/扮演我"))
        }

        var rawTurns: [ChatTurnMessage] = [ChatTurnMessage(role: "system", content: system)]
        rawTurns.append(contentsOf: chatTurns)
        var turns = PromptPostProcessor.apply(rawTurns, mode: preset?.postProcessing ?? "", charName: cardName, userName: input.userName)
        if !world.outlets.isEmpty {
            // P3-01：展开 {{outlet::名称}}（支持 {{outlet::名称}} 与大小写不敏感匹配）。
            let outletToken = try? NSRegularExpression(pattern: "\\{\\{\\s*outlet::([^}]+?)\\s*\\}\\}", options: [.caseInsensitive])
            if let outletToken {
                turns = turns.map { turn in
                    guard turn.content.contains("{{"), let ns = turn.content as NSString? else { return turn }
                    let matches = outletToken.matches(in: turn.content, options: [], range: NSRange(location: 0, length: ns.length))
                    guard !matches.isEmpty else { return turn }
                    var out = turn.content
                    for m in matches.reversed() {
                        let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                        let value = world.outlets[name] ?? world.outlets.first(where: { $0.key.lowercased() == name.lowercased() })?.value ?? ""
                        if let r = out.range(of: ns.substring(with: m.range), options: .backwards) { out.replaceSubrange(r, with: value) }
                    }
                    var t = turn; t.content = out; return t
                }
            }
        }

        let droppedCount = max(0, cleanHistory.count - keptMessages.count)
        let totalTokens = TokenEstimator.estimate(turns, model: model)
        let diagnostics = PromptDiagnostics(
            generatedAt: isoNowString(),
            model: input.model,
            estimatedTokens: totalTokens,
            maxContextTokens: totalBudget,
            sections: sections,
            matchedLore: matchedTitles,
            skippedLore: world.skipped,
            recalledMemoryFacts: MemoryEngine.recallFacts(input.memoryBook, query: scanText, limit: 8).map { $0.content },
            recalledHistorySnippets: recalledSnippets,
            recalledDocuments: ragDocs.map { $0.title },
            droppedHistory: droppedCount
        )
        return PromptBuilder.Result(
            messages: turns,
            matchedLoreTitles: matchedTitles,
            droppedHistoryCount: droppedCount,
            systemPromptChars: system.count,
            diagnostics: diagnostics
        )
    }

    static func applyPromptRules(_ text: String, rules: [TextRule], role: String = "assistant", depth: Int, identity: RegexIdentity) -> String {
        let placement = role == "user" ? 1 : (role == "reasoning" ? 6 : 2)
        return RegexTextEngine.apply(text, rules: rules, placement: placement, depth: depth, isMarkdown: false, identity: identity)
    }
}

extension PromptEngine {
    /// 兼容旧版测试/调用的世界书匹配入口：只返回词条，不修改其它提示词结构。
    static func matchLore(card: CharacterCard?, preset: PresetInfo?, history: [ChatMessage], scanLimit: Int = 6, charBudget: Int = .max) -> [LoreEntry] {
        let pool = ((preset?.worldEntries ?? []) + (card?.loreEntries ?? [])).filter { !MvuEntryRouter.isForegroundExcluded($0.title) }
        let scan = history.suffix(max(1, scanLimit)).map { MessageTextSanitizer.displayText($0.content) }.joined(separator: "\n")
        let budget = charBudget == .max ? 2000 : max(50, charBudget / 2)
        return WorldEngine.resolve(entries: pool, scanText: scan, vectorQuery: scan, vectorEnabled: false, tokenBudget: budget).selected
    }
}
