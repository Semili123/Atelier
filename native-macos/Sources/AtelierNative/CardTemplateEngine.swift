import Foundation

/// 酒馆角色卡模板子集：支持 MVU 世界书常见的 EJS 控制流
/// （`<%_ if (...) { _%>` / `else if` / `else` / `}` / `<%= expr %>` / `<%- expr %>`）
/// 以及 `getvar('stat_data.xxx')` 查询。只做安全的白名单表达式求值，不执行任意 JavaScript。
enum CardTemplateEngine {
    private enum Value {
        case undefined
        case null
        case bool(Bool)
        case number(Double)
        case string(String)
        case object([String: Any])

        var isTruthy: Bool {
            switch self {
            case .undefined, .null: return false
            case .bool(let b): return b
            case .number(let d): return d != 0 && !d.isNaN
            case .string(let s): return !s.isEmpty
            case .object: return true
            }
        }

        var displayString: String {
            switch self {
            case .undefined, .null: return ""
            case .bool(let b): return b ? "true" : "false"
            case .number(let d):
                if d == d.rounded() && abs(d) < 9_000_000_000_000_000 { return String(Int(d)) }
                return String((d * 1_000_000).rounded() / 1_000_000)
            case .string(let s): return s
            case .object(let dict):
                if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
                   let s = String(data: data, encoding: .utf8) { return s }
                return ""
            }
        }

        var numberValue: Double {
            switch self {
            case .undefined, .null: return .nan
            case .bool(let b): return b ? 1 : 0
            case .number(let d): return d
            case .string(let s): return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .nan
            case .object: return .nan
            }
        }
    }

    private struct Frame {
        let parentActive: Bool
        var branchTaken: Bool
        var active: Bool
    }

    private indirect enum Expr {
        case literal(Value)
        case variable(String)
        case call(String, [Expr])
        case member(Expr, String)
        case unary(String, Expr)
        case binary(String, Expr, Expr)
    }

    private struct EvalContext {
        let statData: [String: Any]
        let variables: [String: String]
        var locals: [String: Value] = [:]

        func resolveGetvar(_ name: String) -> Value {
            let path = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if path == "stat_data" || path.hasPrefix("stat_data.") || path.hasPrefix("stat_data/") {
                guard let found = MvuEngine.lookupStatVariable(statData, path: path) else { return .undefined }
                return CardTemplateEngine.fromMvuValue(found)
            }
            if let local = locals[path] { return local }
            if let raw = variables[path] { return .string(raw) }
            return .undefined
        }
    }

    private static func fromMvuValue(_ value: MvuValue) -> Value {
        switch value {
        case .null: return .null
        case .bool(let b): return .bool(b)
        case .number(let d): return .number(d)
        case .string(let s): return .string(s)
        case .array(let arr):
            return .object(["items": arr.map { $0.anyValue }])
        case .object(let dict):
            var out: [String: Any] = [:]
            for (k, v) in dict { out[k] = v.anyValue }
            return .object(out)
        }
    }

    // MARK: 入口

    /// 渲染一段包含 EJS 标签的提示词/世界书文本；没有 EJS 时原样返回。
    static func render(_ text: String, statData: [String: Any], variables: [String: String] = [:]) -> String {
        guard text.contains("<%") else { return text }
        let chars = Array(text)
        var i = 0
        var output = ""
        var ctx = EvalContext(statData: statData, variables: variables)
        var frames: [Frame] = []
        func isActive() -> Bool { frames.last?.active ?? true }

        func appendText(_ segment: String) {
            if isActive() { output.append(segment) }
        }

        while i < chars.count {
            let segStart = i
            while i + 1 < chars.count, !(chars[i] == "<" && chars[i + 1] == "%") { i += 1 }
            if i + 1 >= chars.count {
                appendText(String(chars[segStart...]))
                break
            }
            if i > segStart { appendText(String(chars[segStart..<i])) }
            i += 2
            var openTrim = false
            if i < chars.count, chars[i] == "_" { openTrim = true; i += 1 }
            var kind = "code"
            if i < chars.count, chars[i] == "=" { kind = "output"; i += 1 }
            else if i < chars.count, chars[i] == "-" { kind = "raw"; i += 1 }
            else if i < chars.count, chars[i] == "#" { kind = "comment"; i += 1 }
            let contentStart = i
            var closeTrim = false
            while i + 1 < chars.count, !(chars[i] == "%" && chars[i + 1] == ">") { i += 1 }
            guard i + 1 < chars.count else {
                if kind != "comment" { appendText(String(chars[contentStart...])) }
                break
            }
            var contentEnd = i
            if contentEnd > contentStart, chars[contentEnd - 1] == "_" { closeTrim = true; contentEnd -= 1 }
            let content = String(chars[contentStart..<contentEnd])
            i += 2
            if openTrim { trimTrailingWhitespace(&output) }
            if closeTrim {
                while i < chars.count, chars[i].isWhitespace { i += 1 }
            }

            switch kind {
            case "comment":
                continue
            case "output", "raw":
                if isActive() {
                    let exprText = content.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let expr = parseExpression(exprText) {
                        output.append(evaluate(expr, ctx: &ctx).displayString)
                    }
                }
            default:
                processCode(content, ctx: &ctx, frames: &frames)
            }
        }
        return output
    }

    private static func trimTrailingWhitespace(_ s: inout String) {
        while let last = s.last, last.isWhitespace { s.removeLast() }
    }

    // MARK: 控制语句

    private static func processCode(_ raw: String, ctx: inout EvalContext, frames: inout [Frame]) {
        for stmt in splitStatements(raw) {
            let s = stmt.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { continue }
            if s.hasPrefix("if ") || s.hasPrefix("if(") || s.hasPrefix("if\t") {
                let rest = String(s.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let cond = extractCondition(rest) else { continue }
                let parent = frames.last?.active ?? true
                let truth = parent && evalCondition(cond, ctx: &ctx)
                frames.append(Frame(parentActive: parent, branchTaken: truth, active: truth))
                continue
            }
            if s.hasPrefix("}") {
                let rest = String(s.dropFirst(1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if rest.hasPrefix("else if") {
                    handleElseIf(rest, ctx: &ctx, frames: &frames)
                } else if rest.hasPrefix("else") {
                    handleElse(frames: &frames)
                } else if !frames.isEmpty {
                    frames.removeLast()
                }
                continue
            }
            if s.hasPrefix("else if") {
                handleElseIf(s, ctx: &ctx, frames: &frames)
                continue
            }
            if s.hasPrefix("else") {
                handleElse(frames: &frames)
                continue
            }
            // 可选局部变量：let x = getvar('...')
            if let re = try? NSRegularExpression(pattern: #"^(?:let|const|var)\s+([A-Za-z_$][A-Za-z0-9_$]*)\s*=\s*(.+?);?$"#) {
                let ns = s as NSString
                if let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                    let name = ns.substring(with: m.range(at: 1))
                    let exprText = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if let expr = parseExpression(exprText) {
                        ctx.locals[name] = evaluate(expr, ctx: &ctx)
                    }
                }
            }
        }
    }

    private static func handleElseIf(_ raw: String, ctx: inout EvalContext, frames: inout [Frame]) {
        guard !frames.isEmpty else { return }
        guard let cond = extractCondition(raw) else { return }
        let idx = frames.count - 1
        let parent = frames[idx].parentActive
        let taken = frames[idx].branchTaken
        let truth = parent && !taken && evalCondition(cond, ctx: &ctx)
        frames[idx].active = truth
        if truth { frames[idx].branchTaken = true }
    }

    private static func handleElse(frames: inout [Frame]) {
        guard !frames.isEmpty else { return }
        let idx = frames.count - 1
        let take = frames[idx].parentActive && !frames[idx].branchTaken
        frames[idx].active = take
        frames[idx].branchTaken = true
    }

    private static func evalCondition(_ source: String, ctx: inout EvalContext) -> Bool {
        guard let expr = parseExpression(source) else { return false }
        return evaluate(expr, ctx: &ctx).isTruthy
    }

    private static func extractCondition(_ stmt: String) -> String? {
        guard let open = stmt.firstIndex(of: "(") else { return nil }
        var depth = 0
        var quote: Character?
        var escaped = false
        var idx = open
        while idx < stmt.endIndex {
            let ch = stmt[idx]
            if let q = quote {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == q { quote = nil }
            } else if ch == "'" || ch == "\"" {
                quote = ch
            } else if ch == "(" {
                depth += 1
            } else if ch == ")" {
                depth -= 1
                if depth == 0 { return String(stmt[stmt.index(after: open)..<idx]) }
            }
            idx = stmt.index(after: idx)
        }
        return nil
    }

    private static func splitStatements(_ raw: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quote: Character?
        var escaped = false
        var depth = 0
        for ch in raw {
            if let q = quote {
                cur.append(ch)
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == q { quote = nil }
                continue
            }
            if ch == "'" || ch == "\"" { quote = ch; cur.append(ch); continue }
            if ch == "(" { depth += 1; cur.append(ch); continue }
            if ch == ")" { depth = max(0, depth - 1); cur.append(ch); continue }
            if (ch == "\n" || ch == ";") && depth == 0 {
                let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append(t) }
                cur = ""
                continue
            }
            cur.append(ch)
        }
        let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { out.append(t) }
        return out
    }

    // MARK: 表达式解析

    private struct Token {
        enum Kind: Equatable { case number, string, ident, op, lparen, rparen, comma, dot, eof }
        let kind: Kind
        let text: String
    }

    private static func tokenize(_ source: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(source)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch.isWhitespace { i += 1; continue }
            if ch == "'" || ch == "\"" {
                let q = ch
                i += 1
                var s = ""
                while i < chars.count, chars[i] != q {
                    if chars[i] == "\\", i + 1 < chars.count {
                        let next = chars[i + 1]
                        switch next {
                        case "n": s.append("\n"); i += 2
                        case "t": s.append("\t"); i += 2
                        default: s.append(next); i += 2
                        }
                    } else { s.append(chars[i]); i += 1 }
                }
                if i < chars.count { i += 1 }
                tokens.append(Token(kind: .string, text: s))
                continue
            }
            if ch.isNumber || (ch == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                var s = ""
                while i < chars.count, chars[i].isNumber || chars[i] == "." {
                    s.append(chars[i]); i += 1
                }
                tokens.append(Token(kind: .number, text: s))
                continue
            }
            if ch.isLetter || ch == "_" || ch == "$" {
                var s = ""
                while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "$" {
                    s.append(chars[i]); i += 1
                }
                tokens.append(Token(kind: .ident, text: s))
                continue
            }
            if ch == "(" { tokens.append(Token(kind: .lparen, text: "(")); i += 1; continue }
            if ch == ")" { tokens.append(Token(kind: .rparen, text: ")")); i += 1; continue }
            if ch == "," { tokens.append(Token(kind: .comma, text: ",")); i += 1; continue }
            if ch == "." { tokens.append(Token(kind: .dot, text: ".")); i += 1; continue }
            let three = String(chars[i..<min(i + 3, chars.count)])
            let two = String(chars[i..<min(i + 2, chars.count)])
            if ["===", "!=="].contains(three) {
                tokens.append(Token(kind: .op, text: three)); i += 3; continue
            }
            if ["==", "!=", ">=", "<=", "&&", "||"].contains(two) {
                tokens.append(Token(kind: .op, text: two)); i += 2; continue
            }
            if "+-*/%<>!?".contains(ch) {
                tokens.append(Token(kind: .op, text: String(ch))); i += 1; continue
            }
            i += 1
        }
        tokens.append(Token(kind: .eof, text: ""))
        return tokens
    }

    private struct Parser {
        let tokens: [Token]
        var pos = 0

        var current: Token { tokens[min(pos, tokens.count - 1)] }

        mutating func advance() { if pos < tokens.count - 1 { pos += 1 } }
        mutating func matchOp(_ ops: Set<String>) -> String? {
            if current.kind == .op, ops.contains(current.text) {
                let t = current.text; advance(); return t
            }
            return nil
        }
        mutating func consume(_ kind: Token.Kind) -> Bool {
            if current.kind == kind { advance(); return true }
            return false
        }

        mutating func parse() -> Expr? { parseOr() }
        mutating func parseOr() -> Expr? {
            guard var left = parseAnd() else { return nil }
            while let op = matchOp(["||"]) {
                guard let right = parseAnd() else { break }
                left = .binary(op, left, right)
            }
            return left
        }
        mutating func parseAnd() -> Expr? {
            guard var left = parseEquality() else { return nil }
            while let op = matchOp(["&&"]) {
                guard let right = parseEquality() else { break }
                left = .binary(op, left, right)
            }
            return left
        }
        mutating func parseEquality() -> Expr? {
            guard var left = parseComparison() else { return nil }
            while let op = matchOp(["===", "!==", "==", "!="]) {
                guard let right = parseComparison() else { break }
                left = .binary(op, left, right)
            }
            return left
        }
        mutating func parseComparison() -> Expr? {
            guard var left = parseAdd() else { return nil }
            while let op = matchOp([">=", "<=", ">", "<"]) {
                guard let right = parseAdd() else { break }
                left = .binary(op, left, right)
            }
            return left
        }
        mutating func parseAdd() -> Expr? {
            guard var left = parseMul() else { return nil }
            while let op = matchOp(["+", "-"]) {
                guard let right = parseMul() else { break }
                left = .binary(op, left, right)
            }
            return left
        }
        mutating func parseMul() -> Expr? {
            guard var left = parseUnary() else { return nil }
            while let op = matchOp(["*", "/", "%"]) {
                guard let right = parseUnary() else { break }
                left = .binary(op, left, right)
            }
            return left
        }
        mutating func parseUnary() -> Expr? {
            if let op = matchOp(["!", "-", "+"]) {
                guard let inner = parseUnary() else { return nil }
                return .unary(op, inner)
            }
            return parsePrimary()
        }
        mutating func parsePrimary() -> Expr? {
            let token = current
            switch token.kind {
            case .number:
                advance()
                return .literal(.number(Double(token.text) ?? 0))
            case .string:
                advance()
                return .literal(.string(token.text))
            case .ident:
                advance()
                let name = token.text
                if name == "true" { return .literal(.bool(true)) }
                if name == "false" { return .literal(.bool(false)) }
                if name == "null" { return .literal(.null) }
                if name == "undefined" { return .literal(.undefined) }
                if consume(.lparen) {
                    var args: [Expr] = []
                    if current.kind != .rparen {
                        while true {
                            guard let arg = parseOr() else { break }
                            args.append(arg)
                            if !consume(.comma) { break }
                        }
                    }
                    _ = consume(.rparen)
                    return .call(name, args)
                }
                return .variable(name)
            case .lparen:
                advance()
                let inner = parseOr()
                _ = consume(.rparen)
                return inner
            default:
                return nil
            }
        }
    }

    private static func parseExpression(_ source: String) -> Expr? {
        let tokens = tokenize(source)
        var p = Parser(tokens: tokens)
        return p.parse()
    }

    private static func evaluate(_ expr: Expr, ctx: inout EvalContext) -> Value {
        switch expr {
        case .literal(let v):
            return v
        case .variable(let name):
            if let local = ctx.locals[name] { return local }
            if name == "undefined" { return .undefined }
            if name == "null" { return .null }
            if name == "true" { return .bool(true) }
            if name == "false" { return .bool(false) }
            if let raw = ctx.variables[name] { return .string(raw) }
            return .undefined
        case .call(let name, let args):
            let values = args.map { evaluate($0, ctx: &ctx) }
            switch name {
            case "getvar", "get_message_variable", "getglobalvar", "getlocalvar":
                guard let first = values.first else { return .undefined }
                return ctx.resolveGetvar(first.displayString)
            case "Number", "parseInt", "parseFloat":
                guard let first = values.first else { return .number(.nan) }
                let n = first.numberValue
                if name == "parseInt", n.isFinite { return .number(n.rounded(.towardZero)) }
                return .number(n)
            case "String":
                return .string(values.first?.displayString ?? "")
            case "Boolean":
                return .bool(values.first?.isTruthy ?? false)
            default:
                return .undefined
            }
        case .member(let base, let name):
            let v = evaluate(base, ctx: &ctx)
            if case .object(let dict) = v, let child = dict[name] {
                return fromAny(child)
            }
            return .undefined
        case .unary(let op, let inner):
            let v = evaluate(inner, ctx: &ctx)
            switch op {
            case "!": return .bool(!v.isTruthy)
            case "-":
                let n = v.numberValue
                return n.isFinite ? .number(-n) : .number(.nan)
            default:
                let n = v.numberValue
                return n.isFinite ? .number(n) : .number(.nan)
            }
        case .binary(let op, let lhs, let rhs):
            let l = evaluate(lhs, ctx: &ctx)
            if op == "&&" { return l.isTruthy ? evaluate(rhs, ctx: &ctx) : l }
            if op == "||" { return l.isTruthy ? l : evaluate(rhs, ctx: &ctx) }
            let r = evaluate(rhs, ctx: &ctx)
            return applyBinary(op, l, r)
        }
    }

    private static func fromAny(_ any: Any) -> Value {
        if any is NSNull { return .null }
        if let s = any as? String { return .string(s) }
        if let arr = any as? [Any] { return .object(["items": arr]) }
        if let d = any as? [String: Any] { return .object(d) }
        if let b = any as? Bool { return .bool(b) }
        if let n = any as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            return .number(n.doubleValue)
        }
        return .undefined
    }

    private static func strictEqual(_ l: Value, _ r: Value) -> Bool {
        switch (l, r) {
        case (.undefined, .undefined), (.null, .null): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.number(let a), .number(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        default: return false
        }
    }

    private static func looseEqual(_ l: Value, _ r: Value) -> Bool {
        if strictEqual(l, r) { return true }
        switch (l, r) {
        case (.undefined, .null), (.null, .undefined): return true
        default: break
        }
        let ln = l.numberValue, rn = r.numberValue
        if ln.isFinite && rn.isFinite { return ln == rn }
        return l.displayString == r.displayString
    }

    private static func applyBinary(_ op: String, _ l: Value, _ r: Value) -> Value {
        switch op {
        case "===": return .bool(strictEqual(l, r))
        case "!==": return .bool(!strictEqual(l, r))
        case "==": return .bool(looseEqual(l, r))
        case "!=": return .bool(!looseEqual(l, r))
        case "<", "<=", ">", ">=":
            if case .string(let a) = l, case .string(let b) = r {
                switch op {
                case "<": return .bool(a < b)
                case "<=": return .bool(a <= b)
                case ">": return .bool(a > b)
                default: return .bool(a >= b)
                }
            }
            let ln = l.numberValue, rn = r.numberValue
            guard ln.isFinite && rn.isFinite else { return .bool(false) }
            switch op {
            case "<": return .bool(ln < rn)
            case "<=": return .bool(ln <= rn)
            case ">": return .bool(ln > rn)
            default: return .bool(ln >= rn)
            }
        case "+":
            if case .string = l { return .string(l.displayString + r.displayString) }
            if case .string = r { return .string(l.displayString + r.displayString) }
            let ln = l.numberValue, rn = r.numberValue
            return .number(ln + rn)
        case "-", "*", "/", "%":
            let ln = l.numberValue, rn = r.numberValue
            switch op {
            case "-": return .number(ln - rn)
            case "*": return .number(ln * rn)
            case "/": return .number(rn == 0 ? .nan : ln / rn)
            default: return .number(rn == 0 ? .nan : ln.truncatingRemainder(dividingBy: rn))
            }
        default:
            return .undefined
        }
    }

    // MARK: 变量宏

    /// 展开 `{{format_message_variable::stat_data}}` 等 MVU 变量展示宏。
    static func replaceMessageVariableMacros(_ text: String, statData: [String: Any]) -> String {
        guard text.contains("format_message_variable") else { return text }
        guard let re = try? NSRegularExpression(pattern: #"\{\{\s*format_message_variable::([^}]+?)\s*\}\}"#, options: [.caseInsensitive]) else { return text }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var out = text
        for m in matches.reversed() {
            let name = ns.substring(with: m.range(at: 1))
            let replacement = MvuEngine.formatMessageVariable(name, statData: statData) ?? ""
            out = (out as NSString).replacingCharacters(in: m.range(at: 0), with: replacement)
        }
        return out
    }
}