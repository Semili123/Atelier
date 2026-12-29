import Foundation

// MARK: - 前台 Skill 按需加载（dsh-tavern foreground skill 工具对齐）

/// 启动一次主对话生成前，用于按需加载写作 Skill 的上下文。
struct ForegroundSkillScoutContext {
    let character: CharacterCard
    let history: [ChatMessage]
    let extraInstruction: String
    let generationType: String
}

enum ForegroundSkillScout {
    static let toolName = "skill"
    static let maxRounds = 2
    static let maxCallsPerRound = 4

    struct Request: Equatable {
        let name: String
        let reference: String
    }

    /// 前台 `skill` 工具的 OpenAI function calling schema。
    static func toolDefinition() -> [String: Any] {
        [
            "type": "function",
            "function": [
                "name": toolName,
                "description": "按需加载本局启用的写作 Skill 正文，或读取该 Skill 的参考文件（references/xxx.md）。只加载与当前场景明确相关的 Skill；不相关的不要加载。",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "Skill 的准确名称（来自 <available_skills> 目录）"],
                        "reference": ["type": "string", "description": "可选：要读取的参考文件路径，例如 references/xxx.md"]
                    ],
                    "required": ["name"]
                ]
            ]
        ]
    }

    static func systemPrompt(catalog: String) -> String {
        """
        你是主对话写作 Skill 路由器，只负责决定本轮是否需要加载写作 Skill，不写故事正文。
        规则：
        - 只能调用 skill 工具加载与当前玩家输入或场景明确相关的 Skill，一次最多加载 3 个。
        - 先调用 skill(name) 加载正文；若正文或目录提示需要具体参考文件，再调用 skill(name, reference="references/xxx.md")。
        - 没有明确相关的 Skill 时不要调用工具，直接回复 NONE。
        \(catalog)
        """
    }

    static func userPrompt(history: [ChatMessage], extraInstruction: String) -> String {
        var lines: [String] = ["【最近的对话】"]
        let usable = history.filter { !$0.excludeFromContext && ($0.role == "user" || $0.role == "assistant") }.suffix(4)
        for msg in usable {
            let role = msg.role == "user" ? "玩家" : "角色"
            let text = msg.content.replacingOccurrences(of: "\n", with: " ")
            lines.append("\(role)：\(String(text.prefix(800)))")
        }
        let extra = extraInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            lines.append("【附加指令】\n\(String(extra.prefix(600)))")
        }
        lines.append("请判断是否需要调用 skill 工具加载写作 Skill；不需要则回复 NONE。")
        return lines.joined(separator: "\n")
    }

    /// 合并原生 function calling 与文本协议标签，统一抽出 skill 请求。
    static func parseCalls(content: String, toolCalls: [ToolCallRequest]) -> [Request] {
        var rawArgs: [String] = []
        for call in toolCalls where call.name == toolName { rawArgs.append(call.arguments) }
        for item in ToolRegistry.parseTextToolCalls(content) where item.name == toolName { rawArgs.append(item.arguments) }
        var out: [Request] = []
        var seen = Set<String>()
        for raw in rawArgs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let name = JSONField.string(obj["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let ref = JSONField.string(obj["reference"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let path = JSONField.string(obj["path"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let finalRef = ref.isEmpty ? path : ref
            guard !name.isEmpty || !finalRef.isEmpty else { continue }
            let key = name.lowercased() + "\u{1F}" + finalRef
            guard seen.insert(key).inserted else { continue }
            out.append(Request(name: name, reference: finalRef))
        }
        return out
    }
}

extension Store {
    /// 生成前的前台 Skill 路由：只对 OpenAI 兼容接口执行非流式 function calling，最多两轮。
    /// 返回是否新增了已加载 Skill；网络/协议错误时静默返回 false，由保守兜底接管。
    @discardableResult
    func scoutForegroundSkills(
        sessionKey: String,
        context: ForegroundSkillScoutContext,
        provider: ProviderConfig,
        model: String,
        apiKey: String
    ) async -> Bool {
        let proto = provider.protocolName.lowercased()
        guard proto.isEmpty || proto == "openai" else { return false }
        guard let session = sessions.first(where: { $0.key == sessionKey }), !session.isArchived else { return false }
        let skills = writingSkills(for: session)
        guard !skills.isEmpty else { return false }
        let catalog = foregroundSkillCatalog(for: session)
        guard !catalog.isEmpty else { return false }
        let loadedBefore = session.loadedForegroundSkillIds
        let cfg = ChatStreamConfig(
            provider: provider,
            apiKey: apiKey,
            model: model,
            temperature: 0.0,
            topP: 1.0,
            maxTokens: 400,
            stream: false,
            reasoningMode: nil,
            reasoningEffort: nil,
            thinkingBudget: nil
        )
        var raw: [[String: Any]] = [
            ["role": "system", "content": ForegroundSkillScout.systemPrompt(catalog: catalog)],
            ["role": "user", "content": ForegroundSkillScout.userPrompt(history: context.history, extraInstruction: context.extraInstruction)]
        ]
        for round in 0..<ForegroundSkillScout.maxRounds {
            if Task.isCancelled { break }
            guard let reply = try? await ChatEngine.completeWithTools(config: cfg, messages: raw, tools: [ForegroundSkillScout.toolDefinition()]) else { break }
            let requests = Array(ForegroundSkillScout.parseCalls(content: reply.content, toolCalls: reply.toolCalls).prefix(ForegroundSkillScout.maxCallsPerRound))
            guard !requests.isEmpty else { break }
            var callPayloads: [[String: Any]] = []
            var toolMessages: [[String: Any]] = []
            for (i, req) in requests.enumerated() {
                let callId = "skill_\(round)_\(i)"
                let argsObj: [String: Any] = req.reference.isEmpty ? ["name": req.name] : ["name": req.name, "reference": req.reference]
                let argsJSON = (try? JSONSerialization.data(withJSONObject: argsObj)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                callPayloads.append([
                    "id": callId,
                    "type": "function",
                    "function": ["name": ForegroundSkillScout.toolName, "arguments": argsJSON]
                ])
                let result = foregroundSkillScoutLoad(sessionKey: sessionKey, name: req.name, reference: req.reference)
                toolMessages.append(["role": "tool", "tool_call_id": callId, "content": result.content])
            }
            raw.append(["role": "assistant", "content": reply.content, "tool_calls": callPayloads])
            raw.append(contentsOf: toolMessages)
        }
        let loadedAfter = sessions.first(where: { $0.key == sessionKey })?.loadedForegroundSkillIds ?? []
        return Set(loadedAfter) != Set(loadedBefore)
    }
}