#if ATELIER_SELF_TEST
import Foundation

enum STContextWorkbenchSelfTests {
    @MainActor
    static func run(check: (Bool, String) -> Void) {
        testSTContextEngine(check)
        testCardWorkbenchPersistence(check)
    }

    @MainActor
    private static func makeIsolatedStore() -> Store? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-stcontext-selftest-\(UUID().uuidString)")
        let shards = dir.appendingPathComponent("shards")
        do {
            try FileManager.default.createDirectory(at: shards.appendingPathComponent("characters"), withIntermediateDirectories: true)
            try "{}".data(using: .utf8)?.write(to: shards.appendingPathComponent("meta.json"))
            try "{}".data(using: .utf8)?.write(to: shards.appendingPathComponent("library.json"))
        } catch { return nil }
        setenv("ATELIER_DATA_DIR", dir.path, 1)
        let store = Store()
        unsetenv("ATELIER_DATA_DIR")
        return store
    }

    // MARK: STcontext 独立预设引擎

    @MainActor
    private static func testSTContextEngine(_ check: (Bool, String) -> Void) {
        guard let iso = makeIsolatedStore() else {
            check(false, "STcontext 自检：无法创建隔离 Store")
            return
        }
        let card = CharacterCard(
            id: "char-stcontext", name: "星尘", description: "{{char}}住在钟楼里。", personality: "安静", scenario: "雨夜",
            firstMessage: "欢迎来到钟楼。", alternateGreetings: [], tags: ["测试"], avatarURL: nil, portraitURL: nil,
            loreEntries: [], creatorNotes: ""
        )
        _ = iso.saveCharacterCard(card)
        let regularPreset = PresetInfo(
            id: "regular-preset-marker", name: "普通预设", temperature: 0.8, topP: 0.95,
            systemPrompt: "MAIN_PRESET_SYSTEM_MARKER", authorNote: "MAIN_PRESET_AUTHOR_MARKER",
            worldEntries: [], prompts: [PresetPromptItem(id: "rp-1", identifier: "main", name: "普通主提示", role: "system", content: "MAIN_PRESET_SYSTEM_MARKER", enabled: true, injectionPosition: 0, injectionDepth: 4, marker: false, forbidOverwrite: false)],
            usePresetSampling: true, contextBudgetRatio: 0.35, topK: 0, minP: 0, frequencyPenalty: 0, presencePenalty: 0, repetitionPenalty: 1, seed: nil, stopSequences: [], regexScripts: [], postProcessing: ""
        )
        iso.presets = [regularPreset]
        iso.activePresetId = regularPreset.id
        _ = iso.persistLibrary()
        _ = iso.startWithGreeting(nil, for: card)
        // 导入独立 ST 预设：只进入 stContextPresets，不混入普通 presets
        let stJSON: [String: Any] = [
            "name": "审核测试 ST 预设",
            "temperature": 0.65,
            "systemPrompt": "ST_SYSTEM_PROMPT_MARKER",
            "authorNote": ["content": "ST_AUTHOR_NOTE_MARKER"],
            "prompts": [
                ["identifier": "main", "name": "ST 主提示", "role": "system", "content": "ST_MAIN_BLOCK_MARKER {{char}}", "enabled": true, "injection_position": 0, "injection_depth": 4],
                ["identifier": "jailbreak", "name": "ST 越狱", "role": "system", "content": "ST_JAILBREAK_MARKER", "enabled": true, "injection_position": 0, "injection_depth": 0]
            ],
            "prompt_order": [["identifier": "main", "enabled": true], ["identifier": "jailbreak", "enabled": true]],
            "worldInfo": [["uid": 1, "key": ["钟楼"], "keysecondary": [], "comment": "钟楼设定", "content": "ST_WORLDINFO_MARKER", "constant": true, "selective": false, "order": 100, "position": 0, "disable": false, "depth": 4, "probability": 100, "useProbability": true]],
            "extensions": ["regex_scripts": [["id": "st-rx-1", "scriptName": "ST 正则", "findRegex": "测试触发词", "replaceString": "测试替换词", "trimStrings": [], "placement": [2], "disabled": false, "markdownOnly": true, "promptOnly": false, "runOnEdit": true, "substituteRegex": 0]]]
        ]
        let stData = try? JSONSerialization.data(withJSONObject: stJSON)
        let imported = stData.flatMap { iso.importSTContextPresetJSON($0, fallbackName: "fallback-st") }
        check(imported != nil && iso.stContextPresets.count == 1 && iso.presets.count == 1 && iso.presets.first?.id == regularPreset.id,
              "STcontext：导入 SillyTavern 预设只进入独立 stContextPresets，不污染普通预设库")
        check(imported?.prompts.first(where: { $0.identifier == "main" })?.content.contains("ST_MAIN_BLOCK_MARKER") == true
              && (imported?.worldEntries.count ?? 0) >= 1 && (imported?.regexScripts.count ?? 0) >= 1
              && iso.stContextConfig.enabled && iso.stContextConfig.activePresetId == imported?.id,
              "STcontext：解析 prompts / prompt_order / 预设世界书 / 内嵌正则，导入后自动选中并启用")
        let exported = imported.flatMap { iso.exportSTContextPresetJSON($0) }
        let exportedObj = exported.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        check(exportedObj["name"] as? String == "审核测试 ST 预设" && (exportedObj["prompts"] as? [[String: Any]])?.count == 2,
              "STcontext：独立预设可导出为 SillyTavern 风格 JSON")

        // 独立模型解析（本地 Ollama 通道，无需 Key）
        iso.providers = [ProviderConfig(id: "st-local", name: "本地 ST 测试通道", protocolName: "ollama", baseURL: "http://127.0.0.1:11434", models: ["qwen-test"])]
        iso.stContextConfig.useIndependentModel = true
        iso.stContextConfig.providerId = "st-local"
        iso.stContextConfig.modelId = "qwen-test"
        let cfg = iso.stContextModelConfig()
        check(cfg?.provider.id == "st-local" && cfg?.model == "qwen-test" && iso.stContextEffectiveModelName == "qwen-test",
              "STcontext：独立通道与模型解析不依赖当前会话模型")

        // 构造长会话：完整可见历史不裁剪，且不混入普通预设
        guard let key = iso.currentSession?.key else {
            check(false, "STcontext 自检：未能创建会话")
            return
        }
        var msgs: [ChatMessage] = []
        for i in 1...14 {
            let role = i % 2 == 1 ? "user" : "assistant"
            msgs.append(ChatMessage(id: "hist-\(i)", role: role, content: "HIST_MARKER_\(i) " + String(repeating: "长文本。", count: 18), createdAt: isoNowString()))
        }
        iso.mutateSession(key: key) { s in
            s.messages = msgs
            s.fatePoints = 4
            s.autoCheckResults = [AutoCheckResult(id: "chk-st", at: isoNowString(), messageId: "hist-14", ability: "观察", target: 14, roll: 15, modifier: 2, total: 17, success: true, outcome: "成功", difficulty: "普通", detail: "发现暗门", source: "tag")]
        }
        iso.contextLength = 256
        iso.stContextConfig.useFullVisibleHistory = true
        iso.stContextConfig.injectDiceResults = true
        iso.stContextConfig.injectPluginPrompts = true
        let builtFull = iso.buildSTContextPrompt(character: card, session: iso.currentSession, history: msgs, generationType: "stcontext")
        let fullText = builtFull?.messages.map { "\($0.role):\($0.content)" }.joined(separator: "\n") ?? ""
        let fullDropped = builtFull?.diagnostics?.droppedHistory ?? builtFull?.droppedHistoryCount ?? -1
        let lastKept = fullText.contains("HIST_MARKER_14") && fullText.contains("HIST_MARKER_1")
        let noRegular = !fullText.contains("MAIN_PRESET_SYSTEM_MARKER") && !fullText.contains("MAIN_PRESET_AUTHOR_MARKER")
        let hasST = fullText.contains("ST_MAIN_BLOCK_MARKER") && fullText.contains("ST_JAILBREAK_MARKER")
        let hasDice = fullText.contains("命运之骰状态") && fullText.contains("发现暗门") || fullText.contains("当前命运点：4")
        check(builtFull != nil && fullDropped == 0 && lastKept && noRegular && hasST && hasDice,
              "STcontext：完整可见历史装配保留全部 14 条历史（裁剪 0 条），只用 ST 预设、不混入普通预设，并附带骰子状态")

        // 关闭完整历史后应按小预算裁剪
        iso.stContextConfig.useFullVisibleHistory = false
        let builtBudget = iso.buildSTContextPrompt(character: card, session: iso.currentSession, history: msgs, generationType: "stcontext")
        let budgetDropped = builtBudget?.diagnostics?.droppedHistory ?? builtBudget?.droppedHistoryCount ?? 0
        check(builtBudget != nil && budgetDropped > 0,
              "STcontext：关闭完整可见历史后按上下文预算裁剪（裁剪 \(budgetDropped) 条）")

        // 预览不影响主提示词诊断
        iso.promptDiagnostics = nil
        iso.stContextConfig.useFullVisibleHistory = true
        iso.refreshSTContextPreview()
        check(iso.stContextPreviewText.contains("ST_MAIN_BLOCK_MARKER") && iso.stContextDiagnostics != nil && iso.promptDiagnostics == nil,
              "STcontext：提示词预览写入独立诊断，不覆盖主会话 promptDiagnostics")

        // 禁用开关的生成入口保护（不会发起网络）
        iso.stContextConfig.enabled = false
        iso.generateWithSTContext(regenerate: false)
        check(iso.stContextNotice.contains("未启用") && !iso.isGenerating,
              "STcontext：总开关关闭时拒绝生成并给出提示，不会误触普通发送")

        // 落盘重读：stContextPresets 与 stContext 配置保留
        iso.stContextConfig.enabled = true
        iso.stContextConfig.useIndependentModel = true
        iso.stContextConfig.providerId = "st-local"
        iso.stContextConfig.modelId = "qwen-test"
        _ = iso.saveSTContextSettings()
        _ = iso.persistLibrary()
        iso.loadFromDisk()
        check(iso.stContextPresets.count == 1 && iso.stContextPresets.first?.name == "审核测试 ST 预设"
              && iso.stContextConfig.enabled && iso.stContextConfig.useIndependentModel
              && iso.stContextConfig.providerId == "st-local" && iso.stContextConfig.modelId == "qwen-test"
              && iso.stContextConfig.useFullVisibleHistory,
              "STcontext：独立预设库与配置写入 library.json / meta.json，重载后完整恢复")
    }

    // MARK: 卡片工作台：多会话历史 / 提案 / 目标卡 / 持久化

    @MainActor
    private static func testCardWorkbenchPersistence(_ check: (Bool, String) -> Void) {
        guard let iso = makeIsolatedStore() else {
            check(false, "卡片工作台自检：无法创建隔离 Store")
            return
        }
        let cardA = CharacterCard(id: "wb-card-a", name: "角色甲", description: "甲", personality: "", scenario: "", firstMessage: "甲开场", alternateGreetings: [], tags: ["甲"], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "")
        let cardB = CharacterCard(id: "wb-card-b", name: "角色乙", description: "乙", personality: "", scenario: "", firstMessage: "乙开场", alternateGreetings: [], tags: ["乙"], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "")
        _ = iso.saveCharacterCard(cardA)
        _ = iso.saveCharacterCard(cardB)
        _ = iso.persistLibrary()

        iso.cardEditorId = cardA.id
        iso.openCardWorkbench(cardId: cardA.id)
        guard let conv1 = iso.cardWorkbenchActiveId else {
            check(false, "卡片工作台自检：openCardWorkbench 未创建活动对话")
            return
        }
        check(iso.workspaceMode == .cardWorkbench && iso.showCardWorkbench && iso.cardWorkbenchMessages.isEmpty && iso.cardWorkbenchProposals.isEmpty && iso.cardWorkbenchTargetCardId == cardA.id,
              "卡片工作台：openCardWorkbench 新建持久化对话并切换到独立工作区模式")
        iso.appendCardWorkbenchMessage(WorkbenchMessage(role: "user", content: "把开场白改得更有悬念"))
        iso.appendCardWorkbenchMessage(WorkbenchMessage(role: "assistant", content: "我先读取这张卡。"))
        let action = WorkbenchAction(id: "wb-act-1", kind: .cardPatch, title: "修改开场白", targetId: cardA.id, summary: "增加悬念", before: "甲开场", after: "雨夜里，门开了。", payload: ["field": "firstMessage", "value": "雨夜里，门开了。"])
        iso.cardWorkbenchProposals = [action]
        iso.syncActiveCardWorkbenchConversation(persist: true)
        let saved1 = iso.cardWorkbenchConversations.first(where: { $0.id == conv1 })
        check(saved1?.messages.count == 2 && saved1?.proposals.count == 1 && saved1?.title.contains("把开场白改得更有悬念") == true,
              "卡片工作台：消息、提案与自动标题同步写入活动对话")

        // 目标卡切换：工具按工作台目标卡而不是当前游玩卡解析
        iso.setCardWorkbenchTargetCard(cardB.id)
        iso.cardWorkbenchTargetCardId = cardB.id
        let readRes = iso.executeTool(name: "read_card", argumentsJSON: "{}", sessionKey: "__none__", sink: .card)
        check(iso.cardWorkbenchTargetCard()?.id == cardB.id && readRes.ok && readRes.output.contains("角色乙"),
              "卡片工作台：Agent 工具按工作台目标卡解析（无游玩会话也能读取目标卡）")

        // 多会话历史切换与持久化重读
        iso.newCardWorkbenchConversation(targetCardId: cardA.id)
        let conv2 = iso.cardWorkbenchActiveId
        check(iso.cardWorkbenchConversations.count == 2 && iso.cardWorkbenchMessages.isEmpty && conv2 != conv1,
              "卡片工作台：新建改卡对话保留旧对话历史并清空当前消息")
        iso.appendCardWorkbenchMessage(WorkbenchMessage(role: "user", content: "检查 MVU"))
        iso.selectCardWorkbenchConversation(conv1)
        check(iso.cardWorkbenchMessages.count == 2 && iso.cardWorkbenchProposals.count == 1 && iso.cardWorkbenchTargetCardId == cardB.id,
              "卡片工作台：切换历史对话恢复对应消息、提案与目标卡")
        iso.persistCardWorkbench()
        let wbURL = iso.cardWorkbenchFileURL
        let exists = FileManager.default.fileExists(atPath: wbURL.path)
        iso.loadFromDisk()
        let restoredActive = iso.cardWorkbenchConversations.first(where: { $0.id == iso.cardWorkbenchActiveId })
        check(exists && iso.cardWorkbenchConversations.count == 2 && restoredActive?.messages.count == 2
              && restoredActive?.proposals.first?.id == "wb-act-1" && restoredActive?.targetCardId == cardB.id,
              "卡片工作台：对话历史、提案与目标卡写入 shards/card-workbench.json 并在重载后恢复")

        iso.selectCardWorkbenchConversation(conv2 ?? "")
        iso.deleteCardWorkbenchConversation(conv2 ?? "")
        check(iso.cardWorkbenchConversations.count == 1 && iso.cardWorkbenchActiveId == conv1,
              "卡片工作台：删除对话后自动切换到剩余历史")

        iso.exitCardWorkbench()
        check(iso.workspaceMode == .play && !iso.showCardWorkbench,
              "卡片工作台：返回游玩恢复主界面模式且保留历史")
    }
}
#endif
