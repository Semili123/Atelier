import Foundation

/// 「增强提示词」：把输入框里的草稿改写得更自然、更有画面感，并且忠实保留玩家原意。
///
/// 与「生成候选项」一样采用轻量短对话（只带玩家草稿，不携带世界书与完整历史），
/// 既能降低上游 `content_filter` 误伤概率，也能避免模型被大段设定带偏。
enum PromptEnhancer {
    static let maxInputLength = 2000

    static func buildMessages(userName: String, characterName: String, draft: String) -> [ChatTurnMessage] {
        let who = CandidateEngine.personaLabel(userName)
        let charRaw = characterName.trimmingCharacters(in: .whitespacesAndNewlines)
        let charName = charRaw.isEmpty ? "对方" : charRaw
        let system = "你是角色扮演对话的输入增强助手。玩家是「\(who)」，正在回复「\(charName)」。请把玩家输入的文字改写得更自然、更具体、更有画面感，让它更准确地表达原意：保持第一人称与原意，可以补充动作、神态、语气与环境细节，但不要新增剧情转折，不要替对方说话或行动，不要输出解释。只输出增强后的正文，使用输入所用的语言，不要加引号或前缀。"
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            ChatTurnMessage(role: "system", content: system),
            ChatTurnMessage(role: "user", content: "玩家想表达的原意：\n\(trimmed)")
        ]
    }

    /// 上游若对较长指令敏感，用更短的纯改写提示再试一次。
    static func fallbackMessages(draft: String) -> [ChatTurnMessage] {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            ChatTurnMessage(role: "system", content: "把下面这句话改写得更有画面感、更自然，保持原意与第一人称；只输出改写后的正文，不要解释。"),
            ChatTurnMessage(role: "user", content: trimmed)
        ]
    }

    static func sanitize(_ raw: String, userName: String, charName: String) -> String {
        var text = CandidateEngine.sanitize(raw, userName: userName, charName: charName)
        guard !text.isEmpty else { return "" }
        // 去掉模型偶尔带上的 Markdown 代码围栏
        if text.hasPrefix("```") {
            var lines = text.components(separatedBy: .newlines)
            if !lines.isEmpty, lines[0].hasPrefix("```") { lines.removeFirst() }
            if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") { lines.removeLast() }
            text = lines.joined(separator: "\n")
            text = CandidateEngine.sanitize(text, userName: userName, charName: charName)
        }
        let labels = ["增强后的提示词：", "增强后的提示词:", "增强后的内容：", "增强后的内容:", "增强后：", "增强后:", "改写后的内容：", "改写后的内容:", "改写后：", "改写后:", "提示词：", "提示词:"]
        for label in labels where text.hasPrefix(label) {
            text = String(text.dropFirst(label.count))
            text = CandidateEngine.sanitize(text, userName: userName, charName: charName)
            break
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func enhance(
        provider: ProviderConfig,
        apiKey: String,
        model: String,
        userName: String,
        characterName: String,
        draft: String,
        temperature: Double,
        topP: Double,
        maxTokens: Int
    ) async -> String? {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let capped = String(trimmed.prefix(maxInputLength))
        let cfg = ChatStreamConfig(
            provider: provider,
            apiKey: apiKey,
            model: model,
            temperature: temperature,
            topP: topP,
            maxTokens: maxTokens,
            stream: false,
            reasoningMode: nil,
            reasoningEffort: nil,
            thinkingBudget: nil
        )
        let attempts: [[ChatTurnMessage]] = [
            buildMessages(userName: userName, characterName: characterName, draft: capped),
            fallbackMessages(draft: capped)
        ]
        for messages in attempts {
            do {
                let raw = try await ChatEngine.complete(config: cfg, messages: messages)
                let cleaned = sanitize(raw, userName: userName, charName: characterName)
                if !cleaned.isEmpty { return cleaned }
            } catch {
                continue
            }
        }
        return nil
    }
}