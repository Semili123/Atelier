#if ATELIER_SELF_TEST
import Foundation

// MARK: - 0.8.39 强烈项（A1–A8）自检：全部使用纯函数与隔离临时 Store，不触碰真实用户数据

@MainActor
enum FeatureSelfTests {
    static func run(check: (Bool, String) -> Void) {
        testA7ProviderAdapters(check)
        testA1ScriptMode(check)
        testA2StoryCompass(check)
        testA3PreSendGate(check)
        testA4ProseRefine(check)
        testA5StructuredCandidates(check)
        testA6MemoryUpgrade(check)
        testA8CardFoundry(check)
        testPersistenceAndRollback(check)
        testUIRevision(check)
    }

    // MARK: A7 直连协议适配

    private static func testA7ProviderAdapters(_ check: (Bool, String) -> Void) {
        check(ProviderAdapters.allProtocolIds.count == 8
              && ["deepseek", "openrouter", "azure", "gemini", "vertex"].allSatisfy { ProviderAdapters.allProtocolIds.contains($0) },
              "A7 协议列表含 8 种直连协议（新增 deepseek/openrouter/azure/gemini/vertex）")

        let azureURL = (try? ProviderAdapters.openAIChatURL(base: "https://demo.openai.azure.com", proto: "azure", model: "gpt-4o"))?.absoluteString ?? ""
        check(azureURL.contains("/openai/deployments/gpt-4o/chat/completions") && azureURL.contains("api-version=2024-10-21"),
              "A7 Azure OpenAI：自动生成 deployments/<model>/chat/completions 与 api-version 参数")
        let azureURL2 = (try? ProviderAdapters.openAIChatURL(base: "https://demo.openai.azure.com/openai/deployments/gpt-4o/chat/completions?api-version=2025-01-01", proto: "azure", model: "gpt-4o"))?.absoluteString ?? ""
        check(azureURL2.contains("/openai/deployments/gpt-4o/chat/completions") && !azureURL2.contains("deployments/gpt-4o/chat/completions/openai") && azureURL2.contains("api-version=2025-01-01"),
              "A7 Azure OpenAI：已填完整端点时不重复拼接路径并保留自定义 api-version")

        let openRouterURL = (try? ProviderAdapters.openAIChatURL(base: "https://openrouter.ai/api/v1/", proto: "openrouter", model: "x"))?.absoluteString ?? ""
        check(openRouterURL == "https://openrouter.ai/api/v1/chat/completions", "A7 OpenRouter：归一化末尾斜杠后拼接 /chat/completions，无重复路径")

        let azureProvider = ProviderConfig(id: "p-azure", name: "Azure", protocolName: "azure", baseURL: "https://demo.openai.azure.com", models: ["gpt-4o"])
        let azureCfg = ChatStreamConfig(provider: azureProvider, apiKey: "az-key", model: "gpt-4o", temperature: 0.7, topP: 0.9, maxTokens: 123, stream: false, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil)
        var azureReq = URLRequest(url: URL(string: "https://demo.openai.azure.com/test")!)
        ProviderAdapters.applyOpenAIHeaders(to: &azureReq, config: azureCfg, acceptSSE: false)
        let azureBody = ProviderAdapters.buildOpenAICompatibleBody(config: azureCfg, messages: [ChatTurnMessage(role: "user", content: "hi")])
        check(azureReq.value(forHTTPHeaderField: "api-key") == "az-key" && azureReq.value(forHTTPHeaderField: "Authorization") == nil
              && azureBody["model"] == nil && (azureBody["max_tokens"] as? NSNumber)?.intValue == 123,
              "A7 Azure 请求：使用 api-key 头（无 Bearer），请求体去掉 model 并改用 max_tokens")

        let orProvider = ProviderConfig(id: "p-or", name: "OpenRouter", protocolName: "openrouter", baseURL: "https://openrouter.ai/api/v1", models: ["m"])
        let orCfg = ChatStreamConfig(provider: orProvider, apiKey: "or-key", model: "m", temperature: 0.7, topP: 0.9, maxTokens: 256, stream: true, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil)
        var orReq = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
        ProviderAdapters.applyOpenAIHeaders(to: &orReq, config: orCfg, acceptSSE: true)
        check(orReq.value(forHTTPHeaderField: "HTTP-Referer") == "https://atelier.local"
              && orReq.value(forHTTPHeaderField: "X-Title") == "Atelier"
              && orReq.value(forHTTPHeaderField: "Authorization") == "Bearer or-key",
              "A7 OpenRouter 请求：附带归属头 HTTP-Referer / X-Title 并使用 Bearer 鉴权")

        let gemStreamURL = (try? ProviderAdapters.geminiEndpointURL(base: "https://generativelanguage.googleapis.com/v1beta", proto: "gemini", model: "gemini-2.5-pro", stream: true))?.absoluteString ?? ""
        let gemSyncURL = (try? ProviderAdapters.geminiEndpointURL(base: "https://generativelanguage.googleapis.com/v1beta", proto: "gemini", model: "models/gemini-2.5-flash", stream: false))?.absoluteString ?? ""
        let gemFullURL = (try? ProviderAdapters.geminiEndpointURL(base: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-pro:generateContent", proto: "gemini", model: "gemini-2.5-pro", stream: false))?.absoluteString ?? ""
        check(gemStreamURL.contains("models/gemini-2.5-pro:streamGenerateContent") && gemStreamURL.contains("alt=sse")
              && gemSyncURL.hasSuffix("models/gemini-2.5-flash:generateContent")
              && gemFullURL.hasSuffix("models/gemini-2.5-pro:generateContent"),
              "A7 Gemini：流式 :streamGenerateContent?alt=sse / 非流式 :generateContent，兼容 models/ 前缀与完整端点不重复拼接")

        var gemReq = URLRequest(url: URL(string: "https://example.com")!)
        ProviderAdapters.applyGeminiHeaders(to: &gemReq, apiKey: "AIza-test", acceptSSE: false)
        var gemOAuthReq = URLRequest(url: URL(string: "https://example.com")!)
        ProviderAdapters.applyGeminiHeaders(to: &gemOAuthReq, apiKey: "ya29.token", acceptSSE: false)
        check(gemReq.value(forHTTPHeaderField: "x-goog-api-key") == "AIza-test" && gemReq.value(forHTTPHeaderField: "Authorization") == nil
              && gemOAuthReq.value(forHTTPHeaderField: "Authorization") == "Bearer ya29.token",
              "A7 Gemini 请求头：API Key 走 x-goog-api-key，ya29. OAuth 令牌走 Bearer")

        let gemProvider = ProviderConfig(id: "p-gem", name: "Gemini", protocolName: "gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta", models: ["gemini-2.5-pro"])
        let gemCfg = ChatStreamConfig(provider: gemProvider, apiKey: "AIza-test", model: "gemini-2.5-pro", temperature: 0.6, topP: 0.95, maxTokens: 512, stream: true, reasoningMode: "gemini", reasoningEffort: "high", thinkingBudget: 2048)
        let gemBody = ProviderAdapters.buildGeminiBody(config: gemCfg, messages: [
            ChatTurnMessage(role: "system", content: "SYS-RULE"),
            ChatTurnMessage(role: "user", content: "u1"),
            ChatTurnMessage(role: "user", content: "u2"),
            ChatTurnMessage(role: "assistant", content: "a1")
        ])
        let contents = gemBody["contents"] as? [[String: Any]] ?? []
        let roles = contents.compactMap { $0["role"] as? String }
        let firstParts = (contents.first?["parts"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        let sysInstr = ((gemBody["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        let genCfg = gemBody["generationConfig"] as? [String: Any] ?? [:]
        let thinking = genCfg["thinkingConfig"] as? [String: Any]
        check(roles == ["user", "model"] && firstParts.contains("u1") && firstParts.contains("u2") && sysInstr == "SYS-RULE"
              && (genCfg["maxOutputTokens"] as? NSNumber)?.intValue == 512
              && (thinking?["thinkingBudget"] as? NSNumber)?.intValue == 2048,
              "A7 Gemini 请求体：system 独立 systemInstruction、连续同角色合并、assistant→model、maxOutputTokens 与 thinkingConfig")

        let lineOK = "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"你好\"}]}}]}"
        let lineThought = "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"内心推理\",\"thought\":true},{\"text\":\"正式回复\"}]}}]}"
        let lineSafety = "data: {\"candidates\":[{\"finishReason\":\"SAFETY\",\"content\":{\"parts\":[]}}]}"
        let lineBlocked = "data: {\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}"
        var deltaText = ""
        if case .delta(let t) = ProviderAdapters.parseGeminiLine(lineOK) { deltaText = t }
        var thoughtText = ""
        if case .delta(let t) = ProviderAdapters.parseGeminiLine(lineThought) { thoughtText = t }
        let onlyThoughtLine = "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"只思考\",\"thought\":true}]}}]}"
        var reasoningOnly = ""
        if case .reasoning(let t) = ProviderAdapters.parseGeminiLine(onlyThoughtLine) { reasoningOnly = t }
        var safetyErr = false
        if case .error = ProviderAdapters.parseGeminiLine(lineSafety) { safetyErr = true }
        var blockedErr = false
        if case .error = ProviderAdapters.parseGeminiLine(lineBlocked) { blockedErr = true }
        let doneOK: Bool = {
            if case .done = ProviderAdapters.parseGeminiLine("data: [DONE]") { return true }
            return false
        }()
        check(deltaText == "你好" && thoughtText == "正式回复" && reasoningOnly == "只思考" && safetyErr && blockedErr && doneOK,
              "A7 Gemini SSE 解析：正常增量 / 正文与 thought 分开返回 / SAFETY 与 promptFeedback 拦截报错 / [DONE] 结束")

        let modelsJSON = "{\"models\":[{\"name\":\"models/gemini-2.5-pro\",\"supportedGenerationMethods\":[\"generateContent\",\"countTokens\"]},{\"name\":\"models/text-embedding-004\",\"supportedGenerationMethods\":[\"embedContent\"]},{\"name\":\"models/imagen-3\",\"supportedGenerationMethods\":[\"generateContent\"]},{\"name\":\"models/gemini-2.5-flash\",\"supportedGenerationMethods\":[\"generateContent\"]}]}"
        let modelList = ProviderAdapters.parseGeminiModelsResponse(Data(modelsJSON.utf8))
        check(modelList == ["gemini-2.5-pro", "gemini-2.5-flash"],
              "A7 Gemini 模型列表：过滤 embedding / imagen 等非对话模型并去掉 models/ 前缀")
    }

    // MARK: A1 剧本模式

    private static func testA1ScriptMode(_ check: (Bool, String) -> Void) {
        let ch1 = "第一章 初遇\n" + String(repeating: "雪夜里灯火昏黄的酒馆里坐着一位白发旅人，他讲述着远方的传说。", count: 5)
        let ch2 = "第二章 分别\n" + String(repeating: "清晨的码头起雾，远处传来钟声，两人在渡口告别并许下重逢的约定。", count: 5)
        let ch3 = "第三章 重逢\n" + String(repeating: "多年以后城门下再次相见，旧日信物仍在，往事如潮水般涌来。", count: 5)
        let chapterBook = ScriptEngine.sliceScript(name: "测试剧本", rawText: [ch1, ch2, ch3].joined(separator: "\n\n"), mode: "auto", targetChars: 1400)
        check(chapterBook != nil && chapterBook!.sliceMode == "chapter" && chapterBook!.beats.count == 3
              && chapterBook!.beats[0].title.contains("第一章") && chapterBook!.beats.allSatisfy { !$0.keywords.isEmpty && !$0.summary.isEmpty },
              "A1 剧本切片：≥2 个章节标题自动按章切片，保留章节标题并提取每拍关键词与摘要")

        let plainPara = "雨还在下，街道上没有人，只有远处的灯在风里摇晃。"
        let plainText = (0..<16).map { _ in plainPara }.joined(separator: "\n")
        let sizeBook = ScriptEngine.sliceScript(name: "无章节长文", rawText: plainText, mode: "size", targetChars: 120)
        check(sizeBook != nil && sizeBook!.sliceMode == "size" && sizeBook!.beats.count >= 2,
              "A1 无章节长文：按目标字数切为多拍（size 模式）")

        let shortBook = ScriptEngine.sliceScript(name: "过短", rawText: "太短了，不足八十个字符。", mode: "auto")
        check(shortBook == nil, "A1 少于 80 字的文本不会生成剧本，避免碎片")

        let beatA = ScriptBeat(id: "b1", index: 0, title: "初遇", content: "酒馆里灯光昏黄，白发旅人坐在角落。", summary: "初遇旅人", keywords: ["酒馆", "白发", "旅人"], keyEvent: "初遇旅人")
        let beatB = ScriptBeat(id: "b2", index: 1, title: "渡口", content: "清晨码头起雾，钟声里渡船离岸。", summary: "码头告别", keywords: ["码头", "钟声", "渡船"], keyEvent: "码头告别")
        let beatC = ScriptBeat(id: "b3", index: 2, title: "重逢", content: "城门下重逢，旧信物仍在；绝密结局是城主幕后黑手 XYZSECRET。", summary: "城门重逢", keywords: ["城门", "信物"], keyEvent: "城门重逢")
        let book = ScriptBook(id: "script-test", name: "测试剧本", sourceName: "", createdAt: isoNowString(), updatedAt: isoNowString(), sliceMode: "chapter", totalChars: 120, beats: [beatA, beatB, beatC], keyEvents: [])

        let onTrack = ScriptEngine.detectDeviation(replyText: "他在酒馆里向白发旅人问起远方的传说。", book: book, beatIndex: 0)
        let mild = ScriptEngine.detectDeviation(replyText: "码头边钟声响起，渡船缓缓靠岸。", book: book, beatIndex: 0)
        let offTrack = ScriptEngine.detectDeviation(replyText: "xyz qwerty 123456", book: book, beatIndex: 0)
        check(onTrack.status == "onTrack" && mild.status == "mild" && offTrack.status == "offTrack" && mild.advanceSuggested,
              "A1 偏离度三态：贴合/轻微偏离（且建议推进下一拍）/明显偏离")

        let state = ScriptSessionState(scriptId: book.id, scriptTitle: book.name, currentBeatIndex: 0, strictMode: false, antiSpoiler: true)
        let inj = ScriptEngine.promptInjection(for: book, state: state, charName: "旅人", userName: "你")
        let injText = inj?.content ?? ""
        check(injText.contains("防剧透硬约束") && injText.contains("当前进度：第 1/3 片段")
              && !injText.contains("XYZSECRET") && !injText.contains("城主幕后黑手"),
              "A1 防剧透注入：注入当前片段与硬约束，后续片段只有标题边界、不泄露正文秘密")

        var looseState = state
        looseState.antiSpoiler = false
        let looseInj = ScriptEngine.promptInjection(for: book, state: looseState, charName: "旅人", userName: "你")?.content ?? ""
        check(!looseInj.contains("防剧透硬约束"), "A1 关闭防剧透开关后不再注入防剧透硬约束")

        let candidateNote = ScriptEngine.candidateInstruction(for: book, state: state)
        check(candidateNote.contains("严禁让候选直接剧透"), "A1 剧本候选提示词：要求至少一条推进当前关键事件并禁止剧透")

        let stateDict = state.toDict()
        let stateBack = ScriptSessionState.parse(stateDict)
        check(stateBack == state, "A1 ScriptSessionState 序列化/反序列化往返一致")
    }

    // MARK: A2 剧情罗盘

    private static func testA2StoryCompass(_ check: (Bool, String) -> Void) {
        let hidden = CompassRoute(title: "隐藏反转结局线索", detail: "幕后黑手是管家", horizon: "far", kind: "hidden", keywords: ["玉佩"])
        let open = CompassRoute(title: "寻找玉佩", detail: "把玉佩交给掌柜查明来历", horizon: "near", kind: "open", keywords: ["玉佩", "掌柜"])
        let hiddenState = CompassState(routes: [hidden])
        let hiddenInj = StoryCompassEngine.promptInjection(for: hiddenState)?.content ?? ""
        check(!hiddenInj.isEmpty && hiddenInj.contains("暗线盲盒")
              && !hiddenInj.contains("隐藏反转结局线索") && !hiddenInj.contains("幕后黑手是管家"),
              "A2 暗线盲盒注入：只给模糊伏笔提示，不泄露暗线标题与详情")

        let openState = CompassState(routes: [open, hidden])
        let openInj = StoryCompassEngine.promptInjection(for: openState)?.content ?? ""
        check(openInj.contains("寻找玉佩") && openInj.contains("把玉佩交给掌柜查明来历") && openInj.contains("近期路线"),
              "A2 明线注入：按近/中/远期分组注入明线标题、进度与详情")

        let badgeOpen = StoryCompassEngine.badge(for: "把玉佩拿给掌柜看看", kind: "action", in: openState)
        let badgeHidden = StoryCompassEngine.badge(for: "悄悄查看玉佩背面的纹路", kind: "action", in: CompassState(routes: [hidden]))
        let badgeScene = StoryCompassEngine.badge(for: "去码头看看", kind: "scene", in: openState)
        let badgeNone = StoryCompassEngine.badge(for: "completely unrelated english text", kind: "action", in: openState)
        check(badgeOpen.badge == "罗盘·近期" && badgeHidden.badge == "暗线伏笔" && !badgeHidden.badge.contains("隐藏反转")
              && badgeScene.badge == "场景切换" && badgeNone.badge.isEmpty,
              "A2 候选角标联动：明线按周期角标 / 暗线只显「暗线伏笔」不泄密 / 无匹配场景给「场景切换」")

        let auditState = CompassState(routes: [CompassRoute(title: "寻找玉佩", detail: "玉佩掌柜", horizon: "near", kind: "open", keywords: ["玉佩", "掌柜"])])
        let auditResult = StoryCompassEngine.localBeatAudit(state: auditState, replyText: "他把玉佩递给了掌柜，掌柜神色大变，似乎认出了这是谁的东西。", playerText: "递出玉佩")
        let firstProgress = auditResult.state.routes.first?.progress ?? 0
        check(firstProgress > 0 && auditResult.state.beatCounter == 1 && auditResult.state.auditLog.count == 1 && auditResult.summary.contains("1 拍核对"),
              "A2 本地节拍核对：关键词命中推进路线进度并记录核对日志")

        let legacyJSON = "{\"routes\":[{\"title\":\"旧线一\",\"detail\":\"旧暗线\",\"done\":false},{\"title\":\"旧线二\",\"detail\":\"已完成线\",\"done\":true},{\"title\":\"旧线三\",\"detail\":\"未揭晓\",\"kind\":\"hidden\"},{\"title\":\"旧线四\",\"detail\":\"已揭晓\",\"kind\":\"hidden\",\"revealed\":true}]}"
        let legacy = StoryCompassEngine.parseLegacyRoutes(from: Data(legacyJSON.utf8))
        check(legacy.count == 4 && legacy[0].horizon == "near" && legacy[1].status == "done" && legacy[2].kind == "hidden" && legacy[3].kind == "open",
              "A2 旧版罗盘 storage.json 导入：转换 horizon/done/暗线揭晓状态")

        let roundTrip = CompassState.parse(openState.toDict())
        check(roundTrip.routes.count == 2 && roundTrip.routes[1].kind == "hidden", "A2 CompassState 序列化/反序列化往返一致")
    }

    // MARK: A3 发前命运闸门

    private static func testA3PreSendGate(_ check: (Bool, String) -> Void) {
        let disabled = PreSendGateEngine.plan(settings: PreSendGateSettings(enabled: false), turn: 3, fatePoints: 3, tier: "failure")
        check(!disabled.pause && disabled.code == "disabled", "A3 闸门关闭时不暂停")

        let both = PreSendGateSettings(enabled: true, scope: "both", waitSec: 18, rule: "2d6", difficulty: "moderate")
        let pTurn0 = PreSendGateEngine.plan(settings: both, turn: 0, fatePoints: 3, tier: "failure")
        let pSuccess = PreSendGateEngine.plan(settings: both, turn: 2, fatePoints: 3, tier: "success")
        let pFailure = PreSendGateEngine.plan(settings: both, turn: 2, fatePoints: 3, tier: "failure")
        let pFumble = PreSendGateEngine.plan(settings: both, turn: 2, fatePoints: 3, tier: "fumble")
        check(!pTurn0.pause && pTurn0.code == "turn_zero" && !pSuccess.pause && pSuccess.code == "tier_not_in_scope"
              && pFailure.pause && pFailure.code == "paused" && pFumble.pause
              && pFailure.modes.contains("fate") && pFailure.modes.contains("push") && pFailure.acceptAction == "accept" && pFailure.waitMs == 18000,
              "A3 闸门判定（both）：首轮不触发、成功档不触发、失败与大失败暂停并给命运/推进/接受与 18s 计时")

        let pRegen = PreSendGateEngine.plan(settings: both, turn: 2, fatePoints: 3, tier: "fumble", isRegen: true)
        let pRerolled = PreSendGateEngine.plan(settings: both, turn: 2, fatePoints: 3, tier: "fumble", alreadyRerolled: true)
        let pCancelled = PreSendGateEngine.plan(settings: both, turn: 2, fatePoints: 3, tier: "fumble", cancelled: true)
        check(!pRegen.pause && pRegen.code == "is_regen" && !pRerolled.pause && pRerolled.code == "already_rerolled" && !pCancelled.pause && pCancelled.code == "cancelled",
              "A3 闸门判定：重生成 / 已重投 / 已取消均不重复暂停")

        let fumbleOnly = PreSendGateSettings(enabled: true, scope: "fumble", waitSec: 100)
        let pFOnlyFailure = PreSendGateEngine.plan(settings: fumbleOnly, turn: 2, fatePoints: 3, tier: "failure")
        let pFOnlyFumble = PreSendGateEngine.plan(settings: fumbleOnly, turn: 2, fatePoints: 3, tier: "fumble")
        let parsedSettings = PreSendGateSettings.parse(fumbleOnly.toDict())
        check(!pFOnlyFailure.pause && pFOnlyFumble.pause && pFOnlyFumble.waitMs == 24000 && parsedSettings.waitSec == 24 && parsedSettings.scope == "fumble",
              "A3 仅大失败范围与等待秒数 5...24 归一化，设置往返一致")

        let rNoFate = PreSendGateEngine.resolveAction(raw: "fate", fatePoints: 0, modes: ["fate", "push"])
        let rFate = PreSendGateEngine.resolveAction(raw: "fate", fatePoints: 2, modes: ["fate", "push"])
        let rPush = PreSendGateEngine.resolveAction(raw: "push", fatePoints: 0, modes: ["fate", "push"])
        let rInvalid = PreSendGateEngine.resolveAction(raw: "dance", fatePoints: 2, modes: ["fate", "push"])
        let rTimeout = PreSendGateEngine.resolveAction(raw: "timeout", fatePoints: 2, modes: ["fate", "push"])
        check(rNoFate.action == "accept" && !rNoFate.ok && rNoFate.code == "insufficient_fate_points"
              && rFate.action == "fate" && rFate.ok
              && rPush.action == "push" && rPush.ok
              && rInvalid.action == "accept" && !rInvalid.ok && rInvalid.code == "invalid_action_fallback_accept"
              && rTimeout.action == "accept" && rTimeout.code == "timeout_accept",
              "A3 闸门裁决：命运点不足或非法动作回落接受，超时按接受处理且不消耗命运点")

        let mods = [PreSendGateEngine.rerollModifier(for: "fate").modifier, PreSendGateEngine.rerollModifier(for: "push").modifier, PreSendGateEngine.rerollModifier(for: "accept").modifier]
        check(mods == [2, -1, 0], "A3 重投修正：命运 +2 / 强行推进 -1 / 接受 0")

        let original = FateDiceEngine.rollCheck(rule: "2d6", difficulty: "moderate", checkName: "潜行", draw: { _ in 2 })
        let rerolled = FateDiceEngine.rollCheck(rule: "2d6", difficulty: "moderate", checkName: "潜行", modifier: 2, draw: { _ in 6 })
        let fateText = PreSendGateEngine.narrativeInstruction(check: rerolled, original: original, action: "fate", timedOut: false)
        let timeoutText = PreSendGateEngine.narrativeInstruction(check: original, original: original, action: "accept", timedOut: true)
        check(fateText.contains("发前命运闸门裁定") && fateText.contains("命运点") && fateText.contains("叙事阻尼联动") && fateText.contains(rerolled.tierLabel)
              && timeoutText.contains("超时自动接受") && timeoutText.contains("不得改判"),
              "A3 权威叙事指令：写明原结果与新档位、五档兑现与叙事阻尼联动，超时接受明确不改判")

        let inferred = PreSendGateEngine.inferCheck(for: "我想潜行绕过守卫", defaultDifficulty: "moderate")
        let inferredExplicit = PreSendGateEngine.inferCheck(for: "我拔出剑 <Check 力量> 准备劈门", defaultDifficulty: "moderate")
        check(inferred.name == "潜行检定" && inferred.difficulty == "moderate" && inferredExplicit.name == "力量",
              "A3 检定推断：按玩家输入关键词推断检定名与难度，显式 <Check> 标签优先")
    }

    // MARK: A4 精修与带意见重写

    private static func testA4ProseRefine(_ check: (Bool, String) -> Void) {
        let raw = "```json\n{\"patches\":[{\"anchor\":\"月光洒在窗台\",\"replacement\":\"月色铺满窗台\",\"reason\":\"润色\"},{\"anchor\":\"钟声\",\"replacement\":\"钟鸣\",\"reason\":\"重复锚点应跳过\"},{\"anchor\":\"根本不存在的话\",\"replacement\":\"x\",\"reason\":\"未命中应跳过\"}]}\n```"
        let patches = ProseRefineEngine.parsePatches(raw: raw)
        check(patches.count == 3 && patches[0].anchor == "月光洒在窗台" && patches[0].replacement == "月色铺满窗台",
              "A4 补丁解析：兼容 markdown 代码块围栏与 patches 对象数组")

        let original = "月光洒在窗台上，他轻轻叹了口气。远处传来钟声。钟声悠远，久久不散。"
        let result = ProseRefineEngine.applyPatches(to: original, patches: patches)
        let remainingBell = result.output.components(separatedBy: "钟声").count - 1
        check(result.applied.count == 1 && result.output.contains("月色铺满窗台") && !result.output.contains("月光洒在窗台")
              && result.skipped.count == 2 && result.skipped.contains(where: { $0.code == "ambiguous" }) && result.skipped.contains(where: { $0.code == "not_found" })
              && remainingBell == 2,
              "A4 锚点补丁应用：唯一锚点精确替换，重复锚点(ambiguous)与未命中(not_found)跳过且不误改原文")

        let segments = ProseRefineEngine.computeDiff(original: original, refined: result.output)
        let joinsToRefined = segments.filter { $0.kind != "delete" }.map { $0.text }.joined() == result.output
        let joinsToOriginal = segments.filter { $0.kind != "insert" }.map { $0.text }.joined() == original
        check(joinsToRefined && joinsToOriginal && segments.contains(where: { $0.kind == "insert" }) && segments.contains(where: { $0.kind == "delete" }) && segments.contains(where: { $0.kind == "equal" }),
              "A4 前后对比 diff：equal+insert 还原精修结果、equal+delete 还原原文，增删等三类片段齐全")

        let verification = ProseRefineEngine.verify(original: original, refined: result.output, result: result, segments: segments)
        let emptyVerify = ProseRefineEngine.verify(original: original, refined: "   ", result: ProsePatchResult(applied: [], skipped: [], output: "   "), segments: [])
        check(verification.passed && verification.appliedCount == 1 && verification.skippedCount == 2 && verification.preservationRatio > 0.5 && verification.preservationRatio < 1.0
              && !emptyVerify.passed,
              "A4 校验指标：补丁生效且保留率处于合理区间通过校验，空结果被拦截")

        let patchPrompt = ProseRefineEngine.buildPatchPrompt(original: original, opinion: "氛围更压抑").map { $0.content }.joined()
        let rewritePrompt = ProseRefineEngine.buildRewritePrompt(original: original, opinion: "氛围更压抑").map { $0.content }.joined()
        let rewriteExtra = ProseRefineEngine.rewriteExtraInstruction(opinion: "氛围更压抑")
        check(patchPrompt.contains("anchor") && patchPrompt.contains("最小必要精修") && rewritePrompt.contains("重写这段正文")
              && rewriteExtra.contains("带意见重写要求") && rewriteExtra.contains("氛围更压抑"),
              "A4 提示词：锚点补丁要求唯一 anchor 与最小必要精修；带意见重写保留事实与格式标签")
    }

    // MARK: A5 结构化候选项 2.0

    private static func testA5StructuredCandidates(_ check: (Bool, String) -> Void) {
        let compass = CompassState(routes: [CompassRoute(title: "玉佩之谜", detail: "玉佩来历", horizon: "near", kind: "open", keywords: ["玉佩"])])
        let raw = """
        {"candidates":[
          {"kind":"action","title":"递出信物","text":"把旧玉佩递到掌柜面前，观察他的神色变化。"},
          {"kind":"action","title":"递出信物","text":"把旧玉佩递到掌柜面前，观察他的神色变化。"},
          {"kind":"npc","title":"掌柜反应","text":"掌柜看到玉佩后手一抖，茶盏险些落地。"},
          {"kind":"unknownkind","title":"无效类型","text":"这条类型不合法应该被丢弃。"},
          {"kind":"scene","title":"短","text":"太短"}
        ]}
        """
        let parsed = StructuredCandidateEngine.parseItems(raw: raw, compass: compass)
        check(parsed.count == 2 && parsed.allSatisfy { !$0.kind.isEmpty } && parsed[0].text.contains("玉佩") && !parsed[0].badge.isEmpty && !parsed[0].routeId.isEmpty,
              "A5 候选解析：容错 JSON、过滤非法类型与过短文本、相似去重，并自动挂罗盘角标")

        let small = StructuredCandidateEngine.enforceQuota(items: [], mode: "small", compass: CompassState())
        check(small.count == 5 && small.prefix(4).allSatisfy { $0.kind == "action" } && small.last?.kind == "scene",
              "A5 固定模式配额：即使模型返回为空也严格输出 4 条行动 + 1 条场景切换（兜底模板）")

        let custom = [
            StructuredCandidate(kind: "action", title: "唯一行动", text: "把自己的披风递给对方，示意夜里风大注意保暖。"),
            StructuredCandidate(kind: "scene", title: "去码头", text: "【场景切换】天色将亮时前往码头查看早班渡船的情况。")
        ]
        let small2 = StructuredCandidateEngine.enforceQuota(items: custom, mode: "small", compass: CompassState())
        check(small2.count == 5 && small2.first?.text.contains("披风") == true && small2.last?.text.contains("码头") == true && small2.filter { $0.kind == "action" }.count == 4,
              "A5 固定模式配额：保留模型给的有效行动与场景，不足部分由模板补齐到恰好 5 条")

        let rich = StructuredCandidateEngine.enforceQuota(items: [custom[0]], mode: "rich", compass: CompassState())
        let richKinds = Set(rich.map { $0.kind })
        check(rich.count >= 5 && rich.count(where: { $0.kind == "npc" }) >= 2 && richKinds.contains("action") && richKinds.contains("npc") && richKinds.contains("event") && richKinds.contains("scene"),
              "A5 丰富模式配额：多类型轮转并自动补齐他角/事件/场景（至少 2 条他角），避免类型单一")

        let messages = StructuredCandidateEngine.buildMessages(context: "最近剧情片段", charName: "掌柜", userName: "你", mode: "small", compass: compass, scriptHint: "推进关键事件")
        let joined = messages.map { $0.content }.joined()
        check(joined.contains("掌柜") && joined.contains("推进关键事件") && joined.contains("candidates"),
              "A5 候选提示词：携带角色名、剧情上下文与剧本模式专属提示，要求结构化 candidates JSON")
    }

    // MARK: A6 长局记忆升级

    private static func testA6MemoryUpgrade(_ check: (Bool, String) -> Void) {
        func msg(_ id: String, _ role: String, _ content: String, exclude: Bool = false) -> ChatMessage {
            ChatMessage(id: id, role: role, content: content, createdAt: isoNowString(), excludeFromContext: exclude)
        }
        let messages: [ChatMessage] = [
            msg("m1", "user", "我把青铜钥匙藏在钟楼第三级台阶下了，千万别告诉别人。"),
            msg("m2", "assistant", "好的，我记住了这个只属于我们两个人的秘密。"),
            msg("m3", "assistant", "钟楼的钟声在午夜响起，回荡在空荡的街道上。"),
            msg("m4", "user", "今晚吃番茄炒蛋吧。"),
            msg("m5", "assistant", "青铜钥匙在这里并不存在。", exclude: true)
        ]

        let hits = MemoryUpgradeEngine.searchLongTermHistory(query: "青铜钥匙", messages: messages, limit: 5)
        check(hits.first?.message.id == "m1" && hits.first?.roundIndex == 1 && (hits.first?.score ?? 0) > 0 && hits.first?.snippet.contains("青铜钥匙") == true
              && !hits.contains(where: { $0.message.id == "m5" }),
              "A6 BM25 长局检索：按相关性命中最早的关键消息（含已被压缩折叠的原文），排除 excludeFromContext 消息")

        let exactFact = MemoryFact(content: "青铜钥匙藏在钟楼", sourceMessageId: "m1")
        let locDirect = MemoryUpgradeEngine.locateSource(fact: exactFact, in: messages)
        let nearFact = MemoryFact(content: "钟楼的钟声在午夜响起")
        let locNear = MemoryUpgradeEngine.locateSource(fact: nearFact, in: messages)
        check(locDirect?.isDirect == true && locDirect?.messageId == "m1" && locNear?.isDirect == false && locNear?.messageId == "m3",
              "A6 记忆出处定位：有 sourceMessageId 直接命中，缺失时用 BM25 近似回溯到最可能来源消息")

        let assigned = MemoryUpgradeEngine.assignSourceMessageIds(facts: [MemoryFact(content: "青铜钥匙藏在钟楼第三级台阶下")], in: messages)
        check(assigned.first?.sourceMessageId == "m1", "A6 提取记忆自动标注出处：BM25 为新增事实绑定来源消息 ID")

        let snap = MemoryRoundSnapshot(label: "压缩前备份", messageId: "m3", messageCount: 3, facts: [exactFact, MemoryFact(content: "钟楼午夜钟声")], summary: "旧摘要内容")
        let snapBack = MemoryRoundSnapshot.parseList([snap.toDict()]).first
        check(snapBack?.id == snap.id && snapBack?.facts.count == 2 && snapBack?.facts.first?.content == exactFact.content && snapBack?.summary == "旧摘要内容",
              "A6 记忆按轮快照：序列化/反序列化完整保留事实与摘要")

        let compactable = Array(messages.prefix(4))
        let unchanged = MemoryUpgradeEngine.evaluateCompaction(compactable: compactable, keptCount: 2, previousSummary: "旧摘要内容", newSummary: "旧摘要内容")
        let improved = MemoryUpgradeEngine.evaluateCompaction(compactable: compactable, keptCount: 2, previousSummary: "旧摘要内容", newSummary: "角色把青铜钥匙藏在钟楼第三级台阶；午夜钟楼的钟声响起；之后两人聊到了番茄炒蛋。")
        check(unchanged.unchangedSummary && unchanged.score < improved.score && !improved.unchangedSummary && improved.entityRetention > 0.3
              && !improved.notes.contains(where: { $0.contains("完全相同") }) && !improved.notes.isEmpty,
              "A6 压缩质量指标：摘要未更新扣 35 分归零并提示，更新摘要保留关键线索后提分且给出改进建议")
    }

    // MARK: A8 造卡与卡转 MVU

    private static func testA8CardFoundry(_ check: (Bool, String) -> Void) {
        let draftRaw = """
        {"name":"沈青梧","description":"冷面剑客，外冷内热。","personality":"寡言、重诺","scenario":"边城客栈","first_mes":"风雪夜，你推开了客栈的门，炉火映着角落里那个擦拭长剑的人。","alternate_greetings":["另一个开场：暴雨倾盆的黄昏，你浑身湿透地闯进客栈，柜台后的老板抬头看了你一眼。"],"tags":["古风","剑客"],"creator_notes":"测试草稿","lore":[{"title":"佩剑青霜","keys":["青霜"],"content":"那柄剑名为青霜，是师父临终前留给他的遗物，剑鞘上刻着旧纹。"}],"example_dialogues":"{{user}}：你的剑叫什么？\\n{{char}}：青霜。"}
        """
        let draft = CardFoundryEngine.parseDraft(raw: draftRaw, sourceName: "测试小说")
        let card = draft?.toCharacterCard(id: "card-foundry-test")
        check(draft != nil && draft?.name == "沈青梧" && draft?.lore.count == 1 && draft?.lore.first?.keys == ["青霜"]
              && draft?.creatorNotes.contains("测试小说") == true
              && card?.name == "沈青梧" && card?.loreEntries.count == 1 && card?.loreEntries.first?.constant == false && card?.loreEntries.first?.enabled == true,
              "A8 小说/想法造卡：解析草稿 JSON（含世界观条目/备选开场白/标签/来源备注）并生成可用角色卡")
        check(CardFoundryEngine.parseDraft(raw: "这不是 JSON") == nil && CardFoundryEngine.parseDraft(raw: "{\"name\":\"只有名字\"}") == nil,
              "A8 造卡解析：非法 JSON 或缺少必要字段时返回空，不生成残缺卡片")

        let validKitRaw = """
        {"init_var":{"好感":50,"信任":10},"update_rules":"当角色对玩家态度发生变化、经历关键事件或受伤时，按幅度对好感与信任进行增减，并在重要剧情后更新状态栏。","status_bar_template":"好感：{{stat_data.好感}} / 信任：{{stat_data.信任}}"}
        """
        let kit = CardFoundryEngine.parseMVUKit(raw: validKitRaw)
        let nestedKitRaw = """
        {"init_var":{"stat_data":{"好感":1}},"update_rules":"更新规则文本需要足够长才能通过校验，这里写出具体的增减条件说明。","status_bar_template":"{{stat_data.好感}}"}
        """
        let nestedKit = CardFoundryEngine.parseMVUKit(raw: nestedKitRaw)
        check(kit != nil && kit?.initVarDict()?.count == 2 && nestedKit != nil && nestedKit?.initVarDict()?.count == 1 && nestedKit?.initVarDict()?["好感"] != nil,
              "A8 MVU 套件解析：读取 init_var / update_rules / status_bar_template，并自动拆包单层 stat_data")

        let testCard = draft?.toCharacterCard(id: "card-mvu-test") ?? CharacterCard(id: "card-mvu-test", name: "测试", description: "", personality: "", scenario: "", firstMessage: "", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "")
        let report = CardFoundryEngine.validateMVUKit(kit ?? MVUConversionKit(initVarJSON: "{}", updateRules: "", statusBarTemplate: ""), card: testCard)
        check(report.passed && report.initVarParseable && report.variableCount == 2 && report.patchSyntaxOk && report.hostGateOk
              && report.llmGateAdmitted == report.totalTestOps && report.rulesNonEmpty && report.templateNonEmpty,
              "A8 MVU 校验链路：InitVar 可解析，测试补丁通过 MvuEngine.applyPatches + MvuRules.applyHostPatches + applyLLMPatches 准入")

        let badKit = MVUConversionKit(initVarJSON: "not json", updateRules: "太短", statusBarTemplate: "没有占位符")
        let badReport = CardFoundryEngine.validateMVUKit(badKit, card: testCard)
        let noTemplateKit = MVUConversionKit(initVarJSON: "{\"好感\":1}", updateRules: String(repeating: "规则说明", count: 12), statusBarTemplate: "没有花括号占位符")
        let noTemplateReport = CardFoundryEngine.validateMVUKit(noTemplateKit, card: testCard)
        check(!badReport.passed && !badReport.initVarParseable && !noTemplateReport.passed && !noTemplateReport.templateNonEmpty,
              "A8 MVU 校验拦截：非法 InitVar JSON / 过短规则 / 缺失 {{占位符}} 状态栏模板均判不通过")

        let applied1 = CardFoundryEngine.applyMVUKit(kit!, to: testCard)
        let applied2 = applied1.flatMap { CardFoundryEngine.applyMVUKit(kit!, to: $0) }
        let loreTitles = applied2?.loreEntries.map { $0.title } ?? []
        let initEntry = applied2?.loreEntries.first(where: { $0.title.hasPrefix("[InitVar]") })
        let updateEntry = applied2?.loreEntries.first(where: { $0.title.hasPrefix("[mvu_update]") })
        let codeEntry = applied2?.loreEntries.first(where: { $0.title.hasPrefix("[mvu_code]") })
        let parsedInit = initEntry.flatMap { MvuEngine.parseInitVar($0.content) }
        check(applied2 != nil
              && loreTitles.filter { $0.hasPrefix("[InitVar]") }.count == 1
              && loreTitles.filter { $0.hasPrefix("[mvu_update]") }.count == 1
              && loreTitles.filter { $0.hasPrefix("[mvu_code]") }.count == 1
              && initEntry?.enabled == false && initEntry?.constant == true && initEntry?.keys.isEmpty == true
              && updateEntry?.enabled == true && codeEntry != nil
              && (parsedInit?["好感"] as? NSNumber)?.intValue == 50 && parsedInit?.count == 2,
              "A8 卡转 MVU 写入：重复应用不生重复条目；[InitVar] disabled 且可被 MvuEngine.parseInitVar 解析，[mvu_update] enabled，[mvu_code] 模板齐全")
    }

    // MARK: 持久化 / 检查点回滚 / 分支复制集成（隔离临时 Store）

    private static func testPersistenceAndRollback(_ check: (Bool, String) -> Void) {
        let isoDir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-feature-selftest-\(UUID().uuidString)")
        let shards = isoDir.appendingPathComponent("shards")
        try? FileManager.default.createDirectory(at: shards.appendingPathComponent("characters"), withIntermediateDirectories: true)
        try? "{}".data(using: .utf8)?.write(to: shards.appendingPathComponent("meta.json"))
        try? "{}".data(using: .utf8)?.write(to: shards.appendingPathComponent("library.json"))
        let previous = ProcessInfo.processInfo.environment["ATELIER_DATA_DIR"]
        setenv("ATELIER_DATA_DIR", isoDir.path, 1)
        let iso = Store()
        if let previous { setenv("ATELIER_DATA_DIR", previous, 1) } else { unsetenv("ATELIER_DATA_DIR") }

        let card = CharacterCard(id: "char-feature-test", name: "测试角色", description: "{{char}}的好友", personality: "", scenario: "", firstMessage: "你好。", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "")
        iso.characters = [card]
        _ = iso.persistLibrary()
        _ = iso.startWithGreeting(nil, for: card)
        guard let key = iso.currentSession?.key, !key.isEmpty else {
            check(false, "集成自检：隔离 Store 未能创建会话")
            return
        }

        iso.mutateSession(key: key) { s in
            s.scriptState = ScriptSessionState(scriptId: "script-x", scriptTitle: "测试剧本", currentBeatIndex: 0)
            s.compassState = CompassState(routes: [CompassRoute(title: "测试路线", detail: "初始细节", horizon: "near", kind: "open", keywords: ["玉佩"])])
            s.fatePoints = 5
            s.compactionMetricsJSON = "{\"score\":88}"
        }
        iso.recordMemorySnapshot(sessionKey: key, label: "测试快照", force: true)
        iso.captureAutoCheckpoint("集成测试检查点")
        let cpState = iso.currentSession?.timeline?.checkpoints.last
        check(cpState?.scriptState?.scriptId == "script-x" && cpState?.compassState.routes.first?.title == "测试路线",
              "集成自检：检查点快照完整保存 scriptState 与 compassState")

        let timelineDict = iso.currentSession?.timeline.map { ShardParsing.timelineDict($0) }
        let timelineBack = timelineDict.flatMap { ShardParsing.parseTimeline($0, defaultCreated: isoNowString(), resolveMedia: { _ in nil }) }
        let lastCP = timelineBack?.checkpoints.last
        check(lastCP?.scriptState?.scriptId == "script-x" && lastCP?.compassState.routes.first?.title == "测试路线",
              "集成自检：检查点内的 scriptState / compassState 经 ShardParsing 时间线字典往返一致")

        iso.mutateSession(key: key) { s in
            s.scriptState?.currentBeatIndex = 1
            s.compassState.routes[0].title = "被改动的路线"
            s.fatePoints = 9
        }
        let rolledBack = iso.rollbackToCheckpoint()
        let afterRollback = iso.currentSession
        check(rolledBack && afterRollback?.scriptState?.currentBeatIndex == 0 && afterRollback?.compassState.routes.first?.title == "测试路线",
              "集成自检：rollbackToCheckpoint 同时回滚剧本进度与罗盘路线")

        iso.loadFromDisk()
        let reloaded = iso.sessions.first(where: { $0.key == key })
        check(reloaded?.scriptState?.scriptId == "script-x" && reloaded?.scriptState?.currentBeatIndex == 0
              && reloaded?.compassState.routes.count == 1 && reloaded?.compassState.routes.first?.title == "测试路线"
              && reloaded?.fatePoints == 9 && reloaded?.compactionMetricsJSON == "{\"score\":88}"
              && (reloaded?.memorySnapshots.count ?? 0) >= 1,
              "集成自检：scriptState / compassState / fatePoints / memorySnapshots / compactionMetricsJSON 落盘重读一致")

        let branchKey = iso.currentSession.flatMap { iso.createBranch(from: $0, upTo: nil, title: "分支测试") }
        let branchSession = branchKey.flatMap { bk in iso.sessions.first(where: { $0.key == bk }) }
        check(branchKey != nil && branchSession?.scriptState?.scriptId == "script-x" && branchSession?.compassState.routes.count == 1 && branchSession?.fatePoints == 9,
              "集成自检：createBranch 分支继承剧本进度、罗盘路线与命运点")
    }
    // MARK: UI 收敛（右栏页签、任意消息操作、侧栏持久化键）

    private static func testUIRevision(_ check: (Bool, String) -> Void) {
        check(InspectorTab.primaryTabs == [.status, .session]
              && InspectorTab.moreTabs == [.diagnostics, .background, .tools],
              "UI 收敛：右栏顶层页签收敛为 状态星盘 / 本局设置 两项，诊断 / 后台 / 工具 收纳到更多菜单")
        check(InspectorTab.diagnostics.compactLabel == "诊断"
              && InspectorTab.background.compactLabel == "后台"
              && InspectorTab.tools.compactLabel == "工具"
              && InspectorTab.allCases.allSatisfy { !$0.symbolName.isEmpty },
              "UI 收敛：更多菜单选中态使用不截断短标签并带菜单图标")
        check(Store.sidebarCollapsedDefaultsKey == "atelier.native.sidebarCollapsed",
              "UI 收敛：左侧栏折叠状态使用独立持久化键")

        let isoDir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-ui0860-selftest-\(UUID().uuidString)")
        let shards = isoDir.appendingPathComponent("shards")
        try? FileManager.default.createDirectory(at: shards.appendingPathComponent("characters"), withIntermediateDirectories: true)
        try? "{}".data(using: .utf8)?.write(to: shards.appendingPathComponent("meta.json"))
        try? "{}".data(using: .utf8)?.write(to: shards.appendingPathComponent("library.json"))
        let previous = ProcessInfo.processInfo.environment["ATELIER_DATA_DIR"]
        setenv("ATELIER_DATA_DIR", isoDir.path, 1)
        let iso = Store()
        if let previous { setenv("ATELIER_DATA_DIR", previous, 1) } else { unsetenv("ATELIER_DATA_DIR") }

        let card = CharacterCard(id: "char-ui0860", name: "测试角色", description: "", personality: "", scenario: "", firstMessage: "你好。", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "")
        iso.characters = [card]
        _ = iso.persistLibrary()
        _ = iso.startWithGreeting(nil, for: card)
        guard let key = iso.currentSession?.key else {
            check(false, "UI 收敛：隔离 Store 未能创建会话")
            return
        }
        let now = FormattingHelpers.nowISO()
        iso.mutateSession(key: key) { s in
            s.messages = [
                ChatMessage(id: "m-user", role: "user", content: "玩家消息", createdAt: now),
                ChatMessage(id: "m-mid", role: "assistant", content: "版本一", createdAt: now, alternatives: ["版本一", "版本二", "版本三"], alternativeIndex: 0),
                ChatMessage(id: "m-last", role: "assistant", content: "最后一条", createdAt: now)
            ]
        }
        check(iso.copyableText(forMessageId: "m-user") == "玩家消息"
              && iso.copyableText(forMessageId: "m-mid") == "版本一"
              && iso.copyableText(forMessageId: "missing") == nil,
              "UI 收敛：任意历史消息可按 id 取出可复制正文，不限于最后一条角色回复")

        iso.switchAlternative(messageId: "m-mid", step: 1)
        let midAfter = iso.currentSession?.messages.first(where: { $0.id == "m-mid" })
        let lastAfter = iso.currentSession?.messages.first(where: { $0.id == "m-last" })
        check(midAfter?.content == "版本二" && midAfter?.alternativeIndex == 1 && lastAfter?.content == "最后一条",
              "UI 收敛：版本切换按消息 id 生效于任意历史消息，最后一条不受影响")

        iso.loadFromDisk()
        let reloadedMid = iso.sessions.first(where: { $0.key == key })?.messages.first(where: { $0.id == "m-mid" })
        check(reloadedMid?.content == "版本二" && reloadedMid?.alternativeIndex == 1,
              "UI 收敛：任意历史消息的版本切换结果已落盘并可重读")

        let beforeCount = iso.sessions.count
        _ = iso.startWithGreeting("新的开场白", for: card)
        let created = iso.currentSession
        let target = created?.messages.first
        check(iso.sessions.count == beforeCount + 1
              && target?.role == "assistant"
              && target?.content == "新的开场白",
              "UI 收敛：以开场白开始会话仍新建会话并写入角色侧开场白消息（回归）")
    }

}
#endif
