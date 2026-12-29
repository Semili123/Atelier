import Foundation

// MARK: - 工作台对话消息

struct WorkbenchMessage: Identifiable, Equatable {
    let id: String
    /// user / assistant / tool / note
    var role: String
    var content: String
    var createdAt: String

    init(id: String = "wb-\(UUID().uuidString.lowercased())", role: String, content: String, createdAt: String = isoNowString()) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
    }
}

struct AgentRunResult {
    var finalText: String
    var trace: [String]
    var toolCallCount: Int
    var usedProtocol: String
}

enum AgentLoopError: LocalizedError {
    case noConfig(String)
    case timeout
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noConfig(let m): return m
        case .timeout: return "Agent 运行超时。"
        case .failed(let m): return m
        }
    }
}

// MARK: - Agent 循环（函数调用 + 文本协议回退）

@MainActor
enum AgentLoop {
    static let maxIterations = 4
    static let timeoutSeconds: Double = 90

    private final class TraceBox {
        var lines: [String] = []
    }

    static func run(
        config: ChatStreamConfig,
        systemPrompt: String,
        history: [WorkbenchMessage],
        sessionKey: String?,
        sink: WorkbenchSink,
        store: Store
    ) async throws -> AgentRunResult {
        let box = TraceBox()
        do {
            return try await withThrowingTaskGroup(of: AgentRunResult.self) { group in
                group.addTask { @MainActor in
                    try await runInternal(config: config, systemPrompt: systemPrompt, history: history, sessionKey: sessionKey, sink: sink, store: store, trace: box)
                }
                group.addTask { @MainActor in
                    try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                    throw AgentLoopError.timeout
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw AgentLoopError.timeout }
                return first
            }
        } catch is CancellationError {
            throw CancellationError()
        }
    }

    private static func runInternal(
        config: ChatStreamConfig,
        systemPrompt: String,
        history: [WorkbenchMessage],
        sessionKey: String?,
        sink: WorkbenchSink,
        store: Store,
        trace box: TraceBox
    ) async throws -> AgentRunResult {
        let proto = config.provider.protocolName.lowercased()
        let supportsNativeTools = (proto == "openai" || proto.isEmpty || proto == "deepseek" || proto == "openrouter")
        if supportsNativeTools {
            do {
                return try await runNative(config: config, systemPrompt: systemPrompt, history: history, sessionKey: sessionKey, sink: sink, store: store, trace: box)
            } catch is CancellationError {
                throw CancellationError()
            } catch let err as AgentLoopError {
                if case .timeout = err { throw err }
                box.lines.append("原生 function calling 不可用，回退文本协议：\(err.localizedDescription)")
            } catch {
                box.lines.append("原生 function calling 失败，回退文本协议：\(error.localizedDescription)")
            }
            if Task.isCancelled { throw CancellationError() }
        }
        return try await runText(config: config, systemPrompt: systemPrompt, history: history, sessionKey: sessionKey, sink: sink, store: store, trace: box)
    }

    private static func runNative(
        config: ChatStreamConfig,
        systemPrompt: String,
        history: [WorkbenchMessage],
        sessionKey: String?,
        sink: WorkbenchSink,
        store: Store,
        trace box: TraceBox
    ) async throws -> AgentRunResult {
        var raw: [[String: Any]] = [["role": "system", "content": systemPrompt]]
        for m in history where m.role == "user" || m.role == "assistant" {
            raw.append(["role": m.role, "content": m.content])
        }
        var totalCalls = 0
        var finalText = ""
        var artifacts: [String] = []
        var loadedSkills = Set<String>()

        for iteration in 0..<maxIterations {
            try Task.checkCancellation()
            let reply = try await ChatEngine.completeWithTools(config: config, messages: raw, tools: ToolRegistry.openAITools(loadedSkills: loadedSkills))
            var calls = reply.toolCalls
            var content = reply.content
            if calls.isEmpty {
                let parsed = ToolRegistry.parseTextToolCalls(content)
                if !parsed.isEmpty {
                    calls = parsed.enumerated().map { idx, item in
                        ToolCallRequest(id: "txt_\(iteration)_\(idx)", name: item.name, arguments: item.arguments)
                    }
                    content = ToolRegistry.stripToolTags(content)
                }
            }
            if calls.isEmpty {
                finalText = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if finalText.isEmpty && iteration == 0 {
                    // 某些推理模型只返回思考字段：没有正文也没有工具调用时视为空响应
                    box.lines.append("模型未返回正文或工具调用")
                }
                break
            }
            let remaining = max(0, ToolRegistry.maxCallsPerRun - totalCalls)
            if remaining == 0 {
                box.lines.append("已达到最多 \(ToolRegistry.maxCallsPerRun) 次工具调用上限")
                finalText = content.trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
            let batch = Array(calls.prefix(remaining))
            var assistantMsg: [String: Any] = ["role": "assistant", "content": content]
            assistantMsg["tool_calls"] = batch.map { call -> [String: Any] in
                ["id": call.id, "type": "function", "function": ["name": call.name, "arguments": call.arguments]]
            }
            raw.append(assistantMsg)
            for call in batch {
                totalCalls += 1
                let res = store.executeTool(name: call.name, argumentsJSON: call.arguments, sessionKey: sessionKey, sink: sink)
                if call.name == "load_skill", res.ok, let argsData = call.arguments.data(using: .utf8),
                   let argsObj = try? JSONSerialization.jsonObject(with: argsData) as? [String: Any] {
                    let loadedName = JSONField.string(argsObj["name"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !loadedName.isEmpty { loadedSkills.insert(loadedName) }
                }
                let line = "\(call.name)：\(res.ok ? "成功" : "失败")｜\(res.output.prefix(160))"
                box.lines.append(line)
                artifacts.append(line)
                raw.append(["role": "tool", "tool_call_id": call.id, "content": res.output])
            }
            if iteration == maxIterations - 1 {
                finalText = content.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if finalText.isEmpty { finalText = "已达到最大推理轮数（\(maxIterations) 轮），本轮仅完成工具调用。" }
        return AgentRunResult(finalText: finalText, trace: artifacts, toolCallCount: totalCalls, usedProtocol: "openai-tools")
    }

    private static func runText(
        config: ChatStreamConfig,
        systemPrompt: String,
        history: [WorkbenchMessage],
        sessionKey: String?,
        sink: WorkbenchSink,
        store: Store,
        trace box: TraceBox
    ) async throws -> AgentRunResult {
        var loadedSkills = Set<String>()
        let system = systemPrompt + "\n\n" + ToolRegistry.textProtocolInstructions(loadedSkills: loadedSkills)
        var turns: [ChatTurnMessage] = [ChatTurnMessage(role: "system", content: system)]
        for m in history where m.role == "user" || m.role == "assistant" {
            turns.append(ChatTurnMessage(role: m.role, content: m.content))
        }
        var totalCalls = 0
        var finalText = ""
        var artifacts: [String] = []

        for iteration in 0..<maxIterations {
            try Task.checkCancellation()
            turns[0] = ChatTurnMessage(role: "system", content: systemPrompt + "\n\n" + ToolRegistry.textProtocolInstructions(loadedSkills: loadedSkills))
            let raw = try await ChatEngine.complete(config: config, messages: turns)
            let parsed = ToolRegistry.parseTextToolCalls(raw)
            let clean = ToolRegistry.stripToolTags(raw)
            if parsed.isEmpty {
                finalText = clean.trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
            let remaining = max(0, ToolRegistry.maxCallsPerRun - totalCalls)
            if remaining == 0 {
                box.lines.append("已达到最多 \(ToolRegistry.maxCallsPerRun) 次工具调用上限")
                finalText = clean
                break
            }
            turns.append(ChatTurnMessage(role: "assistant", content: raw))
            for item in parsed.prefix(remaining) {
                totalCalls += 1
                let res = store.executeTool(name: item.name, argumentsJSON: item.arguments, sessionKey: sessionKey, sink: sink)
                if item.name == "load_skill", res.ok, let argsData = item.arguments.data(using: .utf8),
                   let argsObj = try? JSONSerialization.jsonObject(with: argsData) as? [String: Any] {
                    let loadedName = JSONField.string(argsObj["name"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !loadedName.isEmpty { loadedSkills.insert(loadedName) }
                }
                let line = "\(item.name)：\(res.ok ? "成功" : "失败")｜\(res.output.prefix(160))"
                box.lines.append(line)
                artifacts.append(line)
                turns.append(ChatTurnMessage(role: "user", content: "[工具结果 \(item.name)]\n\(res.output)"))
            }
            if iteration == maxIterations - 1 {
                finalText = clean.isEmpty ? "已达到最大推理轮数（\(maxIterations) 轮），本轮仅完成工具调用。" : clean
            }
        }
        if finalText.isEmpty { finalText = "已达到最大推理轮数（\(maxIterations) 轮），未得到最终回答。" }
        return AgentRunResult(finalText: finalText, trace: artifacts, toolCallCount: totalCalls, usedProtocol: "text-tags")
    }
}