import Foundation

/// 快捷回复 / 输入框中可执行的 STScript 子集所产生的副作用指令。
enum StScriptAction: Equatable {
    case send(String)
    case system(String)
    case continueGeneration
    case impersonate
    case regenerate
    case abort
    /// P1-09：/trigger —— 不追加玩家消息，直接基于当前历史触发一楼回复。
    case trigger
}

struct StScriptContext {
    var charName: String = "角色"
    var userName: String = "玩家"
    var description: String = ""
    var personality: String = ""
    var scenario: String = ""
    var persona: String = ""
    var systemPrompt: String = ""
    var postHistory: String = ""
    var examples: String = ""
    var lastMessage: String = ""
    var lastUserMessage: String = ""
    var lastCharMessage: String = ""
    /// P1-09：当前会话参与上下文的消息数量（/messages）。
    var messageCount: Int = 0
    /// P1-09：输入框读写（/getinput /setinput）。
    var inputGetter: (() -> String)? = nil
    var inputSetter: ((String) -> Void)? = nil
    var chatVariables: [String: String] = [:]
    var globalVariables: [String: String] = [:]
    var now: Date = Date()
    /// 插件注册的斜杠命令回调：参数（命令名，不含 /；原始参数）→ 输出文本（nil 表示未处理）
    var pluginCommandHandler: ((String, String) -> String?)? = nil
}

struct StScriptResult {
    var ok: Bool { errors.isEmpty }
    let output: String
    let pipe: String
    let errors: [String]
    let executed: Int
    let chatVariables: [String: String]
    let globalVariables: [String: String]
    let actions: [StScriptAction]
}

/// 零 eval 的 STScript 解释器：变量读写与增减、/if 条件块、管道 | 与 {{pipe}}、常用斜杠命令（/send、/sys、/continue、/impersonate、/regenerate、/abort）。
enum StScriptEngine {
    static let maxSteps = 500

    static let knownCommands: Set<String> = [
        "/setvar", "/setlocalvar", "/setglobalvar", "/getvar", "/getlocalvar", "/getglobalvar",
        "/addvar", "/addlocalvar", "/addglobalvar", "/subvar", "/incvar", "/incglobalvar", "/decvar", "/decglobalvar",
        "/deletevar", "/deleteglobalvar", "/echo", "/if", "/else", "/pass", "/noop", "/return", "/comment", "/break",
        "/send", "/sys", "/continue", "/impersonate", "/regenerate", "/abort",
        // P1-09：补齐常用 STScript 文本/逻辑/随机/时间/生成命令。
        "/true", "/false", "/not", "/and", "/or", "/length", "/uppercase", "/lowercase", "/trim", "/reverse",
        "/concat", "/replace", "/match", "/choose", "/random", "/roll", "/time", "/date", "/datetime",
        "/stop", "/swipe", "/trigger", "/gen", "/generate",
        // P1-09：与执行器保持一致；/continueas 明确报未实现而不是被吞掉；/help 输出当前支持子集。
        "/continueas", "/help", "/upper-case", "/lower-case",
        // P1-09：数学、字符串判断、聊天上下文读取、输入框与时间/uuid 命令。
        "/add", "/sub", "/mul", "/div", "/mod", "/pow", "/round", "/floor", "/ceil", "/abs", "/min", "/max",
        "/contains", "/startswith", "/endswith",
        "/messages", "/lastmessage", "/lastusermessage", "/lastcharmessage", "/getinput", "/setinput",
        "/timestamp", "/uuid"
    ]

    /// 判断输入框文本是否属于可本地执行的 STScript 命令（避免把普通 /笑 等聊天文本误吞）。
    static func isStScriptInput(_ text: String, extraCommands: Set<String> = []) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return false }
        let first = trimmed.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "|" }).first.map(String.init)?.lowercased() ?? ""
        return knownCommands.contains(first) || extraCommands.contains(first)
    }

    // MARK: - Tokenizer

    private enum TokenKind { case word(String), sym(Character) }

    private static func tokenize(_ source: String) -> [TokenKind] {
        var tokens: [TokenKind] = []
        var buf = ""
        var i = source.startIndex
        var quote: Character?
        func flush() {
            if !buf.isEmpty {
                tokens.append(.word(buf))
                buf = ""
            }
        }
        func pushSep() {
            flush()
            if let prev = tokens.last {
                switch prev {
                case .word: tokens.append(.sym(";"))
                case .sym(let c) where c == "}": tokens.append(.sym(";"))
                default: break
                }
            }
        }
        while i < source.endIndex {
            let ch = source[i]
            if let q = quote {
                if ch == "\\", let next = source.index(i, offsetBy: 1, limitedBy: source.endIndex), next < source.endIndex {
                    buf.append(source[next])
                    i = source.index(after: next)
                    continue
                }
                if ch == q { buf.append(ch); quote = nil; i = source.index(after: i); continue }
                buf.append(ch)
                i = source.index(after: i)
                continue
            }
            if ch == "\"" || ch == "'" {
                // P1-09：保留引号字符，避免引号内的多空格/首尾空格在 token 重组时被压扁。
                quote = ch
                buf.append(ch)
                i = source.index(after: i)
                continue
            }
            if ch == "/", let next = source.index(i, offsetBy: 1, limitedBy: source.endIndex), next < source.endIndex, source[next] == "/" {
                while i < source.endIndex && source[i] != "\n" { i = source.index(after: i) }
                continue
            }
            if ch == "{", let next = source.index(i, offsetBy: 1, limitedBy: source.endIndex), next < source.endIndex, source[next] == "{" {
                // 宏 {{...}} 整体保留在一个词内
                if let close = source.range(of: "}}", range: next..<source.endIndex) {
                    buf.append(String(source[i..<close.upperBound]))
                    i = close.upperBound
                    continue
                }
            }
            if ch == "{" { flush(); tokens.append(.sym("{")); i = source.index(after: i); continue }
            if ch == "}" { flush(); tokens.append(.sym("}")); i = source.index(after: i); continue }
            if ch == "|" || ch == ";" || ch == "\n" {
                pushSep()
                i = source.index(after: i)
                continue
            }
            if ch == " " || ch == "\t" || ch == "\r" {
                flush()
                i = source.index(after: i)
                continue
            }
            buf.append(ch)
            i = source.index(after: i)
        }
        flush()
        return tokens
    }

    // MARK: - AST

    private indirect enum Stmt {
        case cmd(name: String, rawArgs: String)
        case ifBlock(condTokens: [String], thenBlock: [Stmt], elseBlock: [Stmt])
    }

    private struct ParseFailure: Error { let message: String }

    private static func parseStatements(_ tokens: [TokenKind], _ pos: inout Int, inBrace: Bool) throws -> [Stmt] {
        var out: [Stmt] = []
        while pos < tokens.count {
            let tok = tokens[pos]
            if case .sym(";") = tok { pos += 1; continue }
            if case .sym("}") = tok {
                guard inBrace else { throw ParseFailure(message: "STScript 中有多余的 }") }
                pos += 1
                return out
            }
            guard case .word(let word) = tok else {
                if case .sym(let c) = tok { throw ParseFailure(message: "意外的符号 \(c)") }
                continue
            }
            let lower = word.lowercased()
            if lower == "/if" {
                pos += 1
                var condTokens: [String] = []
                while pos < tokens.count {
                    let t = tokens[pos]
                    if case .sym("{") = t { break }
                    if case .sym(";") = t { throw ParseFailure(message: "/if 条件后缺少 { 代码块") }
                    if case .word(let v) = t { condTokens.append(v) }
                    else if case .sym(let c) = t { condTokens.append(String(c)) }
                    pos += 1
                }
                guard pos < tokens.count, case .sym("{") = tokens[pos] else { throw ParseFailure(message: "/if 条件后需要 { ... } 代码块") }
                pos += 1
                let thenBlock = try parseStatements(tokens, &pos, inBrace: true)
                var look = pos
                while look < tokens.count, case .sym(";") = tokens[look] { look += 1 }
                var elseBlock: [Stmt] = []
                if look < tokens.count, case .word(let v) = tokens[look], v.lowercased() == "/else" || v.lowercased() == "else" {
                    pos = look + 1
                    var braceLook = pos
                    while braceLook < tokens.count, case .sym(";") = tokens[braceLook] { braceLook += 1 }
                    guard braceLook < tokens.count, case .sym("{") = tokens[braceLook] else { throw ParseFailure(message: "/else 后需要 { ... } 代码块") }
                    pos = braceLook + 1
                    elseBlock = try parseStatements(tokens, &pos, inBrace: true)
                } else {
                    pos = look
                }
                out.append(.ifBlock(condTokens: condTokens, thenBlock: thenBlock, elseBlock: elseBlock))
                continue
            }
            guard word.hasPrefix("/") else { throw ParseFailure(message: "无法识别的 STScript 语句「\(word)」（命令需以 / 开头）") }
            pos += 1
            var rawParts: [String] = []
            while pos < tokens.count {
                let t = tokens[pos]
                if case .sym(";") = t { break }
                if case .sym("}") = t { break }
                if case .word(let v) = t { rawParts.append(v) }
                else if case .sym(let c) = t { rawParts.append(String(c)) }
                pos += 1
            }
            if lower != "/else" || !rawParts.isEmpty {
                out.append(.cmd(name: lower, rawArgs: rawParts.joined(separator: " ")))
            }
        }
        if inBrace { throw ParseFailure(message: "STScript 代码块缺少闭合的 }") }
        return out
    }

    // MARK: - Helpers

    private static func formatStScriptNumber(_ value: Double) -> String {
        guard value.isFinite else { return String(value) }
        if value == value.rounded() && abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }

    private static func splitQuotedArgs(_ raw: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quote: Character? = nil
        var i = raw.startIndex
        while i < raw.endIndex {
            let ch = raw[i]
            if let q = quote {
                if ch == "\\", raw.index(after: i) < raw.endIndex {
                    let n = raw[raw.index(after: i)]
                    cur.append(n)
                    i = raw.index(after: raw.index(after: i))
                    continue
                }
                if ch == q { quote = nil } else { cur.append(ch) }
                i = raw.index(after: i)
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; i = raw.index(after: i); continue }
            if ch == " " || ch == "\t" || ch == "\n" {
                if !cur.isEmpty { out.append(cur); cur = "" }
                i = raw.index(after: i)
                continue
            }
            cur.append(ch)
            i = raw.index(after: i)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    private static func stripQuotes(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count >= 2, let f = t.first, let l = t.last, f == l, f == "\"" || f == "'" {
            return String(t.dropFirst().dropLast())
        }
        return t
    }

    private static func parseKeyValue(_ raw: String, pipe: String) -> (key: String, value: String) {
        let s = stripQuotes(raw)
        if let eq = s.firstIndex(of: "="), eq != s.startIndex {
            var key = String(s[..<eq]).trimmingCharacters(in: .whitespaces)
            key = stripQuotes(key)
            let value = stripQuotes(String(s[s.index(after: eq)...]).trimmingCharacters(in: .whitespaces))
            return (key, value)
        }
        let parts = s.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
        if parts.count == 2 {
            return (String(parts[0]), stripQuotes(String(parts[1])))
        }
        if let only = parts.first {
            return (String(only), stripQuotes(pipe))
        }
        return ("", stripQuotes(pipe))
    }

    private static func truthy(_ v: String) -> Bool {
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !(t.isEmpty || t == "0" || t == "false" || t == "null" || t == "undefined")
    }

    private static func compareOperands(_ leftRaw: String, _ op: String, _ rightRaw: String) -> Bool {
        let left = stripQuotes(leftRaw), right = stripQuotes(rightRaw)
        let ln = Double(left.trimmingCharacters(in: .whitespacesAndNewlines))
        let rn = Double(right.trimmingCharacters(in: .whitespacesAndNewlines))
        let bothNum = !left.trimmingCharacters(in: .whitespaces).isEmpty && !right.trimmingCharacters(in: .whitespaces).isEmpty && ln != nil && rn != nil
        switch op {
        case "==", "=": return bothNum ? ln! == rn! : left.trimmingCharacters(in: .whitespaces) == right.trimmingCharacters(in: .whitespaces)
        case "!=": return bothNum ? ln! != rn! : left.trimmingCharacters(in: .whitespaces) != right.trimmingCharacters(in: .whitespaces)
        case ">": return bothNum ? ln! > rn! : left > right
        case "<": return bothNum ? ln! < rn! : left < right
        case ">=": return bothNum ? ln! >= rn! : left >= right
        case "<=": return bothNum ? ln! <= rn! : left <= right
        case "contains", "includes": return left.contains(right)
        default: return false
        }
    }

    // MARK: - Macros

    /// 只做宏展开（用于普通快捷回复文本），不执行脚本。
    static func expandMacros(_ raw: String, context: StScriptContext, pipe: String = "") -> String {
        let replaced = replacePipeMacro(raw, pipe: pipe)
        var merged = context.globalVariables.merging(context.chatVariables) { _, new in new }
        var ctx = MacroContext(
            charName: context.charName,
            userName: context.userName,
            description: context.description,
            personality: context.personality,
            scenario: context.scenario,
            persona: context.persona,
            systemPrompt: context.systemPrompt,
            postHistory: context.postHistory,
            examples: context.examples,
            lastMessage: context.lastMessage,
            lastUserMessage: context.lastUserMessage,
            lastCharMessage: context.lastCharMessage,
            variables: merged,
            now: context.now
        )
        var body = MacroEngine.applyVariableDirectives(replaced, context: &ctx)
        body = MacroEngine.resolve(body, context: &ctx)
        return body
    }

    // MARK: - Run

    static func run(_ source: String, context: StScriptContext) -> StScriptResult {
        var chatVars = context.chatVariables
        var globalVars = context.globalVariables
        var localVars: [String: String] = [:]
        var pipe = ""
        var outputs: [String] = []
        var errors: [String] = []
        var actions: [StScriptAction] = []
        var executed = 0
        var halted = false

        func expand(_ raw: String) -> String {
            let replaced = replacePipeMacro(raw, pipe: pipe)
            var merged = globalVars.merging(chatVars) { _, new in new }
            for (k, v) in localVars { merged[k] = v }
            var ctx = MacroContext(
                charName: context.charName,
                userName: context.userName,
                description: context.description,
                personality: context.personality,
                scenario: context.scenario,
                persona: context.persona,
                systemPrompt: context.systemPrompt,
                postHistory: context.postHistory,
                examples: context.examples,
                lastMessage: context.lastMessage,
                lastUserMessage: context.lastUserMessage,
                lastCharMessage: context.lastCharMessage,
                variables: merged,
                now: context.now
            )
            var body = MacroEngine.applyVariableDirectives(replaced, context: &ctx)
            body = MacroEngine.resolve(body, context: &ctx)
            return body
        }

        func storeSet(_ scope: String, _ key: String, _ value: String) {
            if scope == "global" { globalVars[key] = value }
            else if scope == "local" { localVars[key] = value }
            else { chatVars[key] = value }
        }
        func storeGet(_ scope: String, _ key: String) -> String? {
            if scope == "global" { return globalVars[key] }
            if scope == "local" { return localVars[key] }
            if let v = chatVars[key] { return v }
            return localVars[key]
        }
        func storeDelete(_ scope: String, _ key: String) {
            if scope == "global" { globalVars.removeValue(forKey: key) }
            else if scope == "local" { localVars.removeValue(forKey: key) }
            else { chatVars.removeValue(forKey: key) }
        }

        func evalCondition(_ condTokens: [String]) -> Bool {
            let expanded = condTokens.map { expand($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard !expanded.isEmpty else { return false }
            if expanded.count >= 3 {
                let left = expanded[0], op = expanded[1].lowercased()
                let right = stripQuotes(expanded.dropFirst(2).joined(separator: " "))
                return compareOperands(left, op, right)
            }
            let joined = expanded.joined(separator: " ")
            if let m = firstMatch(joined, pattern: #"^(.+?)\s*(==|!=|>=|<=|=|>|<|contains|includes)\s*([\s\S]+)$"#) {
                return compareOperands(stripQuotes(m[1]), m[2].lowercased(), stripQuotes(m[3]))
            }
            if expanded.count == 2 { return truthy(expanded[0]) && truthy(expanded[1]) }
            return truthy(joined)
        }

        func runBlock(_ stmts: [Stmt]) throws {
            for st in stmts {
                if halted { return }
                if executed >= maxSteps { throw ParseFailure(message: "STScript 执行步数超过 \(maxSteps) 上限，已安全中止") }
                switch st {
                case .ifBlock(let condTokens, let thenBlock, let elseBlock):
                    let cond = evalCondition(condTokens)
                    try runBlock(cond ? thenBlock : elseBlock)
                case .cmd(let cmd, let rawArgs):
                    executed += 1
                    let raw = expand(rawArgs).trimmingCharacters(in: .whitespacesAndNewlines)
                    let rawTokens = raw.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
                    func readKey(_ fallback: String = "") -> String {
                        guard let first = rawTokens.first else { return fallback }
                        return stripQuotes(first)
                    }
                    switch cmd {
                    case "/setvar", "/setlocalvar", "/setglobalvar":
                        let scope = cmd == "/setglobalvar" ? "global" : (cmd == "/setlocalvar" ? "local" : "chat")
                        let (key, value) = parseKeyValue(raw, pipe: pipe)
                        guard !key.isEmpty else { throw ParseFailure(message: "\(cmd) 缺少变量名") }
                        storeSet(scope, key, value)
                        pipe = value
                    case "/getvar", "/getlocalvar", "/getglobalvar":
                        let scope = cmd == "/getglobalvar" ? "global" : (cmd == "/getlocalvar" ? "local" : "chat")
                        let key = readKey()
                        pipe = storeGet(scope, key) ?? ""
                        outputs.append(pipe)
                    case "/addvar", "/addlocalvar", "/addglobalvar", "/subvar":
                        let scope = cmd == "/addglobalvar" ? "global" : (cmd == "/addlocalvar" ? "local" : "chat")
                        let (key, value) = parseKeyValue(raw, pipe: pipe)
                        guard !key.isEmpty else { throw ParseFailure(message: "\(cmd) 缺少变量名") }
                        let cur = storeGet(scope, key)
                        if let cur, let n1 = Double(cur), let n2 = Double(value) {
                            let next = n1 + (cmd == "/subvar" ? -1 : 1) * n2
                            let text: String
                            if next == next.rounded() && !value.contains(".") && !cur.contains(".") {
                                text = String(Int(next))
                            } else {
                                text = String(next)
                            }
                            storeSet(scope, key, text)
                            pipe = text
                        } else {
                            let next = (cur ?? "") + value
                            storeSet(scope, key, next)
                            pipe = next
                        }
                    case "/incvar", "/incglobalvar", "/decvar", "/decglobalvar":
                        let scope = cmd.hasSuffix("globalvar") ? "global" : "chat"
                        let key = readKey()
                        guard !key.isEmpty else { throw ParseFailure(message: "\(cmd) 缺少变量名") }
                        let cur = Double(storeGet(scope, key) ?? "0") ?? 0
                        let delta = rawTokens.count > 1 ? (Double(rawTokens[1]) ?? 1) : 1
                        let next = cur + (cmd.hasPrefix("/dec") ? -delta : delta)
                        let text = next == next.rounded() ? String(Int(next)) : String(next)
                        storeSet(scope, key, text)
                        pipe = text
                    case "/deletevar", "/deleteglobalvar":
                        let scope = cmd == "/deleteglobalvar" ? "global" : "chat"
                        storeDelete(scope, readKey())
                        pipe = ""
                    case "/echo":
                        pipe = stripQuotes(raw)
                        outputs.append(pipe)
                    case "/pass":
                        break
                    case "/noop", "/comment":
                        break
                    case "/return":
                        if !raw.isEmpty {
                            let v = stripQuotes(raw)
                            outputs.append(v)
                            pipe = v
                        }
                        halted = true
                    case "/break":
                        halted = true
                    case "/send":
                        let text = stripQuotes(raw.isEmpty ? pipe : raw)
                        if !text.isEmpty { actions.append(.send(text)); pipe = text }
                    case "/sys":
                        let text = stripQuotes(raw.isEmpty ? pipe : raw)
                        if !text.isEmpty { actions.append(.system(text)); pipe = text }
                    case "/continue", "/impersonate", "/regenerate", "/abort":
                        switch cmd {
                        case "/continue": actions.append(.continueGeneration)
                        case "/impersonate": actions.append(.impersonate)
                        case "/regenerate": actions.append(.regenerate)
                        default: actions.append(.abort)
                        }
                    case "/trigger", "/gen", "/generate":
                        actions.append(.trigger)
                    case "/stop":
                        actions.append(.abort)
                    case "/swipe":
                        actions.append(.regenerate)
                    case "/true":
                        pipe = "true"
                    case "/false":
                        pipe = "false"
                    case "/not":
                        let v = raw.isEmpty ? pipe : stripQuotes(raw)
                        pipe = truthy(v) ? "false" : "true"
                    case "/and", "/or":
                        let args = raw.isEmpty ? [pipe] : splitQuotedArgs(raw)
                        let vals = args.isEmpty ? [pipe] : args
                        let result = cmd == "/and" ? vals.allSatisfy(truthy) : vals.contains(where: truthy)
                        pipe = result ? "true" : "false"
                    case "/length":
                        let t = raw.isEmpty ? pipe : stripQuotes(raw)
                        pipe = String(t.count)
                    case "/uppercase", "/upper-case":
                        pipe = (raw.isEmpty ? pipe : stripQuotes(raw)).uppercased()
                    case "/lowercase", "/lower-case":
                        pipe = (raw.isEmpty ? pipe : stripQuotes(raw)).lowercased()
                    case "/trim":
                        pipe = (raw.isEmpty ? pipe : stripQuotes(raw)).trimmingCharacters(in: .whitespacesAndNewlines)
                    case "/reverse":
                        pipe = String((raw.isEmpty ? pipe : stripQuotes(raw)).reversed())
                    case "/concat":
                        let args = splitQuotedArgs(raw)
                        pipe = args.isEmpty ? pipe : args.joined(separator: "")
                    case "/replace":
                        let args = splitQuotedArgs(raw)
                        guard args.count >= 2 else { throw ParseFailure(message: "/replace 需要旧文本与新文本两个参数") }
                        pipe = pipe.replacingOccurrences(of: args[0], with: args[1])
                    case "/match":
                        let pattern = raw.isEmpty ? pipe : stripQuotes(raw)
                        if pattern.isEmpty {
                            pipe = ""
                        } else {
                            pipe = firstMatch(pipe, pattern: pattern)?.first ?? ""
                        }
                    case "/choose":
                        let args = splitQuotedArgs(raw)
                        pipe = args.randomElement() ?? ""
                    case "/random":
                        let args = splitQuotedArgs(raw).compactMap { Int($0) }
                        if args.count >= 2 {
                            let lo = min(args[0], args[1]), hi = max(args[0], args[1])
                            pipe = String(Int.random(in: lo...hi))
                        } else if args.count == 1 {
                            pipe = String(Int.random(in: 0..<max(1, args[0])))
                        } else {
                            pipe = String(Int.random(in: 0...999999))
                        }
                    case "/roll":
                        let expr = raw.isEmpty ? "1d6" : stripQuotes(raw)
                        pipe = String(MacroEngine.rollDice(expr))
                    case "/time", "/date", "/datetime":
                        let f = DateFormatter()
                        f.locale = Locale(identifier: "en_US_POSIX")
                        f.dateFormat = cmd == "/time" ? "HH:mm:ss" : (cmd == "/date" ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm:ss")
                        pipe = f.string(from: context.now)
                    case "/add", "/sub", "/mul", "/div", "/mod", "/pow", "/min", "/max":
                        // 参数可以是 "a b"，也可以是当前 pipe 作为左操作数 + 一个参数（5 | /add 3）。
                        let nums = splitQuotedArgs(raw).compactMap { Double($0) }
                        let left: Double
                        let right: Double
                        if nums.count >= 2 { left = nums[0]; right = nums[1] }
                        else if nums.count == 1 {
                            if let p = Double(pipe.trimmingCharacters(in: .whitespacesAndNewlines)) { left = p; right = nums[0] }
                            else if cmd == "/min" || cmd == "/max" { left = nums[0]; right = nums[0] }
                            else { left = nums[0]; right = 0 }
                        } else {
                            throw ParseFailure(message: "\(cmd) 需要至少一个数字参数")
                        }
                        let value: Double
                        switch cmd {
                        case "/add": value = left + right
                        case "/sub": value = left - right
                        case "/mul": value = left * right
                        case "/div":
                            guard right != 0 else { throw ParseFailure(message: "/div 除数不能为 0") }
                            value = left / right
                        case "/mod":
                            guard right != 0 else { throw ParseFailure(message: "/mod 除数不能为 0") }
                            value = fmod(left, right)
                        case "/pow": value = Foundation.pow(left, right)
                        case "/min": value = Swift.min(left, right)
                        default: value = Swift.max(left, right)
                        }
                        pipe = formatStScriptNumber(value)
                    case "/round", "/floor", "/ceil", "/abs":
                        let src = splitQuotedArgs(raw).first ?? pipe.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let n = Double(src) else { throw ParseFailure(message: "\(cmd) 需要一个数字参数或数值管道") }
                        let value: Double
                        switch cmd {
                        case "/round": value = n.rounded()
                        case "/floor": value = Foundation.floor(n)
                        case "/ceil": value = Foundation.ceil(n)
                        default: value = Swift.abs(n)
                        }
                        pipe = formatStScriptNumber(value)
                    case "/contains", "/startswith", "/endswith":
                        let args = splitQuotedArgs(raw)
                        let needle = args.first ?? ""
                        let hay = args.count >= 2 ? args.dropFirst().joined(separator: " ") : pipe
                        let ok: Bool
                        if cmd == "/contains" { ok = hay.contains(needle) }
                        else if cmd == "/startswith" { ok = hay.hasPrefix(needle) }
                        else { ok = hay.hasSuffix(needle) }
                        pipe = ok ? "true" : "false"
                    case "/messages":
                        pipe = String(context.messageCount)
                    case "/lastmessage":
                        pipe = context.lastMessage
                    case "/lastusermessage":
                        pipe = context.lastUserMessage
                    case "/lastcharmessage":
                        pipe = context.lastCharMessage
                    case "/getinput":
                        pipe = context.inputGetter?() ?? ""
                    case "/setinput":
                        let text = stripQuotes(raw.isEmpty ? pipe : raw)
                        context.inputSetter?(text)
                        pipe = text
                    case "/timestamp":
                        pipe = String(Int(context.now.timeIntervalSince1970))
                    case "/uuid":
                        pipe = UUID().uuidString.lowercased()
                    case "/help":
                        // 明确列出本地可直接执行的命令子集；ST 全量约 457 个命令不会伪装已实现。
                        let list = knownCommands.sorted().joined(separator: " ")
                        pipe = "灯下 STScript 兼容子集（\(knownCommands.count) 个，按需实现；未列出的命令会明确报错，可由灯下插件 Atelier.command() 扩展）：\n" + list
                        outputs.append(pipe)
                    case "/continueas":
                        // P1-09：不再静默伪装成 /continue；按 ST 语义明确报未实现，避免用户误以为切了角色。
                        throw ParseFailure(message: "/continueas 需要指定角色卡名，当前版本尚未实现；可先用 /impersonate 或直接续写")
                    default:
                        if let handler = context.pluginCommandHandler,
                           let pluginOut = handler(cmd, raw) {
                            pipe = pluginOut
                            if !pluginOut.isEmpty { outputs.append(pluginOut) }
                            break
                        }
                        throw ParseFailure(message: "暂不支持该 STScript 命令：\(cmd)（支持变量、逻辑/文本/随机/时间命令、/if、/send、/sys、/continue、/trigger、/regenerate、/abort 等；灯下插件可通过 Atelier.command() 注册命令）")
                    }
                }
            }
        }

        do {
            let tokens = tokenize(source)
            var pos = 0
            let stmts = try parseStatements(tokens, &pos, inBrace: false)
            try runBlock(stmts)
        } catch let f as ParseFailure {
            errors.append(f.message)
        } catch {
            errors.append(error.localizedDescription)
        }

        return StScriptResult(
            output: outputs.joined(separator: "\n"),
            pipe: pipe,
            errors: errors,
            executed: executed,
            chatVariables: chatVars,
            globalVariables: globalVars,
            actions: actions
        )
    }

    private static func replacePipeMacro(_ raw: String, pipe: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #"\{\{\s*pipe\s*\}\}"#, options: [.caseInsensitive]) else { return raw }
        let ns = raw as NSString
        let matches = re.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return raw }
        var out = raw
        for m in matches.reversed() {
            if let r = Range(m.range, in: out) { out.replaceSubrange(r, with: pipe) }
        }
        return out
    }

    private static func firstMatch(_ text: String, pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var out: [String] = []
        for i in 0..<m.numberOfRanges {
            let r = m.range(at: i)
            out.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return out
    }
}