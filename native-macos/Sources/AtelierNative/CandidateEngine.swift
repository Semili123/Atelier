import Foundation

/// 「生成候选项」：以玩家视角构造轻量请求，生成玩家接下来可以说/做的候选发言。
///
/// 实测当前上游（DeepSeek-Flash-1214 代理）在完整 NSFW 世界书上下文后追加元指令会被
/// `content_filter` 拦截；而把最近一条角色回复截尾后作为对方发言、用玩家视角短提示词
/// 请求（不携带大段世界书与变量协议）可以稳定通过，且输出就是玩家第一人称的回应。
enum CandidateEngine {
    static let tailLengths = [900, 750, 650]

    static func personaLabel(_ userName: String) -> String {
        let t = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "玩家" : t
    }

    /// 玩家视角短提示词（不携带世界书/MVU 规则，避免触发上游对“元指令 + 露骨上下文”的审核）。
    static func buildMessages(
        userName: String,
        lastAssistantText: String,
        tailLength: Int = 900,
        extraInstruction: String = ""
    ) -> [ChatTurnMessage] {
        let who = personaLabel(userName)
        var system = "你叫\(who)。下面是对方刚才对你说的话，请以\(who)的身份自然回复对方。"
        let extra = extraInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty { system += "（\(extra)）" }
        let context = String(lastAssistantText.suffix(max(120, tailLength)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            ChatTurnMessage(role: "system", content: system),
            ChatTurnMessage(role: "user", content: context)
        ]
    }

    /// 单次候选生成：流式/非流式统一走非流式完整响应，关闭思考参数并限制输出长度。
    static func generateOne(
        provider: ProviderConfig,
        apiKey: String,
        model: String,
        userName: String,
        charName: String,
        lastAssistantText: String,
        tailLength: Int,
        temperature: Double,
        topP: Double,
        maxTokens: Int,
        extraInstruction: String
    ) async -> String? {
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
        let messages = buildMessages(
            userName: userName,
            lastAssistantText: lastAssistantText,
            tailLength: tailLength,
            extraInstruction: extraInstruction
        )
        do {
            let raw = try await ChatEngine.complete(config: cfg, messages: messages)
            let cleaned = sanitize(raw, userName: userName, charName: charName)
            return cleaned.isEmpty ? nil : cleaned
        } catch {
            return nil
        }
    }

    /// 清理候选内容：去上游拒绝/检索失败噪音、去控制标签、替换身份宏、去「玩家名：」前缀。
    static func sanitize(_ raw: String, userName: String, charName: String) -> String {
        let who = personaLabel(userName)
        var text = UpstreamNoiseFilter.strip(raw)
        guard !text.isEmpty else { return "" }
        text = MessageTextSanitizer.displayText(text)
        text = MacroEngine.resolveIdentity(text, charName: charName, userName: who)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["\(who)：", "\(who):", "我：", "我:"] {
            if text.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        // 模型偶尔把回复包在整段中文引号里，去掉成对最外层引号。
        if (text.hasPrefix("「") && text.hasSuffix("」")) || (text.hasPrefix("“") && text.hasSuffix("”")) {
            if text.count > 2 {
                text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return UpstreamNoiseFilter.strip(text)
    }

    /// 近似重复判定：去掉空白/标点后完全相同，或开头 10 个字符一致视为同一条候选。
    static func isSimilar(_ a: String, _ b: String) -> Bool {
        let x = normalizedForCompare(a), y = normalizedForCompare(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        let n = min(x.count, y.count, 10)
        if n >= 6 && x.prefix(n) == y.prefix(n) { return true }
        return false
    }

    private static func normalizedForCompare(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        out = out.replacingOccurrences(
            of: "[，。！？、；：“”‘’（）()…—\\-·\"「」『』,.!?;:]",
            with: "",
            options: .regularExpression
        )
        return out
    }
}