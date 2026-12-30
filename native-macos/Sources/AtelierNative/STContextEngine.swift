import Foundation

// MARK: - STcontext 独立预设引擎
// 对应 dsh-tavern 的 STcontext 插件：独立预设库、可选独立通道/模型、完整可见历史生成/重生成。
// 与 Atelier 普通会话预设解耦：装配提示词时不读取当前会话预设 / 全局预设正则，只使用 STcontext 预设、
// 角色卡、世界书、记忆/RAG（可关）、全局+卡片正则和 STcontext 预设内嵌正则。

struct STContextConfig: Hashable {
    var enabled: Bool = false
    var activePresetId: String = ""
    var useIndependentModel: Bool = false
    var providerId: String = ""
    var modelId: String = ""
    /// true = 完整可见历史（不做 Token 预算裁剪、忽略上下文压缩截止点，等价 DSH Tavern STcontext）。
    var useFullVisibleHistory: Bool = true
    /// 是否附带已启用插件的 beforePrompt 注入（例如叙事阻尼器、剧情罗盘）。
    var injectPluginPrompts: Bool = true
    /// 是否附带命运之骰状态与最近权威检定结果。
    var injectDiceResults: Bool = true
    /// 是否附带前台写作 Skill 目录与已加载正文。
    var injectForegroundSkills: Bool = true
    /// 是否附带记忆增强与 RAG 文档（完整历史模式下也可关闭以节省上下文）。
    var injectMemoryAndRAG: Bool = true

    static func parse(_ raw: Any?) -> STContextConfig {
        let d = JSONField.dict(raw)
        var c = STContextConfig()
        c.enabled = JSONField.bool(d["enabled"], default: false)
        c.activePresetId = JSONField.string(d["activePresetId"])
        c.useIndependentModel = JSONField.bool(d["useIndependentModel"], default: false)
        c.providerId = JSONField.string(d["providerId"])
        c.modelId = JSONField.string(d["modelId"])
        c.useFullVisibleHistory = JSONField.bool(d["useFullVisibleHistory"], default: true)
        c.injectPluginPrompts = JSONField.bool(d["injectPluginPrompts"], default: true)
        c.injectDiceResults = JSONField.bool(d["injectDiceResults"], default: true)
        c.injectForegroundSkills = JSONField.bool(d["injectForegroundSkills"], default: true)
        c.injectMemoryAndRAG = JSONField.bool(d["injectMemoryAndRAG"], default: true)
        return c
    }

    func toDict() -> [String: Any] {
        [
            "enabled": enabled,
            "activePresetId": activePresetId,
            "useIndependentModel": useIndependentModel,
            "providerId": providerId,
            "modelId": modelId,
            "useFullVisibleHistory": useFullVisibleHistory,
            "injectPluginPrompts": injectPluginPrompts,
            "injectDiceResults": injectDiceResults,
            "injectForegroundSkills": injectForegroundSkills,
            "injectMemoryAndRAG": injectMemoryAndRAG
        ]
    }
}

enum STContextEngine {
    /// PresetInfo → library.json 存储字典（与普通预设字段保持兼容，另存于 stContextPresets 键）。
    static func presetToStoredDict(_ p: PresetInfo) -> [String: Any]? {
        var d: [String: Any] = [
            "id": p.id, "name": p.name, "temperature": p.temperature, "topP": p.topP,
            "systemPrompt": p.systemPrompt, "authorNote": ["content": p.authorNote, "depth": p.authorNoteDepth, "role": p.authorNoteRole],
            "worldInfo": p.worldEntries.map { loreDict($0) },
            "usePresetSampling": p.usePresetSampling, "contextBudgetRatio": p.contextBudgetRatio,
            "topK": p.topK, "minP": p.minP,
            "frequencyPenalty": p.frequencyPenalty, "presencePenalty": p.presencePenalty,
            "repetitionPenalty": p.repetitionPenalty, "stopSequences": p.stopSequences
        ]
        if let seed = p.seed { d["seed"] = seed }
        if !p.regexScripts.isEmpty { d["regexScripts"] = RegexRuleCodec.storedArray(p.regexScripts) }
        if !p.postProcessing.isEmpty { d["post_processing"] = p.postProcessing }
        if p.maxTokens > 0 { d["max_tokens"] = p.maxTokens; d["openai_max_tokens"] = p.maxTokens }
        d["prompts"] = p.prompts.map { item -> [String: Any] in
            var pd: [String: Any] = [
                "id": item.id, "identifier": item.identifier, "name": item.name, "role": item.role,
                "content": item.content, "enabled": item.enabled,
                "injection_position": item.injectionPosition, "injection_depth": item.injectionDepth
            ]
            if item.marker { pd["marker"] = true }
            if item.forbidOverwrite { pd["forbid_overwrite"] = true; pd["forbid_overrides"] = true }
            return pd
        }
        return d
    }

    static func presetFromStoredDict(_ p: [String: Any]) -> PresetInfo? {
        let pid = JSONField.string(p["id"])
        guard !pid.isEmpty else { return nil }
        let anRaw = p["authorNote"]
        let authorNote: String
        if let anDict = anRaw as? [String: Any] { authorNote = JSONField.string(anDict["content"]) }
        else { authorNote = JSONField.string(anRaw) }
        return PresetInfo(
            id: pid,
            name: JSONField.string(p["name"], default: "STcontext 预设"),
            temperature: JSONField.double(p["temperature"], default: 0.8),
            topP: JSONField.double(p["topP"], default: 0.95),
            systemPrompt: JSONField.string(p["systemPrompt"]),
            authorNote: authorNote,
            worldEntries: ShardParsing.parseLoreEntries(from: p["worldInfo"], prefix: "\(pid)-wi"),
            prompts: ShardParsing.parsePresetPrompts(p["prompts"], presetId: pid),
            usePresetSampling: JSONField.bool(p["usePresetSampling"], default: true),
            contextBudgetRatio: max(0.1, min(0.7, JSONField.double(p["contextBudgetRatio"], default: 0.35))),
            topK: max(0, JSONField.int(p["topK"], default: 0)),
            minP: max(0, min(1, JSONField.double(p["minP"], default: 0))),
            frequencyPenalty: max(-2, min(2, JSONField.double(p["frequencyPenalty"], default: 0))),
            presencePenalty: max(-2, min(2, JSONField.double(p["presencePenalty"], default: 0))),
            repetitionPenalty: max(0.5, min(2, JSONField.double(p["repetitionPenalty"], default: 1.0))),
            seed: p["seed"] == nil ? nil : JSONField.int(p["seed"], default: 0),
            stopSequences: JSONField.list(p["stopSequences"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
            regexScripts: RegexRuleCodec.parseRules(p["regexScripts"], idPrefix: "stcontext-\(pid)-regex"),
            postProcessing: JSONField.string(p["postProcessing"]).isEmpty ? JSONField.string(p["post_processing"]) : JSONField.string(p["postProcessing"]),
            maxTokens: max(0, JSONField.int(p["maxTokens"] ?? p["max_tokens"] ?? p["openai_max_tokens"], default: 0)),
            authorNoteDepth: max(0, JSONField.int((p["authorNote"] as? [String: Any])?["depth"], default: 4)),
            authorNoteRole: {
                let an = (p["authorNote"] as? [String: Any]) ?? [:]
                if let s = an["role"] as? String, !s.isEmpty { return s }
                switch JSONField.int(an["role"], default: 0) {
                case 1: return "user"
                case 2: return "assistant"
                default: return "system"
                }
            }()
        )
    }

    private static func loreDict(_ e: LoreEntry) -> [String: Any] {
        var d: [String: Any] = [
            "id": e.id, "comment": e.title, "keys": e.keys, "content": e.content,
            "enabled": e.enabled, "constant": e.constant,
            "position": e.position, "depth": e.depth, "role": e.role, "order": e.order,
            "probability": e.probability, "group": e.group, "groupWeight": e.groupWeight,
            "sticky": e.sticky, "cooldown": e.cooldown, "delay": e.delay,
            "caseSensitive": e.caseSensitive, "wholeWord": e.wholeWord,
            "excludeRecursion": e.excludeRecursion, "preventRecursion": e.preventRecursion,
            "vectorized": e.vectorized
        ]
        if !e.secondaryKeys.isEmpty { d["secondaryKeys"] = e.secondaryKeys; d["selectiveLogic"] = e.selectiveLogic }
        if !e.triggers.isEmpty { d["triggers"] = e.triggers }
        if !e.automationId.isEmpty { d["automationId"] = e.automationId }
        if e.groupOverride { d["groupOverride"] = true }
        if e.useGroupScoring { d["useGroupScoring"] = true }
        if !e.groupScoring.isEmpty { d["groupScoring"] = e.groupScoring }
        if e.delayUntilRecursion > 0 { d["delayUntilRecursion"] = e.delayUntilRecursion }
        return d
    }
}

// MARK: - Store：预设库管理 / 独立模型 / 提示词构建与生成

extension Store {
    // MARK: STcontext 预设库

    var activeSTContextPreset: PresetInfo? {
        stContextPresets.first(where: { $0.id == stContextConfig.activePresetId }) ?? stContextPresets.first
    }

    /// 保存 STcontext 配置到 meta.json（设置窗口与工具台控件的统一落盘入口）。
    @discardableResult
    func saveSTContextSettings() -> Bool {
        persistMetaSettings()
    }

    @discardableResult
    func importSTContextPresetJSON(_ data: Data, fallbackName: String = "STcontext 预设") -> PresetInfo? {
        guard var preset = parsePresetJSON(data, fallbackName: fallbackName, idPrefix: "stcontext") else {
            stContextNotice = "无法解析该 JSON：请选择 SillyTavern 或 dsh-tavern 的 chat completion 预设文件。"
            return nil
        }
        preset.name = uniquePresetName(preset.name, among: stContextPresets)
        stContextPresets.append(preset)
        stContextConfig.activePresetId = preset.id
        stContextConfig.enabled = true
        _ = persistLibrary()
        _ = persistMetaSettings()
        stContextNotice = "已导入 STcontext 预设「\(preset.name)」：\(preset.prompts.count) 个提示词块、\(preset.worldEntries.count) 条预设世界书。"
        return preset
    }

    func exportSTContextPresetJSON(_ preset: PresetInfo) -> Data? {
        exportPresetJSON(preset)
    }

    @discardableResult
    func deleteSTContextPreset(_ id: String) -> Bool {
        let before = stContextPresets.count
        stContextPresets.removeAll { $0.id == id }
        guard stContextPresets.count != before else { return false }
        if stContextConfig.activePresetId == id {
            stContextConfig.activePresetId = stContextPresets.first?.id ?? ""
        }
        _ = persistLibrary()
        _ = persistMetaSettings()
        stContextNotice = "已移除 STcontext 预设。"
        return true
    }

    @discardableResult
    func renameSTContextPreset(_ id: String, to newName: String) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = stContextPresets.firstIndex(where: { $0.id == id }) else { return false }
        stContextPresets[idx].name = trimmed
        _ = persistLibrary()
        stContextNotice = "已重命名为「\(trimmed)」。"
        return true
    }

    /// 设置页 / 工具台切换当前 STcontext 预设时调用：同步 activePresetId 并落盘。
    func selectSTContextPreset(_ id: String) {
        guard stContextPresets.contains(where: { $0.id == id }) else { return }
        stContextConfig.activePresetId = id
        _ = persistMetaSettings()
        stContextLastBuildSummary = ""
        stContextPreviewText = ""
        stContextDiagnostics = nil
    }

    // MARK: 独立模型解析

    var stContextEffectiveModelName: String {
        if stContextConfig.useIndependentModel {
            let m = stContextConfig.modelId.trimmingCharacters(in: .whitespacesAndNewlines)
            return m.isEmpty ? "未选择独立模型" : m
        }
        return currentModelForSession
    }

    /// 解析 STcontext 本次生成所用通道 / 模型 / 密钥；失败时写入 stContextNotice。
    func stContextModelConfig() -> (provider: ProviderConfig, model: String, apiKey: String)? {
        let model: String
        let provider: ProviderConfig?
        if stContextConfig.useIndependentModel {
            model = stContextConfig.modelId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty else {
                stContextNotice = "已开启独立模型，但还没有选择 STcontext 模型。请到「STcontext 引擎」选择通道与模型。"
                return nil
            }
            provider = providers.first(where: { $0.id == stContextConfig.providerId }) ?? providerForModel(model)
        } else {
            model = currentModelForSession.trimmingCharacters(in: .whitespacesAndNewlines)
            provider = providerForModel(model)
        }
        guard !model.isEmpty, let provider else {
            stContextNotice = "没有可用的模型通道，请先在「模型与 API」中配置通道。"
            return nil
        }
        let key = resolveAPIKey(for: provider)
        if provider.protocolName.lowercased() != "ollama" && key.trimmingCharacters(in: .whitespaces).isEmpty && !isLocalBaseURL(provider.baseURL) {
            stContextNotice = "STcontext 使用通道「\(provider.name)」缺少 API Key，请先到「模型与 API」填写。"
            return nil
        }
        return (provider, model, key)
    }

    // MARK: 独立提示词装配

    /// STcontext 生效正则：全局 + 卡片（含会话覆盖）+ STcontext 预设内嵌规则；不混入普通会话预设的正则。
    func stContextRegexRules(for session: SessionItem?) -> [TextRule] {
        var out = textRules
        let overrides = session?.regexOverrides ?? [:]
        if let card = characters.first(where: { $0.id == session?.characterId }) {
            for (idx, var rule) in card.regexScripts.enumerated() {
                if let ov = overrides["card#\(idx)"] { rule.enabled = ov }
                out.append(rule)
            }
        }
        return out
    }

    private func stContextDiceInjection(for session: SessionItem?) -> PromptInjection? {
        guard let session else { return nil }
        var lines: [String] = ["当前命运点：\(session.fatePoints)（0-9）。"]
        let recent = Array(session.autoCheckResults.suffix(3))
        if recent.isEmpty {
            lines.append("当前还没有已结算的权威检定结果。")
        } else {
            lines.append("最近检定结果（必须尊重这些真骰结果，不要改写成败）：")
            for r in recent {
                lines.append("• \(r.displayLine)（\(r.outcome)）\(r.detail.isEmpty ? "" : " · \(r.detail)")")
            }
        }
        return PromptInjection(
            id: "stcontext-dice-state",
            title: "命运之骰状态",
            content: lines.joined(separator: "\n"),
            priority: 80,
            position: "system",
            depth: 0,
            role: "system",
            maxTokens: 260
        )
    }

    private func stContextInjections(for session: SessionItem?) -> [PromptInjection] {
        var out: [PromptInjection] = []
        // 剧情指引 / 自动检定 / 剧本 / 罗盘 / NPC 档案等当前会话注入
        out.append(contentsOf: activePromptInjections(for: session).filter { !$0.id.hasPrefix("auto-check-") })
        if stContextConfig.injectDiceResults, let dice = stContextDiceInjection(for: session) {
            out.append(dice)
        }
        if stContextConfig.injectPluginPrompts {
            out.append(contentsOf: pluginManager.beforePromptInjections())
        }
        return out
    }

    /// 用 STcontext 预设组装提示词（不读取普通会话预设；不修改主 promptDiagnostics）。
    func buildSTContextPrompt(
        character: CharacterCard,
        session: SessionItem?,
        history: [ChatMessage],
        extraInstruction: String = "",
        generationType: String = "stcontext",
        modelOverride: String? = nil
    ) -> PromptBuilder.Result? {
        guard let preset = activeSTContextPreset else {
            stContextNotice = "还没有 STcontext 预设，请先在「STcontext 引擎」导入 SillyTavern / dsh-tavern 预设 JSON。"
            return nil
        }
        let persona = userPersonas.first(where: { $0.id == (session?.contextBinding?.personaId ?? defaultPersonaId) }) ?? userPersonas.first
        let bindingWorldIds = session?.contextBinding?.worldBookIds ?? []
        var effectiveHistory = history
        if !stContextConfig.useFullVisibleHistory,
           let cutoff = session?.compactedThroughMessageId, !cutoff.isEmpty,
           let ci = effectiveHistory.firstIndex(where: { $0.id == cutoff }) {
            effectiveHistory = Array(effectiveHistory.suffix(from: ci + 1))
        }
        let useMemory = stContextConfig.injectMemoryAndRAG && memoryEnhancement
        let useRag = stContextConfig.injectMemoryAndRAG && ragEnabled
        let emptyEmb: (query: [Double]?, world: [String: [Double]], rag: [String: [Double]]) = (nil, [:], [:])
        let embCtx = (useMemory || useRag) ? embeddingPromptContext(for: effectiveHistory) : emptyEmb
        let fgSkills: Store.ForegroundSkillBlocks = stContextConfig.injectForegroundSkills
            ? foregroundSkillPromptBlocks(for: session)
            : Store.ForegroundSkillBlocks(catalog: "", block: "")
        let model = modelOverride ?? stContextEffectiveModelName
        let result = PromptEngine.assemble(PromptEngine.Input(
            card: character,
            preset: preset,
            userName: persona?.name ?? personaName,
            userDescription: persona?.description ?? "",
            history: effectiveHistory,
            contextLength: contextLength,
            extraInstruction: extraInstruction,
            worldBooks: worldBooks,
            sessionWorldBookIds: bindingWorldIds,
            memorySummary: useMemory ? (session?.memorySummary ?? "") : "",
            memoryBook: useMemory ? (session?.memoryBook ?? []) : [],
            ragDocuments: useRag ? ragDocuments : [],
            sessionMacroVariables: session?.macroVariables ?? [:],
            globalMacroVariables: globalMacroVariables,
            extensions: extensions,
            textRules: stContextRegexRules(for: session),
            model: model,
            contextBudgetRatio: preset.usePresetSampling ? preset.contextBudgetRatio : contextBudgetRatio,
            ragTopK: ragTopK,
            vectorEnabled: vectorSearchEnabled,
            sessionMessages: effectiveHistory,
            loreScanDepth: loreScanDepth,
            loreBudgetRatio: loreBudgetRatio,
            loreMaxEntries: loreMaxEntries,
            loreRecursive: loreRecursive,
            generationType: generationType,
            mvuSnapshot: MvuEngine.buildContextPrompt(statData: session?.mvuStatData ?? [:], external: character.parsedDshTavernExtension()),
            mvuStatData: session?.mvuStatData ?? [:],
            worldEmbeddings: embCtx.world,
            ragEmbeddings: embCtx.rag,
            injections: stContextInjections(for: session),
            writingSkillBlock: fgSkills.block,
            writingSkillCatalog: fgSkills.catalog,
            fullVisibleHistory: stContextConfig.useFullVisibleHistory,
            activeAutomationIds: Set(activeAutomationIdsText.split(whereSeparator: { ",， ".contains($0) }).map { String($0) })
        ))
        stContextDiagnostics = result.diagnostics
        stContextLastBuildSummary = makeSTContextSummary(result, model: model, preset: preset, inputCount: effectiveHistory.count)
        return result
    }

    private func makeSTContextSummary(_ result: PromptBuilder.Result, model: String, preset: PresetInfo, inputCount: Int) -> String {
        let d = result.diagnostics
        let dropped = d?.droppedHistory ?? result.droppedHistoryCount
        let est = d?.estimatedTokens ?? 0
        let maxCtx = d?.maxContextTokens ?? contextLength
        let lore = d?.matchedLore ?? result.matchedLoreTitles
        let historyMode = stContextConfig.useFullVisibleHistory ? "完整可见历史（不裁剪）" : "按预算裁剪"
        return "预设《\(preset.name)》 · 模型 \(model) · \(historyMode) · 输入 \(inputCount) 条消息 → 装填 \(result.messages.count) 条 · 裁剪历史 \(dropped) 条 · 预估 \(est)/\(maxCtx) tokens · 命中世界书 \(lore.isEmpty ? "无" : lore.joined(separator: "、"))"
    }

    private func stContextPreviewText(for result: PromptBuilder.Result) -> String {
        var parts: [String] = []
        for (i, m) in result.messages.enumerated() {
            parts.append("【\(i + 1) · \(m.role)】\n\(m.content)")
        }
        let full = parts.joined(separator: "\n\n")
        return full.count > 12000 ? String(full.prefix(12000)) + "\n\n…（预览已截断）" : full
    }

    /// 预览 STcontext 将发送给模型的完整提示词（只更新 STcontext 诊断，不影响主提示词诊断）。
    func refreshSTContextPreview() {
        guard let card = currentCharacter, let session = currentSession, !session.characterId.hasPrefix("group:") else {
            stContextNotice = "请先打开一个单角色会话，再预览 STcontext 提示词。"
            return
        }
        guard let built = buildSTContextPrompt(character: card, session: session, history: session.messages) else { return }
        stContextPreviewText = stContextPreviewText(for: built)
        stContextNotice = "已预览 STcontext 提示词：\(built.messages.count) 条消息，\(stContextLastBuildSummary)。"
    }

    // MARK: 完整历史生成 / 重生成

    /// 用 STcontext 独立预设引擎生成下一楼（regenerate=false）或重生成最后一楼（regenerate=true）。
    /// 可选独立通道/模型、完整可见历史（默认）、不混入普通会话预设。
    func generateWithSTContext(regenerate: Bool) {
        guard !isGenerating else {
            stContextNotice = "正在生成中，请稍候。"
            return
        }
        guard stContextConfig.enabled else {
            stContextNotice = "STcontext 引擎未启用：请在面板中打开总开关后再生成。"
            return
        }
        guard let preset = activeSTContextPreset else {
            stContextNotice = "还没有 STcontext 预设，请先导入 SillyTavern / dsh-tavern 预设 JSON。"
            return
        }
        guard let session = currentSession, !session.isArchived else {
            stContextNotice = "当前没有进行中的会话，无法用 STcontext 生成。"
            return
        }
        guard !session.characterId.hasPrefix("group:") else {
            stContextNotice = "STcontext 当前仅支持单角色会话；群聊仍使用普通预设或群聊引擎。"
            return
        }
        guard let character = currentCharacter else {
            stContextNotice = "当前会话没有关联人物卡。"
            return
        }
        guard let (provider, model, key) = stContextModelConfig() else { return }

        let keyAtStart = session.key
        let extra = consumePendingSystemInstruction("")
        let target: GenerationTarget
        let history: [ChatMessage]
        let genType: String

        if regenerate {
            guard let assistantIndex = session.messages.lastIndex(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
                stContextNotice = "最后一楼不是角色回复，无法用 STcontext 重生成。"
                return
            }
            captureAutoCheckpoint("STcontext 重生成前")
            autoCheckContinuationDepth = 0
            let targetMessageId = session.messages[assistantIndex].id
            mutateSession(key: session.key) { s in
                s.autoCheckResults.removeAll { $0.messageId == targetMessageId }
            }
            rebuildMvuState(sessionKey: session.key, excludingMessageId: targetMessageId)
            emitTimelineEvent(.regenerate, sessionKey: session.key)
            let refreshed = sessions.first(where: { $0.key == session.key }) ?? session
            history = refreshed.messages.enumerated().filter { $0.offset != assistantIndex }.map { $0.element }
            target = .regenerate(messageIndex: assistantIndex)
            genType = "regenerate"
        } else {
            if session.messages.isEmpty {
                stContextNotice = "当前会话还没有任何消息；请先载入开场白或发送一条消息，再用 STcontext 生成下一楼。"
                return
            }
            captureAutoCheckpoint("STcontext 生成前")
            autoCheckContinuationDepth = 0
            let refreshed = sessions.first(where: { $0.key == session.key }) ?? session
            history = refreshed.messages
            target = .append
            genType = "stcontext"
        }

        let live = sessions.first(where: { $0.key == keyAtStart }) ?? session
        guard let built = buildSTContextPrompt(
            character: character,
            session: live,
            history: history,
            extraInstruction: extra,
            generationType: genType,
            modelOverride: model
        ) else { return }

        // STcontext 生成时同步主诊断与诊断面板，方便在「诊断」页核对实际发送内容。
        promptDiagnostics = built.diagnostics
        lastPromptMessages = built.messages
        stContextDiagnostics = built.diagnostics
        stContextPreviewText = stContextPreviewText(for: built)
        beginGeneration(
            sessionKey: keyAtStart,
            target: target,
            prompt: built,
            provider: provider,
            model: model,
            apiKey: key,
            scoutContext: nil,
            samplingPreset: preset
        )
        stContextNotice = "已用 STcontext 预设《\(preset.name)》\(regenerate ? "重生成最后一楼" : "生成下一楼")：模型 \(model)，\(stContextConfig.useFullVisibleHistory ? "完整可见历史" : "预算裁剪")，装填 \(built.messages.count) 条消息。"
    }

    /// 清空当前 STcontext 预览结果（不改预设库）。
    func clearSTContextPreview() {
        stContextPreviewText = ""
        stContextLastBuildSummary = ""
        stContextDiagnostics = nil
        stContextNotice = ""
    }
}
