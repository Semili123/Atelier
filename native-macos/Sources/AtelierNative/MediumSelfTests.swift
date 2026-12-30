#if ATELIER_SELF_TEST
import Foundation

// MARK: - 0.8.40 中等项（B1–B12）自检：纯函数为主 + 隔离临时 Store，不触碰真实用户数据

@MainActor
enum MediumSelfTests {
    static func run(check: (Bool, String) -> Void) {
        testB1Token(check)
        testB2MacrosAndWorld(check)
        testB3PresetRendering(check)
        testB4SessionCompat(check)
        testB5ImageProviders(check)
        testB6Audiobook(check)
        testB7TranslateCaption(check)
        testB8NPCProfiles(check)
        testB9GroupChat(check)
        testB10BuiltinPlugins(check)
        testB11BookmarksTempAndPersist(check)
        testB12Performance(check)
        testRegressionFixes(check)
    }

    // MARK: 工具

    private static func msg(_ id: String, _ role: String, _ content: String, speaker: String = "", exclude: Bool = false, alternatives: [String] = [], altIndex: Int = 0) -> ChatMessage {
        ChatMessage(id: id, role: role, content: content, createdAt: isoNowString(), excludeFromContext: exclude, alternatives: alternatives, alternativeIndex: altIndex, speakerName: speaker)
    }

    private static func assemble(
        card: CharacterCard? = nil,
        preset: PresetInfo? = nil,
        history: [ChatMessage],
        fullVisibleHistory: Bool = false,
        activeAutomationIds: Set<String> = [],
        contextLength: Int = 4000,
        textRules: [TextRule] = [],
        loreRecursive: Bool = false
    ) -> PromptBuilder.Result {
        PromptEngine.assemble(PromptEngine.Input(
            card: card, preset: preset, userName: "玩家", userDescription: "",
            history: history, contextLength: contextLength, extraInstruction: "",
            worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [],
            ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:],
            extensions: [], textRules: textRules, model: "gpt-4o", contextBudgetRatio: 0.5,
            ragTopK: 4, vectorEnabled: false, sessionMessages: history,
            loreRecursive: loreRecursive,
            fullVisibleHistory: fullVisibleHistory, activeAutomationIds: activeAutomationIds
        ))
    }

    private static func joined(_ r: PromptBuilder.Result) -> String {
        r.messages.map { $0.content }.joined(separator: "\n")
    }

    // MARK: B1 精确 Token 计数

    private static func testB1Token(_ check: (Bool, String) -> Void) {
        check(TokenEstimator.estimate("你好世界") == 4 && TokenEstimator.estimate("hello world") == 3,
              "B1 Token：旧短文本口径保持兼容（你好世界=4，hello world=3）")
        let bClaude = TokenEstimator.breakdown("The quick brown fox jumps over the lazy dog. 这是一段中文测试文本。", model: "claude-sonnet-4")
        let bLocal = TokenEstimator.breakdown("The quick brown fox jumps over the lazy dog. 这是一段中文测试文本。", model: "qwen2.5-14b")
        let bGpt = TokenEstimator.breakdown("The quick brown fox jumps over the lazy dog. 这是一段中文测试文本。", model: "gpt-4o")
        check(bClaude.family == "claude" && bLocal.family == "local" && bGpt.family == "openai"
              && bClaude.calibrated != bGpt.calibrated && bLocal.calibrated > bGpt.calibrated,
              "B1 Token：按模型族校准（Claude 1.08 / 本地 1.12 / OpenAI 1.0）且可输出基础值与校准值")
        let msgs = [ChatTurnMessage(role: "system", content: "系统提示"), ChatTurnMessage(role: "user", content: "你好，今天天气怎么样？")]
        let tBase = TokenEstimator.estimate(msgs)
        let tModel = TokenEstimator.estimate(msgs, model: "gemini-2.5-pro")
        check(tBase > 8 && tModel >= 8 && TokenEstimator.estimate("", model: "gpt-4o") == 0 && TokenEstimator.estimate([]) == 0,
              "B1 Token：消息数组按每条 +4 开销累计，模型估算与空输入均安全")
    }

    // MARK: B2/B3 宏、世界书长尾字段、完整可见历史与禁止覆盖

    private static func testB2MacrosAndWorld(_ check: (Bool, String) -> Void) {
        var ctx = MacroContext(charName: "林夏", userName: "阿澈")
        ctx.firstMessage = "开场白内容"
        ctx.lastMessageId = 7
        ctx.messageCount = 8
        ctx.userPersona = "冷静的调查员"
        ctx.randomProvider = { $0.first ?? "" }
        let resolved = MacroEngine.resolve("{{pick}}|{{weekday}}|{{messageCount}}|{{lastMessageId}}|{{userPersona}}|{{newline::2}}|{{reverse:abc}}|{{firstMessage}}", context: &ctx)
        check(resolved.contains("0|") && resolved.contains("|8|7|冷静的调查员|") && resolved.contains("cba|开场白内容")
              && resolved.contains("\n\n"),
              "B2 宏全集：pick/weekday/messageCount/lastMessageId/userPersona/newline/reverse/firstMessage 均可展开")
        var ctx2 = MacroContext(charName: "A", userName: "B")
        ctx2.randomProvider = { $0.last ?? "" }
        let r2 = MacroEngine.resolve("{{random}}", context: &ctx2)
        check(Int(r2) != nil, "B2 宏 random：输出 0-99 的数字")

        // automationId 过滤
        let eAuto = LoreEntry(id: "auto1", title: "自动化条目", keys: [], content: "AUTO_MARKER", constant: true, automationId: "act1")
        let preset = PresetInfo(id: "p1", name: "P", temperature: 0.7, topP: 0.9, systemPrompt: "SYS", authorNote: "", worldEntries: [eAuto])
        let hist = [msg("m1", "user", "随便聊聊")]
        let off = assemble(preset: preset, history: hist, activeAutomationIds: [])
        let on = assemble(preset: preset, history: hist, activeAutomationIds: ["act1"])
        check(!joined(off).contains("AUTO_MARKER") && joined(on).contains("AUTO_MARKER"),
              "B2 世界书 automationId：未激活时过滤，激活集合包含后注入")

        // delayUntilRecursion=1：首轮跳过、递归第二轮注入
        let eBase = LoreEntry(id: "base1", title: "基础", keys: [], content: "BASE_MARKER", constant: true, order: 1)
        let eDelay = LoreEntry(id: "delay1", title: "延迟一层", keys: [], content: "DELAY_MARKER", constant: true, order: 2, delayUntilRecursion: 1)
        let pDelay = PresetInfo(id: "p2", name: "P2", temperature: 0.7, topP: 0.9, systemPrompt: "SYS", authorNote: "", worldEntries: [eBase, eDelay])
        let rDelay = assemble(preset: pDelay, history: hist, loreRecursive: true)
        let skipped = rDelay.diagnostics?.skippedLore.contains(where: { $0.title == "延迟一层" && $0.reason.contains("等待递归") }) ?? false
        let rDelay0 = assemble(preset: PresetInfo(id: "p3", name: "P3", temperature: 0.7, topP: 0.9, systemPrompt: "SYS", authorNote: "", worldEntries: [eBase, LoreEntry(id: "delay0", title: "延迟关闭", keys: [], content: "DELAY0_MARKER", constant: true, delayUntilRecursion: 0)]), history: hist)
        check(joined(rDelay).contains("DELAY_MARKER") && skipped, "B2 世界书 delayUntilRecursion：首轮跳过并记录诊断，递归下一层注入")
        check(joined(rDelay0).contains("DELAY0_MARKER"), "B2 世界书 delayUntilRecursion=0：立即常驻注入")

        // groupOverride 强制胜出
        let gA = LoreEntry(id: "ga", title: "组A", keys: [], content: "GROUP_A", constant: true, order: 10, group: "g1", groupWeight: 99)
        let gB = LoreEntry(id: "gb", title: "组B", keys: [], content: "GROUP_B", constant: true, order: 20, group: "g1", groupWeight: 1, groupOverride: true)
        let pGroup = PresetInfo(id: "p4", name: "P4", temperature: 0.7, topP: 0.9, systemPrompt: "SYS", authorNote: "", worldEntries: [gA, gB])
        let rGroup = assemble(preset: pGroup, history: hist)
        check(joined(rGroup).contains("GROUP_B") && !joined(rGroup).contains("GROUP_A"), "B2 世界书 groupOverride：同组低权重条目强制胜出")

        // useGroupScoring 加权评分稳定且只选一个成员
        let sA = LoreEntry(id: "sa", title: "评分A", keys: [], content: "SCORE_A", constant: true, order: 10, group: "g2", groupWeight: 100, useGroupScoring: true)
        let sB = LoreEntry(id: "sb", title: "评分B", keys: [], content: "SCORE_B", constant: true, order: 20, group: "g2", groupWeight: 0)
        let pScore = PresetInfo(id: "p5", name: "P5", temperature: 0.7, topP: 0.9, systemPrompt: "SYS", authorNote: "", worldEntries: [sA, sB])
        let rScore1 = joined(assemble(preset: pScore, history: hist))
        let rScore2 = joined(assemble(preset: pScore, history: hist))
        let onlyOne = (rScore1.contains("SCORE_A") != rScore1.contains("SCORE_B"))
        check(onlyOne && rScore1 == rScore2 && rScore1.contains("SCORE_A"), "B2 世界书 useGroupScoring：同一扫描文本下确定性选取单一分组条目")

        // B3 完整可见历史：长历史不裁剪
        var longHistory: [ChatMessage] = []
        for i in 0..<80 { longHistory.append(msg("h\(i)", i % 2 == 0 ? "user" : "assistant", "第\(i)轮对话内容 " + String(repeating: "篇幅", count: 60))) }
        let trimmed = assemble(history: longHistory, fullVisibleHistory: false, contextLength: 3000)
        let full = assemble(history: longHistory, fullVisibleHistory: true, contextLength: 3000)
        let fullText = joined(full)
        check(trimmed.droppedHistoryCount > 0 && full.droppedHistoryCount == 0 && full.messages.count >= longHistory.count && fullText.contains("第0轮对话内容") && fullText.contains("第79轮对话内容"),
              "B3 完整可见历史：关闭时按预算裁剪历史，开启后不丢弃任何历史轮次")
    }

    private static func testB3PresetRendering(_ check: (Bool, String) -> Void) {
        let card = CharacterCard(id: "c1", name: "林夏", description: "角色描述", personality: "", scenario: "", firstMessage: "", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "", systemPrompt: "CARD_SYSTEM_OVERRIDE")
        let mainItem = PresetPromptItem(identifier: "main", name: "主提示", role: "system", content: "PRESET_MAIN_FORBID", enabled: true, forbidOverwrite: true)
        let rule = TextRule(id: "pr1", name: "预设正则", pattern: "SECRETWORD", flags: "g", replacement: "REDACTED", enabled: true, scope: "user", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil)
        let preset = PresetInfo(id: "p", name: "P", temperature: 0.7, topP: 0.9, systemPrompt: "PRESET_FALLBACK", authorNote: "", worldEntries: [], prompts: [mainItem], regexScripts: [rule])
        let out = assemble(card: card, preset: preset, history: [msg("u1", "user", "SECRETWORD 请继续")])
        let text = joined(out)
        check(text.contains("PRESET_MAIN_FORBID") && !text.contains("CARD_SYSTEM_OVERRIDE"),
              "B3 预设块 forbidOverwrite：main 禁止覆盖时忽略角色卡 system_prompt，改用预设主提示")
        check(!text.contains("SECRETWORD") && text.contains("REDACTED"),
              "B3 预设内嵌正则：preset.regexScripts 自动并入提示词渲染并生效")
        let normalPreset = PresetInfo(id: "p2", name: "P2", temperature: 0.7, topP: 0.9, systemPrompt: "PRESET_FALLBACK", authorNote: "", worldEntries: [], prompts: [PresetPromptItem(identifier: "main", name: "主", role: "system", content: "PRESET_MAIN", enabled: true, forbidOverwrite: false)])
        let out2 = joined(assemble(card: card, preset: normalPreset, history: [msg("u1", "user", "你好")]))
        check(out2.contains("CARD_SYSTEM_OVERRIDE"), "B3 预设块未开启禁止覆盖：默认仍允许角色卡 system_prompt 覆盖")
    }

    // MARK: B4 SillyTavern 会话兼容

    private static func testB4SessionCompat(_ check: (Bool, String) -> Void) {
        let session = SessionItem(
            id: "s1", characterId: "c1", title: "ST 兼容会话", createdAt: isoNowString(), updatedAt: isoNowString(),
            messages: [
                msg("m1", "user", "你好"),
                msg("m2", "assistant", "第二版回复", alternatives: ["第一版回复", "第二版回复"], altIndex: 1),
                msg("m3", "system", "旁白注释")
            ],
            isArchived: false, mvuStatData: [:], mvuReceipts: [], modelId: "", presetId: "",
            timeline: nil, memorySummary: "", memoryBook: [], macroVariables: [:], contextBinding: nil
        )
        let exported = SessionCompatEngine.exportToST(session, characterName: "林夏", userName: "阿澈")
        let jsonl = SessionCompatEngine.exportToJSONL(session, characterName: "林夏", userName: "阿澈")
        let hasFields = exported.count == 3 && exported[0]["is_user"] as? Bool == true && exported[1]["name"] as? String == "林夏" && exported[2]["is_system"] as? Bool == true && (exported[1]["swipes"] as? [String])?.count == 2 && exported[1]["swipe_id"] as? Int == 1
        check(hasFields && jsonl.split(separator: "\n").count == 3, "B4 ST 导出：JSON/JSONL 输出 name/is_user/is_system/send_date/mes/swipes/swipe_id")

        let parsed = SessionCompatEngine.parseSTChat(jsonl)
        let rebuilt = SessionCompatEngine.makeSession(from: parsed, charId: "c1", title: "导入")
        check(parsed.count == 3 && rebuilt.messages.count == 3
              && rebuilt.messages[0].role == "user"
              && rebuilt.messages[1].alternatives.count == 2 && rebuilt.messages[1].alternativeIndex == 1
              && rebuilt.messages[2].excludeFromContext,
              "B4 ST 导入：JSONL 还原 swipes→alternatives/swipe_id→alternativeIndex 与系统消息标记")

        let arrData = try? JSONSerialization.data(withJSONObject: exported)
        let arrParsed = arrData.flatMap { String(data: $0, encoding: .utf8) }.map { SessionCompatEngine.parseSTChat($0) } ?? []
        check(arrParsed.count == 3 && arrParsed[1].swipes.count == 2, "B4 ST 导入：JSON 数组格式（含多版本 swipes）解析成功")

        let hits1 = GlobalSearchEngine.search("第二版", sessions: [session], characters: [])
        let hits2 = GlobalSearchEngine.search("不存在的词", sessions: [session], characters: [])
        check(hits1.count == 1 && hits1[0].messageId == "m2" && hits1[0].sessionKey == session.key && hits2.isEmpty,
              "B4 全局消息搜索：跨会话命中消息并返回片段，无结果返回空")
    }

    // MARK: B5 多渠道配图

    private static func testB5ImageProviders(_ check: (Bool, String) -> Void) {
        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01])
        check(ImageProviderEngine.mimeType(from: pngHeader) == "image/png" && ImageProviderEngine.mimeType(from: Data([0xFF, 0xD8, 0xFF, 0xE0])) == "image/jpeg" && ImageProviderEngine.base64Value(Data([1,2,3])) == "AQID",
              "B5 配图基元：PNG/JPEG 嗅探与 base64 编码")

        let comfyCfg = ImageProviderConfig(kind: .comfyui, endpoint: "http://127.0.0.1:8188/prompt", model: "sd_xl.safetensors", size: "768x512")
        let comfyReq = try? ImageProviderEngine.buildRequest(comfyCfg, prompt: "a cat", negative: "blurry")
        let comfyBody = comfyReq?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let comfyPrompt = comfyBody?["prompt"] as? [String: Any]
        let comfyPromptStr = comfyPrompt.flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(comfyRequestOK(comfyReq, comfyPromptStr) && comfyPromptStr.contains("a cat") && comfyPromptStr.contains("768") && comfyPromptStr.contains("sd_xl.safetensors"),
              "B5 ComfyUI 请求：默认最小工作流含 KSampler/CheckpointLoader，替换 {{prompt}}/{{width}}/{{height}} 并包成 prompt+client_id")

        let naiCfg = ImageProviderConfig(kind: .novelai, endpoint: "https://image.novelai.net/ai/generate-image", apiKey: "nai-key", model: "nai-diffusion-4", size: "832x1216")
        let naiReq = try? ImageProviderEngine.buildRequest(naiCfg, prompt: "1girl", negative: "lowres")
        let naiBody = naiReq?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check(naiReq?.url?.absoluteString.contains("generate-image") == true && naiReq?.value(forHTTPHeaderField: "Authorization") == "Bearer nai-key" && naiBody?["input"] as? String == "1girl" && (naiBody?["parameters"] as? [String: Any])?["negative_prompt"] as? String == "lowres",
              "B5 NovelAI 请求：Bearer 鉴权，body 含 input 与 parameters(negative_prompt/size/model)")

        let gemCfg = ImageProviderConfig(kind: .gemini, endpoint: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-image:generateContent", apiKey: "AIza-key", model: "gemini-2.5-flash-image", size: "1024x1024")
        let gemReq = try? ImageProviderEngine.buildRequest(gemCfg, prompt: "sunset", negative: "")
        let gemBody = gemReq?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let gemParts = ((gemBody?["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]])
        let gemMods = (gemBody?["generationConfig"] as? [String: Any])?["responseModalities"] as? [String]
        check(gemReq?.value(forHTTPHeaderField: "x-goog-api-key") == "AIza-key" && gemParts?.first?["text"] as? String == "sunset" && gemMods?.contains("IMAGE") == true,
              "B5 Gemini 请求：x-goog-api-key 鉴权，contents+parts 文本与 IMAGE 模态")

        let customCfg = ImageProviderConfig(kind: .customHTTP, endpoint: "https://my.api/gen", apiKey: "k", model: "m", customBodyTemplate: #"{"prompt":"{{prompt}}","neg":"{{negative}}","size":"{{size}}","model":"{{model}}"}"#, size: "512x512")
        let customReq = try? ImageProviderEngine.buildRequest(customCfg, prompt: "forest", negative: "dark")
        let customBody = customReq?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check(customBody?["prompt"] as? String == "forest" && customBody?["neg"] as? String == "dark" && customBody?["size"] as? String == "512x512" && customBody?["model"] as? String == "m",
              "B5 自定义 HTTP 请求：支持 JSON 模板占位 {{prompt}}/{{negative}}/{{size}}/{{model}}")

        let openaiResp = try? JSONSerialization.data(withJSONObject: ["data": [["b64_json": "QUJD"]]])
        let naiResp = try? JSONSerialization.data(withJSONObject: ["images": [["b64_json": "REVG"]]])
        let comfyResp = try? JSONSerialization.data(withJSONObject: ["images": [["filename": "a.png", "subfolder": "", "type": "output"]]])
        let gemResp = try? JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": [["inlineData": ["data": "R0hJ"]]]]]]])
        let customResp = try? JSONSerialization.data(withJSONObject: ["url": "https://cdn.example/x.png"])
        let p1 = openaiResp.flatMap { ImageProviderEngine.parseResponse(.openai, data: $0) }
        let p2 = naiResp.flatMap { ImageProviderEngine.parseResponse(.novelai, data: $0) }
        let p3 = comfyResp.flatMap { ImageProviderEngine.parseResponse(.comfyui, data: $0, baseURL: "http://127.0.0.1:8188") }
        let p4 = gemResp.flatMap { ImageProviderEngine.parseResponse(.gemini, data: $0) }
        let p5 = customResp.flatMap { ImageProviderEngine.parseResponse(.customHTTP, data: $0) }
        check(p1?.b64 == "QUJD" && p2?.b64 == "REVG" && p3?.url?.contains("/view?filename=a.png") == true && p4?.b64 == "R0hJ" && p5?.url == "https://cdn.example/x.png",
              "B5 配图响应解析：OpenAI/NovelAI/ComfyUI/Gemini/自定义 HTTP 五种格式均正确解析")
    }

    private static func comfyRequestOK(_ req: URLRequest?, _ promptStr: String) -> Bool {
        guard let req, req.httpMethod == "POST", let body = req.httpBody,
              let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return false }
        let hasPrompt = obj["prompt"] is [String: Any] && obj["client_id"] as? String == "atelier-native"
        return hasPrompt && promptStr.contains("KSampler") && promptStr.contains("CheckpointLoaderSimple")
    }

    // MARK: B6 有声书

    private static func testB6Audiobook(_ check: (Bool, String) -> Void) {
        var msgs: [ChatMessage] = []
        msgs.append(msg("a1", "user", "第一段。"))
        msgs.append(msg("a2", "assistant", String(repeating: "这是一句很长的旁白叙述。", count: 40)))
        msgs.append(msg("a3", "assistant", "短回复", speaker: "林夏"))
        msgs.append(msg("a4", "system", "系统消息不应朗读"))
        msgs.append(msg("a5", "assistant", "排除上下文", exclude: true))
        let pages = AudiobookEngine.paginate(messages: msgs, pageCharLimit: 120)
        let all = pages.map(\.text).joined(separator: "\n")
        let maxLen = pages.map(\.text.count).max() ?? 0
        check(pages.count >= 3 && maxLen <= 130 && all.contains("第一段") && all.contains("【林夏】短回复"),
              "B6 有声书分页：按段落/字数切页，超长段落按句末标点切分并保留发言者标记")
        check(!all.contains("系统消息") && !all.contains("排除上下文") && pages.first?.index == 0 && !(pages.first?.sourceMessageIds.isEmpty ?? true),
              "B6 有声书分页：过滤 excludeFromContext/非 user-assistant 消息，页带来源消息 id 与顺序索引")
    }

    // MARK: B7 翻译 + Caption

    private static func testB7TranslateCaption(_ check: (Bool, String) -> Void) {
        let tm = TranslateCaptionEngine.buildTranslateMessages(text: "Hello world", targetLanguage: "简体中文", style: "忠实")
        check(tm.count == 2 && tm[0].role == "system" && tm[0].content.contains("简体中文") && tm[0].content.contains("忠实") && tm[1].content == "Hello world",
              "B7 翻译提示词：按目标语言与风格构造 system/user 消息")
        let cm = TranslateCaptionEngine.buildCaptionMessages(imageDataURL: "data:image/png;base64,QUJD")
        let parts = (cm.first?["content"] as? [[String: Any]])
        let imgPart = parts?.first(where: { ($0["type"] as? String) == "image_url" })
        let imgURL = (imgPart?["image_url"] as? [String: Any])?["url"] as? String
        check(cm.first?["role"] as? String == "user" && imgURL == "data:image/png;base64,QUJD" && parts?.contains(where: { $0["type"] as? String == "text" }) == true,
              "B7 图片 Caption：多模态 payload 含 image_url(data URL) 与文本描述请求")
        check(TranslateCaptionEngine.cleanTranslation("翻译：\n「你好世界」\n") == "你好世界"
              && TranslateCaptionEngine.cleanCaption("这是一只猫。") == "这是一只猫。",
              "B7 翻译/Caption 清洗：去除前缀标签与包裹引号，保留正常正文")
    }

    // MARK: B8 人物档案

    private static func testB8NPCProfiles(_ check: (Bool, String) -> Void) {
        let names = NPCProfileEngine.extractCandidateNames(from: "一个名叫苏晚的女孩笑了，小满说道：“你好。”【赵铁柱】走进来", known: ["林夏"], charName: "林夏", userName: "阿澈")
        check(names.contains("苏晚") && names.contains("赵铁柱") && !names.contains("林夏"),
              "B8 人物档案抽取：识别 名叫/【】/“”/小老阿 等姓名模式并排除已知角色")
        let raw = #"[{"name":"苏晚","traits":"温柔冷静","appearance":"长发","relationship":"旧友","secret":"","notes":""},{"name":"路人甲","traits":"x","appearance":"","relationship":"","secret":"","notes":""}]"#
        let parsed = NPCProfileEngine.parseProfiles(raw, names: ["苏晚"], messageId: "m9")
        check(parsed.count == 1 && parsed[0].name == "苏晚" && parsed[0].traits == "温柔冷静" && parsed[0].firstSeenMessageId == "m9",
              "B8 人物档案解析：容错解析 JSON 并仅保留待整理名单中的姓名")
        let merged = NPCProfileEngine.merge(existing: [NPCProfile(id: "n1", name: "苏晚", traits: "安静", appearance: "", relationship: "")], new: [NPCProfile(id: "n2", name: "苏晚", traits: "温柔冷静", appearance: "长发", relationship: "旧友")])
        check(merged.count == 1 && merged[0].traits == "温柔冷静" && merged[0].appearance == "长发" && merged[0].id == "n1",
              "B8 人物档案合并：同名去重并用新信息补齐字段，保留最早 id")
        let injected = NPCProfileEngine.injectionBlock(profiles: merged, recentText: "苏晚推门进来", maxChars: 400)
        let uninjected = NPCProfileEngine.injectionBlock(profiles: [], recentText: "苏晚", maxChars: 400)
        check(injected.contains("【苏晚】") && injected.contains("温柔冷静") && uninjected.isEmpty,
              "B8 人物档案注入：仅注入最近文本提及的人物并生成带姓名摘要块")
    }

    // MARK: B9 群聊增强

    private static func testB9GroupChat(_ check: (Bool, String) -> Void) {
        let group = GroupInfo(id: "g", name: "群", memberIds: ["a", "b", "c"], speakingMode: "auto", currentSpeakerId: "a", combinedWorldBook: false, enableAllMembers: true, autoChain: true, autoChainReplies: 3, replyOrder: ["c", "a", "b"], memberWeights: ["a": 0, "b": 50, "c": 50], memberPersonas: ["b": "寡言剑客"])
        let ordered = GroupChatEngine.orderedMembers(group, memberIds: ["a", "b", "c"])
        check(ordered == ["c", "a", "b"], "B9 群聊顺序：replyOrder 优先排序成员")
        let idx = GroupChatEngine.nextSpeakerIndex(current: 0, order: [0, 1, 2], weights: [0: 0, 1: 50, 2: 50], seed: 7)
        let idx2 = GroupChatEngine.nextSpeakerIndex(current: 0, order: [0, 1, 2], weights: [0: 0, 1: 50, 2: 50], seed: 7)
        check(idx != 0 && idx == idx2 && [1, 2].contains(idx), "B9 群聊权重：0 权重成员不参与随机，同种子确定性选择")
        check(GroupChatEngine.autoChainCount(group) == 3 && GroupChatEngine.autoChainCount(GroupInfo(id: "g2", name: "x", memberIds: [], speakingMode: "auto", currentSpeakerId: "", combinedWorldBook: false, enableAllMembers: true, autoChain: true, autoChainReplies: 99)) == 8,
              "B9 群聊自动续写：按配置计数并上限保护为 8 轮")
    }

    // MARK: B10 内置插件扩充

    private static func testB10BuiltinPlugins(_ check: (Bool, String) -> Void) {
        let plugDir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-medium-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: plugDir.appendingPathComponent("shards/characters"), withIntermediateDirectories: true)
        try? "{}".data(using: .utf8)?.write(to: plugDir.appendingPathComponent("shards/meta.json"))
        try? "{}".data(using: .utf8)?.write(to: plugDir.appendingPathComponent("shards/library.json"))
        defer { try? FileManager.default.removeItem(at: plugDir) }
        let prevDir = ProcessInfo.processInfo.environment["ATELIER_DATA_DIR"]
        setenv("ATELIER_DATA_DIR", plugDir.path, 1)
        let s = Store()
        if let prevDir { setenv("ATELIER_DATA_DIR", prevDir, 1) } else { unsetenv("ATELIER_DATA_DIR") }
        let ids = Set(s.plugins.map(\.id))
        check(ids.contains("dsh-dice") && ids.contains("narrative-damper") && ids.contains("story-compass")
              && s.plugins.allSatisfy({ $0.builtin && $0.enabled && $0.panel != nil && $0.loadError == nil }),
              "B10 内置插件：原有 3 个插件继续正常加载并注册面板")
        check(ids.contains("dsh-memorybook") && ids.contains("atelier-achievements")
              && s.plugins.first(where: { $0.id == "dsh-memorybook" })?.panel != nil
              && s.plugins.first(where: { $0.id == "atelier-achievements" })?.panel != nil,
              "B10 内置插件：新增「记忆簿」与「成就」两个插件成功落盘加载并注册声明式面板")
    }

    // MARK: B11 会话周边 + 持久化往返

    private static func testB11BookmarksTempAndPersist(_ check: (Bool, String) -> Void) {
        let bm = SessionBookmark(id: "b1", messageId: "m1", note: "关键转折")
        let parsed = SessionBookmark.parseList([bm.toDict()])
        check(parsed.count == 1 && parsed[0].id == "b1" && parsed[0].messageId == "m1" && parsed[0].note == "关键转折",
              "B11 书签序列化：toDict/parseList 往返保留 id/messageId/note/createdAt")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-medium-store-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("shards/characters"), withIntermediateDirectories: true)
        try? "{}".data(using: .utf8)?.write(to: dir.appendingPathComponent("shards/meta.json"))
        try? "{}".data(using: .utf8)?.write(to: dir.appendingPathComponent("shards/library.json"))
        defer { try? FileManager.default.removeItem(at: dir) }
        let prevDir = ProcessInfo.processInfo.environment["ATELIER_DATA_DIR"]
        setenv("ATELIER_DATA_DIR", dir.path, 1)
        let s = Store()
        s.fullVisibleHistory = true
        s.galleryProviderKind = ImageProviderKind.comfyui.rawValue
        s.galleryComfyEndpoint = "http://127.0.0.1:8188/prompt"
        s.autoNPCProfiles = true
        s.npcProfileInjection = false
        s.audiobookAutoNext = true
        s.autoCaptionImages = true
        s.ttsCharacterVoices = ["林夏": "com.apple.voice.test"]
        _ = s.persistMetaSettings()
        let s2 = Store()
        if let prevDir { setenv("ATELIER_DATA_DIR", prevDir, 1) } else { unsetenv("ATELIER_DATA_DIR") }
        check(s2.fullVisibleHistory && s2.galleryProviderKind == ImageProviderKind.comfyui.rawValue && s2.galleryComfyEndpoint == "http://127.0.0.1:8188/prompt" && s2.autoNPCProfiles && !s2.npcProfileInjection && s2.audiobookAutoNext && s2.autoCaptionImages && s2.ttsCharacterVoices["林夏"] == "com.apple.voice.test",
              "B11 新设置持久化：完整可见历史/配图渠道/人物档案/有声书/自动 Caption/角色音色写入并重载生效")

        let raw: [String: Any] = [
            "id": "sess-b11", "characterId": "c1", "title": "B11", "createdAt": isoNowString(), "updatedAt": isoNowString(),
            "messages": [ShardParsing.messageDict(msg("m1", "assistant", "正文", alternatives: ["a", "b"], altIndex: 1), old: nil)],
            "mvuStatData": [:], "modelId": "", "presetId": "", "memorySummary": "", "memoryBook": [],
            "macroVariables": [:], "npcProfiles": [NPCProfile(id: "n1", name: "苏晚", traits: "温柔").toDict()],
            "bookmarks": [bm.toDict()], "isTemporary": false, "autoCaptionImages": true
        ]
        let parsedSession = s.parseSession(raw, charId: "c1", archived: false)
        check(parsedSession.npcProfiles.count == 1 && parsedSession.npcProfiles[0].name == "苏晚" && parsedSession.bookmarks.count == 1 && parsedSession.autoCaptionImages
              && parsedSession.messages.first?.alternatives.count == 2 && parsedSession.messages.first?.alternativeIndex == 1,
              "B11 会话分片字段：npcProfiles/bookmarks/isTemporary/autoCaptionImages 与消息 alternatives 解析正确")
    }

    // MARK: B12 性能观测

    private static func testB12Performance(_ check: (Bool, String) -> Void) {
        let prev = [ChatTurnMessage(role: "system", content: "你是角色扮演助手。这是一段较长的系统提示内容。"), ChatTurnMessage(role: "user", content: "你好")]
        let cur = [ChatTurnMessage(role: "system", content: "你是角色扮演助手。这是一段较长的系统提示内容。"), ChatTurnMessage(role: "user", content: "你好"), ChatTurnMessage(role: "assistant", content: "你好呀")]
        let ratio = PerformanceMetrics.cachePrefixRatio(previous: prev, current: cur)
        let emptyRatio = PerformanceMetrics.cachePrefixRatio(previous: [], current: cur)
        check(ratio > 0 && ratio <= 1 && emptyRatio == 0, "B12 性能观测：缓存命中前缀比例按相同消息前缀统计，空历史为 0")

        let mem = PerformanceMetrics.residentMemoryMB()
        check(mem > 0, "B12 性能观测：读取当前进程常驻内存（mach task_info）返回 MB 数值")

        let recs = [
            PerfRecord(id: "p1", at: isoNowString(), model: "gpt-4o", durationMs: 1200, firstTokenMs: 300, promptTokens: 1000, outputChars: 120, cacheHitRatio: 0.5, streaming: true),
            PerfRecord(id: "p2", at: isoNowString(), model: "gpt-4o", durationMs: 800, firstTokenMs: 100, promptTokens: 600, outputChars: 80, cacheHitRatio: 0.0, streaming: false)
        ]
        let sum = PerformanceMetrics.summary(recs)
        check(sum.count == 2 && sum.avgDurationMs == 1000 && sum.avgFirstTokenMs == 200 && abs(sum.avgCacheHit - 0.25) < 0.001,
              "B12 性能汇总：平均首 Token、总耗时与缓存命中近似的统计计算正确")
        let empty = PerformanceMetrics.summary([])
        let one = PerformanceMetrics.summary([PerfRecord(id: "p3", at: "now", model: "m", durationMs: 10, firstTokenMs: 4, promptTokens: 5, outputChars: 3, cacheHitRatio: 0, streaming: true)])
        check(empty.count == 0 && empty.avgDurationMs == 0 && one.count == 1 && one.avgFirstTokenMs == 4 && one.avgDurationMs == 10,
              "B12 性能记录：空记录统计安全返回 0，单条记录统计准确")
    }

    // MARK: 0.8.41 回归：修复 B1–B12 审计缺陷

    private static func withIsolatedStore(_ body: (Store) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-regtest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("shards/characters"), withIntermediateDirectories: true)
        try? "{}".data(using: .utf8)?.write(to: dir.appendingPathComponent("shards/meta.json"))
        try? "{}".data(using: .utf8)?.write(to: dir.appendingPathComponent("shards/library.json"))
        let prevDir = ProcessInfo.processInfo.environment["ATELIER_DATA_DIR"]
        setenv("ATELIER_DATA_DIR", dir.path, 1)
        let s = Store()
        body(s)
        if let prevDir { setenv("ATELIER_DATA_DIR", prevDir, 1) } else { unsetenv("ATELIER_DATA_DIR") }
        try? FileManager.default.removeItem(at: dir)
    }

    private static func makeCard(id: String, name: String) -> CharacterCard {
        CharacterCard(id: id, name: name, description: "描述\(name)", personality: "", scenario: "", firstMessage: "", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "", systemPrompt: "", postHistoryInstructions: "")
    }

    private static func testRegressionFixes(_ check: (Bool, String) -> Void) {
        // 1. ST 世界书 extensions 字段映射
        let stLore: [String: Any] = [
            "id": "l1", "comment": "扩展条目", "content": "X", "constant": true,
            "extensions": ["automation_id": "act9", "group_override": true, "use_group_scoring": true, "group_scoring": "scoreA", "group_weight": 40, "group": "grpX", "delay_until_recursion": 3]
        ]
        let parsedLore = ShardParsing.parseLoreEntries(from: [stLore], prefix: "t").first
        let boolDelay = ShardParsing.parseLoreEntries(from: [["id": "l2", "content": "Y", "extensions": ["delay_until_recursion": true]]], prefix: "t").first
        check(parsedLore?.automationId == "act9" && parsedLore?.groupOverride == true && parsedLore?.useGroupScoring == true && parsedLore?.groupScoring == "scoreA" && parsedLore?.groupWeight == 40 && parsedLore?.group == "grpX" && parsedLore?.delayUntilRecursion == 3 && boolDelay?.delayUntilRecursion == 1,
              "R1 ST 世界书 extensions：automation_id/group_override/use_group_scoring/group_weight/group/delay_until_recursion 正确导入")

        // 2. ST 预设 forbid_overrides + post_processing 导出/导入往返
        let stPrompts = ShardParsing.parsePresetPrompts([
            ["identifier": "jailbreak", "name": "Jailbreak", "role": "system", "content": "JAIL", "forbid_overrides": true]
        ], presetId: "p")
        check(stPrompts.first?.forbidOverwrite == true, "R2 ST 预设 forbid_overrides 字段识别")
        let rawPreset: [String: Any] = [
            "name": "回归预设", "temperature": 0.7, "top_p": 0.9, "post_processing": "strict",
            "prompts": [["identifier": "main", "name": "Main", "role": "system", "content": "SYS", "forbid_overrides": true, "enabled": true]],
            "prompt_order": [["character_id": 100001, "order": [["identifier": "main", "enabled": true]]]]
        ]
        withIsolatedStore { s in
            let data = try? JSONSerialization.data(withJSONObject: rawPreset)
            let imported = data.flatMap { s.importPresetJSON($0) }
            let exported = imported.flatMap { s.exportPresetJSON($0) }
            let expObj = exported.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let expPrompts = expObj?["prompts"] as? [[String: Any]]
            let firstExp = expPrompts?.first
            check(imported?.postProcessing == "strict" && imported?.prompts.first?.forbidOverwrite == true
                  && expObj?["post_processing"] as? String == "strict" && firstExp?["forbid_overrides"] as? Bool == true,
                  "R2 预设 post_processing/forbid_overrides：导入解析、导出写回并完整往返")
        }

        // 3. post_processing 纯函数
        let turns = [
            ChatTurnMessage(role: "system", content: "S1"),
            ChatTurnMessage(role: "system", content: "S2"),
            ChatTurnMessage(role: "user", content: "U1"),
            ChatTurnMessage(role: "system", content: "S3"),
            ChatTurnMessage(role: "assistant", content: "A1")
        ]
        let m = PromptPostProcessor.apply(turns, mode: "merge", charName: "林夏", userName: "阿澈")
        let semi = PromptPostProcessor.apply(turns, mode: "semi_tools", charName: "林夏", userName: "阿澈")
        let strict = PromptPostProcessor.apply([ChatTurnMessage(role: "system", content: "ONLY")], mode: "strict", charName: "林夏", userName: "阿澈")
        let single = PromptPostProcessor.apply(turns, mode: "single", charName: "林夏", userName: "阿澈")
        let semiMidNoSystem = semi.dropFirst().allSatisfy { $0.role != "system" }
        check(m.count == 4 && m[0].content.contains("S2\n\nS1") == false && m[0].content.contains("S1\n\nS2") && m[2].role == "system" && m[2].content == "S3" && semi.count == 3 && semiMidNoSystem && semi.first?.role == "system"
              && strict.count == 2 && strict[0].role == "system" && strict[1].role == "user" && !strict[1].content.isEmpty
              && single.count == 1 && single[0].role == "user" && single[0].content.contains("林夏: A1") && single[0].content.contains("阿澈: U1"),
              "R3 post_processing：merge/semi/strict/single 四种模式输出符合预期")

        // 4. delayUntilRecursion=3 能触发
        let eBase = LoreEntry(id: "rb", title: "递归基座", keys: [], content: "REC_BASE", constant: true, order: 1)
        let eD3 = LoreEntry(id: "rd3", title: "延迟三层", keys: [], content: "REC_DELAY3", constant: true, order: 2, delayUntilRecursion: 3)
        let pRec = PresetInfo(id: "prec", name: "PR", temperature: 0.7, topP: 0.9, systemPrompt: "SYS", authorNote: "", worldEntries: [eBase, eD3])
        let rRec = assemble(preset: pRec, history: [msg("u", "user", "继续")], loreRecursive: true)
        check(joined(rRec).contains("REC_DELAY3"), "R4 世界书 delayUntilRecursion=3：中间层无新匹配时仍等待到第 3 层并注入")

        // 5. 群聊权重分布 & 群聊提示词 NPC 注入
        var counts = [0, 0, 0]
        for seed in 0..<200 {
            let pick = GroupChatEngine.nextSpeakerIndex(current: 0, order: [0, 1, 2], weights: [0: 0, 1: 10, 2: 90], seed: seed)
            if pick >= 0 && pick < 3 { counts[pick] += 1 }
        }
        check(counts[0] == 0 && counts[1] > 0 && counts[2] > counts[1], "R5 群聊权重：10:90 两成员均会出现且 90 权重明显更多（实测 \(counts)）")
        withIsolatedStore { s in
            let cA = makeCard(id: "ca", name: "阿甲")
            let cB = makeCard(id: "cb", name: "阿乙")
            _ = s.saveCharacterCard(cA); _ = s.saveCharacterCard(cB)
            guard let g = s.createGroup(name: "测试群", memberIds: ["ca", "cb"]), let key = s.currentSession?.key else {
                check(false, "R5 群聊提示词注入：测试群创建失败"); return
            }
            s.mutateSession(key: key) { sess in
                sess.npcProfiles = [NPCProfile(id: "n1", name: "神秘刺客", traits: "冷血", appearance: "", relationship: "")]
                sess.messages.append(msg("mnpc", "assistant", "神秘刺客推门进来"))
            }
            s.npcProfileInjection = true
            if let sess = s.currentSession, let speaker = s.characters.first(where: { $0.id == "ca" }) {
                let built = s.buildGroupPrompt(group: g, session: sess, speaker: speaker, history: sess.messages)
                check(built.messages.map { $0.content }.joined(separator: "\n").contains("神秘刺客"),
                      "R5 群聊 buildGroupPrompt 接入 injections：NPC 档案「神秘刺客」注入群聊提示词")
            } else { check(false, "R5 群聊提示词注入：无法读取会话") }
        }

        // 6. ST 会话导出/导入保留 translation + excludeFromContext
        let trMsg = ChatMessage(id: "t1", role: "assistant", content: "原文内容", createdAt: isoNowString(), excludeFromContext: true, translation: "译文内容")
        let trSession = SessionItem(id: "ts", characterId: "c1", title: "翻译", createdAt: isoNowString(), updatedAt: isoNowString(), messages: [msg("t0", "user", "你好"), trMsg], isArchived: false, mvuStatData: [:], mvuReceipts: [], modelId: "", presetId: "", timeline: nil, memorySummary: "", memoryBook: [], macroVariables: [:], contextBinding: nil)
        let exportedST = SessionCompatEngine.exportToST(trSession, characterName: "林夏", userName: "阿澈")
        let extra = exportedST[1]["extra"] as? [String: Any]
        let jsonData = try? JSONSerialization.data(withJSONObject: exportedST)
        let reparsed = jsonData.flatMap { String(data: $0, encoding: .utf8) }.map { SessionCompatEngine.parseSTChat($0) } ?? []
        let rebuiltST = SessionCompatEngine.makeSession(from: reparsed, charId: "c1", title: "翻译")
        check(extra?["atelier_exclude_from_context"] as? Bool == true && extra?["atelier_translation"] as? String == "译文内容"
              && rebuiltST.messages.count == 2 && rebuiltST.messages[1].role == "assistant" && rebuiltST.messages[1].excludeFromContext && rebuiltST.messages[1].translation == "译文内容",
              "R6 ST 会话兼容：exclude_from_context 与 translation 同存时 extra 合并、导入往返不丢失")

        // 7. 临时聊天退出/重启清理 + moveSession + 性能记录持久化 + 启动时长
        withIsolatedStore { s in
            let cA = makeCard(id: "ca", name: "甲")
            let cB = makeCard(id: "cb", name: "乙")
            _ = s.saveCharacterCard(cA); _ = s.saveCharacterCard(cB)
            guard let normalKey = s.createNewSession(for: "ca", title: "正式会话") else { check(false, "R7 会话创建失败"); return }
            if let ns = s.sessions.first(where: { $0.key == normalKey }) { s.selectSession(ns) }
            s.startTemporaryChat()
            let tempStarted = s.hasActiveTemporarySession && s.currentSession?.isTemporary == true
            if let ns = s.sessions.first(where: { $0.key == normalKey }) { s.selectSession(ns) }
            s.exitTemporaryChat()
            let cleanedAfterSwitch = !s.hasActiveTemporarySession && !s.sessions.contains(where: { $0.isTemporary })
            check(tempStarted && cleanedAfterSwitch, "R7 临时聊天：切回普通会话后仍可退出并删除临时会话，不遗留幽灵会话")

            if let ns = s.sessions.first(where: { $0.key == normalKey }) { s.selectSession(ns) }
            s.startTemporaryChat()
            _ = s.persistMetaSettings()
            let s2 = Store()
            let cleanedOnLaunch = !s2.hasActiveTemporarySession && !s2.sessions.contains(where: { $0.isTemporary }) && s2.tempChatBackupSessionKey == nil
            check(cleanedOnLaunch, "R7 临时聊天：重启后启动清理残留临时会话（临时聊天不跨重启）")

            // moveSession
            var movedOK = false
            if let src = s.sessions.first(where: { $0.characterId == "ca" && !$0.isTemporary && $0.key == normalKey }) {
                movedOK = s.moveSession(src, toCharacterId: "cb")
            }
            let movedToB = s.sessions.contains(where: { $0.characterId == "cb" && $0.title == "正式会话" }) && !s.sessions.contains(where: { $0.key == normalKey })
            check(movedOK && movedToB, "R7 跨角色移动会话：moveSession 复制到目标角色分片并从原角色删除")

            // perf persistence + launchDuration
            let rec = PerfRecord(id: "p-reg", at: isoNowString(), model: "gpt-4o", durationMs: 123, firstTokenMs: 45, promptTokens: 77, outputChars: 9, cacheHitRatio: 0.5, streaming: true)
            s.perfRecords = [rec]
            _ = s.persistMetaSettings()
            let s3 = Store()
            let pr = s3.perfRecords.first
            check(pr?.id == "p-reg" && pr?.durationMs == 123 && pr?.firstTokenMs == 45 && pr?.promptTokens == 77 && pr?.cacheHitRatio == 0.5 && pr?.streaming == true
                  && s3.launchDurationSeconds > 0 && s3.launchDurationSeconds < 600,
                  "R7 性能观测：perfRecords 重启后保留明细，启动时长为真实启动耗时")
        }

        // 8. ComfyUI history/view 解析 + NovelAI zip stored 提取
        let histData = try? JSONSerialization.data(withJSONObject: ["pid-1": ["outputs": ["9": ["images": [["filename": "a b.png", "subfolder": "sub", "type": "output"]]]]]])
        let histImgs = histData.map { ImageProviderEngine.parseComfyHistoryImages($0, promptId: "pid-1") } ?? []
        let baseURL = ImageProviderEngine.comfyBaseURL(from: "http://127.0.0.1:8188/prompt/")
        let viewURL = ImageProviderEngine.comfyViewURL(base: baseURL, filename: histImgs.first?["filename"] ?? "", subfolder: histImgs.first?["subfolder"] ?? "", type: histImgs.first?["type"] ?? "output") ?? ""
        check(baseURL == "http://127.0.0.1:8188" && histImgs.first?["filename"] == "a b.png" && histImgs.first?["subfolder"] == "sub"
              && viewURL.contains("/view?") && viewURL.contains("a%20b.png") && viewURL.contains("subfolder=sub"),
              "R8 ComfyUI：/prompt 后缀剥离推导根地址，/history 响应解析出图片并构造 /view 下载 URL")

        var zip = Data()
        func le16(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]) }
        func le32(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]) }
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02, 0x03])
        let fname = Data("image_0.png".utf8)
        zip.append(le32(0x04034b50)); zip.append(le16(20)); zip.append(le16(0)); zip.append(le16(0))
        zip.append(le16(0)); zip.append(le16(0)); zip.append(le32(0)); zip.append(le32(png.count)); zip.append(le32(png.count))
        zip.append(le16(fname.count)); zip.append(le16(0)); zip.append(fname); zip.append(png)
        let extracted = ImageProviderEngine.extractFirstImageFromZip(zip)
        check(extracted == png, "R8 NovelAI ZIP：stored 条目（含中央目录缺失回退）可提取第一张 PNG")

        // 9. Caption 三协议请求构造与响应解析
        let anth = TranslateCaptionEngine.buildCaptionRequest(protocolName: "anthropic", baseURL: "https://api.anthropic.com", model: "claude-sonnet-4", apiKey: "sk-a", mime: "image/png", base64: "QUJD")
        let anthMsg = (anth.body["messages"] as? [[String: Any]])?.first
        let anthParts = anthMsg?["content"] as? [[String: Any]]
        let anthImg = anthParts?.first(where: { $0["type"] as? String == "image" })
        let anthSrc = anthImg?["source"] as? [String: Any]
        let anthText = (try? JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": "安索比克描述"]]])).flatMap { TranslateCaptionEngine.parseCaptionResponse(protocolName: "anthropic", data: $0) }
        check(anth.url.hasSuffix("/v1/messages") && anth.headers["x-api-key"] == "sk-a" && anth.headers["anthropic-version"] != nil && anthSrc?["type"] as? String == "base64" && anthSrc?["media_type"] as? String == "image/png" && anthSrc?["data"] as? String == "QUJD" && anthText == "安索比克描述",
              "R9 Caption（Anthropic）：请求走 /v1/messages + x-api-key + base64 image source，响应 content 文本解析正确")
        let gem = TranslateCaptionEngine.buildCaptionRequest(protocolName: "gemini", baseURL: "", model: "gemini-2.5-flash", apiKey: "AIza", mime: "image/jpeg", base64: "REVG")
        let gemParts = ((gem.body["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]])
        let gemInline = gemParts?.first(where: { $0["inline_data"] != nil })?["inline_data"] as? [String: Any]
        let gemText = (try? JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": [["text": "双子座描述"]]]]]])).flatMap { TranslateCaptionEngine.parseCaptionResponse(protocolName: "gemini", data: $0) }
        check(gem.url.contains("gemini-2.5-flash:generateContent") && gem.headers["x-goog-api-key"] == "AIza" && gemInline?["mime_type"] as? String == "image/jpeg" && gemInline?["data"] as? String == "REVG" && gemText == "双子座描述",
              "R9 Caption（Gemini）：generateContent + x-goog-api-key + inline_data，candidates 文本解析正确")
        let oa = TranslateCaptionEngine.buildCaptionRequest(protocolName: "openai", baseURL: "https://api.openai.com/v1", model: "gpt-4o", apiKey: "sk-o", mime: "image/png", base64: "QUJD")
        let oaText = (try? JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": "开放AI描述"]]]])).flatMap { TranslateCaptionEngine.parseCaptionResponse(protocolName: "openai", data: $0) }
        check(oa.url == "https://api.openai.com/v1/chat/completions" && oa.headers["Authorization"] == "Bearer sk-o" && oaText == "开放AI描述",
              "R9 Caption（OpenAI 兼容）：/chat/completions + Bearer，choices 文本解析正确")

        // 10. PromptEngine 按模型校准 Token（预算/诊断）
        let hist = [msg("u1", "user", "这是一段用于验证模型校准 Token 估算影响提示词预算的中文内容")]
        let pModel = PromptEngine.Input(card: nil, preset: nil, userName: "玩家", userDescription: "", history: hist, contextLength: 4000, extraInstruction: "", worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [], ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:], extensions: [], textRules: [], model: "gpt-4o", contextBudgetRatio: 0.5, ragTopK: 4, vectorEnabled: false, sessionMessages: hist)
        let pClaude = PromptEngine.Input(card: nil, preset: nil, userName: "玩家", userDescription: "", history: hist, contextLength: 4000, extraInstruction: "", worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [], ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:], extensions: [], textRules: [], model: "claude-sonnet-4", contextBudgetRatio: 0.5, ragTopK: 4, vectorEnabled: false, sessionMessages: hist)
        let gptDiag = PromptEngine.assemble(pModel).diagnostics?.estimatedTokens ?? 0
        let claudeDiag = PromptEngine.assemble(pClaude).diagnostics?.estimatedTokens ?? 0
        check(gptDiag > 0 && claudeDiag > gptDiag, "R10 Token 校准：PromptEngine 预算与诊断使用模型族校准（Claude 高于 GPT-4o）")

        // 11. jailbreak forbid_overrides 覆盖逻辑
        let cardJail = CharacterCard(id: "cj", name: "林夏", description: "描述", personality: "", scenario: "", firstMessage: "", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "", systemPrompt: "", postHistoryInstructions: "CARD_JAIL")
        let jailForbid = PresetPromptItem(identifier: "jailbreak", name: "Jailbreak", role: "system", content: "PRESET_JAIL", enabled: true, forbidOverwrite: true)
        let pJailForbid = PresetInfo(id: "pj1", name: "PJ", temperature: 0.7, topP: 0.9, systemPrompt: "SYS", authorNote: "", worldEntries: [], prompts: [jailForbid])
        let outJailForbid = joined(assemble(card: cardJail, preset: pJailForbid, history: [msg("u", "user", "你好")]))
        let jailNormal = PresetPromptItem(identifier: "jailbreak", name: "Jailbreak", role: "system", content: "PRESET_JAIL", enabled: true, forbidOverwrite: false)
        let pJailNormal = PresetInfo(id: "pj2", name: "PJ2", temperature: 0.7, topP: 0.9, systemPrompt: "SYS", authorNote: "", worldEntries: [], prompts: [jailNormal])
        let outJailNormal = joined(assemble(card: cardJail, preset: pJailNormal, history: [msg("u", "user", "你好")]))
        check(outJailForbid.contains("PRESET_JAIL") && !outJailForbid.contains("CARD_JAIL")
              && outJailNormal.contains("CARD_JAIL") && !outJailNormal.contains("PRESET_JAIL"),
              "R11 预设 jailbreak forbid_overrides：禁止覆盖时预设后置生效；否则角色卡 post_history_instructions 优先")

        // 12. P0 Anthropic 默认 URL 与模型发现 URL 归一
        let aMsg = (try? ChatEngine.anthropicMessagesURL(base: "https://api.anthropic.com"))?.absoluteString ?? ""
        let aMsgV1 = (try? ChatEngine.anthropicMessagesURL(base: "https://api.anthropic.com/v1/"))?.absoluteString ?? ""
        let aMsgFull = (try? ChatEngine.anthropicMessagesURL(base: "https://api.anthropic.com/v1/messages"))?.absoluteString ?? ""
        let aModels = (try? ChatEngine.anthropicModelsURL(base: "https://api.anthropic.com"))?.absoluteString ?? ""
        let aModelsProxy = (try? ChatEngine.anthropicModelsURL(base: "https://proxy.example.com/anthropic/v1"))?.absoluteString ?? ""
        let oaProv = ProviderConfig(id: "oa", name: "OA", protocolName: "openai", baseURL: "https://api.example.com/v1/chat/completions", models: [])
        let oaModels = (try? ChatEngine.modelsListURL(provider: oaProv))?.absoluteString ?? ""
        let ollamaProv = ProviderConfig(id: "ol", name: "OL", protocolName: "ollama", baseURL: "http://127.0.0.1:11434/v1", models: [])
        let ollamaModels = (try? ChatEngine.modelsListURL(provider: ollamaProv))?.absoluteString ?? ""
        check(aMsg == "https://api.anthropic.com/v1/messages" && aMsgV1 == "https://api.anthropic.com/v1/messages" && aMsgFull == "https://api.anthropic.com/v1/messages"
              && aModels == "https://api.anthropic.com/v1/models" && aModelsProxy == "https://proxy.example.com/anthropic/v1/models"
              && oaModels == "https://api.example.com/v1/models" && ollamaModels == "http://127.0.0.1:11434/api/tags",
              "P0/P1 URL：Anthropic 默认补 /v1 且不重复；/chat/completions 后缀剥离；Ollama /v1 归一")

        // 13. P1 渠道模板扩充
        let newTemplateIds = ["groq", "xai", "mistral", "moonshot", "perplexity"]
        let templatesOK = newTemplateIds.allSatisfy { id in
            ProviderTemplate.all.first(where: { $0.id == id }).map { $0.protocolName == "openai" && !$0.baseURL.isEmpty } ?? false
        } && ProviderTemplate.all.first(where: { $0.id == "zai" })?.protocolName == "openai"
        check(templatesOK, "P1 渠道模板：Groq/xAI/Mistral/Moonshot/Z.AI/Perplexity 已加入且走 OpenAI 兼容协议")

        // 14. P1 群聊续写 / 增强提示词 / legacy 候选不再拦截 + extraInstruction 注入群聊提示词
        withIsolatedStore { s in
            let c1 = makeCard(id: "gc1", name: "群甲")
            let c2 = makeCard(id: "gc2", name: "群乙")
            _ = s.saveCharacterCard(c1); _ = s.saveCharacterCard(c2)
            guard let g = s.createGroup(name: "续写测试群", memberIds: ["gc1", "gc2"]), let key = s.currentSession?.key else {
                check(false, "P1 群聊续写：测试群创建失败"); return
            }
            s.mutateSession(key: key) { sess in
                sess.messages = [msg("gu1", "user", "开场"), ChatMessage(id: "ga1", role: "assistant", content: "群甲说到一半", createdAt: isoNowString(), speakerName: "群甲")]
            }
            if let sess = s.currentSession, let speaker = s.characters.first(where: { $0.id == "gc1" }) {
                let built = s.buildGroupPrompt(group: g, session: sess, speaker: speaker, history: sess.messages, extraInstruction: "续写方向：更克制")
                let joinedText = built.messages.map { $0.content }.joined(separator: "\n")
                check(joinedText.contains("续写方向：更克制"), "P1 群聊 buildGroupPrompt：extraInstruction 已传入群聊提示词")
            } else { check(false, "P1 群聊续写：无法读取会话或成员") }
            s.continueLastMessage(extraInstruction: "接着写")
            check(!(s.statusBanner ?? "").contains("暂不支持续写"), "P1 群聊续写：continueLastMessage 不再返回群聊拦截提示")
            s.draftText = "想继续推进剧情"
            s.enhanceDraftPrompt()
            check(!(s.statusBanner ?? "").contains("暂不支持增强提示词"), "P1 群聊增强提示词：enhanceDraftPrompt 不再返回群聊拦截提示")
        }

        // 15. P2 ComfyUI 参考图 / LoRA 工作流增强 & 上传请求
        let comfyWorkflow: [String: Any] = [
            "4": ["class_type": "CheckpointLoaderSimple", "inputs": ["ckpt_name": "base.safetensors"]],
            "3": ["class_type": "KSampler", "inputs": ["model": ["4", 0], "positive": ["6", 0], "negative": ["7", 0], "latent_image": ["5", 0], "seed": 1, "steps": 20]],
            "6": ["class_type": "CLIPTextEncode", "inputs": ["text": "{{prompt}}", "clip": ["4", 1]]],
            "7": ["class_type": "CLIPTextEncode", "inputs": ["text": "{{negative}}", "clip": ["4", 1]]],
            "5": ["class_type": "EmptyLatentImage", "inputs": ["width": 512, "height": 512]],
            "10": ["class_type": "LoadImage", "inputs": ["image": "old.png"]]
        ]
        let enhanced = ImageProviderEngine.applyComfyEnhancements(comfyWorkflow, loraName: "styles/anime.safetensors", loraStrength: 0.8, referenceImage: "refs/r.png")
        let loraNode = enhanced["11"] as? [String: Any]
        let loraInputs = loraNode?["inputs"] as? [String: Any]
        let samplerInputs = (enhanced["3"] as? [String: Any])?["inputs"] as? [String: Any]
        let textInputs = (enhanced["6"] as? [String: Any])?["inputs"] as? [String: Any]
        let imgInputs = (enhanced["10"] as? [String: Any])?["inputs"] as? [String: Any]
        let samplerModel = samplerInputs?["model"] as? [Any]
        let textClip = textInputs?["clip"] as? [Any]
        check(loraNode?["class_type"] as? String == "LoraLoader" && loraInputs?["lora_name"] as? String == "styles/anime.safetensors"
              && (loraInputs?["strength_model"] as? Double ?? 0) == 0.8
              && samplerModel?.first as? String == "11" && (samplerModel?.last as? Int ?? -1) == 0
              && textClip?.first as? String == "11" && (textClip?.last as? Int ?? -1) == 1
              && imgInputs?["image"] as? String == "refs/r.png",
              "P2 ComfyUI：自动插入 LoraLoader 并改线，LoadImage 写入参考图名")
        let existingLoraWF: [String: Any] = [
            "4": ["class_type": "LoraLoader", "inputs": ["lora_name": "old.safetensors", "strength_model": 1.0, "strength_clip": 1.0, "model": ["1", 0], "clip": ["1", 1]]]
        ]
        let updatedLora = ImageProviderEngine.applyComfyEnhancements(existingLoraWF, loraName: "new.safetensors", loraStrength: 0.35, referenceImage: "")
        let updatedInputs = (updatedLora["4"] as? [String: Any])?["inputs"] as? [String: Any]
        check(updatedInputs?["lora_name"] as? String == "new.safetensors" && (updatedInputs?["strength_model"] as? Double ?? 0) == 0.35,
              "P2 ComfyUI：已有 LoraLoader 节点直接更新参数而不重复插入")
        let wfData = try? JSONSerialization.data(withJSONObject: comfyWorkflow)
        let cfgComfy = ImageProviderConfig(kind: .comfyui, endpoint: "http://127.0.0.1:8188/prompt", workflowJSON: wfData.flatMap { String(data: $0, encoding: .utf8) } ?? "", referenceImageName: "refs/r.png", loraName: "styles/anime.safetensors", loraStrength: 0.8)
        let comfyReq = try? ImageProviderEngine.buildRequest(cfgComfy, prompt: "猫", negative: "低清")
        let reqObj = comfyReq?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let reqPrompt = reqObj?["prompt"] as? [String: Any]
        check(comfyReq?.url?.absoluteString == "http://127.0.0.1:8188/prompt" && reqPrompt?["11"] != nil,
              "P2 ComfyUI：buildRequest 将参考图与 LoRA 增强后的工作流写入 prompt 请求体")
        let noLoadWF: [String: Any] = ["4": ["class_type": "CheckpointLoaderSimple", "inputs": ["ckpt_name": "base.safetensors"]]]
        let noLoadData = try? JSONSerialization.data(withJSONObject: noLoadWF)
        let cfgBadRef = ImageProviderConfig(kind: .comfyui, endpoint: "http://127.0.0.1:8188", workflowJSON: noLoadData.flatMap { String(data: $0, encoding: .utf8) } ?? "", referenceImageName: "refs/r.png")
        var badRefThrown = false
        do {
            _ = try ImageProviderEngine.buildRequest(cfgBadRef, prompt: "x", negative: "")
            badRefThrown = false
        } catch GalleryEngineError.invalidInput {
            badRefThrown = true
        } catch {
            badRefThrown = false
        }
        check(badRefThrown, "P2 ComfyUI：工作流没有 LoadImage 也没有 {{reference_image}} 占位时拒绝注入参考图并给出提示")
        let uploadReq = ImageProviderEngine.buildComfyUploadRequest(baseURL: "http://127.0.0.1:8188", imageData: Data("PNGDATA".utf8), filename: "ref.png", mime: "image/png", boundary: "BOUND123")
        let uploadText = uploadReq?.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let uploadJSON = (try? JSONSerialization.jsonObject(with: Data(#"{"name":"ref.png","subfolder":"atelier"}"#.utf8)) as? [String: Any])
        let parsedUpload = ImageProviderEngine.parseComfyUploadName(try! JSONSerialization.data(withJSONObject: uploadJSON ?? [:]))
        check(uploadReq?.url?.absoluteString == "http://127.0.0.1:8188/upload/image" && uploadReq?.httpMethod == "POST"
              && ((uploadReq?.value(forHTTPHeaderField: "Content-Type") ?? "").contains("multipart/form-data; boundary=BOUND123"))
              && uploadText.contains("name=\"image\"; filename=\"ref.png\"") && parsedUpload == "atelier/ref.png",
              "P2 ComfyUI：参考图 multipart 上传请求构造与 subfolder 文件名解析正确")

        // 16. P2 配图任务队列与 ComfyUI 设置持久化
        withIsolatedStore { s in
            _ = s.saveCharacterCard(makeCard(id: "q1", name: "队列角色"))
            guard let key = s.createNewSession(for: "q1", title: "队列会话") else { check(false, "P2 配图队列：会话创建失败"); return }
            let j1 = s.enqueueGalleryJob(prompt: "第一张", sessionKey: key)
            let j2 = s.enqueueGalleryJob(prompt: "第二张", sessionKey: key)
            let enqueueOK = s.galleryJobs.count == 2 && s.galleryPendingCount == 2 && s.galleryJobs.first?.id == j2.id
            s.removeGalleryJob(j1.id)
            let removeOK = s.galleryJobs.count == 1 && s.galleryJobs.first?.id == j2.id
            if let i = s.galleryJobs.firstIndex(where: { $0.id == j2.id }) { s.galleryJobs[i].status = .failed }
            s.clearFinishedGalleryJobs()
            s.galleryComfyReferenceImagePath = "/tmp/ref.png"
            s.galleryComfyLoRAName = "anime.safetensors"
            s.galleryComfyLoRAStrength = 0.75
            s.persistMetaSettings()
            let reloaded = Store()
            check(enqueueOK && removeOK && s.galleryJobs.isEmpty
                  && reloaded.galleryComfyReferenceImagePath == "/tmp/ref.png" && reloaded.galleryComfyLoRAName == "anime.safetensors" && abs(reloaded.galleryComfyLoRAStrength - 0.75) < 0.001,
                  "P2 配图队列：入队/待办计数/移除/清理已完成正常；ComfyUI 参考图与 LoRA 设置持久化往返正确")
        }

        // 17. P2 云端 TTS 预设（请求构造 + Key 文件隔离 + 持久化归一）
        let openaiTTS = CloudTTSModel.preset("openai")
        let oaTTSReq = try? TTSEngine.buildCloudTTSRequest(model: openaiTTS, apiKey: "sk-tts", speed: 1.25, text: "你好")
        let oaTTSBody = oaTTSReq?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let elevenTTS = CloudTTSModel.preset("elevenlabs")
        let elTTSReq = try? TTSEngine.buildCloudTTSRequest(model: elevenTTS, apiKey: "el-key", speed: 1.0, text: "你好")
        let elTTSBody = elTTSReq?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let azureTTS = CloudTTSModel.preset("azure")
        let azTTSReq = try? TTSEngine.buildCloudTTSRequest(model: azureTTS, apiKey: "az-key", speed: 1.0, text: "你好")
        check(oaTTSReq?.url?.absoluteString == "https://api.openai.com/v1/audio/speech" && oaTTSReq?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-tts"
              && oaTTSBody?["model"] as? String == "tts-1" && oaTTSBody?["voice"] as? String == "alloy" && oaTTSBody?["response_format"] as? String == "mp3"
              && elTTSReq?.url?.absoluteString.hasPrefix("https://api.elevenlabs.io/v1/text-to-speech/21m00Tcm4TlvDq8ikWAM?output_format=mp3_44100_128") == true
              && elTTSReq?.value(forHTTPHeaderField: "xi-api-key") == "el-key" && elTTSBody?["model_id"] as? String == "eleven_multilingual_v2"
              && azTTSReq?.url?.absoluteString == "https://your-resource.openai.azure.com/openai/deployments/tts-deployment/audio/speech?api-version=2024-10-21"
              && azTTSReq?.value(forHTTPHeaderField: "api-key") == "az-key",
              "P2 云端 TTS：OpenAI / ElevenLabs / Azure 三类请求 URL、鉴权头与请求体构造正确")
        withIsolatedStore { s in
            let saved = s.addCloudTTSModel(CloudTTSModel.preset("openai"), apiKey: "sk-cloud-secret")
            s.persistMetaSettings()
            let metaRaw = (try? String(contentsOf: s.dataDirectory.appendingPathComponent("shards/meta.json"), encoding: .utf8)) ?? ""
            let keyStored = s.ttsCloudAPIKey(for: saved.id) == "sk-cloud-secret"
            let keyNotInMeta = !metaRaw.contains("sk-cloud-secret")
            let parsed = ShardParsing.parseCloudTTSModels([ShardParsing.cloudTTSModelDict(saved)]).first
            let reloaded = Store()
            let reloadOK = reloaded.ttsEngineKind == "cloudTTS" && reloaded.ttsCloudModels.count == 1 && reloaded.ttsCloudSelectedModelId == saved.id
            s.removeCloudTTSModel(saved.id)
            check(keyStored && keyNotInMeta && parsed?.name == saved.name && reloadOK
                  && s.ttsCloudModels.isEmpty && s.ttsEngineKind == "system" && s.ttsCloudAPIKey(for: saved.id).isEmpty,
                  "P2 云端 TTS 预设：API Key 仅存 native-api-keys.json、meta.json 不泄露，持久化/重载归一与删除清理正确")
        }
    }
}
#endif
