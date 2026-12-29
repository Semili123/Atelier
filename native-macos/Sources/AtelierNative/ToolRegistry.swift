import Foundation

// MARK: - 工具调用协议

struct ToolCallSpec {
    let name: String
    let description: String
    /// JSON Schema 对象（type=object, properties, required）
    let parameters: [String: Any]
    let readOnly: Bool

    var openAIDefinition: [String: Any] {
        [
            "type": "function",
            "function": [
                "name": name,
                "description": description,
                "parameters": parameters
            ]
        ]
    }
}

struct ToolExecutionResult {
    let ok: Bool
    let output: String
}

enum WorkbenchSink {
    case card
    case debug
}

struct WorkbenchAction: Identifiable, Equatable {
    enum Kind: String {
        case cardPatch, loreEntry, worldBookEntry, presetPrompt, regexRule

        var label: String {
            switch self {
            case .cardPatch: return "修改角色卡字段"
            case .loreEntry: return "修改角色卡世界书条目"
            case .worldBookEntry: return "修改世界书"
            case .presetPrompt: return "修改预设提示词块"
            case .regexRule: return "修改正则规则"
            }
        }
    }

    let id: String
    var kind: Kind
    var title: String
    var targetId: String
    var summary: String
    var before: String
    var after: String
    var payload: [String: String]

    init(id: String = "prop-\(UUID().uuidString.lowercased())", kind: Kind, title: String, targetId: String = "", summary: String, before: String, after: String, payload: [String: String] = [:]) {
        self.id = id
        self.kind = kind
        self.title = title
        self.targetId = targetId
        self.summary = summary
        self.before = before
        self.after = after
        self.payload = payload
    }
}

enum ToolRegistry {
    static let maxCallsPerRun = 8
    static let maxResultCharacters = 6000
    static let maxToolErrorLength = 400

    static func schema(properties: [String: Any], required: [String] = []) -> [String: Any] {
        [
            "type": "object",
            "properties": properties,
            "required": required,
            "additionalProperties": false
        ]
    }

    static func str(_ desc: String) -> [String: Any] { ["type": "string", "description": desc] }
    static func integer(_ desc: String) -> [String: Any] { ["type": "integer", "description": desc] }

    /// 只读工具（第一批）
    static let readTools: [ToolCallSpec] = [
        ToolCallSpec(
            name: "read_history",
            description: "读取当前会话最近若干条有效对话消息（已排除不进入上下文的消息与已压缩的旧消息）。",
            parameters: schema(properties: [
                "limit": integer("读取条数，1-40，默认 16"),
                "offset": integer("从最新消息向前跳过的条数，默认 0")
            ]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "search_history",
            description: "在当前会话历史消息中按关键词搜索相关片段。",
            parameters: schema(properties: [
                "query": str("要搜索的关键词或短语"),
                "limit": integer("最多返回片段数，1-12，默认 6")
            ], required: ["query"]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "get_vars",
            description: "读取当前会话的状态变量树（MVU stat_data）、最近变量结算回执摘要与记忆总结。",
            parameters: schema(properties: [:]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "read_worldbook",
            description: "读取世界书条目：传 query 时按标题/关键词/内容筛选，不传则列出会话绑定世界书与角色卡内嵌世界书条目标题与内容节选。",
            parameters: schema(properties: [
                "query": str("可选：关键词"),
                "limit": integer("最多返回条目数，1-20，默认 8")
            ]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "read_card",
            description: "读取当前角色卡字段：名称、描述、性格、场景、开场白、系统提示词、示例对话、后置指令、深度提示、标签。",
            parameters: schema(properties: [:]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "read_preset",
            description: "读取当前（或指定 id）预设的提示词块清单、采样参数与作者注。",
            parameters: schema(properties: [
                "presetId": str("可选：预设 id，默认当前激活预设")
            ]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "read_regex",
            description: "读取当前全部正则规则（名称、启用状态、匹配式、替换内容、作用域）。",
            parameters: schema(properties: [:]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "read_diagnostics",
            description: "读取最近一次提示词诊断：分段 token 占用、被裁剪历史、命中的世界书、跳过的世界书原因、扩展错误。",
            parameters: schema(properties: [:]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "load_skill",
            description: "加载一份内置操作指南（卡作者/变量/正则/预设/调试），返回具体写法与常见坑。",
            parameters: schema(properties: [
                "name": str("指南名：card-authoring / mvu-authoring / regex-authoring / preset-authoring / debugging")
            ], required: ["name"]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "write_guide",
            description: "向当前会话的剧情指引队列追加一条指引，在接下来的 N 轮角色回复中生效。",
            parameters: schema(properties: [
                "text": str("指引内容"),
                "turns": integer("生效轮数，1-10，默认 1")
            ], required: ["text"]),
            readOnly: false
        )
    ]

    /// 提案工具：只生成待确认的修改提案，不直接写入任何数据
    static let proposalTools: [ToolCallSpec] = [
        ToolCallSpec(
            name: "propose_card_patch",
            description: "生成一条角色卡字段修改提案（需用户在界面确认后才会应用）。支持 replace / append。",
            parameters: schema(properties: [
                "field": ["type": "string", "description": "字段名", "enum": ["name", "description", "personality", "scenario", "firstMessage", "exampleDialogues", "systemPrompt", "postHistoryInstructions", "depthPrompt", "tags", "alternateGreetings"]],
                "op": ["type": "string", "enum": ["replace", "append"], "description": "替换或追加"],
                "value": str("新的内容"),
                "reason": str("修改理由，用于展示")
            ], required: ["field", "op", "value"]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "propose_lore_entry",
            description: "生成一条修改当前角色卡内嵌世界书条目的提案（entryId 为空表示新增条目）。需用户确认后才会应用。",
            parameters: schema(properties: [
                "entryId": str("已有条目 id；留空表示新增"),
                "title": str("条目标题"),
                "content": str("条目正文内容"),
                "keys": str("触发关键词，用中文逗号分隔；留空表示常驻条目"),
                "reason": str("修改理由")
            ], required: ["title", "content"]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "propose_worldbook_entry",
            description: "生成一条修改世界书（worldBookId 为空时默认为会话绑定的第一本世界书）条目的提案。需用户确认后才会应用。",
            parameters: schema(properties: [
                "worldBookId": str("世界书 id"),
                "entryId": str("已有条目 id；留空表示新增"),
                "title": str("条目标题"),
                "content": str("条目正文内容"),
                "keys": str("触发关键词，用中文逗号分隔"),
                "reason": str("修改理由")
            ], required: ["title", "content"]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "propose_preset_prompt",
            description: "生成一条修改预设提示词块内容的提案。需用户确认后才会应用。",
            parameters: schema(properties: [
                "presetId": str("预设 id，留空为当前预设"),
                "promptId": str("提示词块 id"),
                "content": str("新的提示词内容"),
                "reason": str("修改理由")
            ], required: ["promptId", "content"]),
            readOnly: true
        ),
        ToolCallSpec(
            name: "propose_regex_rule",
            description: "生成一条新增或修改正则规则的提案（ruleId 为空表示新增）。需用户确认后才会应用。",
            parameters: schema(properties: [
                "ruleId": str("已有规则 id；留空表示新增"),
                "name": str("规则名称"),
                "pattern": str("正则表达式"),
                "flags": str("正则标志，如 g、i、m、s 组合，默认 g"),
                "replacement": str("替换文本"),
                "scope": str("作用域：display / prompt / both，默认 display"),
                "reason": str("修改理由")
            ], required: ["name", "pattern"]),
            readOnly: true
        )
    ]

    static let allTools: [ToolCallSpec] = readTools + proposalTools

    static func spec(named name: String) -> ToolCallSpec? {
        allTools.first(where: { $0.name == name })
    }

    static func openAITools() -> [[String: Any]] {
        allTools.map { $0.openAIDefinition }
    }

    /// 文本协议提示词（非 OpenAI 协议或原生 function calling 不可用时使用）。
    static var textProtocolInstructions: String {
        let lines = allTools.map { spec -> String in
            let props = (spec.parameters["properties"] as? [String: Any] ?? [:]).keys.sorted().joined(separator: ", ")
            return "- \(spec.name)(\(props))：\(spec.description)"
        }
        return """
        你可以调用以下工具（每次最多 3 个，每轮最多 \(maxCallsPerRun) 个）：
        \(lines.joined(separator: "\n"))
        调用格式：在回复中输出 <tool name="工具名">{JSON 参数对象}</tool>，等待系统返回 <tool_result> 后再继续。
        参数 JSON 必须严格符合工具说明；如果不需要工具，直接给出最终文字回答，不要再输出 tool 标签。
        """
    }

    // MARK: 参数校验

    enum ValidationError: LocalizedError, Equatable {
        case invalidJSON
        case notObject
        case missingRequired(String)
        case unknownArgument(String)
        case wrongType(argument: String, expected: String)

        var errorDescription: String? {
            switch self {
            case .invalidJSON: return "参数不是合法 JSON"
            case .notObject: return "参数必须是 JSON 对象"
            case .missingRequired(let k): return "缺少必填参数：\(k)"
            case .unknownArgument(let k): return "不支持的参数：\(k)"
            case .wrongType(let k, let expected): return "参数 \(k) 类型应为 \(expected)"
            }
        }
    }

    /// 按工具的 JSON Schema 校验参数并返回规范化字典。
    static func validate(rawArguments: String, spec: ToolCallSpec) -> Result<[String: Any], ValidationError> {
        let trimmed = rawArguments.trimmingCharacters(in: .whitespacesAndNewlines)
        var obj: Any = [:]
        if !trimmed.isEmpty {
            guard let data = trimmed.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) else {
                return .failure(.invalidJSON)
            }
            obj = parsed
        }
        guard let dict = obj as? [String: Any] else { return .failure(.notObject) }
        return validate(dict: dict, schema: spec.parameters)
    }

    static func validate(arguments: Any, spec: ToolCallSpec) -> Result<[String: Any], ValidationError> {
        guard let dict = arguments as? [String: Any] else { return .failure(.notObject) }
        return validate(dict: dict, schema: spec.parameters)
    }

    private static func validate(dict: [String: Any], schema: [String: Any]) -> Result<[String: Any], ValidationError> {
        let props = schema["properties"] as? [String: Any] ?? [:]
        let required = schema["required"] as? [String] ?? []
        for key in required where dict[key] == nil {
            return .failure(.missingRequired(key))
        }
        if (schema["additionalProperties"] as? Bool) == false {
            for key in dict.keys where props[key] == nil {
                return .failure(.unknownArgument(key))
            }
        }
        var normalized: [String: Any] = [:]
        for (key, value) in dict {
            guard let propSchema = props[key] as? [String: Any] else { continue }
            let expected = propSchema["type"] as? String ?? "string"
            if value is NSNull { continue }
            switch expected {
            case "string":
                if let s = value as? String { normalized[key] = s }
                else { return .failure(.wrongType(argument: key, expected: "string")) }
            case "integer":
                if let n = value as? NSNumber {
                    // NSNumber(1) 在 Swift 中会桥接为 Bool，必须用 CFBoolean 类型判断区分真假布尔值
                    if CFGetTypeID(n) == CFBooleanGetTypeID() {
                        return .failure(.wrongType(argument: key, expected: "integer"))
                    }
                    let d = n.doubleValue
                    if d != d.rounded() { return .failure(.wrongType(argument: key, expected: "integer")) }
                    normalized[key] = n.intValue
                } else if let s = value as? String, let i = Int(s) {
                    normalized[key] = i
                } else { return .failure(.wrongType(argument: key, expected: "integer")) }
            default:
                normalized[key] = value
            }
            if let allowed = propSchema["enum"] as? [String] {
                let s = JSONField.string(normalized[key])
                if !allowed.contains(s) { return .failure(.wrongType(argument: key, expected: "取值应为 \(allowed.joined(separator: " / "))")) }
            }
        }
        return .success(normalized)
    }

    // MARK: 文本工具调用协议解析

    struct TextToolCall: Equatable {
        var name: String
        var arguments: String
    }

    /// 解析 `<tool name="x">{...}</tool>` 文本标签（兼容单引号与多余空白）。
    static func parseTextToolCalls(_ text: String) -> [TextToolCall] {
        let pattern = "<\\s*tool\\s+name\\s*=\\s*[\"']([A-Za-z_][A-Za-z0-9_-]*)[\"']\\s*>([\\s\\S]*?)\\s*<\\s*/\\s*tool\\s*>"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        var out: [TextToolCall] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard m.numberOfRanges >= 3 else { continue }
            let name = ns.substring(with: m.range(at: 1))
            var args = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            if args.hasPrefix("```") {
                // 去掉模型偶尔包裹的 markdown 代码围栏
                args = args.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            out.append(TextToolCall(name: name, arguments: args))
        }
        return out
    }

    /// 从文本回复中移除所有 tool 标签，得到给用户看的正文。
    static func stripToolTags(_ text: String) -> String {
        let pattern = "<\\s*tool\\s+name\\s*=\\s*[\"'][^\"']+[\"']\\s*>[\\s\\S]*?<\\s*/\\s*tool\\s*>"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let ns = text as NSString
        let out = re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func truncate(_ text: String, limit: Int = maxResultCharacters) -> String {
        if text.count <= limit { return text }
        return String(text.prefix(limit)) + "\n…（结果已截断，共 \(text.count) 字）"
    }
}

// MARK: - 工具执行（Store 侧，只读数据 + 生成提案）

extension Store {
    static let builtinSkillGuides: [String: String] = [
        "card-authoring": """
        角色卡写作指南：
        1) description 写清外貌、身份、性格底色与说话习惯；personality 用 3-6 个短句概括行为模式；scenario 写清当前时间、地点、人物关系与玩家处境。
        2) firstMessage 要交代场景并给玩家留出互动切口；示例对话（exampleDialogues）用 {{user}} 与 {{char}} 标出双方，展示口吻而不是设定复述。
        3) systemPrompt 用于补充硬约束（禁止代替玩家行动、禁止剧透等）；postHistoryInstructions 放历史之后的近期补充指令；depthPrompt 适合放需要靠近生成点的风格提醒。
        4) 大段设定拆到世界书条目，用关键词触发，避免常驻内容挤爆上下文；中文关键词不要勾选整词匹配。
        5) 修改时优先 replace 局部字段，不要无故重写整张卡；改动必须给出理由。
        """,
        "mvu-authoring": """
        MVU 状态变量指南：
        1) 变量树位于 stat_data 下，正文更新用 <UpdateVariable><Analysis>分析</Analysis><JSONPatch>[...]</JSONPatch></UpdateVariable>。
        2) op 支持 replace / add / remove；path 以 /stat_data/ 开头；只更新本轮真正发生变化的值。
        3) 初始化变量可写在开场白的 <InitVar> 标签或标题含 [InitVar] 的世界书条目中（JSON 或 YAML）。
        4) 变量名保持稳定，新增字段要用 add 并在世界书更新规则里写明取值范围。
        5) 后台结算模型会读取角色卡里的“变量更新规则”条目；修改变量结构时同步更新这些条目。
        """,
        "regex-authoring": """
        正则规则指南：
        1) 显示美化（scope=display）只改界面显示，不改原文；提示词清理（runOnPrompt）在送模型前改写文本。
        2) 匹配仅针对当前深度范围时设置 minDepth / maxDepth；flags 一般用 g，需要忽略大小写加 i，多行加 m。
        3) 替换文本中的 $1 $2 引用捕获组；复杂条件用分段多条规则，避免一条规则同时做美化与清理。
        4) 新规则先在少数消息上验证，确认不会误伤正文再扩大范围。
        """,
        "preset-authoring": """
        预设提示词指南：
        1) 提示词块按顺序拼接，chatHistory 标记决定“历史前/历史后”的位置；worldInfoBefore/After 控制世界书放置位置。
        2) injectionPosition=1 的块按 injectionDepth 深度插入聊天历史，role 可选 system/user/assistant。
        3) main 块替换默认主系统提示词；角色卡 systemPrompt 非空时会覆盖 main。
        4) 修改提示词块时只改需要调整的块，避免把 marker 改成普通块导致历史切分丢失。
        """,
        "debugging": """
        提示词与扩展调试指南：
        1) 先看 read_diagnostics：检查 estimatedTokens 是否逼近 maxContextTokens、droppedHistory 是否过大、skippedLore 里被跳过的原因。
        2) 世界书不命中：检查关键词是否与最近消息文本一致、是否被概率/深度范围/整词匹配排除。
        3) 变量未结算：检查角色卡是否含 MVU 标签、变量规则条目是否完整、最近回执是否存在。
        4) 正则误伤：检查 runOnPrompt 规则是否改写了正文内容，必要时缩小 depth 范围。
        5) 给出修复时优先提出最小改动的提案，并解释原因，等待用户确认。
        """
    ]

    /// 执行一次工具调用；所有只读工具基于当前会话数据，提案工具只入队不写盘。
    @MainActor
    func executeTool(name: String, argumentsJSON: String, sessionKey: String?, sink: WorkbenchSink = .card) -> ToolExecutionResult {
        guard let spec = ToolRegistry.spec(named: name) else {
            return ToolExecutionResult(ok: false, output: "未知工具：\(name)")
        }
        switch ToolRegistry.validate(rawArguments: argumentsJSON, spec: spec) {
        case .failure(let err):
            return ToolExecutionResult(ok: false, output: "参数校验失败：\(err.localizedDescription)")
        case .success(let args):
            let output = runTool(name: name, args: args, sessionKey: sessionKey, sink: sink)
            return ToolExecutionResult(ok: !output.hasPrefix("__ERROR__"), output: ToolRegistry.truncate(output.replacingOccurrences(of: "__ERROR__", with: "")))
        }
    }

    private func toolSession(_ sessionKey: String?) -> SessionItem? {
        if let sessionKey, let s = sessions.first(where: { $0.key == sessionKey }) { return s }
        return currentSession
    }

    private func runTool(name: String, args: [String: Any], sessionKey: String?, sink: WorkbenchSink) -> String {
        switch name {
        case "read_history":
            guard let session = toolSession(sessionKey) else { return "__ERROR__当前没有会话" }
            let limit = max(1, min(40, JSONField.int(args["limit"], default: 16)))
            let offset = max(0, JSONField.int(args["offset"], default: 0))
            let active = activeHistoryMessages(for: session)
            let end = max(0, active.count - offset)
            let start = max(0, end - limit)
            guard start < end else { return "没有更多历史消息（共 \(active.count) 条有效消息）。" }
            var lines: [String] = ["会话「\(session.displayTitle)」有效消息 \(active.count) 条，以下为第 \(start + 1)-\(end) 条："]
            for (i, m) in active[start..<end].enumerated() {
                let who = m.role == "user" ? "玩家" : "角色"
                let text = MessageTextSanitizer.displayText(m.content).replacingOccurrences(of: "\n", with: " ")
                lines.append("\(start + i + 1). [\(who)] \(String(text.prefix(600)))")
            }
            return lines.joined(separator: "\n")

        case "search_history":
            guard let session = toolSession(sessionKey) else { return "__ERROR__当前没有会话" }
            let query = JSONField.string(args["query"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return "__ERROR__query 不能为空" }
            let limit = max(1, min(12, JSONField.int(args["limit"], default: 6)))
            let active = activeHistoryMessages(for: session)
            var hits: [String] = []
            for (i, m) in active.enumerated() {
                let text = MessageTextSanitizer.displayText(m.content)
                guard let range = text.range(of: query, options: [.caseInsensitive]) else { continue }
                let lo = text.index(range.lowerBound, offsetBy: -60, limitedBy: text.startIndex) ?? text.startIndex
                let hi = text.index(range.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
                let snippet = text[lo..<hi].replacingOccurrences(of: "\n", with: " ")
                let who = m.role == "user" ? "玩家" : "角色"
                hits.append("消息 #\(i + 1)（\(who)）：…\(snippet)…")
                if hits.count >= limit { break }
            }
            return hits.isEmpty ? "未找到包含「\(query)」的历史消息。" : hits.joined(separator: "\n")

        case "get_vars":
            guard let session = toolSession(sessionKey) else { return "__ERROR__当前没有会话" }
            let stat = session.mvuStatData.isEmpty ? "{}" : (BackgroundEngineStat.json(session.mvuStatData))
            var lines = ["【状态变量 stat_data】\n\(stat)"]
            let recent = session.mvuReceipts.suffix(5)
            if recent.isEmpty {
                lines.append("（暂无变量结算回执）")
            } else {
                lines.append("【最近结算回执】")
                for r in recent { lines.append("• \(r.analysis.isEmpty ? "变量更新" : r.analysis)（\(r.changes.count) 项变更）") }
            }
            if !session.memorySummary.isEmpty { lines.append("【剧情摘要】\n\(String(session.memorySummary.prefix(1200)))") }
            return lines.joined(separator: "\n")

        case "read_worldbook":
            guard let session = toolSession(sessionKey) else { return "__ERROR__当前没有会话" }
            let query = JSONField.string(args["query"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let limit = max(1, min(20, JSONField.int(args["limit"], default: 8)))
            let card = characters.first(where: { $0.id == session.characterId })
            let boundIds = session.contextBinding?.worldBookIds ?? []
            var pool: [(source: String, entry: LoreEntry)] = []
            for e in card?.loreEntries ?? [] { pool.append(("角色卡内嵌", e)) }
            for wb in worldBooks where boundIds.contains(wb.id) {
                for e in wb.entries { pool.append(("世界书《\(wb.name)》", e)) }
            }
            if pool.isEmpty { return "当前会话没有绑定世界书，角色卡也没有内嵌世界书条目。" }
            let matched = query.isEmpty ? pool : pool.filter { item in
                item.entry.title.lowercased().contains(query) || item.entry.content.lowercased().contains(query) || item.entry.keys.contains(where: { $0.lowercased().contains(query) })
            }
            let list = Array(matched.prefix(limit))
            guard !list.isEmpty else { return "没有找到包含「\(query)」的世界书条目（共 \(pool.count) 条）。" }
            var lines = ["共 \(pool.count) 条，匹配 \(matched.count) 条，显示前 \(list.count) 条："]
            for (i, item) in list.enumerated() {
                let e = item.entry
                let keys = e.keys.isEmpty ? "常驻" : e.keys.joined(separator: "、")
                let body = e.content.replacingOccurrences(of: "\n", with: " ")
                lines.append("\(i + 1). [\(item.source)]《\(e.title)》 关键词：\(keys)｜启用：\(e.enabled ? "是" : "否")｜id：\(e.id)\n    \(String(body.prefix(700)))")
            }
            return lines.joined(separator: "\n")

        case "read_card":
            guard let session = toolSession(sessionKey), let card = characters.first(where: { $0.id == session.characterId }) else {
                return "__ERROR__当前会话没有关联角色卡"
            }
            let obj: [String: Any] = [
                "id": card.id, "name": card.name, "description": card.description, "personality": card.personality,
                "scenario": card.scenario, "firstMessage": card.firstMessage, "alternateGreetings": card.alternateGreetings,
                "exampleDialogues": card.exampleDialogues, "systemPrompt": card.systemPrompt,
                "postHistoryInstructions": card.postHistoryInstructions, "depthPrompt": card.depthPrompt,
                "tags": card.tags
            ]
            return BackgroundEngineStat.json(obj)

        case "read_preset":
            let pid = JSONField.string(args["presetId"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let preset = presets.first(where: { $0.id == pid }) ?? currentPreset else { return "__ERROR__没有可用预设" }
            var lines = ["预设《\(preset.name)》（id：\(preset.id)），温度 \(preset.temperature)，topP \(preset.topP)，共 \(preset.prompts.count) 个提示词块，作者注：\(preset.authorNote.isEmpty ? "无" : preset.authorNote)"]
            for (i, p) in preset.prompts.enumerated() {
                let kind = p.isMarker ? "marker" : p.role
                let content = p.content.replacingOccurrences(of: "\n", with: " ")
                lines.append("\(i + 1). id=\(p.id) [\(p.name)] identifier=\(p.identifier) role=\(kind) enabled=\(p.enabled ? "是" : "否") 注入位置=\(p.injectionPosition) 深度=\(p.injectionDepth)\n    \(String(content.prefix(300)))")
            }
            return lines.joined(separator: "\n")

        case "read_regex":
            guard !textRules.isEmpty else { return "当前没有正则规则。" }
            return textRules.enumerated().map { (i, r) in
                "\(i + 1). id=\(r.id) [\(r.name)] 启用=\(r.enabled ? "是" : "否") 作用域=\(r.scope) flags=\(r.flags) 送模型前改写=\(r.runOnPrompt ? "是" : "否") 显示美化=\(r.runOnDisplay ? "是" : "否")\n   pattern: \(r.pattern)\n   replacement: \(r.replacement)"
            }.joined(separator: "\n")

        case "read_diagnostics":
            var lines: [String] = []
            if let d = promptDiagnostics {
                let ratio = d.maxContextTokens > 0 ? Int(Double(d.estimatedTokens) / Double(d.maxContextTokens) * 100) : 0
                lines.append("【最近诊断】模型 \(d.model)，预计 \(d.estimatedTokens) / 预算 \(d.maxContextTokens) tokens（\(ratio)%），裁剪历史 \(d.droppedHistory) 条")
                lines.append("分段：")
                for s in d.sections { lines.append("• \(s.name)：\(s.chars) 字 / \(s.tokens) tok，\(s.included ? "已纳入" : "未纳入")\(s.detail.isEmpty ? "" : "（\(s.detail)）")") }
                lines.append("命中世界书：\(d.matchedLore.isEmpty ? "无" : d.matchedLore.joined(separator: "、"))")
                if !d.skippedLore.isEmpty {
                    lines.append("跳过世界书：")
                    for s in d.skippedLore { lines.append("• \(s.title)：\(s.reason)") }
                }
            } else {
                lines.append("【最近诊断】尚未生成提示词诊断，请先刷新提示词诊断或发送一条消息。")
            }
            if !extensionErrors.isEmpty {
                lines.append("【扩展错误】")
                for (k, v) in extensionErrors.sorted(by: { $0.key < $1.key }) { lines.append("• \(k)：\(v)") }
            }
            lines.append("【运行状态】正在生成：\(isGenerating ? "是" : "否")；当前会话模型：\(currentModelForSession)；上下文上限：\(contextLength) tokens")
            return lines.joined(separator: "\n")

        case "load_skill":
            let key = JSONField.string(args["name"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let guide = Store.builtinSkillGuides[key] { return guide }
            if let custom = customSkills.first(where: { $0.name.lowercased() == key || $0.id.lowercased() == key }) { return custom.content }
            let names = Store.builtinSkillGuides.keys.sorted() + customSkills.map(\.name)
            return "未找到指南「\(key)」。可用指南：\(names.joined(separator: "、"))"

        case "write_guide":
            let text = JSONField.string(args["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return "__ERROR__text 不能为空" }
            let turns = max(1, min(10, JSONField.int(args["turns"], default: 1)))
            guard let session = toolSession(sessionKey), !session.isArchived else { return "__ERROR__当前没有进行中会话" }
            let item = GuideItem(text: text, remainingTurns: turns)
            mutateSession(key: session.key) { s in s.guideQueue.append(item) }
            _ = persistSession(key: session.key)
            return "已写入剧情指引队列（\(turns) 轮）：\(text.prefix(120))"

        case "propose_card_patch":
            guard let session = toolSession(sessionKey), let card = characters.first(where: { $0.id == session.characterId }) else {
                return "__ERROR__当前会话没有关联角色卡"
            }
            let field = JSONField.string(args["field"])
            let op = JSONField.string(args["op"], default: "replace").lowercased() == "append" ? "append" : "replace"
            let value = JSONField.string(args["value"])
            let reason = JSONField.string(args["reason"])
            let patch = CardPatchOp(op: op, field: field, value: value)
            let updated = CardTools.applyPatch([patch], to: card)
            let before = cardFieldValue(card, field: field)
            let after = cardFieldValue(updated, field: field)
            guard before != after || op == "append" else { return "该提案不会改变 \(field) 的当前值。" }
            let action = WorkbenchAction(
                kind: .cardPatch,
                title: "角色卡 · \(cardFieldLabel(field))（\(op == "append" ? "追加" : "替换")）",
                targetId: card.id,
                summary: reason.isEmpty ? "修改角色卡字段 \(field)" : reason,
                before: before,
                after: after,
                payload: ["characterId": card.id, "field": field, "op": op, "value": value]
            )
            appendProposal(action, sink: sink)
            return "已生成角色卡修改提案（待用户确认）：\(action.title)"

        case "propose_lore_entry":
            guard let session = toolSession(sessionKey), let card = characters.first(where: { $0.id == session.characterId }) else {
                return "__ERROR__当前会话没有关联角色卡"
            }
            let entryId = JSONField.string(args["entryId"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let title = JSONField.string(args["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let content = JSONField.string(args["content"])
            let keysRaw = JSONField.string(args["keys"])
            let reason = JSONField.string(args["reason"])
            guard !title.isEmpty, !content.isEmpty else { return "__ERROR__title 与 content 不能为空" }
            let existing = entryId.isEmpty ? nil : card.loreEntries.first(where: { $0.id == entryId })
            if !entryId.isEmpty && existing == nil { return "__ERROR__未找到条目 \(entryId)，可留空表示新增" }
            let keys = keysRaw.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" }).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let action = WorkbenchAction(
                kind: .loreEntry,
                title: "角色卡世界书 · \(existing == nil ? "新增条目" : "修改")《\(title)》",
                targetId: card.id,
                summary: reason.isEmpty ? (existing == nil ? "新增世界书条目" : "修改条目《\(existing?.title ?? title)》") : reason,
                before: existing.map { "标题：\($0.title)\n关键词：\($0.keys.joined(separator: "、"))\n\($0.content)" } ?? "（新增条目）",
                after: "标题：\(title)\n关键词：\(keys.isEmpty ? "常驻（无关键词）" : keys.joined(separator: "、"))\n\(content)",
                payload: ["characterId": card.id, "entryId": existing?.id ?? "", "title": title, "content": content, "keys": keys.joined(separator: ",")]
            )
            appendProposal(action, sink: sink)
            return "已生成世界书条目提案（待用户确认）：\(action.title)"

        case "propose_worldbook_entry":
            guard let session = toolSession(sessionKey) else { return "__ERROR__当前没有会话" }
            let requestedId = JSONField.string(args["worldBookId"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let bound = session.contextBinding?.worldBookIds ?? []
            let wb = worldBooks.first(where: { $0.id == requestedId }) ?? worldBooks.first(where: { bound.contains($0.id) }) ?? worldBooks.first
            guard let wb else { return "__ERROR__没有可用世界书" }
            let entryId = JSONField.string(args["entryId"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let title = JSONField.string(args["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let content = JSONField.string(args["content"])
            let keysRaw = JSONField.string(args["keys"])
            let reason = JSONField.string(args["reason"])
            guard !title.isEmpty, !content.isEmpty else { return "__ERROR__title 与 content 不能为空" }
            let existing = entryId.isEmpty ? nil : wb.entries.first(where: { $0.id == entryId })
            if !entryId.isEmpty && existing == nil { return "__ERROR__世界书《\(wb.name)》中未找到条目 \(entryId)" }
            let keys = keysRaw.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" }).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let action = WorkbenchAction(
                kind: .worldBookEntry,
                title: "世界书《\(wb.name)》· \(existing == nil ? "新增条目" : "修改")《\(title)》",
                targetId: wb.id,
                summary: reason.isEmpty ? (existing == nil ? "向《\(wb.name)》新增条目" : "修改《\(wb.name)》的条目《\(existing?.title ?? title)》") : reason,
                before: existing.map { "标题：\($0.title)\n关键词：\($0.keys.joined(separator: "、"))\n\($0.content)" } ?? "（新增条目）",
                after: "标题：\(title)\n关键词：\(keys.isEmpty ? "常驻（无关键词）" : keys.joined(separator: "、"))\n\(content)",
                payload: ["worldBookId": wb.id, "entryId": existing?.id ?? "", "title": title, "content": content, "keys": keys.joined(separator: ",")]
            )
            appendProposal(action, sink: sink)
            return "已生成世界书提案（待用户确认）：\(action.title)"

        case "propose_preset_prompt":
            let pid = JSONField.string(args["presetId"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let preset = presets.first(where: { $0.id == pid }) ?? currentPreset else { return "__ERROR__没有可用预设" }
            let promptId = JSONField.string(args["promptId"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let idx = preset.prompts.firstIndex(where: { $0.id == promptId }) else {
                return "__ERROR__预设《\(preset.name)》中没有 id 为 \(promptId) 的提示词块"
            }
            let item = preset.prompts[idx]
            let newContent = JSONField.string(args["content"])
            let reason = JSONField.string(args["reason"])
            guard newContent != item.content else { return "该提案与提示词块「\(item.name)」当前内容相同，无需修改。" }
            let action = WorkbenchAction(
                kind: .presetPrompt,
                title: "预设《\(preset.name)》· 提示词块「\(item.name)」",
                targetId: preset.id,
                summary: reason.isEmpty ? "修改提示词块内容" : reason,
                before: item.content,
                after: newContent,
                payload: ["presetId": preset.id, "promptId": item.id, "content": newContent]
            )
            appendProposal(action, sink: sink)
            return "已生成预设提示词块提案（待用户确认）：\(action.title)"

        case "propose_regex_rule":
            let ruleId = JSONField.string(args["ruleId"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let name = JSONField.string(args["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let pattern = JSONField.string(args["pattern"])
            let flags = JSONField.string(args["flags"], default: "g")
            let replacement = JSONField.string(args["replacement"])
            var scope = JSONField.string(args["scope"], default: "display").lowercased()
            if !["display", "prompt", "both"].contains(scope) { scope = "display" }
            let reason = JSONField.string(args["reason"])
            guard !pattern.isEmpty else { return "__ERROR__pattern 不能为空" }
            // 校验正则语法
            if (try? NSRegularExpression(pattern: pattern)) == nil {
                return "__ERROR__正则表达式语法无效：\(pattern)"
            }
            let existing = ruleId.isEmpty ? nil : textRules.first(where: { $0.id == ruleId })
            if !ruleId.isEmpty && existing == nil { return "__ERROR__未找到正则规则 \(ruleId)" }
            let beforeDesc: String
            let afterDesc: String
            if let existing {
                beforeDesc = "名称：\(existing.name)\n匹配：/\(existing.pattern)/\(existing.flags)\n替换：\(existing.replacement)\n作用域：\(existing.scope)"
            } else {
                beforeDesc = "（新增规则）"
            }
            afterDesc = "名称：\(existing?.name ?? name)\n匹配：/\(pattern)/\(flags)\n替换：\(replacement)\n作用域：\(scope)"
            let effectiveName = existing?.name ?? name
            guard !effectiveName.isEmpty else { return "__ERROR__name 不能为空" }
            let action = WorkbenchAction(
                kind: .regexRule,
                title: "正则规则 · \(existing == nil ? "新增" : "修改")「\(effectiveName)」",
                targetId: existing?.id ?? "",
                summary: reason.isEmpty ? (existing == nil ? "新增正则规则" : "修改正则规则") : reason,
                before: beforeDesc,
                after: afterDesc,
                payload: [
                    "ruleId": existing?.id ?? "", "name": effectiveName, "pattern": pattern, "flags": flags.isEmpty ? "g" : flags,
                    "replacement": replacement, "scope": scope
                ]
            )
            appendProposal(action, sink: sink)
            return "已生成正则规则提案（待用户确认）：\(action.title)"

        default:
            return "__ERROR__未实现的工具：\(name)"
        }
    }

    private func appendProposal(_ action: WorkbenchAction, sink: WorkbenchSink) {
        switch sink {
        case .card:
            cardWorkbenchProposals.append(action)
        case .debug:
            debugAgentProposals.append(action)
        }
    }

    func cardFieldLabel(_ field: String) -> String {
        switch field {
        case "name": return "名称"
        case "description": return "描述"
        case "personality": return "性格"
        case "scenario": return "场景"
        case "firstMessage": return "开场白"
        case "exampleDialogues": return "示例对话"
        case "systemPrompt": return "系统提示词"
        case "postHistoryInstructions": return "后置指令"
        case "depthPrompt": return "深度提示"
        case "tags": return "标签"
        case "alternateGreetings": return "备选开场白"
        default: return field
        }
    }

    func cardFieldValue(_ card: CharacterCard, field: String) -> String {
        switch field {
        case "name": return card.name
        case "description": return card.description
        case "personality": return card.personality
        case "scenario": return card.scenario
        case "firstMessage": return card.firstMessage
        case "exampleDialogues": return card.exampleDialogues
        case "systemPrompt": return card.systemPrompt
        case "postHistoryInstructions": return card.postHistoryInstructions
        case "depthPrompt": return card.depthPrompt
        case "tags": return card.tags.joined(separator: ", ")
        case "alternateGreetings": return card.alternateGreetings.joined(separator: "\n---\n")
        default: return ""
        }
    }
}

enum BackgroundEngineStat {
    static func json(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }
}