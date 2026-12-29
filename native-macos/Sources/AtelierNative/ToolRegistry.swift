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
            description: "加载内置操作指南、自定义 Skill 或当前角色卡/预设世界书内嵌的 [skill] Skill。省略 name 列出当前 Agent 可用的 Skill 目录；传入 reference 读取该 Skill 的参考文件（如 references/xxx.md）。",
            parameters: schema(properties: [
                "name": str("Skill 名称：内置指南（card-authoring / mvu-authoring / regex-authoring / preset-authoring / debugging / card-polish / skill-authoring / writing-skill-authoring）、自定义 Skill 名称或世界书 Skill 名称；省略则列出目录"),
                "reference": str("可选：该 Skill 的参考文件相对路径，例如 references/xxx.md")
            ], required: []),
            readOnly: true
        ),
        ToolCallSpec(
            name: "save_skill",
            description: "仅在用户明确要求创建或修改用户 Skill 时使用：把结构化 Skill 保存到「Skill 库」。须先 load_skill 加载 skill-authoring 或 writing-skill-authoring 后才会出现在工具列表中；只能在改卡工作台使用，不能覆盖内置指南或世界书 Skill，修改同名用户 Skill 须传 overwrite=true。",
            parameters: schema(properties: [
                "name": str("Skill 名称（非空，不含换行；建议 kebab-case，如 scene-polish）"),
                "description": str("一句话简介：说明做什么以及何时使用（用于目录自动发现）"),
                "body": str("不含 YAML frontmatter 的完整 Markdown 指令正文"),
                "purpose": ["type": "string", "enum": ["card", "writing", "background"], "description": "用途：卡片制作 / 前台写作 / 后台任务，默认 card"],
                "references": ["type": "array", "description": "可选：参考文件数组 [{path, content}]，path 必须为 references/xxx.md；省略则保留旧文件，传入则整体替换", "items": ["type": "object", "properties": ["path": str("参考文件路径，例如 references/xxx.md"), "content": str("参考文件正文")], "required": ["path", "content"]]],
                "agents": ["type": "array", "description": "可选：分配给哪些 Agent（card 改卡工作台 / foreground 主对话写作 / background 后台与调试）；省略时按用途默认分配", "items": ["type": "string", "enum": ["card", "foreground", "background"]]],
                "modelInvocable": ["type": "boolean", "description": "是否允许模型自动发现/加载，默认 true"],
                "userInvocable": ["type": "boolean", "description": "是否允许用户显式调用，默认 true"],
                "overwrite": ["type": "boolean", "description": "同名用户 Skill 已存在且用户明确要求修改时设为 true，默认 false"]
            ], required: ["name", "description", "body"]),
            readOnly: false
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

    /// 按需出现的工具：只有会话已通过 load_skill 加载了所需 Skill 之一后，工具 schema 才会暴露给模型。
    private static let gatedTools: [String: [String]] = [
        "save_skill": ["skill-authoring", "writing-skill-authoring"]
    ]

    /// 当前已加载 Skill 集合下模型可见的工具列表（保持注册顺序）。
    static func availableTools(loadedSkills: Set<String>) -> [ToolCallSpec] {
        let loaded = Set(loadedSkills.map { $0.lowercased() })
        return allTools.filter { spec in
            guard let need = gatedTools[spec.name] else { return true }
            return need.contains(where: { loaded.contains($0) })
        }
    }

    static func openAITools(loadedSkills: Set<String> = []) -> [[String: Any]] {
        availableTools(loadedSkills: loadedSkills).map { $0.openAIDefinition }
    }

    /// 文本协议提示词（非 OpenAI 协议或原生 function calling 不可用时使用）；随已加载 Skill 动态更新工具清单。
    static func textProtocolInstructions(loadedSkills: Set<String> = []) -> String {
        let lines = availableTools(loadedSkills: loadedSkills).map { spec -> String in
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
        2) op 支持 replace / add / remove / delta；path 以 /stat_data/ 开头；只更新本轮真正发生变化的值。
        3) 初始化变量可写在开场白的 <InitVar> 标签或标题以 [InitVar] 开头的世界书条目中（JSON 或 YAML）。
        4) 世界书条目分流：标题以 [mvu_update] 开头的条目只给后台变量结算读取，不会进入正文提示词；标题以 [mvu_code] 开头的条目是程序变量规则，前后台提示词都不加载（0 Token）；普通正文不要把更新规则写进常驻设定。
        5) 在初始变量的对象里可通过 $meta 声明规则：$meta.classification（如 {"生命":{"llm":false,"code":true}} 程序托管、{"好感":{"deltaOnly":true}} 仅 delta、{"hint":...} 协同管理）、$meta.visibility（masked/trend/tiered/unlisted 玩家可见性遮罩）、$meta.limits（min/max/values/integer/meter/maxStep/clamp 范围校验）。$meta 字段由规则引擎读取，模型补丁不能修改它。
        6) 后台结算模型会读取 [mvu_update] 条目与角色卡/预设/绑定世界书里的“变量更新规则”类条目；修改变量结构时同步更新这些条目。
        """,
        "regex-authoring": """
        正则规则指南：
        1) 三层规则：全局 → 当前预设 → 当前角色卡依次合并生效；预设/角色卡规则只能在每局会话里单独停用或恢复默认，不改写源规则。
        2) 显示美化（placement 显示/提示词投影）只改界面显示，不改原文；提示词清理在送模型前改写文本。按 placement（用户输入/角色输出/推理/世界书/编辑）与 minDepth/maxDepth 过滤。
        3) 替换文本支持 $0 $1 $2 与 $<命名组> 捕获；substituteRegex 控制 RAW/ESCAPED 替换身份；trimStrings 可清理结果首尾文本；runOnEdit 控制编辑时是否运行。
        4) 新规则先在正则面板的「试跑预览」验证挂载点与深度，确认不会误伤正文再扩大范围。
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
        """,
        // 以下三份指南改编自 DSH Tavern 内置 Skill（MIT）：polish-card / create-skill / create-writing-skill，改写为灯下可用流程。
        "card-polish": """
        人物卡精修指南（精修 / 润色 / 审稿 / 去人机味 / 文风检查）：
        定位：像小说编辑审稿。先找笔调贴合的小说范本，再找出最值得改的问题，照范本笔调修改并通过提案交给用户确认。写得好的地方不动，宁缺毋滥。

        一、准备与读取
        1) 先 load_skill("card-polish")，再调用 read_card、read_worldbook 读完整设定（性格、出身、口癖、世界观）后再开始审；用户只点名某部分（如仅精修开场白）就只审那部分。
        2) 用 propose_card_patch / propose_lore_entry 提交整字段替换或追加提案，由用户点击确认后才生效；不要声称已经保存。一次回复最多给 2-3 条强相关提案。
        3) 先查后改；同一处不要改两次。

        二、文风联想（去人机味）
        - 人机腔常见表现：句式整齐、形容空泛、动不动下结论、口号式排比。改前先找笔调最贴近该卡的小说范本（按题材、时代、人物、场面选，网络小说/轻小说/类型小说均可）。
        - 优先用用户指定或对话中提供的样文/文风材料；没有就凭阅读记忆回忆同类笔调，可整段或分场景摘几段；记不清原文时可写「凭记忆的笔调示意」并标明不是原文。动笔前把范本与出处（书名/作者或「凭记忆」）告诉用户；用户不满意就换。
        - 只借节奏、句子长短、用词质感、对白口气、留白与克制；不把范本的情节、人名、地名、原句带进角色卡，卡里也不提这部作品。

        三、按文字类型审
        - 开场白（firstMessage / alternateGreetings）：按下方审稿标准审；检查与设定、世界书是否矛盾；每局都从开场开始，要交代场面并给玩家留行动余地，不替玩家做重要决定、说关键的话。多个开场逐个审，保持各自特色。
        - 示例对话（exampleDialogues）：看口吻是否符合人物设定、几段之间是否重复同一句式和动作、有无套路写法；保留 <START> 分隔与说话人标记。
        - 设定文字（description / personality / scenario / 世界书设定条目正文）：给模型读的资料，不按小说文笔审。只改：前后矛盾（以多数处为准统一；看不出哪个对时不改，在报告里列出让用户定）；同一件事多处重复（保留最完整的一处，其余删掉或一句话带过；世界书条目的全名、别名、俗称与相关说法不算重复）；含糊空泛（能从卡里其他处找到依据就补具体，找不到保持原样、不编造）；语病、错别字、翻译腔长句；人机腔（空泛形容改成具体细节和人话，事实写清楚，不为文采牺牲准确）。设定事实（经历、关系、能力、世界规则、数值）一律不改。

        四、审稿标准（只在有明确语病、歧义、矛盾、不必要重复或节奏问题时才改；修改收益不明确就保留原文）
        1) 具体，不套路：同一句式/动作/比喻在本轮反复出现；叙述里「不是A，是B」「并非A，而是B」「不像在A，更像在B」这类先否定再肯定句式（角色对白里的口语不算）；递增数数式排比；骨骼描写超过一处或用医学名词写身体（表皮、角质、毛细血管、痉挛、心率），把感受写成解剖报告；空泛形容、抽象大词、翻译腔长句、为显高级而绕的句子。
        2) 展示，不解释：叙述替读者下结论（他终于明白了、这意味着、气氛缓和下来、而这一切才刚刚开始）；对白或动作后补一句解释意思（是实话、不是逞强）或写话语余波（话音刚落、这句话落下）；情绪只说出名字，没有通过动作、语言、表情让读者看到。
        3) 节奏：句子长短单调、连续几句同一结构；一个动作被拆成好几拍反复写或小动作堆太多；与剧情情绪无关的环境描写、开头固定先铺环境、结尾固定落在景物或总结；正文最后一段写「在等/等着/等待+某人+做某事」用等待收尾。
        4) 人物：言行、情绪反应、说话腔调不符合人设（性格、出身、年龄、经历、口癖），或对不同的人缺少应有差别；角色知道不该知道的事、说了不符合身份的话。
        5) 剧情衔接：与前文因果不顺（行为没有动机、情绪没有来源）；前后矛盾（时间、地点、伤势、物品、人数）。

        五、不要动的内容
        - <InitVar>、<UpdateVariable>、<mvu-status/>、<StatusPlaceHolderImpl/> 等标签及其中内容，开场里的 HTML 和状态栏标记。
        - {{user}}、{{char}} 等宏，以及 <START> 等格式标记。
        - 规则类内容：systemPrompt、postHistoryInstructions、depthPrompt、标题以 [ 开头的条目（如 [mvu_update]、[InitVar]）以及写给模型的指令、输出格式要求、变量更新规则。
        - 正则、脚本与 MVU 面板。用户明确要求时才可改。

        六、怎么改（通过提案）
        - 局部修改优先、改动尽量小：只改短语、一句或一段，不要重写成另一个故事。
        - 措辞问题改短语或一句，替换要贴合人物与场面，不换成另一个套话；拖沓段落整段删或压缩；整段人机腔可照范本笔调整段重写（发生了什么、交代哪些设定不变）。
        - 可以补动作、细节、对白，但情节走向、人物关系、设定事实不变，改完要与前后文接得上。
        - 一个字段最多改 8 处，整张卡一次最多 30 处；按开场白、示例对话、描述/性格/场景、世界书的顺序处理；没处理完的在报告里说明并问用户是否继续；没有值得改的问题就跳过。

        七、报告
        全部改完后先注明本次用的范本（出处），再按位置列出每处修改并从 1 连续编号：位置（字段名或条目标题）、一句话理由、原文 → 改后（较长只引开头和结尾）；最后附一句：要撤销某几处，告诉编号即可（届时用提案改回原文）。
        """,
        "skill-authoring": """
        Skill 编写指南（为灯下 Skill 库写自定义 Skill / 修改已有 Skill / 从素材导入 Skill）：
        定位：读 Skill 的是另一个模型（改卡工作台、调试 Agent 可通过 load_skill 按名称加载；写作类还会注入主对话）。只写会改变它做法的内容。灯下自定义 Skill 在「右栏 → 工具 → Skill 库」保存：支持名称、简介（给模型选 Skill 时看的摘要）、用途（卡片 / 写作 / 后台）、模型可调用与用户可用开关、references/*.md 参考文件（最多 30 个、每个 ≤100000 字）；也可直接导入带 frontmatter 的 SKILL.md 或含 SKILL.md 的 zip 包。在改卡工作台加载本指南后可使用 save_skill 直接创建或更新用户 Skill（需提供 name / description / body，修改同名用户 Skill 传 overwrite=true；不能覆盖内置指南或世界书 Skill；仅改卡工作台可用，保存后不会自动执行）。若当前环境没有 save_skill，再把名称、简介、用途与完整正文交给用户粘贴或导入，不要声称已经保存。

        写什么：
        - 目标和完成标准：交付什么、什么结果能证明做完了；不写「仔细思考」「记得检查」这类空话。
        - 非显而易见的约束：领域规则、工具限制、易误判处；每条写成「在什么情况下，做什么/不做什么，因为什么」，放在相关步骤旁边。
        - 判断依据而不是固定流程：只有顺序本身影响正确性或安全时才规定步骤。
        - 具体的反例：点名要避免的具体模式，不写「避免 AI 味」这类笼统要求。
        - 授权边界：具体写清需要停下来的动作与理由（如覆盖用户数据、超出任务范围），不写笼统的「拿不准就问」。
        不要写：通用常识、重复说明、要求输出推理过程、对单次失败的全局禁令。

        组织：
        - 名称简短易懂（中文或 kebab-case），能看出具体用途，如「古风对白规范」。
        - 正文开头写明适用场景与不适用场景；与已有 Skill 会抢同一类请求时写清区分条件。
        - 一个方法说得完就只写正文；内容较长用 Markdown 小标题分段。细节支线可拆成 references/xxx.md 参考文件，由模型在需要时用 load_skill(name, reference) 读取（参考文件只有读取时才消耗上下文）。
        - 正文只写主流程与「什么时候该读哪个参考文件」；不要包含 API 密钥、私人对话或无关角色卡正文。

        用途与分配：
        - 卡片：给改卡工作台与调试 Agent 用（设计卡、改卡、体检）。
        - 写作：给主对话与娱乐场景用；启用后会注入主对话（合并预算约 12000 字，超出截断），可在 Skill 库按会话逐项关闭。
        - 后台：只给后台/调试 Agent 用（结算、压缩、诊断），不暴露给主对话和工作台目录。
        - 模型可调用关闭时（disable-model-invocation），模型不能通过 load_skill 加载，只能由用户手动使用。

        世界书内嵌 Skill：
        - 在世界书条目标题写「[skill] 名称」，该条目会成为当前会话可见的写作 Skill；
        - 标题写「[skill-ref:父名称] 参考名」会挂到同名 Skill 的参考文件里，模型可用 load_skill 读取。
        - 支持角色卡、当前预设与会话绑定世界书三类来源；不需要额外保存到 Skill 库。

        从经验提炼：
        - 从本次对话已有证据提取：触发条件、现象、有效的排查方法、已验证的处理与验证结果；未确认的原因和未验证的方案分开写并标明。
        - 先看已有 Skill 能否补充或改版，避免同类问题反复新建；不把一张卡的问题写成所有卡的规则；总结不代替修复当前问题。

        验证与交付：
        检查名称与开头能否把真实适用请求和相似不适用请求区分开；正文提到的灯下工具（read_card / read_worldbook / propose_card_patch / propose_lore_entry / load_skill 等）是否真实存在；实质性改写且用户同意时，用典型请求试跑一遍。报告名称、适用边界与实际做过的验证，没试运行的如实说明。
        """,
        "writing-skill-authoring": """
        场景写作 Skill 编写指南（把写作教学 / 样文提炼为灯下写作 Skill 或世界书 [skill] 条目）：
        定位：成品是一段场景写作提示词。放进「右栏 → 工具 → Skill 库」并选择用途「写作」，或写进世界书条目标题「[skill] 名称」，都会成为本局主对话可用的写作 Skill：主对话提示词只注入 <available_skills> 目录（名称、简介、参考文件路径），模型在生成前通过 skill 工具按需加载正文与参考文件，未加载的 Skill 不会占用正文预算；加载状态按会话保存，可在 Skill 库按会话逐项关闭；旧协议或路由失败时仅在用户明确提到 Skill 名称时兜底加载。模型在工作台/调试 Agent 里也可以用 load_skill 按名称读取它。只整理用户明确引用的教学材料或样文；材料缺适用边界、前后矛盾或影响取舍时，就这些具体点询问用户。

        写法：
        - 名称：直接点出场景触发条件，例如「战斗场面写法」「悬疑对话节奏」「初次见面的对话」。
        - 简介：一句话写清「什么时候用」，它决定模型/用户是否选它。
        - 正文开头：适用场景与不适用场景；容易误触发时写清排除条件。
        - 写作方法：写成可直接执行的描写要求；点名具体要避免的写法（套话、空洞形容、固定句式、重复动作），附必要的正例/反例。
        - 细节样文/词表可放 references/xxx.md 参考文件，正文点明「需要时调用 load_skill 读取 references/xxx.md」；不要把主方法拆散到多个文件。
        - Skill 只管表达方式：人物卡事实、设定、玩家选择与工具权限按原有规则，正文里不要让人物知道不该知道的事、不要替玩家行动或做决定。
        - 自包含，不包含外部链接、私人内容或密钥。

        交付：
        保存时填写名称、简介、用途（写作）与正文，按需附加参考文件；在改卡工作台加载本指南后也可直接用 save_skill 保存（purpose=writing，references 数组，修改同名用户 Skill 传 overwrite=true，保存后不会自动执行）。保存后简短告诉用户名称、适用边界、用途，并说明可在 Skill 库查看/修改/删除、按会话开关，以及主对话 <available_skills> 目录 + skill 工具按需加载与 load_skill 工作台按需读取两种生效方式。
        """,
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
        if sessionKey == "__none__" { return nil }
        if let sessionKey, let s = sessions.first(where: { $0.key == sessionKey }) { return s }
        return currentSession
    }

    /// 工具作用的目标角色卡：改卡工作台优先使用工作台绑定的目标卡（可能不在当前游玩会话中）。
    private func toolTargetCard(sessionKey: String?, sink: WorkbenchSink) -> CharacterCard? {
        if sink == .card, let target = cardWorkbenchTargetCard() { return target }
        guard let session = toolSession(sessionKey) else { return nil }
        return characters.first(where: { $0.id == session.characterId })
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
            guard let session = currentSession else { return "当前没有打开的会话。" }
            let query = JSONField.string(args["query"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return "请提供检索关键词 query。" }
            let limit = max(1, min(20, JSONField.int(args["limit"], default: 8)))
            let hits = MemoryUpgradeEngine.searchLongTermHistory(query: query, messages: session.messages, limit: limit)
            guard !hits.isEmpty else { return "未检索到与「\(query)」相关的历史消息（已检索全部 \(session.messages.count) 条未删除消息，含压缩折叠部分）。" }
            let compactedIds = Set(activeHistoryMessages(for: session).map { $0.id })
            let lines = hits.map { item -> String in
                let m = item.message
                let idx = session.messages.firstIndex(where: { $0.id == m.id }).map { $0 + 1 } ?? 0
                let folded = compactedIds.contains(m.id) ? "已折叠进摘要，原文可追溯" : "近期上下文内"
                let preview = MessageTextSanitizer.displayText(m.content).replacingOccurrences(of: "\n", with: " ").prefix(220)
                return "[\(idx)] \(m.role == "user" ? "玩家" : "角色") · BM25 得分 \(String(format: "%.2f", item.score)) · \(folded) · id=\(m.id)\n  \(preview)"
            }
            return "长局全文检索「\(query)」命中 \(hits.count) 条（含已被上下文压缩折叠的历史原文）：\n" + lines.joined(separator: "\n")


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
            let card = toolTargetCard(sessionKey: sessionKey, sink: sink)
            let boundIds = session.characterId == card?.id ? (session.contextBinding?.worldBookIds ?? []) : []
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
            guard let card = toolTargetCard(sessionKey: sessionKey, sink: sink) else {
                return "__ERROR__当前没有关联角色卡"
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
            let agent = sink == .card ? "card" : "debug"
            return loadSkillResult(
                name: JSONField.string(args["name"]),
                reference: JSONField.string(args["reference"]),
                agent: agent,
                sessionKey: sessionKey
            )

        case "save_skill":
            return saveSkillToolResult(args: args, sink: sink)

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
            guard let card = toolTargetCard(sessionKey: sessionKey, sink: sink) else {
                return "__ERROR__当前没有关联角色卡"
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
            guard let card = toolTargetCard(sessionKey: sessionKey, sink: sink) else {
                return "__ERROR__当前没有关联角色卡"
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
            syncActiveCardWorkbenchConversation(persist: false)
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

extension Store {
    /// save_skill 工具实现：只允许改卡工作台写入用户 Skill 库，不能覆盖内置指南或世界书 Skill。
    @MainActor
    func saveSkillToolResult(args: [String: Any], sink: WorkbenchSink) -> String {
        guard sink == .card else { return "__ERROR__save_skill 只能在改卡工作台创建或修改 Skill" }
        let name = JSONField.string(args["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let description = JSONField.string(args["description"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let body = JSONField.string(args["body"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80, !name.contains("\n"), !name.contains("\r") else { return "__ERROR__Skill 名称不能为空、不能含换行且不超过 80 字" }
        guard !description.isEmpty else { return "__ERROR__description 不能为空" }
        guard !body.isEmpty else { return "__ERROR__body 不能为空" }
        guard body.count <= 100000 else { return "__ERROR__Skill 正文不能超过 100000 字" }
        if Store.builtinSkillGuides[name.lowercased()] != nil {
            return "__ERROR__不能覆盖内置 Skill「\(name)」，请换一个名称"
        }
        let purposeRaw = JSONField.string(args["purpose"], default: "card").lowercased()
        let purpose = ["card", "writing", "background"].contains(purposeRaw) ? purposeRaw : "card"
        let modelInvocable = (args["modelInvocable"] as? Bool) ?? true
        let userInvocable = (args["userInvocable"] as? Bool) ?? true
        let overwrite = (args["overwrite"] as? Bool) ?? false
        var explicitAgents: [String]? = nil
        if let rawAgents = args["agents"] {
            guard let arr = rawAgents as? [Any] else { return "__ERROR__agents 必须是角色数组" }
            var parsedAgents: [String] = []
            for item in arr {
                guard let s = item as? String, CustomSkill.validAgentRoles.contains(s.lowercased()) else {
                    return "__ERROR__agents 只能取 card / foreground / background"
                }
                parsedAgents.append(s.lowercased())
            }
            explicitAgents = CustomSkill.normalizeAgents(parsedAgents)
        }

        var references: [SkillReference]? = nil
        if let rawRefs = args["references"] {
            guard let arr = rawRefs as? [Any] else { return "__ERROR__references 必须是 {path, content} 数组" }
            guard arr.count <= 30 else { return "__ERROR__每个 Skill 最多附带 30 个参考文件" }
            var refs: [SkillReference] = []
            var seen = Set<String>()
            let validChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./-")
            for item in arr {
                guard let dict = item as? [String: Any] else { return "__ERROR__references 的每一项必须是 {path, content} 对象" }
                let rawPath = JSONField.string(dict["path"]).trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\\", with: "/")
                    .replacingOccurrences(of: "^(\\./|/)", with: "", options: .regularExpression)
                let content = JSONField.string(dict["content"])
                let parts = rawPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                guard rawPath.hasPrefix("references/"), rawPath.hasSuffix(".md"), rawPath.count > "references/.md".count,
                      parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.unicodeScalars.allSatisfy({ validChars.contains($0) }) }) else {
                    return "__ERROR__参考文件路径必须形如 references/xxx.md（仅字母、数字、_ . / -）"
                }
                guard content.count <= 100000 else { return "__ERROR__参考文件「\(rawPath)」不能超过 100000 字" }
                guard !seen.contains(rawPath) else { return "__ERROR__references 中存在重复路径：\(rawPath)" }
                seen.insert(rawPath)
                refs.append(SkillReference(path: rawPath, content: content))
            }
            references = refs
        }

        let existingIndex = customSkills.firstIndex(where: { $0.name.lowercased() == name.lowercased() && $0.source != "worldbook" })
        if let idx = existingIndex {
            guard overwrite else {
                return "__ERROR__已有同名用户 Skill「\(customSkills[idx].name)」；如需修改请传 overwrite=true"
            }
            let oldName = customSkills[idx].name
            updateCustomSkill(customSkills[idx].id) { skill in
                skill.name = name
                skill.content = body
                skill.summary = description
                skill.purpose = purpose
                skill.modelInvocable = modelInvocable
                skill.userInvocable = userInvocable
                if let explicitAgents { skill.agents = explicitAgents.isEmpty ? CustomSkill.defaultAgents(for: purpose) : explicitAgents }
                if let references { skill.references = references }
            }
            _ = oldName
            return "Skill 已更新：\(name) · \(body.count) 字；已进入 Skill 库，不会自动执行。"
        }
        let refs = references ?? []
        guard addCustomSkill(name: name, content: body, summary: description, purpose: purpose, references: refs, modelInvocable: modelInvocable, userInvocable: userInvocable, agents: explicitAgents ?? []) else {
            return "__ERROR__保存 Skill 失败：\(statusBanner)"
        }
        return "Skill 已创建：\(name) · \(body.count) 字；已进入 Skill 库，不会自动执行。"
    }
}
