import Foundation

// MARK: - MVU 变量引擎（纯 Swift，移植自旧 Tauri 版 atelier-core/src/mvu.ts）

/// 任意 JSON 值（用于变量树与 Patch 值，避免 NSDictionary/NSNumber 的可变性陷阱）。
enum MvuValue: Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([MvuValue])
    case object([String: MvuValue])

    init(any: Any) {
        if let dict = any as? [String: Any] {
            var out: [String: MvuValue] = [:]
            for (k, v) in dict { out[k] = MvuValue(any: v) }
            self = .object(out)
        } else if let arr = any as? [Any] {
            self = .array(arr.map { MvuValue(any: $0) })
        } else if any is NSNull {
            self = .null
        } else if let num = any as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                self = .bool(num.boolValue)
            } else {
                self = .number(num.doubleValue)
            }
        } else if let b = any as? Bool {
            self = .bool(b)
        } else if let d = any as? Double {
            self = .number(d)
        } else if let i = any as? Int {
            self = .number(Double(i))
        } else if let s = any as? String {
            self = .string(s)
        } else {
            self = .null
        }
    }

    var anyValue: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let d):
            if d.isFinite, d == d.rounded(), abs(d) < 9_000_000_000_000_000 {
                return Int(d)
            }
            return d
        case .string(let s): return s
        case .array(let arr): return arr.map { $0.anyValue }
        case .object(let dict):
            var out: [String: Any] = [:]
            for (k, v) in dict { out[k] = v.anyValue }
            return out
        }
    }

    var isContainer: Bool {
        switch self {
        case .object, .array: return true
        default: return false
        }
    }

    var isPlainObject: Bool {
        if case .object = self { return true }
        return false
    }

    var objectValue: [String: MvuValue]? {
        if case .object(let d) = self { return d }
        return nil
    }

    var arrayValue: [MvuValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var numberValue: Double? {
        if case .number(let d) = self { return d }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }
}

struct MvuPatchOperation: Equatable {
    var op: String
    var path: String
    var value: MvuValue?
}

struct MvuChange: Equatable {
    var path: String
    var op: String
    var before: MvuValue?
    var after: MvuValue?
    /// 仅用于展示的遮罩说明（trend 方向、tiered 档位等），不参与变量写回。
    var displayNote: String? = nil

    func toDict() -> [String: Any] {
        var d: [String: Any] = ["path": path, "op": op]
        if let before { d["before"] = before.anyValue }
        if let after { d["after"] = after.anyValue }
        if let displayNote { d["displayNote"] = displayNote }
        return d
    }

    init?(dict: [String: Any]) {
        let path = (dict["path"] as? String) ?? ""
        guard !path.isEmpty else { return nil }
        self.path = path
        self.op = (dict["op"] as? String) ?? "replace"
        if let raw = dict["before"], !(raw is NSNull) { self.before = MvuValue(any: raw) } else { self.before = nil }
        if let raw = dict["after"], !(raw is NSNull) { self.after = MvuValue(any: raw) } else { self.after = nil }
        self.displayNote = dict["displayNote"] as? String
    }

    init(path: String, op: String, before: MvuValue?, after: MvuValue?, displayNote: String? = nil) {
        self.path = path
        self.op = op
        self.before = before
        self.after = after
        self.displayNote = displayNote
    }
}

struct MvuReceipt: Equatable {
    var id: String
    var at: String
    var messageId: String
    var analysis: String
    var changes: [MvuChange]

    func toDict() -> [String: Any] {
        var d: [String: Any] = [
            "id": id,
            "at": at,
            "messageId": messageId,
            "analysis": analysis,
            "changes": changes.map { $0.toDict() }
        ]
        if let first = changes.first, first.op == "init" { d["op"] = "init" }
        return d
    }

    init?(dict: [String: Any]) {
        let id = (dict["id"] as? String) ?? ""
        guard !id.isEmpty else { return nil }
        self.id = id
        self.at = (dict["at"] as? String) ?? ""
        self.messageId = (dict["messageId"] as? String) ?? ""
        self.analysis = (dict["analysis"] as? String) ?? ""
        var changes: [MvuChange] = []
        if let raw = dict["changes"] as? [Any] {
            for item in raw {
                if let cd = item as? [String: Any], let c = MvuChange(dict: cd) { changes.append(c) }
            }
        }
        self.changes = changes
    }

    init(id: String, at: String, messageId: String, analysis: String, changes: [MvuChange]) {
        self.id = id
        self.at = at
        self.messageId = messageId
        self.analysis = analysis
        self.changes = changes
    }
}

enum MvuError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let s): return s
        }
    }
}

enum MvuParseOutcome {
    case none
    case success(analysis: String?, operations: [MvuPatchOperation])
    case failure(String)
}

enum MvuEngine {
    static let forbiddenKeys: Set<String> = ["__proto__", "prototype", "constructor"]
    static let maxOps = 100
    static let maxJSONBytes = 64 * 1024
    static let maxDepth = 12

    // MARK: JSON Pointer

    static func escapeSegment(_ segment: String) -> String {
        segment.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
    }

    static func decodeSegment(_ segment: String) -> String {
        segment.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
    }

    static func normalizePointer(_ rawPath: String) throws -> (pointer: String, segments: [String]) {
        let raw = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.hasPrefix("/") else { throw MvuError.message("变量路径必须以 / 开头：\(rawPath)") }
        guard raw.count <= 300 else { throw MvuError.message("变量路径过长：\(raw.prefix(40))…") }
        var segments = raw.split(separator: "/", omittingEmptySubsequences: true).map { decodeSegment(String($0)) }
        if segments.contains(where: { forbiddenKeys.contains($0) }) {
            throw MvuError.message("路径包含保留字段名：\(raw)")
        }
        if segments.first != "stat_data" { segments.insert("stat_data", at: 0) }
        guard segments.count >= 2 else { throw MvuError.message("不能直接删除整个 stat_data 根对象") }
        guard segments.count - 1 <= maxDepth else { throw MvuError.message("变量嵌套过深：\(raw)") }
        return ("/" + segments.map { escapeSegment($0) }.joined(separator: "/"), segments)
    }

    private static func parseIndex(_ key: String, count: Int) -> Int? {
        guard !key.isEmpty, key.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(key) else { return nil }
        return (n >= 0 && n <= count + 10) ? n : nil
    }

    private static func getValue(_ node: MvuValue, at segments: [String]) -> MvuValue? {
        guard let first = segments.first else { return node }
        switch node {
        case .object(let dict):
            guard let child = dict[first] else { return nil }
            return getValue(child, at: Array(segments.dropFirst()))
        case .array(let arr):
            guard let idx = parseIndex(first, count: arr.count), idx < arr.count else { return nil }
            return getValue(arr[idx], at: Array(segments.dropFirst()))
        default:
            return nil
        }
    }

    /// 写入值（自动创建缺失的中间对象）。`replaceExistingOnly` 为 false 时按 JSON Patch add 语义插入数组。
    private static func setValue(_ node: inout MvuValue, at segments: [String], value: MvuValue, isAdd: Bool) throws {
        guard let key = segments.first else { throw MvuError.message("路径为空") }
        let rest = Array(segments.dropFirst())
        switch node {
        case .object(var dict):
            if rest.isEmpty {
                dict[key] = value
                node = .object(dict)
                return
            }
            var child: MvuValue
            if let existing = dict[key], existing != .null {
                guard existing.isContainer else {
                    throw MvuError.message("父路径存在非对象值，无法写入：\(segments.joined(separator: "/"))")
                }
                child = existing
            } else {
                let nextKey = rest.first ?? ""
                let isIndexLike = nextKey == "-" || (!nextKey.isEmpty && nextKey.allSatisfy { $0.isASCII && $0.isNumber })
                child = isIndexLike ? .array([]) : .object([:])
            }
            try setValue(&child, at: rest, value: value, isAdd: isAdd)
            dict[key] = child
            node = .object(dict)
        case .array(var arr):
            guard let idx = parseIndex(key, count: arr.count) else {
                if key == "-" && rest.isEmpty && isAdd {
                    arr.append(value)
                    node = .array(arr)
                    return
                }
                throw MvuError.message("数组下标非法：\(key)")
            }
            if rest.isEmpty {
                if isAdd || idx >= arr.count {
                    arr.insert(value, at: min(idx, arr.count))
                } else {
                    arr[idx] = value
                }
                node = .array(arr)
                return
            }
            guard idx < arr.count else {
                throw MvuError.message("数组下标越界：\(key)")
            }
            var child = arr[idx]
            guard child.isContainer else {
                throw MvuError.message("父路径存在非对象值，无法写入：\(segments.joined(separator: "/"))")
            }
            try setValue(&child, at: rest, value: value, isAdd: isAdd)
            arr[idx] = child
            node = .array(arr)
        default:
            throw MvuError.message("父路径存在非对象值，无法写入")
        }
    }

    /// 删除值；返回是否真的删除了内容（缺失路径静默忽略，与旧版一致）。
    private static func removeValue(_ node: inout MvuValue, at segments: [String]) -> Bool {
        guard let key = segments.first else { return false }
        let rest = Array(segments.dropFirst())
        switch node {
        case .object(var dict):
            if rest.isEmpty {
                guard dict.removeValue(forKey: key) != nil else { return false }
                node = .object(dict)
                return true
            }
            guard var child = dict[key] else { return false }
            let removed = removeValue(&child, at: rest)
            if removed { dict[key] = child; node = .object(dict) }
            return removed
        case .array(var arr):
            guard let idx = parseIndex(key, count: arr.count), idx < arr.count else { return false }
            if rest.isEmpty {
                arr.remove(at: idx)
                node = .array(arr)
                return true
            }
            var child = arr[idx]
            let removed = removeValue(&child, at: rest)
            if removed { arr[idx] = child; node = .array(arr) }
            return removed
        default:
            return false
        }
    }

    /// 兼容 StageDog MVU 与标准 JSON Patch 中常见的操作别名。
    static func canonicalOp(_ raw: String) throws -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "add", "insert": return "add"
        case "replace", "set", "update": return "replace"
        case "remove", "delete": return "remove"
        case "delta": return "delta"
        default:
            throw MvuError.message("不支持的操作类型：\(raw)")
        }
    }

    /// 原子事务：所有操作在副本上成功后才返回新状态；任何一步出错则原状态不变。
    static func applyPatches(
        current: [String: Any],
        operations: [MvuPatchOperation],
        maxBytes: Int = maxJSONBytes
    ) -> Result<(next: [String: Any], changes: [MvuChange]), MvuError> {
        guard operations.count <= maxOps else {
            return .failure(.message("单轮变量操作过多（\(operations.count) > \(maxOps)）"))
        }
        var statNode = MvuValue(any: current)
        let changesCollector = ChangeCollector()
        do {
            for rawOp in operations {
                let rawKind = rawOp.op.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let op = try canonicalOp(rawKind)
                let (pointer, segments) = try normalizePointer(rawOp.path)
                let statSegments = Array(segments.dropFirst())
                // MVU 约定下划线开头的字段为只读元数据，模型误输出修改时静默跳过而不回滚整批操作。
                if statSegments.contains(where: { $0.hasPrefix("_") || $0 == "$meta" || $0.hasPrefix("$") }) { continue }
                if op != "remove" && rawOp.value == nil {
                    throw MvuError.message("\(statSegments.joined(separator: "/")) 缺少 value")
                }
                let before = getValue(statNode, at: statSegments)

                if op == "remove" {
                    guard let last = statSegments.last else { continue }
                    // 先确认父路径存在：缺失父路径则按旧版静默忽略。
                    let parent = Array(statSegments.dropLast())
                    if let parentValue = getValue(statNode, at: parent) {
                        guard parentValue.isContainer else {
                            throw MvuError.message("父路径存在非对象值，无法删除：\(rawOp.path)")
                        }
                        if case .array(let arr) = parentValue {
                            guard let idx = parseIndex(last, count: arr.count), idx < arr.count else { continue }
                        }
                        if removeValue(&statNode, at: statSegments) {
                            changesCollector.append(MvuChange(path: pointer, op: "remove", before: before, after: nil))
                        }
                    }
                    continue
                }

                if op == "delta" {
                    guard let delta = rawOp.value?.numberValue else {
                        throw MvuError.message("delta 增量必须是数字：\(rawOp.path)")
                    }
                    var base = 0.0
                    if let before {
                        guard let n = before.numberValue, n.isFinite else {
                            throw MvuError.message("delta 目标当前值不是数字：\(rawOp.path)")
                        }
                        base = n
                    }
                    let afterNum = ((base + delta) * 1_000_000).rounded() / 1_000_000
                    try setValue(&statNode, at: statSegments, value: .number(afterNum), isAdd: false)
                    let after = MvuValue.number(afterNum)
                    if before != after {
                        changesCollector.append(MvuChange(path: pointer, op: "delta", before: before, after: after))
                    }
                    continue
                }

                let value = rawOp.value ?? .null
                try setValue(&statNode, at: statSegments, value: value, isAdd: op == "add")
                let after = getValue(statNode, at: statSegments)
                if before != after {
                    changesCollector.append(MvuChange(
                        path: pointer,
                        op: before == nil ? "add" : "replace",
                        before: before,
                        after: after
                    ))
                }
                }
            let data = try JSONSerialization.data(withJSONObject: statNode.anyValue, options: [.sortedKeys])
            guard data.count <= maxBytes else {
                return .failure(.message("变量总量超过上限（\(maxBytes / 1024) KB），已拒绝本次写入"))
            }
            guard let nextDict = statNode.anyValue as? [String: Any] else {
                return .failure(.message("变量根节点不是对象"))
            }
            return .success((nextDict, changesCollector.values))
        } catch let e as MvuError {
            return .failure(e)
        } catch {
            return .failure(.message(error.localizedDescription))
        }
    }

    private final class ChangeCollector {
        var values: [MvuChange] = []
        func append(_ change: MvuChange) { values.append(change) }
    }

    // MARK: 解析模型输出 / 消息标签

    static func parseOperations(fromAny parsed: Any) throws -> [MvuPatchOperation] {
        let listAny: [Any]
        if let array = parsed as? [Any] {
            listAny = array
        } else if let dict = parsed as? [String: Any] {
            if let ops = dict["operations"] as? [Any] {
                listAny = ops
            } else if let ops = dict["ops"] as? [Any] {
                listAny = ops
            } else if let op = dict["op"] as? String, let path = dict["path"] as? String {
                _ = (op, path)
                listAny = [dict]
            } else {
                throw MvuError.message("结算模型返回的 JSON 不是 Patch 操作数组。")
            }
        } else {
            throw MvuError.message("结算模型返回的 JSON 不是 Patch 操作数组。")
        }
        var operations: [MvuPatchOperation] = []
        for (idx, item) in listAny.enumerated() {
            guard let d = item as? [String: Any],
                  let op = d["op"] as? String,
                  let path = d["path"] as? String else {
                throw MvuError.message("第 \(idx + 1) 条 Patch 缺少 op 或 path 字段")
            }
            let value: MvuValue? = d.keys.contains("value") ? MvuValue(any: d["value"] ?? NSNull()) : nil
            operations.append(MvuPatchOperation(op: op.lowercased(), path: path, value: value))
        }
        return operations
    }

    private static func parseFirstJSONObjectOrArray(in candidate: String) -> Any? {
        let c = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(c)
        var first = -1
        for (i, ch) in chars.enumerated() where ch == "[" || ch == "{" {
            first = i
            break
        }
        guard first >= 0 else { return nil }
        let closer: Character = chars[first] == "[" ? "]" : "}"
        guard let last = chars.lastIndex(of: closer), last > first else { return nil }
        let slice = String(chars[first...last])
        guard let data = slice.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    private static func extractAnalysis(_ text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "<analysis>([\\s\\S]*?)</analysis>", options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let raw = ns.substring(with: m.range(at: 1))
        let collapsed = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return String(collapsed.prefix(240))
    }

    /// 解析后台结算模型输出（`<JSONPatch>`、代码块或纯 JSON）。
    static func parseModelOutput(_ raw: String) throws -> (analysis: String?, operations: [MvuPatchOperation]) {
        let text = raw.replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let analysis = extractAnalysis(text)
        var candidates: [String] = []
        if let re = try? NSRegularExpression(pattern: "<JSONPatch>([\\s\\S]*?)</JSONPatch>", options: [.caseInsensitive]) {
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                candidates.append(ns.substring(with: m.range(at: 1)))
            }
        }
        if let re = try? NSRegularExpression(pattern: "```(?:json|JSON)?\\s*([\\s\\S]*?)```") {
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                candidates.append(ns.substring(with: m.range(at: 1)))
            }
        }
        candidates.append(text)
        var found: Any?
        for candidate in candidates {
            if let parsed = parseFirstJSONObjectOrArray(in: candidate) {
                found = parsed
                break
            }
        }
        guard let parsed = found else {
            throw MvuError.message("结算模型未返回可解析的 JSON Patch，请检查后台模型或重试。")
        }
        let operations = try parseOperations(fromAny: parsed)
        return (analysis, operations)
    }

    /// 从助手回复/开场白中提取 `<UpdateVariable>` / `<JSONPatch>` 标签并解析。
    static func parsePatches(inMessage raw: String) -> MvuParseOutcome {
        let text = raw.replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: [.regularExpression, .caseInsensitive])
        guard let patchRegex = try? NSRegularExpression(pattern: "<JSONPatch\\b[^>]*>([\\s\\S]*?)</JSONPatch>", options: [.caseInsensitive]) else { return .none }
        let ns = text as NSString
        let matches = patchRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let analysis = extractAnalysis(text)
        if !matches.isEmpty {
            var operations: [MvuPatchOperation] = []
            for m in matches {
                let block = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if block.isEmpty { continue }
                guard let parsed = parseFirstJSONObjectOrArray(in: block) else {
                    return .failure("回复中的 JSONPatch 不是合法 JSON。")
                }
                do {
                    operations.append(contentsOf: try parseOperations(fromAny: parsed))
                } catch let e as MvuError {
                    return .failure(e.localizedDescription)
                } catch {
                    return .failure(error.localizedDescription)
                }
            }
            return .success(analysis: analysis, operations: operations)
        }
        // 兜底：存在 <UpdateVariable> 区块但里面没有规范 JSONPatch 标签时，尝试在区块内寻找 JSON。
        if let blockRegex = try? NSRegularExpression(pattern: "<UpdateVariable\\b[^>]*>([\\s\\S]*?)</UpdateVariable>", options: [.caseInsensitive]) {
            if let m = blockRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                let block = ns.substring(with: m.range(at: 1))
                do {
                    let parsed = try parseModelOutput(block)
                    return .success(analysis: parsed.analysis ?? analysis, operations: parsed.operations)
                } catch let e as MvuError {
                    return .failure(e.localizedDescription)
                } catch {
                    return .failure(error.localizedDescription)
                }
            }
        }
        return .none
    }

    // MARK: 初始变量（[InitVar] YAML / JSON 兼容）

    static func isInitVarEntry(_ title: String) -> Bool {
        MvuEntryRouter.isInitVarEntry(title)
    }

    private static func cleanInitBlocks(_ raw: String) -> [String] {
        var blocks: [String] = []
        for pattern in ["<initvar[^>]*>([\\s\\S]*?)</initvar>", "<status_current_variables[^>]*>([\\s\\S]*?)</status_current_variables>"] {
            if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let ns = raw as NSString
                for m in re.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
                    blocks.append(ns.substring(with: m.range(at: 1)))
                }
            }
        }
        if let re = try? NSRegularExpression(pattern: "```(?:json|yaml|yml|JSON|YAML)?\\s*([\\s\\S]*?)```") {
            let ns = raw as NSString
            for m in re.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
                blocks.append(ns.substring(with: m.range(at: 1)))
            }
        }
        blocks.append(raw)
        return blocks
    }

    private static func normalizeInitDict(_ raw: [String: Any]) -> [String: Any]? {
        var candidate = (raw["stat_data"] as? [String: Any]) ?? raw
        if candidate["op"] is String && candidate["path"] is String { return nil }
        if candidate.count <= 2, (candidate["operations"] is [Any] || candidate["ops"] is [Any]) { return nil }
        if candidate.isEmpty { return nil }
        if let bytes = try? JSONSerialization.data(withJSONObject: candidate, options: [.sortedKeys]), bytes.count > maxJSONBytes { return nil }
        if candidate.values.contains(where: { $0 is NSNull }) {
            candidate = candidate.filter { !($0.value is NSNull) }
        }
        return candidate.isEmpty ? nil : candidate
    }

    /// 解析 `[InitVar]` 世界书条目：既支持 JSON，也支持 StageDog MVU 示例里的缩进 YAML 映射。
    static func parseInitVar(_ raw: String) -> [String: Any]? {
        for block in cleanInitBlocks(raw) {
            let c = block.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !c.isEmpty else { continue }
            if let s = c.firstIndex(of: "{"), let e = c.lastIndex(of: "}"), s < e,
               let data = String(c[s...e]).data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let normalized = normalizeInitDict(obj) {
                return normalized
            }
            if let yaml = parseYAMLMapping(c) {
                return yaml
            }
        }
        return nil
    }

    private struct YAMLLine {
        let indent: Int
        let text: String
    }

    private static func unquoteYAML(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2 else { return t }
        if (t.hasPrefix("\"") && t.hasSuffix("\"")) || (t.hasPrefix("'") && t.hasSuffix("'")) {
            return String(t.dropFirst().dropLast())
        }
        return t
    }

    private static func parseYAMLScalar(_ raw: String) -> MvuValue {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return .null }
        if (t.hasPrefix("\"") && t.hasSuffix("\"")) || (t.hasPrefix("'") && t.hasSuffix("'")) {
            return .string(String(t.dropFirst().dropLast()))
        }
        let lower = t.lowercased()
        if ["true", "yes", "on"].contains(lower) { return .bool(true) }
        if ["false", "no", "off"].contains(lower) { return .bool(false) }
        if ["null", "~", "nil"].contains(lower) { return .null }
        if let i = Int(t) { return .number(Double(i)) }
        if let d = Double(t), d.isFinite { return .number(d) }
        if t.hasPrefix("["), t.hasSuffix("]") {
            let inner = String(t.dropFirst().dropLast())
            let parts = inner.split(separator: ",").map { unquoteYAML(String($0)) }.filter { !$0.isEmpty }
            return .array(parts.map { parseYAMLScalar($0) })
        }
        return .string(t)
    }

    private static func parseYAMLBlock(_ lines: [YAMLLine], _ index: inout Int, indent: Int) -> MvuValue? {
        guard index < lines.count else { return nil }
        if lines[index].text.hasPrefix("- ") || lines[index].text == "-" {
            var arr: [MvuValue] = []
            while index < lines.count, lines[index].indent == indent, lines[index].text.hasPrefix("-") {
                let rest = String(lines[index].text.dropFirst()).trimmingCharacters(in: .whitespaces)
                arr.append(rest.isEmpty ? .null : parseYAMLScalar(rest))
                index += 1
            }
            return .array(arr)
        }
        var dict: [String: MvuValue] = [:]
        while index < lines.count {
            let line = lines[index]
            if line.indent < indent { break }
            if line.indent > indent { index += 1; continue }
            guard let colon = line.text.firstIndex(of: ":") else { index += 1; continue }
            let key = unquoteYAML(String(line.text[..<colon]))
            guard !key.isEmpty else { index += 1; continue }
            let rest = String(line.text[line.text.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            index += 1
            if rest.isEmpty {
                if index < lines.count, lines[index].indent > indent,
                   let nested = parseYAMLBlock(lines, &index, indent: lines[index].indent) {
                    dict[key] = nested
                } else {
                    dict[key] = .object([:])
                }
            } else {
                dict[key] = parseYAMLScalar(rest)
            }
        }
        return .object(dict)
    }

    static func parseYAMLMapping(_ raw: String) -> [String: Any]? {
        var lines: [YAMLLine] = []
        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), trimmed != "---", trimmed != "..." else { continue }
            var indent = 0
            var idx = rawLine.startIndex
            while idx < rawLine.endIndex {
                let ch = rawLine[idx]
                if ch == " " { indent += 1; idx = rawLine.index(after: idx) }
                else if ch == "\t" { indent += 2; idx = rawLine.index(after: idx) }
                else { break }
            }
            let content = String(rawLine[idx...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            lines.append(YAMLLine(indent: indent, text: content))
        }
        guard !lines.isEmpty else { return nil }
        var index = 0
        guard let parsed = parseYAMLBlock(lines, &index, indent: lines[0].indent),
              case .object(let dict) = parsed, !dict.isEmpty else { return nil }
        var out: [String: Any] = [:]
        for (k, v) in dict { out[k] = v.anyValue }
        if let bytes = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]), bytes.count > maxJSONBytes { return nil }
        return out
    }

    /// 从开场白/角色卡文本中提取 `<initvar>` / `<status_current_variables>` 或代码块 JSON 作为初始变量。
    static func parseInitFromText(_ text: String) -> [String: Any]? {
        var blocks: [String] = []
        let patterns = ["<initvar[^>]*>([\\s\\S]*?)</initvar>", "<status_current_variables>([\\s\\S]*?)</status_current_variables>"]
        for pattern in patterns {
            if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let ns = text as NSString
                for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    blocks.append(ns.substring(with: m.range(at: 1)))
                }
            }
        }
        if let re = try? NSRegularExpression(pattern: "```(?:json|JSON)?\\s*([\\s\\S]*?)```") {
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                blocks.append(ns.substring(with: m.range(at: 1)))
            }
        }
        blocks.append(text)
        for block in blocks {
            let c = block.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let s = c.firstIndex(of: "{"), let e = c.lastIndex(of: "}"), s < e else { continue }
            let slice = String(c[s...e])
            guard let data = slice.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            var candidate = (obj["stat_data"] as? [String: Any]) ?? obj
            if candidate["op"] is String && candidate["path"] is String { continue }
            if let ops = candidate["operations"] as? [Any], candidate.count <= 2 { _ = ops; continue }
            if candidate.isEmpty { continue }
            // 清理 NSNull 以便 Swift 使用；同时限制体积
            if let bytes = try? JSONSerialization.data(withJSONObject: candidate, options: [.sortedKeys]), bytes.count > maxJSONBytes { continue }
            if candidate.values.contains(where: { $0 is NSNull }) {
                candidate = candidate.filter { !($0.value is NSNull) }
            }
            guard !candidate.isEmpty else { continue }
            return candidate
        }
        return nil
    }

    /// 把变量树展开成 `stat_data.郑怡云.攻略阶段` 形式的扁平宏变量，供 {{getvar::...}} 和 EJS getvar 共用。
    static func flattenStatVariables(_ statData: [String: Any]) -> [String: String] {
        guard !statData.isEmpty else { return [:] }
        let node = MvuValue(any: statData)
        func jsonCompact(_ v: MvuValue) -> String {
            if let data = try? JSONSerialization.data(withJSONObject: v.anyValue, options: [.sortedKeys]),
               let s = String(data: data, encoding: .utf8) { return s }
            return formatValue(v)
        }
        var out: [String: String] = ["stat_data": jsonCompact(node)]
        func walk(_ value: MvuValue, path: String) {
            switch value {
            case .object(let dict):
                for (k, v) in dict { walk(v, path: path + "." + k) }
            case .array:
                out[path] = jsonCompact(value)
            case .string(let s):
                out[path] = s
            case .number(let d):
                out[path] = formatNumber(d)
            case .bool(let b):
                out[path] = b ? "true" : "false"
            case .null:
                out[path] = ""
            }
        }
        if case .object(let root) = node {
            for (k, v) in root { walk(v, path: "stat_data." + k) }
        }
        return out
    }

    /// 读取 `stat_data` 下某个点路径/斜杠路径的值；路径不存在时返回 nil（对应 EJS 里的 undefined）。
    static func lookupStatVariable(_ statData: [String: Any], path rawPath: String) -> MvuValue? {
        guard !statData.isEmpty else { return nil }
        var raw = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw == "stat_data" { return MvuValue(any: statData) }
        if raw.hasPrefix("stat_data.") { raw = String(raw.dropFirst("stat_data.".count)) }
        else if raw.hasPrefix("stat_data/") { raw = String(raw.dropFirst("stat_data/".count)) }
        else { return nil }
        let parts = raw.split(whereSeparator: { $0 == "." || $0 == "/" }).map(String.init).filter { !$0.isEmpty }
        guard !parts.isEmpty else { return MvuValue(any: statData) }
        var cur: MvuValue = MvuValue(any: statData)
        for part in parts {
            switch cur {
            case .object(let dict):
                guard let next = dict[part] else { return nil }
                cur = next
            case .array(let arr):
                guard let idx = Int(part), idx >= 0, idx < arr.count else { return nil }
                cur = arr[idx]
            default:
                return nil
            }
        }
        return cur
    }

    /// `{{format_message_variable::stat_data}}` 的展开文本（与酒馆 MVU 卡期望的 JSON 结构一致）。
    static func formatMessageVariable(_ name: String, statData: [String: Any]) -> String? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key == "stat_data" || key.hasPrefix("stat_data.") || key.hasPrefix("stat_data/") else { return nil }
        guard !statData.isEmpty else { return key == "stat_data" ? "{}" : "" }
        if key == "stat_data" {
            let node = MvuValue(any: statData)
            if let data = try? JSONSerialization.data(withJSONObject: node.anyValue, options: [.sortedKeys]),
               let s = String(data: data, encoding: .utf8) { return s }
            return "{}"
        }
        guard let value = lookupStatVariable(statData, path: key) else { return "" }
        switch value {
        case .string(let s): return s
        case .number(let d): return formatNumber(d)
        case .bool(let b): return b ? "true" : "false"
        case .null: return ""
        case .array, .object:
            if let data = try? JSONSerialization.data(withJSONObject: value.anyValue, options: [.sortedKeys]),
               let s = String(data: data, encoding: .utf8) { return s }
            return formatValue(value)
        }
    }

    /// 移除模型误输出的 MVU 机器标签（与 MessageTextSanitizer 的显示清理保持同口径）。
    static func stripBlocks(_ text: String) -> String {
        guard text.range(of: "<\\s*(UpdateVariable|JSONPatch|initvar|Analysis)\\b", options: [.regularExpression, .caseInsensitive]) != nil else { return text }
        var out = text
        for tag in ["UpdateVariable", "JSONPatch", "initvar", "Analysis"] {
            out = out.replacingOccurrences(of: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)\\s*>", with: "", options: [.regularExpression, .caseInsensitive])
            out = out.replacingOccurrences(of: "<\\s*\(tag)\\b[^>]*>[\\s\\S]*$", with: "", options: [.regularExpression, .caseInsensitive])
        }
        out = out.replacingOccurrences(of: "\\n{3,}", with: "\\n\\n", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 注入前台叙事模型的精简变量快照。
    static func buildContextPrompt(statData: [String: Any], external: [String: Any]? = nil) -> String {
        guard !statData.isEmpty else { return "" }
        let projected = MvuRules.pruneForBackground(statData, external: external).pruned
        guard !projected.isEmpty else { return "" }
        let value = MvuValue(any: projected).anyValue
        guard let data = try? JSONSerialization.data(withJSONObject: ["stat_data": value], options: [.sortedKeys]),
              var json = String(data: data, encoding: .utf8) else { return "" }
        if json.count > 6000 { json = String(json.prefix(6000)) + "…（已截断）" }
        return "<current_variables>\n当前状态变量（JSON，供你了解角色与现场状态；变量本身由规则自动结算，不要在正文里复述或修改）：\n\(json)\n</current_variables>"
    }

    // MARK: 回执与状态卡视图模型

    static func parseReceipts(_ raw: Any?) -> [MvuReceipt] {
        guard let list = raw as? [Any] else { return [] }
        return list.compactMap { item in
            guard let dict = item as? [String: Any] else { return nil }
            return MvuReceipt(dict: dict)
        }
    }

    struct Row: Identifiable {
        var id: String { pointer + "|" + label }
        let label: String
        let valueText: String
        let pointer: String
        var tags: [String] = []
        var delta: String?
        var deltaTone: String?
        /// 0...1 的进度，用于「警惕程度 / 身体开放度 / 好感」等 0~100 仪表字段。
        var progress: Double? = nil
        /// 布尔值单独渲染成是/否胶囊标签。
        var boolValue: Bool? = nil
    }

    struct Subgroup: Identifiable {
        var id: String { title }
        let title: String
        let rows: [Row]
    }

    struct GroupCard: Identifiable {
        var id: String { key }
        let key: String
        let title: String
        let icon: String
        let rows: [Row]
        let subgroups: [Subgroup]
    }

    struct StatusViewModel {
        let timeSummary: String
        let tags: [String]
        let groups: [GroupCard]
        let changedCount: Int

        static let empty = StatusViewModel(timeSummary: "未设定时间", tags: [], groups: [], changedCount: 0)
    }

    private static func formatValue(_ value: MvuValue?) -> String {
        guard let value else { return "无" }
        switch value {
        case .null: return "无"
        case .bool(let b): return b ? "是" : "否"
        case .number(let d):
            if d == d.rounded() && abs(d) < 9_000_000_000_000_000 { return String(Int(d)) }
            return String((d * 100).rounded() / 100)
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? "—" : t
        case .array(let arr):
            if arr.isEmpty { return "—" }
            if arr.allSatisfy({ if case .string = $0 { return true }; if case .number = $0 { return true }; return false }) {
                let parts = arr.map { item -> String in
                    if case .string(let s) = item { return s }
                    if case .number(let d) = item { return d == d.rounded() ? String(Int(d)) : String(d) }
                    return ""
                }
                return parts.joined(separator: "、")
            }
            return "\(arr.count) 项"
        case .object(let dict):
            let entries = dict.keys.sorted().prefix(3).map { "\($0):\(formatValue(dict[$0]))" }
            return entries.joined(separator: "，") + (dict.count > 3 ? "…" : "")
        }
    }

    private static func deltaMap(from receipt: MvuReceipt?) -> [String: (label: String, tone: String)] {
        var map: [String: (String, String)] = [:]
        guard let receipt else { return map }
        for c in receipt.changes {
            var label = "改"
            var tone = "neutral"
            if let before = c.before?.numberValue, let after = c.after?.numberValue {
                let diff = ((after - before) * 100).rounded() / 100
                label = diff > 0 ? "+\(formatNumber(diff))" : formatNumber(diff)
                tone = diff > 0 ? "pos" : (diff < 0 ? "neg" : "neutral")
            } else if c.op == "add" {
                label = "新增"; tone = "pos"
            } else if c.op == "remove" {
                label = "移除"; tone = "neg"
            }
            if let note = c.displayNote, !note.isEmpty { label = note; tone = "neutral" }
            map[c.path] = (label, tone)
        }
        return map
    }

    private static func formatNumber(_ d: Double) -> String {
        if d == d.rounded() && abs(d) < 9_000_000_000_000_000 { return String(Int(d)) }
        return String(d)
    }

    static func buildStatusViewModel(statData: [String: Any], receipts: [MvuReceipt]) -> StatusViewModel {
        guard !statData.isEmpty else { return .empty }
        let node = MvuValue(any: statData)
        guard case .object(let root) = node else { return .empty }
        let latest = receipts.last
        let deltas = deltaMap(from: latest)
        var tags: [String] = []

        func addTag(_ t: String) {
            let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty, clean.count <= 12, !tags.contains(clean), tags.count < 12 { tags.append(clean) }
        }
        func matches(_ pattern: String, _ key: String) -> Bool {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
            return re.firstMatch(in: key, range: NSRange(location: 0, length: (key as NSString).length)) != nil
        }
        func textValue(_ v: MvuValue?) -> String? {
            guard let v else { return nil }
            if let s = v.stringValue {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            if let n = v.numberValue { return formatNumber(n) }
            return nil
        }
        let tagKeyPattern = "标签|tags?$"

        // 时间摘要：优先从「时间」对象按 时段 → 星期 → 日期 的固定顺序拼接，避免字典遍历顺序导致文字跳变。
        let timeContainerKeys = root.keys.filter { key in
            guard let obj = root[key]?.objectValue else { return false }
            return matches("^(当前时间|时间|time|datetime)$", key)
                || (obj.keys.contains(where: { matches("^(日期|date)$", $0) }) && obj.keys.contains(where: { matches("^(时段|时间段|星期)$", $0) }))
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var periodText: String?
        var weekdayText: String?
        var dateText: String?
        if let firstTimeKey = timeContainerKeys.first, let dict = root[firstTimeKey]?.objectValue {
            for (k, v) in dict {
                let s = textValue(v)
                guard let s else { continue }
                if periodText == nil, matches("^(时段|时间段|时间)$", k) { periodText = s }
                else if weekdayText == nil, matches("^(星期|周几|weekday)$", k) { weekdayText = s }
                else if dateText == nil, matches("^(日期|date)$", k) { dateText = s }
            }
        }
        // 兼容把 日期/时段 直接放在根层的卡。
        for (k, v) in root {
            let s = textValue(v)
            guard let s else { continue }
            if periodText == nil, matches("^(时段|时间段)$", k) { periodText = s }
            else if weekdayText == nil, matches("^(星期|周几|weekday)$", k) { weekdayText = s }
            else if dateText == nil, matches("^(日期|date)$", k) { dateText = s }
        }

        // 标签与嵌套时间兜底扫描（按 key 排序，保证稳定）。
        func scanMeta(_ dict: [String: MvuValue], depth: Int) {
            for key in dict.keys.sorted() {
                if key.hasPrefix("_") { continue }
                guard let val = dict[key] else { continue }
                if periodText == nil || dateText == nil {
                    let s = textValue(val)
                    if let s {
                        if periodText == nil, matches("^(当前时间|时间|时间段|时段|time)$", key) { periodText = s }
                        else if dateText == nil, matches("^(当前日期|日期|date)$", key) { dateText = s }
                    }
                }
                if matches(tagKeyPattern, key), let arr = val.arrayValue {
                    for v in arr { if let s = v.stringValue { addTag(s) } }
                }
                if depth > 0, case .object(let nested) = val { scanMeta(nested, depth: depth - 1) }
            }
        }
        scanMeta(root, depth: 1)
        let summaryParts = [periodText, weekdayText, dateText].compactMap { $0 }
        let summary = summaryParts.isEmpty ? "未设定时间" : summaryParts.joined(separator: " · ")

        let meterPattern = "(度|好感|程度|进度|比例|概率|信任|亲密|开放|警惕|稳定|互动|体力|精力|理智|欲望|经验|等级|level|affection|trust|progress|stability|arousal|hp|mp)"
        func makeRow(_ key: String, _ val: MvuValue, pathPrefix: String) -> Row {
            let pointer = pathPrefix + "/" + escapeSegment(key)
            var row = Row(label: key, valueText: formatValue(val), pointer: pointer)
            if let arr = val.arrayValue, !arr.isEmpty, arr.allSatisfy({ $0.stringValue != nil }) {
                row.tags = arr.prefix(8).compactMap { $0.stringValue }
            }
            if let b = val.boolValue { row.boolValue = b }
            if let n = val.numberValue, n >= 0, n <= 100,
               !key.contains("阶段"), matches(meterPattern, key) {
                row.progress = n / 100
            }
            if let delta = deltas[pointer] { row.delta = delta.label; row.deltaTone = delta.tone }
            return row
        }

        let icons = ["👤", "💫", "🧭", "📦", "⚡", "🌙", "📌"]
        func groupIcon(_ key: String, _ index: Int) -> String {
            let lower = key.lowercased()
            if ["user", "玩家", "我"].contains(lower) { return "🧍" }
            if key.contains("家庭") || key == "家" { return "🏠" }
            return icons[index % icons.count]
        }
        var groups: [GroupCard] = []
        var looseRows: [Row] = []
        let sortedKeys = root.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for key in sortedKeys {
            if key.hasPrefix("_") { continue }
            if groups.count >= 16 { break }
            let val = root[key] ?? .null
            let isTagField = matches(tagKeyPattern, key) && val.arrayValue != nil
            if isTagField && root.count > 1 { continue }
            if timeContainerKeys.contains(key) { continue } // 已在顶部时间摘要展示，避免重复占用右栏高度
            let basePath = "/stat_data/" + escapeSegment(key)
            if case .object(let subDict) = val {
                var rows: [Row] = []
                var subgroups: [Subgroup] = []
                let subKeys = subDict.keys.filter { !$0.hasPrefix("_") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                for subKey in subKeys {
                    if rows.count + subgroups.count >= 30 { break }
                    let subVal = subDict[subKey] ?? .null
                    if case .object(let inner) = subVal {
                        let innerKeys = inner.keys.filter { !$0.hasPrefix("_") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                        let subRows = innerKeys.prefix(15).map { k in
                            makeRow(k, inner[k] ?? .null, pathPrefix: basePath + "/" + escapeSegment(subKey))
                        }
                        subgroups.append(Subgroup(title: subKey, rows: Array(subRows)))
                    } else {
                        rows.append(makeRow(subKey, subVal, pathPrefix: basePath))
                    }
                }
                groups.append(GroupCard(key: key, title: key, icon: groupIcon(key, groups.count), rows: rows, subgroups: subgroups))
            } else if let arr = val.arrayValue, !arr.isEmpty, arr.allSatisfy({ $0.stringValue != nil }) {
                let row = makeRow(key, val, pathPrefix: "/stat_data")
                groups.append(GroupCard(key: key, title: key, icon: groupIcon(key, groups.count), rows: [row], subgroups: []))
            } else {
                looseRows.append(makeRow(key, val, pathPrefix: "/stat_data"))
            }
        }
        if !looseRows.isEmpty {
            let overview = GroupCard(key: "__overview", title: "状态概览", icon: "📋", rows: Array(looseRows.prefix(20)), subgroups: [])
            groups.insert(overview, at: 0)
        }
        return StatusViewModel(timeSummary: summary, tags: tags, groups: groups, changedCount: latest?.changes.count ?? 0)
    }
}