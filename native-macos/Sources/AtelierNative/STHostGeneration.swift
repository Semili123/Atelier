import Foundation

/// P1-11：酒馆扩展 generateRaw / generateQuietPrompt 的真实模型调用（复用当前通道/模型/API Key，非流式）。
private final class STSyncResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _text: String?
    private var _error: String?
    func set(text: String?, error: String?) {
        lock.lock(); _text = text; _error = error; lock.unlock()
    }
    var text: String? { lock.lock(); defer { lock.unlock() }; return _text }
    var error: String? { lock.lock(); defer { lock.unlock() }; return _error }
}

extension Store {
    private func stQuietSystemPrompt() -> String {
        var parts: [String] = []
        if let p = currentPreset?.systemPrompt, !p.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(resolveSTMacros(p))
        }
        if let c = currentCharacter {
            var card: [String] = []
            if !c.description.isEmpty { card.append(c.description) }
            if !c.personality.isEmpty { card.append("性格：\(c.personality)") }
            if !c.scenario.isEmpty { card.append("场景：\(c.scenario)") }
            if !c.systemPrompt.isEmpty { card.append(c.systemPrompt) }
            if !card.isEmpty { parts.append(card.joined(separator: "\n")) }
        }
        return parts.joined(separator: "\n\n")
    }

    func stGenerateSync(_ args: [String: Any]) -> String {
        guard let (provider, model, key) = validateProviderAndKey() else {
            return stErrorPayload(statusBanner ?? "没有可用的模型通道")
        }
        var messages: [ChatTurnMessage] = []
        if let rawMsgs = args["messages"] as? [[String: Any]] {
            for m in rawMsgs {
                let role = (m["role"] as? String ?? "user").lowercased()
                let content = m["content"] as? String ?? ""
                if !content.isEmpty { messages.append(ChatTurnMessage(role: role == "assistant" ? "assistant" : (role == "system" ? "system" : "user"), content: content)) }
            }
        } else {
            let sysArg = (args["systemPrompt"] as? String ?? args["system"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let sys = sysArg.isEmpty ? stQuietSystemPrompt() : resolveSTMacros(sysArg)
            if !sys.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.append(ChatTurnMessage(role: "system", content: sys))
            }
            let prompt = (args["prompt"] as? String ?? args["quietPrompt"] as? String ?? args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !prompt.isEmpty {
                messages.append(ChatTurnMessage(role: "user", content: resolveSTMacros(prompt)))
            } else if let last = currentSession?.messages.last(where: { $0.role == "user" && !$0.excludeFromContext }) {
                messages.append(ChatTurnMessage(role: "user", content: MessageTextSanitizer.displayText(last.content)))
            }
        }
        guard !messages.isEmpty else { return stErrorPayload("generateRaw 需要 prompt 或 messages") }
        let maxTokens = (args["maxTokens"] as? NSNumber)?.intValue ?? (args["responseLength"] as? NSNumber)?.intValue
        let cfg = ChatStreamConfig(
            provider: provider, apiKey: key, model: model,
            temperature: 0.7, topP: 0.95, maxTokens: maxTokens,
            stream: false, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil,
            thinkingDisabled: true
        )
        let box = STSyncResultBox()
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let out = try await ChatEngine.complete(config: cfg, messages: messages)
                box.set(text: out, error: nil)
            } catch {
                box.set(text: nil, error: error.localizedDescription)
            }
            sem.signal()
        }
        if sem.wait(timeout: .now() + 60) == .timedOut {
            return stErrorPayload("生成超时（60 秒）")
        }
        if let err = box.error { return stErrorPayload("生成失败：\(err)") }
        return stJSONString(["ok": true, "text": box.text ?? ""])
    }
}
