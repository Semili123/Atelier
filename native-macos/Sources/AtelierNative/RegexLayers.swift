import Foundation

// MARK: - 正则规则编码 / 解码（SillyTavern 兼容字段）

enum RegexRuleCodec {
    /// 由旧 scope 推导 SillyTavern placement。
    static func placements(fromScope scope: String) -> [Int] {
        switch scope {
        case "user": return [1]
        case "assistant": return [2]
        case "world": return [5]
        case "reasoning": return [6]
        default: return [1, 2]
        }
    }

    static func scope(fromPlacements placements: [Int]) -> String {
        if placements == [1] { return "user" }
        if placements == [2] { return "assistant" }
        if placements == [5] { return "world" }
        if placements == [6] { return "reasoning" }
        return "both"
    }

    static func displayScopeLabel(_ rule: TextRule) -> String {
        let p = rule.placements.isEmpty ? placements(fromScope: rule.scope) : rule.placements
        var names: [String] = []
        if p.contains(1) { names.append("用户输入") }
        if p.contains(2) { names.append("AI 输出") }
        if p.contains(3) { names.append("斜杠命令") }
        if p.contains(5) { names.append("世界书") }
        if p.contains(6) { names.append("思考") }
        return names.isEmpty ? "未设置" : names.joined(separator: " / ")
    }

    /// 解析 `/pattern/flags` 或纯 pattern。
    static func parseFindRegex(_ raw: String) -> (pattern: String, flags: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return (raw, "") }
        let chars = Array(trimmed)
        var closing: Int?
        var j = chars.count - 1
        while j > 0 {
            if chars[j] == "/" {
                var backslashes = 0
                var k = j - 1
                while k > 0 && chars[k] == "\\" { backslashes += 1; k -= 1 }
                if backslashes % 2 == 0 { closing = j; break }
            }
            j -= 1
        }
        guard let closing, closing + 1 <= chars.count else { return (raw, "") }
        let flags = String(chars[(closing + 1)...])
        guard flags.allSatisfy({ $0.isLetter }) else { return (raw, "") }
        let body = String(chars[1..<closing]).replacingOccurrences(of: "\\/", with: "/")
        return (body, flags)
    }

    static func parseSubstituteMode(_ raw: Any?) -> Int {
        if let s = raw as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == "raw" || lower == "1" { return 1 }
            if lower == "escaped" || lower == "2" { return 2 }
            return 0
        }
        if let v = JSONField.int(raw, default: 0) as Int?, v == 1 || v == 2 { return v }
        return 0
    }

    static func parseOptionalInt(_ raw: Any?) -> Int? {
        guard let raw, !(raw is NSNull) else { return nil }
        if let s = raw as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return nil }
            return Int(t)
        }
        if raw is NSNumber { return JSONField.int(raw, default: 0) }
        return nil
    }

    static func parseOptionalString(_ raw: Any?) -> String? {
        guard let raw, !(raw is NSNull) else { return nil }
        let s = JSONField.string(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// 从持久化字典或 SillyTavern 脚本字典解析为 TextRule。
    static func parseRule(_ r: [String: Any], fallbackId: String = "rule-\(UUID().uuidString.lowercased())") -> TextRule? {
        let isST = r["findRegex"] != nil || r["scriptName"] != nil || r["replaceString"] != nil
        let name = JSONField.string(r["scriptName"]).isEmpty
            ? JSONField.string(r["name"], default: isST ? "ST 正则" : "规则")
            : JSONField.string(r["scriptName"])

        var pattern = JSONField.string(r["pattern"])
        var flags = JSONField.string(r["flags"])
        if isST || r["findRegex"] != nil {
            let rawFind = JSONField.string(r["findRegex"])
            guard !rawFind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let parsed = parseFindRegex(rawFind)
            pattern = parsed.pattern
            flags = parsed.flags
        }
        guard !pattern.isEmpty else { return nil }

        let replacement = r["replaceString"] == nil ? JSONField.string(r["replacement"]) : JSONField.string(r["replaceString"])
        let enabled: Bool
        if r["enabled"] != nil { enabled = JSONField.bool(r["enabled"], default: true) }
        else { enabled = !JSONField.bool(r["disabled"]) }

        let placements = JSONField.list(r["placement"] ?? r["placements"]).map { JSONField.int($0) }.filter { $0 > 0 }
        let explicitScope = JSONField.string(r["scope"])
        let scope: String
        if !placements.isEmpty { scope = explicitScope.isEmpty ? RegexRuleCodec.scope(fromPlacements: placements) : explicitScope }
        else if !explicitScope.isEmpty { scope = explicitScope }
        else { scope = "assistant" }

        let hasPromptFlag = r["runOnPrompt"] != nil
        let hasDisplayFlag = r["runOnDisplay"] != nil
        let markdownOnly = JSONField.bool(r["markdownOnly"])
        let promptOnly = JSONField.bool(r["promptOnly"])
        let runOnPrompt = hasPromptFlag ? JSONField.bool(r["runOnPrompt"]) : (promptOnly || !markdownOnly)
        let runOnDisplay = hasDisplayFlag ? JSONField.bool(r["runOnDisplay"]) : !promptOnly

        let trims: [String]
        if let arr = r["trimStrings"] as? [Any] {
            trims = arr.map { JSONField.string($0) }.filter { !$0.isEmpty }
        } else {
            trims = JSONField.string(r["trimStrings"])
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        let existingId = JSONField.string(r["id"])
        let rule = TextRule(
            id: (isST || existingId.isEmpty) ? fallbackId : existingId,
            name: name,
            pattern: pattern,
            flags: flags,
            replacement: replacement,
            enabled: enabled,
            scope: scope,
            runOnPrompt: runOnPrompt,
            runOnDisplay: runOnDisplay,
            minDepth: parseOptionalInt(r["minDepth"]),
            maxDepth: parseOptionalInt(r["maxDepth"]),
            placements: placements,
            trimStrings: trims,
            substituteRegex: parseSubstituteMode(r["substituteRegex"] ?? r["substitute_regex"]),
            runOnEdit: JSONField.bool(r["runOnEdit"])
        )
        return rule
    }

    /// 解析持久化数组或 SillyTavern 导出（单条 / 数组 / { regex_scripts: [...] }）。
    static func parseRules(_ raw: Any?, idPrefix: String = "rule") -> [TextRule] {
        var list: [Any] = []
        if let arr = raw as? [Any] { list = arr }
        else if let dict = raw as? [String: Any] {
            if let arr = dict["regex_scripts"] as? [Any] { list = arr }
            else if dict["findRegex"] != nil || dict["pattern"] != nil { list = [dict] }
        }
        var out: [TextRule] = []
        for (i, item) in list.enumerated() {
            guard let d = item as? [String: Any], let rule = parseRule(d, fallbackId: "\(idPrefix)-\(i)-\(UUID().uuidString.lowercased().prefix(6))") else { continue }
            out.append(rule)
        }
        return out
    }

    static func parseSTScripts(_ raw: Any, idPrefix: String = "st-rule") -> [TextRule] {
        parseRules(raw, idPrefix: idPrefix)
    }

    static func importSTRegexJSON(_ data: Data) -> [TextRule] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        return parseRules(obj)
    }

    static func exportSTArray(_ rules: [TextRule]) -> [[String: Any]] {
        rules.map { r in
            let placements = r.placements.isEmpty ? RegexRuleCodec.placements(fromScope: r.scope) : r.placements
            var d: [String: Any] = [
                "id": r.id,
                "scriptName": r.name,
                "findRegex": "/\(r.pattern.replacingOccurrences(of: "/", with: "\\/"))/\(r.flags)",
                "replaceString": r.replacement,
                "placement": placements,
                "disabled": !r.enabled,
                "markdownOnly": r.runOnDisplay && !r.runOnPrompt,
                "promptOnly": r.runOnPrompt && !r.runOnDisplay,
                "runOnEdit": r.runOnEdit,
                "substituteRegex": r.substituteRegex == 1 ? "RAW" : (r.substituteRegex == 2 ? "ESCAPED" : "NONE")
            ]
            if !r.trimStrings.isEmpty { d["trimStrings"] = r.trimStrings }
            if let v = r.minDepth { d["minDepth"] = v }
            if let v = r.maxDepth { d["maxDepth"] = v }
            return d
        }
    }

    static func exportSTRegexJSON(_ rules: [TextRule]) -> Data? {
        try? JSONSerialization.data(withJSONObject: exportSTArray(rules), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    static func storedDict(_ r: TextRule) -> [String: Any] {
        var d: [String: Any] = [
            "id": r.id, "name": r.name, "pattern": r.pattern, "flags": r.flags,
            "replacement": r.replacement, "enabled": r.enabled, "scope": r.scope,
            "runOnPrompt": r.runOnPrompt, "runOnDisplay": r.runOnDisplay
        ]
        if !r.placements.isEmpty { d["placements"] = r.placements }
        if !r.trimStrings.isEmpty { d["trimStrings"] = r.trimStrings }
        if r.substituteRegex != 0 { d["substituteRegex"] = r.substituteRegex }
        if r.runOnEdit { d["runOnEdit"] = true }
        if let v = r.minDepth { d["minDepth"] = v }
        if let v = r.maxDepth { d["maxDepth"] = v }
        return d
    }

    static func storedArray(_ rules: [TextRule]) -> [[String: Any]] {
        rules.map(storedDict)
    }
}

// MARK: - 正则引擎（SillyTavern 语义）

struct RegexIdentity: Equatable {
    var charName: String
    var userName: String
}

enum RegexTextEngine {
    struct AppliedRecord: Equatable {
        let name: String
        let count: Int
    }

    struct Result: Equatable {
        var text: String
        var applied: [AppliedRecord]
        var warnings: [String]
        /// 未执行的规则按原因计数，键与 dsh-tavern 预览跳过原因一致：
        /// disabled / placement / layer / edit / depth / empty / identity
        var skipped: [String: Int] = [:]
    }

    /// 规则被过滤时返回首个命中的跳过原因；空 pattern 单独由调用方计入 empty。
    static func skipReason(_ rule: TextRule, placement: Int, depth: Int, isMarkdown: Bool, isEdit: Bool) -> String {
        if !rule.enabled { return "disabled" }
        if !effectivePlacements(rule).contains(placement) { return "placement" }
        if isMarkdown && !rule.runOnDisplay { return "layer" }
        if !isMarkdown && !rule.runOnPrompt { return "layer" }
        if isEdit && !rule.runOnEdit { return "edit" }
        if let minD = rule.minDepth, depth < minD { return "depth" }
        if let maxD = rule.maxDepth, depth > maxD { return "depth" }
        return ""
    }

    static func usesIdentityToken(_ rule: TextRule) -> Bool {
        let tokens = ["{{char}}", "{{user}}", "<char>", "<user>"]
        for t in tokens {
            if rule.pattern.range(of: t, options: .caseInsensitive) != nil { return true }
            if rule.replacement.range(of: t, options: .caseInsensitive) != nil { return true }
        }
        return false
    }

    /// 把跳过原因计数格式化为“禁用×1、挂载点不符×2”这类中文摘要。
    static func describeSkipped(_ skipped: [String: Int]) -> String {
        let labels: [(String, String)] = [
            ("disabled", "禁用"), ("placement", "挂载点不符"), ("layer", "投影不符"),
            ("edit", "编辑不运行"), ("depth", "深度不符"), ("empty", "空表达式"), ("identity", "身份缺失")
        ]
        var parts: [String] = []
        for (key, label) in labels {
            if let n = skipped[key], n > 0 { parts.append("\(label)×\(n)") }
        }
        return parts.joined(separator: "、")
    }

    static func effectivePlacements(_ rule: TextRule) -> [Int] {
        rule.placements.isEmpty ? RegexRuleCodec.placements(fromScope: rule.scope) : rule.placements
    }

    static func shouldRun(_ rule: TextRule, placement: Int, depth: Int, isMarkdown: Bool, isEdit: Bool = false) -> Bool {
        guard rule.enabled else { return false }
        guard effectivePlacements(rule).contains(placement) else { return false }
        if isMarkdown && !rule.runOnDisplay { return false }
        if !isMarkdown && !rule.runOnPrompt { return false }
        if isEdit && !rule.runOnEdit { return false }
        if let minD = rule.minDepth, depth < minD { return false }
        if let maxD = rule.maxDepth, depth > maxD { return false }
        return true
    }

    private static func escapeRegexValue(_ value: String) -> String {
        NSRegularExpression.escapedPattern(for: value)
    }

    private static func substituteIdentity(_ input: String, identity: RegexIdentity, pattern: Bool, escape: Bool) -> String {
        guard !input.isEmpty else { return input }
        let ns = input as NSString
        let regex = try? NSRegularExpression(pattern: "\\{\\{\\s*(char|user)\\s*\\}\\}|<(char|user)>", options: [.caseInsensitive])
        guard let regex else { return input }
        let matches = regex.matches(in: input, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        var out = ""
        var cursor = 0
        for m in matches {
            if m.range.location > cursor { out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)) }
            let token = ns.substring(with: m.range)
            let lower = token.lowercased()
            let isChar = lower.contains("char")
            let value = isChar ? identity.charName : identity.userName
            out += escape ? escapeRegexValue(value) : value
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length { out += ns.substring(from: cursor) }
        return out
    }

    private struct ReplacementToken {
        enum Kind { case literal(String); case group(Int); case named(String) }
        let kind: Kind
    }

    private static func parseReplacementTemplate(_ raw: String) -> [ReplacementToken] {
        let template = raw.replacingOccurrences(of: "{{match}}", with: "$0", options: [.caseInsensitive])
        var tokens: [ReplacementToken] = []
        let chars = Array(template)
        var literal = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "$" {
                if i + 1 < chars.count, chars[i + 1] == "<" {
                    if let close = chars[(i + 2)...].firstIndex(of: ">") {
                        let name = String(chars[(i + 2)..<close])
                        if !name.isEmpty {
                            if !literal.isEmpty { tokens.append(ReplacementToken(kind: .literal(literal))); literal = "" }
                            tokens.append(ReplacementToken(kind: .named(name)))
                            i = close + 1
                            continue
                        }
                    }
                } else if i + 1 < chars.count, chars[i + 1] == "&" {
                    if !literal.isEmpty { tokens.append(ReplacementToken(kind: .literal(literal))); literal = "" }
                    tokens.append(ReplacementToken(kind: .group(0)))
                    i += 2
                    continue
                } else if i + 1 < chars.count, chars[i + 1].isNumber {
                    var j = i + 1
                    var digits = ""
                    while j < chars.count && chars[j].isNumber && digits.count < 2 { digits.append(chars[j]); j += 1 }
                    if let idx = Int(digits) {
                        if !literal.isEmpty { tokens.append(ReplacementToken(kind: .literal(literal))); literal = "" }
                        tokens.append(ReplacementToken(kind: .group(idx)))
                        i = j
                        continue
                    }
                }
            }
            literal.append(chars[i])
            i += 1
        }
        if !literal.isEmpty { tokens.append(ReplacementToken(kind: .literal(literal))) }
        return tokens
    }

    private static func replacementString(for match: NSTextCheckingResult, in text: String, tokens: [ReplacementToken], trims: [String]) -> String {
        let ns = text as NSString
        var out = ""
        for token in tokens {
            switch token.kind {
            case .literal(let s):
                out += s
            case .group(let idx):
                guard idx < match.numberOfRanges else { continue }
                let r = match.range(at: idx)
                guard r.location != NSNotFound, r.location + r.length <= ns.length else { continue }
                var value = ns.substring(with: r)
                for trim in trims where !trim.isEmpty { value = value.replacingOccurrences(of: trim, with: "") }
                out += value
            case .named(let name):
                let r = match.range(withName: name)
                guard r.location != NSNotFound, r.location + r.length <= ns.length else { continue }
                var value = ns.substring(with: r)
                for trim in trims where !trim.isEmpty { value = value.replacingOccurrences(of: trim, with: "") }
                out += value
            }
        }
        return out
    }

    private static func compile(_ pattern: String, flags: String) throws -> (NSRegularExpression, Bool, Bool) {
        var opts: NSRegularExpression.Options = []
        if flags.contains("i") { opts.insert(.caseInsensitive) }
        if flags.contains("m") { opts.insert(.anchorsMatchLines) }
        if flags.contains("s") { opts.insert(.dotMatchesLineSeparators) }
        // P1-19：JS 的 u / v 标志在 ICU 正则中映射为 Unicode 词边界语义（\b / \B 按 Unicode 规则判断）。
        // 说明：ICU 不支持 JS v 标志的 set notation（[\p{...}--...]），此类模式会被当作普通字符类编译。
        if flags.contains("u") || flags.contains("v") { opts.insert(.useUnicodeWordBoundaries) }
        let regex = try NSRegularExpression(pattern: pattern, options: opts)
        return (regex, flags.contains("g"), flags.contains("y"))
    }

    private struct RegexTimeoutError: LocalizedError {
        var errorDescription: String? { "正则匹配超过 1.5 秒上限，已中止（请简化嵌套量词或缩短文本）" }
    }

    private static func runRule(_ text: String, rule: TextRule, identity: RegexIdentity) throws -> (String, Int) {
        var pattern = rule.pattern
        var flags = rule.flags
        // 兼容 pattern 自带 /.../flags 写法
        let parsed = RegexRuleCodec.parseFindRegex(pattern)
        if pattern.hasPrefix("/"), parsed.flags.allSatisfy({ $0.isLetter }) {
            pattern = parsed.pattern
            flags = flags.isEmpty ? parsed.flags : flags
        }
        if rule.substituteRegex == 1 || rule.substituteRegex == 2 {
            pattern = substituteIdentity(pattern, identity: identity, pattern: true, escape: rule.substituteRegex == 2)
        }
        let trims = rule.trimStrings.map { substituteIdentity($0, identity: identity, pattern: false, escape: false) }
        let (regex, global, sticky) = try compile(pattern, flags: flags)
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        var matches: [NSTextCheckingResult] = []
        if sticky {
            // P3-03：y（sticky）语义——从 lastIndex（首轮 0）处锚定匹配，失败即停止；配合 g 连续推进。
            var cursor = 0
            let deadline = Date().addingTimeInterval(1.5)
            while cursor <= ns.length {
                if Date() > deadline { throw RegexTimeoutError() }
                guard let m = regex.firstMatch(in: text, options: [.anchored], range: NSRange(location: cursor, length: ns.length - cursor)) else { break }
                matches.append(m)
                if !global { break }
                let next = m.range.location + m.range.length
                if next == cursor { cursor += 1 } else { cursor = next }
            }
        } else {
            // P1-19：通过 reportProgress 回调设置执行时限，防止灾难性回溯卡死主线程。
            var timedOut = false
            let deadline = Date().addingTimeInterval(1.5)
            regex.enumerateMatches(in: text, options: [.reportProgress], range: fullRange) { result, _, stop in
                if Date() > deadline { timedOut = true; stop.pointee = true; return }
                if let result { matches.append(result) }
            }
            if timedOut { throw RegexTimeoutError() }
        }
        guard !matches.isEmpty else { return (text, 0) }
        let limit = global ? matches.count : 1
        let tokens = parseReplacementTemplate(rule.replacement)
        var out = ""
        var cursor = 0
        for idx in 0..<limit {
            let m = matches[idx]
            if m.range.location > cursor {
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            }
            var rep = replacementString(for: m, in: text, tokens: tokens, trims: trims)
            // P1-08：替换文本里的 {{char}} / {{user}} 宏按当前身份展开。
            if !identity.charName.isEmpty { rep = rep.replacingOccurrences(of: "{{char}}", with: identity.charName) }
            if !identity.userName.isEmpty { rep = rep.replacingOccurrences(of: "{{user}}", with: identity.userName) }
            out += rep
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length { out += ns.substring(from: cursor) }
        return (out, limit)
    }

    /// 通用入口：按 placement / isMarkdown / depth 过滤并依次应用规则。
    static func applyDetailed(
        _ text: String,
        rules: [TextRule],
        placement: Int,
        depth: Int,
        isMarkdown: Bool,
        isEdit: Bool = false,
        identity: RegexIdentity = RegexIdentity(charName: "", userName: ""),
        ignorePlacement: Bool = false,
        skipOnMissingIdentity: Bool = false
    ) -> Result {
        guard !text.isEmpty, !rules.isEmpty else { return Result(text: text, applied: [], warnings: []) }
        var out = text
        var applied: [AppliedRecord] = []
        var warnings: [String] = []
        var skipped: [String: Int] = [:]
        func bump(_ key: String) { skipped[key, default: 0] += 1 }
        for rule in rules {
            if ignorePlacement {
                // 旧入口不检查 placement，但仍按同一顺序统计其余跳过原因。
                if !rule.enabled { bump("disabled"); continue }
                if isMarkdown && !rule.runOnDisplay { bump("layer"); continue }
                if !isMarkdown && !rule.runOnPrompt { bump("layer"); continue }
                if isEdit && !rule.runOnEdit { bump("edit"); continue }
                if let minD = rule.minDepth, depth < minD { bump("depth"); continue }
                if let maxD = rule.maxDepth, depth > maxD { bump("depth"); continue }
            } else {
                let reason = skipReason(rule, placement: placement, depth: depth, isMarkdown: isMarkdown, isEdit: isEdit)
                if !reason.isEmpty { bump(reason); continue }
            }
            guard !rule.pattern.isEmpty else { bump("empty"); continue }
            if skipOnMissingIdentity && usesIdentityToken(rule) && identity.charName.isEmpty && identity.userName.isEmpty {
                bump("identity"); continue
            }
            do {
                let (next, count) = try runRule(out, rule: rule, identity: identity)
                if count > 0 {
                    out = next
                    applied.append(AppliedRecord(name: rule.name.isEmpty ? rule.id : rule.name, count: count))
                }
            } catch {
                warnings.append((rule.name.isEmpty ? rule.id : rule.name) + "：" + error.localizedDescription)
            }
        }
        return Result(text: out, applied: applied, warnings: warnings, skipped: skipped)
    }

    static func apply(
        _ text: String,
        rules: [TextRule],
        placement: Int,
        depth: Int,
        isMarkdown: Bool,
        isEdit: Bool = false,
        identity: RegexIdentity = RegexIdentity(charName: "", userName: "")
    ) -> String {
        applyDetailed(text, rules: rules, placement: placement, depth: depth, isMarkdown: isMarkdown, isEdit: isEdit, identity: identity).text
    }

    // MARK: 向后兼容旧调用

    static func apply(_ text: String, rules: [TextRule], depth: Int) -> String {
        applyDetailed(text, rules: rules, placement: 2, depth: depth, isMarkdown: false, ignorePlacement: true).text
    }

    static func applyDisplay(
        _ text: String,
        rules: [TextRule],
        role: String,
        depth: Int,
        charName: String = "",
        userName: String = ""
    ) -> String {
        let placement = role == "user" ? 1 : 2
        return apply(text, rules: rules, placement: placement, depth: depth, isMarkdown: true, identity: RegexIdentity(charName: charName, userName: userName))
    }

    static func applyPrompt(
        _ text: String,
        rules: [TextRule],
        role: String,
        depth: Int,
        charName: String,
        userName: String
    ) -> String {
        let placement = role == "user" ? 1 : (role == "reasoning" ? 6 : 2)
        return apply(text, rules: rules, placement: placement, depth: depth, isMarkdown: false, identity: RegexIdentity(charName: charName, userName: userName))
    }

    static func applyWorldbook(
        _ text: String,
        rules: [TextRule],
        depth: Int,
        charName: String,
        userName: String
    ) -> String {
        apply(text, rules: rules, placement: 5, depth: depth, isMarkdown: false, identity: RegexIdentity(charName: charName, userName: userName))
    }

    static func importSTRegexJSON(_ data: Data) -> [TextRule] {
        RegexRuleCodec.importSTRegexJSON(data)
    }

    static func exportSTRegexJSON(_ rules: [TextRule]) -> Data? {
        RegexRuleCodec.exportSTRegexJSON(rules)
    }
}

// MARK: - 三层正则会话解析（全局 / 预设 / 卡片 + 会话级覆盖）

extension Store {
    /// 当前会话实际生效的正则并集：全局规则 + 当前预设规则 + 当前角色卡规则（按会话覆盖启停）。
    func resolvedRegexRules(for session: SessionItem?) -> [TextRule] {
        var out = textRules
        let overrides = session?.regexOverrides ?? [:]
        let presetId = (session?.presetId ?? "").isEmpty ? activePresetId : (session?.presetId ?? "")
        if let preset = presets.first(where: { $0.id == presetId }) {
            for (idx, var rule) in preset.regexScripts.enumerated() {
                if let ov = overrides["preset#\(idx)"] { rule.enabled = ov }
                out.append(rule)
            }
        }
        if let card = characters.first(where: { $0.id == session?.characterId }) {
            for (idx, var rule) in card.regexScripts.enumerated() {
                if let ov = overrides["card#\(idx)"] { rule.enabled = ov }
                out.append(rule)
            }
        }
        return out
    }

    func effectiveRegexEnabled(defaultEnabled: Bool, overrideKey: String, session: SessionItem?) -> Bool {
        if let ov = session?.regexOverrides[overrideKey] { return ov }
        return defaultEnabled
    }

    /// 设置会话级覆盖：enabled 为 nil 时清除覆盖（回退到规则自身默认值）。
    func setRegexOverride(overrideKey: String, enabled: Bool?, sessionKey: String? = nil) {
        let key = sessionKey ?? selectedSessionKey ?? ""
        mutateSession(key: key) { s in
            if let enabled { s.regexOverrides[overrideKey] = enabled }
            else { s.regexOverrides.removeValue(forKey: overrideKey) }
        }
        _ = persistSession(key: key)
    }

    func regexLayerSummary(for session: SessionItem?) -> String {
        let presetId = (session?.presetId ?? "").isEmpty ? activePresetId : (session?.presetId ?? "")
        let presetCount = presets.first(where: { $0.id == presetId })?.regexScripts.count ?? 0
        let cardCount = characters.first(where: { $0.id == session?.characterId })?.regexScripts.count ?? 0
        return "全局 \(textRules.count) 条 · 预设 \(presetCount) 条 · 卡片 \(cardCount) 条"
    }
}

// MARK: - 全局正则修订与冲突检测（v0.8.33）

extension Store {
    /// 当前全局正则规则集的稳定修订号（规则顺序或任一字段变化都会改变修订号）。
    func regexRevision() -> String {
        var snapshot = ""
        for r in textRules {
            var parts: [String] = []
            parts.append(r.id); parts.append(r.name); parts.append(r.pattern); parts.append(r.flags); parts.append(r.replacement)
            parts.append(r.enabled ? "1" : "0"); parts.append(r.scope)
            parts.append(r.runOnPrompt ? "1" : "0"); parts.append(r.runOnDisplay ? "1" : "0")
            parts.append(r.minDepth.map(String.init) ?? "-"); parts.append(r.maxDepth.map(String.init) ?? "-")
            parts.append(r.placements.map(String.init).joined(separator: ","))
            parts.append(r.trimStrings.joined(separator: "\u{1F}"))
            parts.append(String(r.substituteRegex)); parts.append(r.runOnEdit ? "1" : "0")
            snapshot += parts.joined(separator: "\u{1E}") + "\u{1D}"
        }
        var hash: UInt64 = 1469598103934665603
        for b in snapshot.utf8 {
            hash ^= UInt64(b)
            hash = hash &* 1099511628211
        }
        return String(format: "%016llx", hash)
    }

    /// 带修订校验的全局正则写入：expectedRevision 与当前修订不一致时拒绝写入并返回 false。
    @discardableResult
    func applyGlobalRegexEdits(expectedRevision: String, _ body: (inout [TextRule]) -> Void) -> Bool {
        guard expectedRevision == regexRevision() else { return false }
        body(&textRules)
        _ = persistLibrary()
        return true
    }

    /// 带修订校验的全局正则导入；冲突时不改动现有规则。
    @discardableResult
    func importGlobalRegexRules(_ rules: [TextRule], expectedRevision: String) -> Bool {
        applyGlobalRegexEdits(expectedRevision: expectedRevision) { $0.append(contentsOf: rules) }
    }
}
