import Foundation

// MARK: - MVU 条目分流 / 变量分类 / 可见性 / limits（对齐 dsh-tavern MVU 语义）

enum MvuEntryRouter {
    private static func matchesPrefix(_ title: String, tag: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "^\\s*(?:\\d+[a-z]?[_\\s.-]*)?\\[" + NSRegularExpression.escapedPattern(for: tag) + "\\]"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        return re.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) != nil
    }

    /// [mvu_update]：只给后台变量结算读取，前台正文提示词永不加载。
    static func isMvuUpdateEntry(_ title: String) -> Bool { matchesPrefix(title, tag: "mvu_update") }

    /// [mvu_code]：程序管理的变量规则，前后台提示词都不加载（0 Token），世界书 UI 仍可见。
    static func isMvuCodeEntry(_ title: String) -> Bool { matchesPrefix(title, tag: "mvu_code") }

    /// [InitVar]：变量初始值底稿，也不是正文世界书内容。
    static func isInitVarEntry(_ title: String) -> Bool { matchesPrefix(title, tag: "initvar") }

    /// 任何不应进入前台正文提示词的 MVU 机器条目。
    static func isForegroundExcluded(_ title: String) -> Bool {
        isMvuUpdateEntry(title) || isMvuCodeEntry(title)
    }
}

struct MvuClassificationRule: Equatable {
    var llm: Bool
    var code: Bool
    var deltaOnly: Bool
    var mode: String?
    var hint: String?
}

struct MvuVisibilityRule: Equatable {
    var mode: String // masked / trend / tiered / unlisted
    var trend: Bool
    var placeholder: String
    var largeDelta: Double
    var tiers: [MvuTier]
}

struct MvuTier: Equatable {
    var min: Double
    var label: String
}

struct MvuLimitRule: Equatable {
    var segments: [String]
    var min: Double?
    var max: Double?
    var cap: Double?
    var values: [MvuValue]?
    var integer: Bool
    var meter: Bool
    var maxStep: Double?
    var clamp: Bool
}

enum MvuRules {
    static let maxReceiptSnapshots = 30
    static let hiddenSentinel = "$mvu_hidden$"

    // MARK: - 路径工具

    static func pointerSegments(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let body = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
        var segs = body.split(separator: "/", omittingEmptySubsequences: true).map { MvuEngine.decodeSegment(String($0)) }
        if segs.first == "stat_data" { segs.removeFirst() }
        return segs
    }

    static func pointerString(_ segments: [String], rooted: Bool = false) -> String {
        let list = rooted ? ["stat_data"] + segments : segments
        return "/" + list.map { MvuEngine.escapeSegment($0) }.joined(separator: "/")
    }

    private static func segmentMatch(_ pattern: [String], _ target: [String]) -> Bool {
        func rec(_ p: Int, _ t: Int) -> Bool {
            if p == pattern.count { return t == target.count }
            let pat = pattern[p]
            if pat == "**" {
                if p == pattern.count - 1 { return true }
                for skip in t...target.count where rec(p + 1, skip) { return true }
                return false
            }
            guard t < target.count else { return false }
            if pat != "*" && pat != target[t] { return false }
            return rec(p + 1, t + 1)
        }
        return rec(0, 0)
    }

    private static func patternScore(_ pattern: [String]) -> Int {
        var exact = 0, single = 0, multi = 0
        for s in pattern {
            if s == "**" { multi += 1 } else if s == "*" { single += 1 } else { exact += 1 }
        }
        let noWild = (single == 0 && multi == 0) ? 1_000_000 : 0
        return noWild + exact * 1000 - single * 10 - multi * 100
    }

    private static func bestMatch(patterns: [(pattern: [String], score: Int, value: Any)], target: [String]) -> Int? {
        var best: (idx: Int, score: Int)?
        for (i, item) in patterns.enumerated() where segmentMatch(item.pattern, target) {
            if best == nil || item.score >= best!.score { best = (i, item.score) }
        }
        return best?.idx
    }

    // MARK: - 分类（$meta.classification）

    private static func parseClassificationRule(_ raw: Any) -> MvuClassificationRule? {
        if let s = raw as? String {
            let token = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch token {
            case "llm", "llm-owned": return MvuClassificationRule(llm: true, code: false, deltaOnly: false, mode: nil, hint: nil)
            case "code", "code-owned", "code:derived", "derived", "code:stateful", "stateful":
                return MvuClassificationRule(llm: false, code: true, deltaOnly: false, mode: nil, hint: nil)
            case "both", "co-managed", "llm+code", "code+llm":
                return MvuClassificationRule(llm: true, code: true, deltaOnly: false, mode: nil, hint: nil)
            case "delta", "delta-only", "hybrid:additive":
                return MvuClassificationRule(llm: true, code: true, deltaOnly: true, mode: "additive", hint: nil)
            default:
                if token.hasPrefix("hybrid:") { return MvuClassificationRule(llm: true, code: true, deltaOnly: false, mode: String(token.dropFirst(7)), hint: nil) }
                return nil
            }
        }
        guard let dict = raw as? [String: Any] else { return nil }
        let hasDim = dict["llm"] != nil || dict["code"] != nil
        var llm = true, code = false, deltaOnly = false
        var mode: String?
        if hasDim {
            code = (dict["code"] as? Bool) ?? false
            llm = (dict["llm"] as? Bool) ?? !code
            if !llm && !code { return nil }
        } else if let tierRaw = dict["tier"] as? String {
            let tier = tierRaw.trimmingCharacters(in: .whitespaces).lowercased()
            if tier == "llm" || tier == "llm-owned" { llm = true; code = false }
            else if tier == "code" || tier == "code-owned" { llm = false; code = true }
            else if tier == "hybrid" { llm = true; code = true }
            else { return nil }
            if let m = dict["mode"] as? String { mode = m.lowercased(); if mode == "additive" { deltaOnly = true } }
        } else if (dict["deltaOnly"] as? Bool) == true {
            llm = true; code = true; deltaOnly = true
        } else {
            return nil
        }
        if let d = dict["deltaOnly"] as? Bool { deltaOnly = d }
        if let m = dict["mode"] as? String { mode = m.lowercased(); if mode == "additive" && dict["deltaOnly"] == nil { deltaOnly = true } }
        return MvuClassificationRule(llm: llm, code: code, deltaOnly: deltaOnly, mode: mode, hint: dict["hint"] as? String)
    }

    /// 从当前变量树（含 $meta.classification）解析分类规则表；路径为去掉 stat_data 的相对路径。
    static func classification(from statData: [String: Any]) -> [String: MvuClassificationRule] {
        var out: [String: MvuClassificationRule] = [:]
        func walk(_ node: [String: Any], _ prefix: [String]) {
            if let meta = node["$meta"] as? [String: Any], let raw = meta["classification"] as? [String: Any] {
                for (key, value) in raw {
                    let trimmed = key.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty, trimmed != "/", let rule = parseClassificationRule(value) else { continue }
                    let rooted = trimmed.hasPrefix("/")
                    var segs = pointerSegments(trimmed)
                    if segs.contains("$meta") || segs.isEmpty { continue }
                    let full = rooted ? segs : prefix + segs
                    segs = full
                    out[pointerString(segs)] = rule
                }
            }
            for (k, v) in node where k != "$meta" {
                if let child = v as? [String: Any] { walk(child, prefix + [k]) }
            }
        }
        walk(statData, [])
        return out
    }

    private static func matchClassification(_ rules: [String: MvuClassificationRule], segments: [String]) -> MvuClassificationRule? {
        guard !segments.isEmpty, !rules.isEmpty else { return nil }
        let compiled = rules.map { (pattern: pointerSegments($0.key), score: patternScore(pointerSegments($0.key)), value: $0.value as Any) }
        if let idx = bestMatch(patterns: compiled, target: segments), let r = compiled[idx].value as? MvuClassificationRule { return r }
        if segments.count > 1 {
            for len in stride(from: segments.count - 1, through: 1, by: -1) {
                let anc = Array(segments.prefix(len))
                if let idx = bestMatch(patterns: compiled, target: anc), let r = compiled[idx].value as? MvuClassificationRule {
                    return (r.llm == false && r.code == true) ? r : nil
                }
            }
        }
        return nil
    }

    static func isCodeOwned(_ rules: [String: MvuClassificationRule], segments: [String]) -> Bool {
        guard let r = matchClassification(rules, segments: segments) else { return false }
        return r.llm == false && r.code == true
    }

    static func isDeltaOnly(_ rules: [String: MvuClassificationRule], segments: [String]) -> Bool {
        guard let r = matchClassification(rules, segments: segments) else { return false }
        return r.llm && r.code && r.deltaOnly
    }

    private static func isProtectedMixedContainer(_ rules: [String: MvuClassificationRule], segments: [String]) -> Bool {
        guard !segments.isEmpty, !rules.isEmpty else { return false }
        if let direct = matchClassification(rules, segments: segments), direct.llm == false && direct.code == true { return false }
        if let direct = matchClassification(rules, segments: segments), direct.mode == "split" { return true }
        for (key, rule) in rules where rule.llm == false && rule.code == true {
            let pat = pointerSegments(key)
            if pat.count >= segments.count, Array(pat.prefix(segments.count)).elementsEqual(segments) { return true }
            if pat.contains("**") {
                // 粗略判断：含 ** 的规则可能覆盖容器
                if segments.count <= pat.count { return true }
            }
        }
        return false
    }

    /// 清洗 LLM 提交的补丁：丢弃对 code-only 路径的写入；deltaOnly 只允许 delta；禁止整对象覆盖受保护混合容器。
    static func sanitizeLLMPatches(_ operations: [MvuPatchOperation], statData: [String: Any]) -> Result<[MvuPatchOperation], MvuError> {
        let rules = classification(from: statData)
        guard !rules.isEmpty else { return .success(operations) }
        var out: [MvuPatchOperation] = []
        for op in operations {
            let segments = pointerSegments(op.path)
            if segments.isEmpty || segments.contains("$meta") { continue }
            if isCodeOwned(rules, segments: segments) { continue }
            let canonical = (try? MvuEngine.canonicalOp(op.op)) ?? op.op.lowercased()
            if isDeltaOnly(rules, segments: segments), canonical != "delta" {
                return .failure(.message("变量 /stat_data/\(segments.joined(separator: "/")) 仅允许 op=\"delta\" 增减，禁止 replace/add/remove"))
            }
            if (canonical == "replace" || canonical == "remove"), isProtectedMixedContainer(rules, segments: segments) {
                return .failure(.message("变量 /stat_data/\(segments.joined(separator: "/")) 是受保护的混合容器，只能修改具体子字段，禁止整对象覆盖或删除"))
            }
            out.append(op)
        }
        return .success(out)
    }

    /// 给后台结算的变量树投影：移除 $meta 与 code-only 字段，返回 (可给 LLM 看的 stat_data, 协同管理提示)。
    static func pruneForBackground(_ statData: [String: Any]) -> (pruned: [String: Any], hints: [String]) {
        let rules = classification(from: statData)
        var hints: [String] = []
        for (pattern, rule) in rules where rule.llm && rule.code {
            let full = "/stat_data" + pointerSegments(pattern).map { "/" + $0 }.joined()
            var line: String
            if rule.deltaOnly {
                line = "\(full)：LLM 与程序共同增减字段，仅用 op=\"delta\" 提交本轮净变化，禁止 replace 覆写程序项"
            } else {
                line = "\(full)：LLM 与程序共同管理字段" + (rule.hint.map { "；\($0)" } ?? "")
            }
            hints.append(line)
        }
        hints.sort()
        guard !statData.isEmpty else { return ([:], hints) }
        let root = MvuValue(any: statData)
        func prune(_ value: MvuValue, _ segments: [String]) -> MvuValue? {
            switch value {
            case .object(let dict):
                var out: [String: MvuValue] = [:]
                var fieldCount = 0
                for (k, v) in dict {
                    if k == "$meta" || k.hasPrefix("$") { continue }
                    fieldCount += 1
                    let childSegs = segments + [k]
                    if isCodeOwned(rules, segments: childSegs) { continue }
                    if let kept = prune(v, childSegs) { out[k] = kept }
                }
                if segments.count > 0 && fieldCount > 0 && out.isEmpty { return nil }
                return .object(out)
            case .array(let arr):
                let mapped = arr.enumerated().compactMap { i, item in prune(item, segments + [String(i)]) }
                return .array(mapped)
            default:
                return value
            }
        }
        guard case .object(let pruned) = prune(root, []), let any = MvuValue.object(pruned).anyValue as? [String: Any] else {
            return ([:], hints)
        }
        return (any, hints)
    }

    // MARK: - 可见性（$meta.visibility / $meta.hidden）

    private static func parseVisibilityRule(_ raw: Any) -> MvuVisibilityRule? {
        if let s = raw as? String {
            let t = s.trimmingCharacters(in: .whitespaces).lowercased()
            if t == "masked" { return MvuVisibilityRule(mode: "masked", trend: false, placeholder: "？？？", largeDelta: 10, tiers: []) }
            if t == "trend" { return MvuVisibilityRule(mode: "trend", trend: true, placeholder: "？？？", largeDelta: 10, tiers: []) }
            if t == "unlisted" || t == "hidden" { return MvuVisibilityRule(mode: "unlisted", trend: false, placeholder: "？？？", largeDelta: 10, tiers: []) }
            return nil
        }
        guard let dict = raw as? [String: Any] else { return nil }
        var mode = ((dict["mode"] as? String) ?? "masked").trimmingCharacters(in: .whitespaces).lowercased()
        if mode == "hidden" { mode = "unlisted" }
        if !["masked", "trend", "tiered", "unlisted"].contains(mode) { return nil }
        if mode == "masked" && (dict["trend"] as? Bool) == true { mode = "trend" }
        let trend: Bool
        if mode == "trend" { trend = true }
        else if mode == "masked" || mode == "unlisted" { trend = false }
        else { trend = (dict["trend"] as? Bool) != false }
        let defaultPH = mode == "tiered" ? "未知" : "？？？"
        let phRaw = (dict["placeholder"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let placeholder = phRaw.isEmpty ? defaultPH : phRaw
        let largeRaw = (dict["largeDelta"] as? NSNumber)?.doubleValue ?? 10
        let largeDelta = (largeRaw.isFinite && largeRaw > 0) ? largeRaw : 10
        var tiers: [MvuTier] = []
        if mode == "tiered" {
            guard let rawTiers = dict["tiers"] as? [Any], !rawTiers.isEmpty else { return nil }
            var byMin: [Double: String] = [:]
            for item in rawTiers {
                if let arr = item as? [Any], arr.count >= 2, let m = (arr[0] as? NSNumber)?.doubleValue, let label = arr[1] as? String, !label.trimmingCharacters(in: .whitespaces).isEmpty {
                    byMin[m] = label.trimmingCharacters(in: .whitespaces)
                } else if let d = item as? [String: Any], let m = (d["min"] as? NSNumber)?.doubleValue, let label = d["label"] as? String, !label.trimmingCharacters(in: .whitespaces).isEmpty {
                    byMin[m] = label.trimmingCharacters(in: .whitespaces)
                }
            }
            guard !byMin.isEmpty else { return nil }
            tiers = byMin.keys.sorted().map { MvuTier(min: $0, label: byMin[$0]!) }
        }
        return MvuVisibilityRule(mode: mode, trend: trend, placeholder: placeholder, largeDelta: largeDelta, tiers: tiers)
    }

    static func visibility(from statData: [String: Any]) -> [String: MvuVisibilityRule] {
        guard let meta = statData["$meta"] as? [String: Any] else { return [:] }
        guard let raw = (meta["visibility"] as? [String: Any]) ?? (meta["hidden"] as? [String: Any]) else { return [:] }
        var out: [String: MvuVisibilityRule] = [:]
        for (key, value) in raw {
            let segs = pointerSegments(key)
            guard !segs.isEmpty, let rule = parseVisibilityRule(value) else { continue }
            out[pointerString(segs)] = rule
        }
        return out
    }

    private static func matchVisibility(_ rules: [String: MvuVisibilityRule], segments: [String], statData: [String: Any]?) -> (pattern: String, rule: MvuVisibilityRule)? {
        guard !segments.isEmpty, !rules.isEmpty else { return nil }
        var active: [(pattern: String, segs: [String], score: Int, rule: MvuVisibilityRule)] = []
        for (key, rule) in rules {
            if let statData, isRevealed(rule, statData: statData) { continue }
            let segs = pointerSegments(key)
            active.append((key, segs, patternScore(segs), rule))
        }
        guard !active.isEmpty else { return nil }
        func find(_ target: [String]) -> (pattern: String, rule: MvuVisibilityRule)? {
            var best: (pattern: String, rule: MvuVisibilityRule, score: Int)?
            for item in active where segmentMatch(item.segs, target) {
                if best == nil || item.score >= best!.score { best = (item.pattern, item.rule, item.score) }
            }
            return best.map { ($0.pattern, $0.rule) }
        }
        if let hit = find(segments) { return hit }
        if segments.count > 1 {
            for len in stride(from: segments.count - 1, through: 1, by: -1) {
                if let hit = find(Array(segments.prefix(len))) { return hit }
            }
        }
        return nil
    }

    private static func unwrapScalar(_ value: MvuValue) -> MvuValue {
        if case .array(let arr) = value, arr.count == 2, case .string = arr[1] { return arr[0] }
        return value
    }

    private static func finiteNumber(_ value: MvuValue?) -> Double? {
        guard let value else { return nil }
        let v = unwrapScalar(value)
        if case .number(let d) = v { return d.isFinite ? d : nil }
        if case .string(let s) = v {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(t).flatMap { $0.isFinite ? $0 : nil }
        }
        return nil
    }

    private static func isRevealed(_ rule: MvuVisibilityRule, statData: [String: Any]) -> Bool {
        // 预留 revealWhen 条件在规则解析阶段未保存；保持 false 简化处理。
        _ = statData
        return false
    }

    private static func tierLabel(_ num: Double?, _ rule: MvuVisibilityRule) -> String {
        guard let num else { return rule.placeholder }
        guard !rule.tiers.isEmpty else { return rule.placeholder }
        var chosen = rule.tiers[0].label
        for t in rule.tiers {
            if num >= t.min { chosen = t.label } else { break }
        }
        return chosen
    }

    private static func hiddenValue(_ value: MvuValue, rule: MvuVisibilityRule) -> MvuValue {
        if rule.mode == "tiered" { return .string(tierLabel(finiteNumber(value), rule)) }
        return .string(rule.placeholder)
    }

    /// 展示用遮罩后的 stat_data：masked/trend → 占位符；tiered → 档位词；unlisted → 整个键不列出。
    static func maskForDisplay(_ statData: [String: Any]) -> [String: Any] {
        let rules = visibility(from: statData)
        guard !rules.isEmpty else { return statData }
        guard case .object(let root) = MvuValue(any: statData) else { return statData }
        func mask(_ node: MvuValue, _ segs: [String]) -> MvuValue? {
            if !segs.isEmpty, let hit = matchVisibility(rules, segments: segs, statData: statData) {
                if hit.rule.mode == "unlisted" { return nil }
                return hiddenValue(node, rule: hit.rule)
            }
            switch node {
            case .object(let dict):
                var out: [String: MvuValue] = [:]
                var fields = 0
                for (k, v) in dict {
                    if k.hasPrefix("$") { out[k] = v; continue }
                    fields += 1
                    if let kept = mask(v, segs + [k]) { out[k] = kept }
                }
                if !segs.isEmpty && fields > 0 && out.isEmpty { return nil }
                return .object(out)
            case .array(let arr):
                return .array(arr.enumerated().compactMap { i, item in mask(item, segs + [String(i)]) })
            default:
                return node
            }
        }
        guard let masked = mask(.object(root), []), let any = masked.anyValue as? [String: Any] else { return statData }
        return any
    }

    private static func trendPhrase(direction: Int, major: Bool) -> String {
        if direction > 0 { return major ? "大幅上升 ↑↑" : "略有上升 ↑" }
        if direction < 0 { return major ? "大幅下降 ↓↓" : "略有下降 ↓" }
        return "已发生变化"
    }

    /// 回执遮罩：隐藏字段的数值不泄露，trend 给出方向/幅度提示，unlisted 整条移除。
    static func maskReceipts(_ receipts: [MvuReceipt], statData: [String: Any]) -> [MvuReceipt] {
        let rules = visibility(from: statData)
        guard !rules.isEmpty else { return receipts }
        return receipts.compactMap { receipt in
            var kept: [MvuChange] = []
            for change in receipt.changes {
                let segs = pointerSegments(change.path)
                guard let hit = matchVisibility(rules, segments: segs, statData: statData) else { kept.append(change); continue }
                let rule = hit.rule
                if rule.mode == "unlisted" { continue }
                let removed = change.op == "remove" || (change.after == nil && change.before != nil)
                var copy = change
                if rule.mode == "tiered" {
                    let b = tierLabel(finiteNumber(change.before), rule)
                    let a = removed ? "" : tierLabel(finiteNumber(change.after), rule)
                    if removed {
                        copy.before = .string(b); copy.after = nil; copy.displayNote = "已移除"
                    } else if b == a {
                        copy.before = .string(a); copy.after = .string(a)
                        if rule.trend, let bn = finiteNumber(change.before), let an = finiteNumber(change.after), bn != an {
                            copy.displayNote = trendPhrase(direction: an > bn ? 1 : -1, major: abs(an - bn) >= rule.largeDelta)
                        } else { copy.displayNote = nil }
                    } else {
                        copy.before = .string(b); copy.after = .string(a)
                        let dir = (finiteNumber(change.after) ?? 0) > (finiteNumber(change.before) ?? 0) ? " ↑" : " ↓"
                        copy.displayNote = "\(a)（\(b) → \(a)\(dir)）"
                    }
                } else if rule.mode == "trend" {
                    let bn = finiteNumber(change.before), an = finiteNumber(change.after)
                    if removed { copy.displayNote = "已移除" }
                    else if let bn, let an, an != bn {
                        copy.displayNote = trendPhrase(direction: an > bn ? 1 : -1, major: abs(an - bn) >= rule.largeDelta)
                    } else { copy.displayNote = "已发生变化" }
                    copy.before = nil; copy.after = .string(rule.placeholder)
                } else {
                    copy.displayNote = removed ? "已移除" : "已发生变化"
                    copy.before = nil; copy.after = removed ? nil : .string(rule.placeholder)
                }
                kept.append(copy)
            }
            if kept.isEmpty && !receipt.changes.isEmpty { return nil }
            var out = receipt
            out.changes = kept
            return out
        }
    }

    // MARK: - limits（$meta.limits）

    private static func parseLimitRule(_ raw: Any) -> MvuLimitRule? {
        guard let dict = raw as? [String: Any] else { return nil }
        var rule = MvuLimitRule(segments: [], min: nil, max: nil, cap: nil, values: nil, integer: false, meter: false, maxStep: nil, clamp: false)
        if let ms = (dict["maxStep"] as? NSNumber)?.doubleValue {
            guard ms.isFinite && ms >= 0 else { return nil }
            rule.maxStep = ms
        }
        for key in ["min", "max", "cap"] {
            if let n = dict[key] {
                guard let d = (n as? NSNumber)?.doubleValue, d.isFinite else { return nil }
                if key == "min" { rule.min = d } else if key == "max" { rule.max = d } else { rule.cap = d }
            }
        }
        for key in ["integer", "meter", "clamp"] {
            if let b = dict[key] as? Bool, b {
                if key == "integer" { rule.integer = true }
                else if key == "meter" { rule.meter = true }
                else { rule.clamp = true }
            }
        }
        if let rawValues = dict["values"] {
            guard let arr = rawValues as? [Any], !arr.isEmpty else { return nil }
            rule.values = arr.map { MvuValue(any: $0) }
        }
        if rule.meter {
            if rule.values != nil || rule.maxStep != nil { return nil }
            if let cap = rule.cap, cap < 0 || cap != cap.rounded() { return nil }
            if rule.cap != nil && rule.max != nil { return nil }
            rule.integer = false
        } else if rule.cap != nil { return nil }
        if let mn = rule.min, let mx = rule.max, mn > mx { return nil }
        if rule.clamp && rule.min == nil && rule.max == nil && rule.maxStep == nil && !rule.meter { return nil }
        if rule.min == nil && rule.max == nil && rule.values == nil && !rule.integer && !rule.meter && rule.maxStep == nil { return nil }
        return rule
    }

    static func limits(from statData: [String: Any]) -> [MvuLimitRule] {
        var out: [MvuLimitRule] = []
        func walk(_ node: [String: Any], _ prefix: [String]) {
            if let meta = node["$meta"] as? [String: Any], let raw = meta["limits"] as? [String: Any] {
                for (key, value) in raw {
                    guard let rule = parseLimitRule(value) else { continue }
                    let rel = key.split(separator: "/", omittingEmptySubsequences: false).map { MvuEngine.decodeSegment(String($0)) }
                    guard !rel.isEmpty, !rel.contains(where: { $0.isEmpty || $0 == "$meta" }) else { continue }
                    var r = rule
                    r.segments = prefix + rel
                    out.append(r)
                }
            }
            for (k, v) in node where k != "$meta" {
                if let child = v as? [String: Any] { walk(child, prefix + [k]) }
            }
        }
        walk(statData, [])
        return out
    }

    private static func getAt(_ node: MvuValue, segments: [String]) -> MvuValue? {
        guard let first = segments.first else { return node }
        switch node {
        case .object(let d): return d[first].flatMap { getAt($0, segments: Array(segments.dropFirst())) }
        case .array(let a):
            guard let i = Int(first), i >= 0, i < a.count else { return nil }
            return getAt(a[i], segments: Array(segments.dropFirst()))
        default: return nil
        }
    }

    private static func setAt(_ node: inout MvuValue, segments: [String], value: MvuValue) -> Bool {
        guard let first = segments.first else { return false }
        let rest = Array(segments.dropFirst())
        switch node {
        case .object(var d):
            if rest.isEmpty {
                guard d[first] != nil else { return false }
                d[first] = value; node = .object(d); return true
            }
            guard var child = d[first], setAt(&child, segments: rest, value: value) else { return false }
            d[first] = child; node = .object(d); return true
        case .array(var a):
            guard let i = Int(first), i >= 0, i < a.count else { return false }
            if rest.isEmpty { a[i] = value; node = .array(a); return true }
            var child = a[i]
            guard setAt(&child, segments: rest, value: value) else { return false }
            a[i] = child; node = .array(a); return true
        default: return false
        }
    }

    private static func meterParse(_ value: MvuValue?) -> (Int, Int)? {
        guard let value, case .string(let s) = unwrapScalar(value) else { return nil }
        let parts = s.trimmingCharacters(in: .whitespaces).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let cur = Int(parts[0]), let cap = Int(parts[1]) else { return nil }
        return (cur, cap)
    }

    private static func scalarEquals(_ a: MvuValue, _ b: MvuValue) -> Bool {
        a == b
    }

    /// 检查单个变量是否满足 limits；返回 nil 表示通过，否则返回 (错误信息, clamp 后的值)。
    private static func checkLimit(_ rule: MvuLimitRule, before: MvuValue?, after: MvuValue?) -> (message: String?, clamped: MvuValue?) {
        guard let after, after != .null else { return (nil, nil) }
        let pathText = "/stat_data/" + rule.segments.joined(separator: "/")
        if rule.meter {
            guard let (cur, cap) = meterParse(after) else { return ("\(pathText) 必须写成 \"当前/上限\" 的整数形式（如 \"2/3\"）", nil) }
            let minV = Int(rule.min ?? 0)
            let capFixed = rule.cap.map { Int($0) }
            let capMax = rule.max.map { Int($0) }
            if cur < minV {
                if rule.clamp { return (nil, .string("\(minV)/\(cap)")) }
                return ("\(pathText) 当前值不能小于 \(minV)", nil)
            }
            if let cf = capFixed, cap != cf {
                if rule.clamp { return (nil, .string("\(min(cur, cf))/\(cf)")) }
                return ("\(pathText) 上限固定为 \(cf)", nil)
            }
            if let cm = capMax, cap > cm {
                if rule.clamp { let c = min(cur, cm); return (nil, .string("\(c)/\(cm)")) }
                return ("\(pathText) 上限不能超过 \(cm)", nil)
            }
            if cur > cap {
                if rule.clamp { return (nil, .string("\(cap)/\(cap)")) }
                return ("\(pathText) 当前值不能超过上限 \(cap)", nil)
            }
            return (nil, nil)
        }
        if let allowed = rule.values, !allowed.contains(where: { scalarEquals($0, after) }) {
            return ("\(pathText) 只能是允许值之一", nil)
        }
        if let numBefore = finiteNumber(before), let numAfter = finiteNumber(after), let maxStep = rule.maxStep {
            let diff = numAfter - numBefore
            if abs(diff) > maxStep + 1e-9 {
                if rule.clamp {
                    let target = numBefore + (diff > 0 ? maxStep : -maxStep)
                    return (nil, .number(target))
                }
                return ("\(pathText) 单轮变化幅度不能超过 \(maxStep)", nil)
            }
        }
        if rule.integer || rule.min != nil || rule.max != nil {
            guard let num = finiteNumber(after) else {
                if rule.integer { return ("\(pathText) 必须是整数", nil) }
                return (nil, nil)
            }
            if rule.integer && num != num.rounded() { return ("\(pathText) 必须是整数", nil) }
            var target = num
            var changed = false
            if let mn = rule.min, target < mn { target = mn; changed = true }
            if let mx = rule.max, target > mx { target = mx; changed = true }
            if changed {
                if rule.clamp { return (nil, .number(target)) }
                if let mn = rule.min, num < mn { return ("\(pathText) 不能小于 \(mn)", nil) }
                if let mx = rule.max, num > mx { return ("\(pathText) 不能大于 \(mx)", nil) }
            }
        }
        return (nil, nil)
    }

    private static func limitApplies(_ rule: MvuLimitRule, segments: [String]) -> Bool {
        rule.segments.count == segments.count && segmentMatch(rule.segments, segments)
    }

    /// 校验并（必要时）把 changed 值收回到 limits 允许范围内；任何违反且不可 clamp 的变量都会让整批失败。
    static func enforceLimits(before: [String: Any], after: [String: Any], changes: [MvuChange]) -> Result<[String: Any], MvuError> {
        let rules = limits(from: before.isEmpty ? after : before)
        guard !rules.isEmpty, !changes.isEmpty else { return .success(after) }
        var node = MvuValue(any: after)
        let beforeNode = MvuValue(any: before)
        for change in changes {
            let segs = pointerSegments(change.path)
            guard !segs.isEmpty else { continue }
            for rule in rules where limitApplies(rule, segments: segs) {
                let oldVal = getAt(beforeNode, segments: segs)
                let newVal = getAt(node, segments: segs)
                let res = checkLimit(rule, before: oldVal, after: newVal)
                if let message = res.message { return .failure(.message(message)) }
                if let clamped = res.clamped, clamped != newVal {
                    _ = setAt(&node, segments: segs, value: clamped)
                }
            }
        }
        guard let any = node.anyValue as? [String: Any] else { return .failure(.message("变量根节点不是对象")) }
        return .success(any)
    }

    /// 统一的 LLM 补丁入口：分类清洗（code-only 丢弃 / deltaOnly 约束 / 混合容器保护）→ 原子应用 → limits 校验与 clamp。
    static func applyLLMPatches(state: [String: Any], operations: [MvuPatchOperation]) -> Result<(next: [String: Any], changes: [MvuChange]), MvuError> {
        let sanitized: [MvuPatchOperation]
        switch sanitizeLLMPatches(operations, statData: state) {
        case .failure(let e): return .failure(e)
        case .success(let ops): sanitized = ops
        }
        guard !sanitized.isEmpty else { return .success((state, [])) }
        switch MvuEngine.applyPatches(current: state, operations: sanitized) {
        case .failure(let e): return .failure(e)
        case .success(let payload):
            switch enforceLimits(before: state, after: payload.next, changes: payload.changes) {
            case .failure(let e): return .failure(e)
            case .success(let adjusted):
                return .success((adjusted, payload.changes))
            }
        }
    }

    /// 手动编辑器是否禁止写入（隐藏字段、$meta、_ 开头只读字段）。
    static func isLockedForManualEdit(statData: [String: Any], path: String) -> Bool {
        let segs = pointerSegments(path)
        if segs.isEmpty || segs.contains("$meta") || segs.contains(where: { $0.hasPrefix("_") }) { return true }
        if matchVisibility(visibility(from: statData), segments: segs, statData: statData) != nil { return true }
        return false
    }

    /// 快照自动清理：移除消息已不存在的孤立回执，并只保留最近 maxReceiptSnapshots 条。
    static func cleanupSnapshots(_ session: inout SessionItem) {
        let alive = Set(session.messages.map { $0.id })
        session.mvuReceipts.removeAll { r in
            !r.messageId.isEmpty && !alive.contains(r.messageId)
        }
        if session.mvuReceipts.count > maxReceiptSnapshots {
            session.mvuReceipts.removeFirst(session.mvuReceipts.count - maxReceiptSnapshots)
        }
    }
}