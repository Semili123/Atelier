import AppKit
import Foundation
import JavaScriptCore
import SwiftUI
import UniformTypeIdentifiers

extension Store {
    func applyQuickPhrase(_ phrase: QuickPhrase) {
        guard !isGenerating else { return }
        draftText += phrase.text
    }

    func applyQuickCommand(_ command: QuickCommand) {
        guard !isGenerating else { return }
        if command.mode == "fill" {
            let piece = command.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty {
                draftText = draftText.isEmpty ? piece : draftText + "\n" + piece
            }
            return
        }
        if command.mode == "direct" {
            if command.rewrite, isLastMessageAssistant {
                regenerateLast(extraInstruction: command.prompt)
                return
            }
            let text = command.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty || !command.name.isEmpty else { return }
            sendMessage(text.isEmpty ? "（\(command.name)）" : text, extraInstruction: command.prompt)
        }
    }

    func sendCurrentDraft() {
        var text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // P1-08：placement 3（斜杠命令）正则在命令识别/执行前作用于以 / 开头的输入。
        if text.hasPrefix("/"), let session = currentSession {
            let rules = resolvedRegexRules(for: session)
            let identity = RegexIdentity(charName: currentCharacter?.name ?? currentGroup?.name ?? "角色", userName: personaName)
            text = RegexTextEngine.apply(text, rules: rules, placement: 3, depth: 0, isMarkdown: false, identity: identity)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.hasPrefix("/") {
            // P1-11：优先执行酒馆扩展 registerSlashCommand 注册的命令。
            let first = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).first.map(String.init) ?? ""
            let name = String(first.drop(while: { $0 == "/" }))
            if !name.isEmpty, STExtensionRuntime.shared.registeredSlashNames.contains(name) {
                draftText = ""
                executeSTExtensionSlash(text, name: name, store: self)
                return
            }
        }
        if StScriptEngine.isStScriptInput(text, extraCommands: pluginManager.registeredSlashCommands()) {
            draftText = ""
            executeStScript(text)
            return
        }
        sendMessage(text)
    }

    func sendMessage(_ rawText: String, extraInstruction: String = "") {
        guard !isGenerating else { return }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, activePreSendGate == nil, preSendGateSettings.enabled,
           (currentSession?.messages.filter { $0.role == "assistant" && !$0.excludeFromContext }.count ?? 0) > 0,
           currentSession?.isArchived == false, (currentSession.map { !$0.characterId.hasPrefix("group:") } ?? false), autoCheckContinuationDepth == 0 {
            let keyAtStart = currentSession?.key
            let baseExtra = extraInstruction
            Task { @MainActor [weak self] in
                guard let self else { return }
                let gateExtra = await self.runPreSendGateIfNeeded(text: text, extraInstruction: baseExtra)
                guard self.currentSession?.key == keyAtStart, !self.isGenerating else { return }
                self.draftText = ""
                self.performSendMessageNow(text, extraInstruction: gateExtra ?? baseExtra)
            }
            return
        }
        performSendMessageNow(rawText, extraInstruction: extraInstruction)
    }

    private func performSendMessageNow(_ rawText: String, extraInstruction: String = "") {
        guard !isGenerating else { return }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let session = currentSession else {
            statusBanner = "请先选择一个会话。"
            return
        }
        guard !session.isArchived else {
            statusBanner = "归档会话只读，请选择进行中的会话再继续对话。"
            return
        }
        if isGeneratingCandidates {
            candidateTask?.cancel()
            candidateTask = nil
            isGeneratingCandidates = false
            candidateReplies = []
        }
        if isEnhancingPrompt { cancelPromptEnhancement() }
        let mergedExtra = consumePendingSystemInstruction(extraInstruction)
        if session.characterId.hasPrefix("group:") {
            sendGroupMessage(rawText, extraInstruction: mergedExtra)
            return
        }
        guard let character = currentCharacter else {
            statusBanner = "当前没有可用人物卡。"
            return
        }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        autoCheckContinuationDepth = 0

        captureAutoCheckpoint("发送前 · \(session.messages.count) 条消息")
        let now = FormattingHelpers.nowISO()
        let attachedImages = pendingUserImages
        let userMsg = ChatMessage(id: "msg-\(UUID().uuidString.lowercased())", role: "user", content: text, createdAt: now, imageURLs: attachedImages.map(\.url), imageRefs: attachedImages.map(\.ref))
        mutateSession(key: session.key) { s in
            s.messages.append(userMsg)
            s.updatedAt = now
            if s.title.isEmpty || s.title == "新对话" {
                s.title = String(text.replacingOccurrences(of: "\n", with: " ").prefix(24))
            }
        }
        guard let updated = sessions.first(where: { $0.key == session.key }) else { return }
        guard persistSession(key: session.key) else {
            // P2-03：写盘失败（例如分片被外部修改）时回滚内存里的新消息，避免内存与磁盘分叉后继续请求模型。
            mutateSession(key: session.key) { s in
                s.messages.removeAll { $0.id == userMsg.id }
                s.updatedAt = session.updatedAt
            }
            return
        }
        pluginManager.emit("message_sent", payload: ["text": text, "messageId": userMsg.id, "role": "user"])
        emitSTEvent("message_sent", text: text, extra: ["messageId": userMsg.id])
        if !attachedImages.isEmpty { pendingUserImages.removeAll() }
        draftText = ""
        clearCandidateReplies()
        let built = buildPromptForCurrent(character: character, session: updated, history: updated.messages, extraInstruction: mergedExtra)
        beginGeneration(
            sessionKey: session.key,
            target: .append,
            prompt: built,
            provider: provider,
            model: model,
            apiKey: key,
            scoutContext: ForegroundSkillScoutContext(character: character, history: updated.messages, extraInstruction: mergedExtra, generationType: "normal")
        )
    }

    func regenerateLast(extraInstruction: String = "") {
        guard !isGenerating else { return }
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "归档会话只读，无法重新生成。"
            return
        }
        let extraInstruction = consumePendingSystemInstruction(extraInstruction)
        if session.characterId.hasPrefix("group:") {
            regenerateLastGroup(extraInstruction: extraInstruction)
            return
        }
        guard let assistantIndex = session.messages.lastIndex(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
            statusBanner = "最后一条不是角色回复，无法重新生成。"
            return
        }
        guard let character = currentCharacter else { return }
        guard let (provider, model, key) = validateProviderAndKey() else { return }

        captureAutoCheckpoint("重新生成前")
        autoCheckContinuationDepth = 0
        let targetMessageId = session.messages[assistantIndex].id
        mutateSession(key: session.key) { s in
            s.autoCheckResults.removeAll { $0.messageId == targetMessageId }
        }
        rebuildMvuState(sessionKey: session.key, excludingMessageId: targetMessageId)
        emitTimelineEvent(.regenerate, sessionKey: session.key)
        guard let refreshed = sessions.first(where: { $0.key == session.key }) else { return }
        let history = refreshed.messages.enumerated().filter { $0.offset != assistantIndex }.map { $0.element }
        let built = buildPromptForCurrent(character: character, session: refreshed, history: history, extraInstruction: extraInstruction, generationType: "regenerate")
        beginGeneration(
            sessionKey: session.key,
            target: .regenerate(messageIndex: assistantIndex),
            prompt: built,
            provider: provider,
            model: model,
            apiKey: key,
            scoutContext: ForegroundSkillScoutContext(character: character, history: history, extraInstruction: extraInstruction, generationType: "regenerate")
        )
    }

    /// P1-09：/trigger 指令入口 —— 不追加玩家消息，直接基于当前历史生成下一楼回复。
    func triggerGeneration(extraInstruction: String = "") {
        guard !isGenerating else { return }
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "当前会话不可生成。"
            return
        }
        let extra = consumePendingSystemInstruction(extraInstruction)
        if session.characterId.hasPrefix("group:") {
            guard let group = currentGroup, let speaker = chooseGroupSpeaker(group, text: "", explicit: nil, queueNatural: true) else {
                statusBanner = "群聊没有可用成员可触发回复。"
                return
            }
            guard let (provider, model, key) = validateProviderAndKey() else { return }
            var g = group
            g.currentSpeakerId = speaker.id
            updateGroup(g)
            captureAutoCheckpoint("触发回复前 · \(session.displayTitle)")
            let built = buildGroupPrompt(group: g, session: session, speaker: speaker, history: session.messages, extraInstruction: extra)
            promptDiagnostics = built.diagnostics
            pendingSpeakerName = speaker.name
            beginGeneration(sessionKey: session.key, target: .append, prompt: built, provider: provider, model: model, apiKey: key)
            return
        }
        guard let character = currentCharacter else {
            statusBanner = "当前没有可用人物卡。"
            return
        }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        autoCheckContinuationDepth = 0
        captureAutoCheckpoint("触发回复前 · \(session.displayTitle)")
        let built = buildPromptForCurrent(character: character, session: session, history: session.messages, extraInstruction: extra)
        promptDiagnostics = built.diagnostics
        beginGeneration(sessionKey: session.key, target: .append, prompt: built, provider: provider, model: model, apiKey: key)
    }

    /// 紧接最后一条角色回复继续续写（SillyTavern Continue）。
    ///
    /// 实测部分上游（DeepSeek-Flash-1214 代理）对“完整上下文 + 末尾续写指令”会返回
    /// content_filter；而直接把对话截到该条 assistant 消息、末尾不再追加任何 user/system
    /// 指令时，模型会自然接着写下去。因此默认续写不再发送额外指令；只有调用方显式提供
    /// 附加指令时才走原路径。
    func continueLastMessage(extraInstruction: String = "") {
        guard !isGenerating else { return }
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "归档会话只读，无法续写。"
            return
        }
        if session.characterId.hasPrefix("group:") {
            continueLastGroup(extraInstruction: extraInstruction)
            return
        }
        guard let idx = session.messages.lastIndex(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
            statusBanner = "还没有角色回复可以续写。"
            return
        }
        guard let character = currentCharacter else { return }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        captureAutoCheckpoint("续写前")
        let combinedExtra = consumePendingSystemInstruction(extraInstruction)
        // 仅保留到被续写的那条 assistant 消息，确保请求末尾是 assistant 且上下文连贯。
        let history = Array(session.messages.prefix(through: idx))
        let built = buildPromptForCurrent(
            character: character,
            session: session,
            history: history,
            extraInstruction: combinedExtra,
            generationType: "continue"
        )
        clearCandidateReplies()
        beginGeneration(
            sessionKey: session.key,
            target: .continueLast(messageIndex: idx),
            prompt: built,
            provider: provider,
            model: model,
            apiKey: key,
            scoutContext: ForegroundSkillScoutContext(character: character, history: history, extraInstruction: combinedExtra, generationType: "continue")
        )
    }

    /// 兼容旧入口（快捷回复 / STScript 的 /impersonate）：统一走「生成候选项」。
    func impersonateNext(extraInstruction: String = "") {
        generateCandidateReplies(extraInstruction: extraInstruction)
    }

    /// 「生成候选项」：以玩家身份并行生成 2–3 条候选发言，点击候选项填入输入框。
    func generateCandidateReplies(extraInstruction: String = "") {
        if candidateDisplayMode != "legacy" {
            generateStructuredCandidates(mode: candidateDisplayMode, extraInstruction: extraInstruction)
            return
        }
        generateCandidateRepliesLegacy(extraInstruction: extraInstruction)
    }

    func generateCandidateRepliesLegacy(extraInstruction: String = "") {
        guard !isGenerating, !isGeneratingCandidates else { return }
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "归档会话只读，无法生成候选发言。"
            return
        }

        guard let last = lastAssistantMessage else {
            statusBanner = "还没有角色回复，无法生成候选发言。"
            return
        }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        let sessionKey = session.key
        let who = resolvedPersonaName(for: session)
        let charName = resolvedCharacterName(for: session)
        let baseText = resolveIdentityText(MessageTextSanitizer.displayText(last.content), sessionKey: sessionKey)
        guard !baseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            statusBanner = "最后一条角色回复没有可用正文，无法生成候选发言。"
            return
        }
        let scriptExtra: String = scriptCandidateExtra(for: session)
        let mergedExtra = scriptExtra.isEmpty ? extraInstruction : (extraInstruction.isEmpty ? scriptExtra : extraInstruction + "\n" + scriptExtra)
        let extra = consumePendingSystemInstruction(mergedExtra)
        let preset = currentPreset
        let baseTemp = max(0.3, min(1.2, preset?.temperature ?? 0.9))
        let topP = preset?.topP ?? 0.95
        let temps = [baseTemp, min(1.15, baseTemp + 0.12), max(0.4, baseTemp - 0.08)]
        let tails = CandidateEngine.tailLengths
        isGeneratingCandidates = true
        candidateReplies = []
        statusBanner = "正在生成候选发言…"
        candidateTask?.cancel()
        candidateTask = Task { [weak self] in
            guard let self else { return }
            var collected: [String] = []
            await withTaskGroup(of: (Int, String?).self) { group in
                for i in 0..<3 {
                    let tail = tails[i]
                    let temp = temps[i]
                    group.addTask {
                        let result = await CandidateEngine.generateOne(
                            provider: provider, apiKey: key, model: model,
                            userName: who, charName: charName, lastAssistantText: baseText,
                            tailLength: tail, temperature: temp, topP: topP,
                            maxTokens: 320, extraInstruction: extra
                        )
                        return (i, result)
                    }
                }
                var buffer: [Int: String] = [:]
                for await (i, r) in group { if let r { buffer[i] = r } }
                for i in 0..<3 { if let r = buffer[i] { collected.append(r) } }
            }
            if collected.isEmpty, !Task.isCancelled {
                // 兜底：更短上下文 + 两个温度再试一次，提高上游审核抖动时的成功率。
                await withTaskGroup(of: String?.self) { group in
                    for temp in [0.9, 1.0] {
                        group.addTask {
                            await CandidateEngine.generateOne(
                                provider: provider, apiKey: key, model: model,
                                userName: who, charName: charName, lastAssistantText: baseText,
                                tailLength: 420, temperature: temp, topP: topP,
                                maxTokens: 260, extraInstruction: ""
                            )
                        }
                    }
                    var buffer: [String] = []
                    for await r in group { if let r { buffer.append(r) } }
                    collected = buffer
                }
            }
            self.isGeneratingCandidates = false
            self.candidateTask = nil
            guard !Task.isCancelled, self.currentSession?.key == sessionKey else { return }
            var unique: [String] = []
            for r in collected where !unique.contains(where: { CandidateEngine.isSimilar($0, r) }) {
                unique.append(r)
            }
            if unique.isEmpty {
                self.statusBanner = "候选发言未生成：上游内容审核拦截或模型没有返回可用正文，可重试或切换模型。"
                return
            }
            self.candidateReplies = unique
            if self.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.draftText = unique[0]
            }
            self.statusBanner = "已生成 \(unique.count) 条候选发言，点击候选项可填入输入框。"
        }
    }

    /// 点击候选项：填入输入框，保留候选条以便切换。
    func applyCandidate(_ index: Int) {
        guard candidateReplies.indices.contains(index) else { return }
        draftText = candidateReplies[index]
        statusBanner = "已填入候选项，可修改后发送。"
    }

    func clearCandidateReplies() {
        candidateReplies = []
        structuredCandidates = []
        isGeneratingCandidates = false
    }

    func cancelPromptEnhancement() {
        enhanceTask?.cancel()
        enhanceTask = nil
        if isEnhancingPrompt { isEnhancingPrompt = false }
    }

    /// 「增强提示词」：把输入框里已写好的草稿改写得更自然、更有画面感，同时保留原意。
    /// 成功后写回输入框供用户继续修改；不会自动发送，也不会改动对话记录。
    func enhanceDraftPrompt() {
        guard !isGenerating, !isEnhancingPrompt else { return }
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "归档会话只读，无法增强提示词。"
            return
        }

        let original = draftText
        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            statusBanner = "请先在输入框写下想表达的意思，再点「增强提示词」。"
            return
        }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        let sessionKey = session.key
        let who = resolvedPersonaName(for: session)
        let charName = resolvedCharacterName(for: session)
        let preset = currentPreset
        let topP = preset?.topP ?? 0.95
        let maxTokens = max(320, min(1000, trimmed.count * 2 + 80))
        isEnhancingPrompt = true
        enhanceTask?.cancel()
        statusBanner = "正在增强提示词…"
        enhanceTask = Task { [weak self] in
            guard let self else { return }
            let result = await PromptEnhancer.enhance(
                provider: provider,
                apiKey: key,
                model: model,
                userName: who,
                characterName: charName,
                draft: trimmed,
                temperature: 0.6,
                topP: topP,
                maxTokens: maxTokens
            )
            guard !Task.isCancelled else { return }
            let stillSameSession = self.currentSession?.key == sessionKey
            self.isEnhancingPrompt = false
            self.enhanceTask = nil
            guard stillSameSession else { return }
            if let result, !result.isEmpty {
                if self.draftText == original {
                    self.draftText = result
                    self.statusBanner = "已增强输入内容，可继续修改后发送。"
                } else {
                    self.statusBanner = "草稿已修改，未覆盖当前输入；可再次点击增强。"
                }
            } else {
                self.statusBanner = "增强提示词失败：上游内容审核拦截或模型没有返回可用正文。"
            }
        }
    }

    private func makePromptSummary(prompt: PromptBuilder.Result, model: String, level: ThinkingLevel, reasoningMode: String?, streaming: Bool) -> PromptSummary {
        PromptSummary(
            messageCount: prompt.messages.count,
            systemPromptChars: prompt.systemPromptChars,
            matchedLoreTitles: prompt.matchedLoreTitles,
            droppedHistoryCount: prompt.droppedHistoryCount,
            model: model,
            generatedAt: FormattingHelpers.nowISO(),
            streamed: streaming,
            thinking: level == .off ? "关闭" : "\(level.rawValue)（\(reasoningMode ?? "-")）"
        )
    }

    func beginGeneration(
        sessionKey: String,
        target: GenerationTarget,
        prompt: PromptBuilder.Result,
        provider: ProviderConfig,
        model: String,
        apiKey: String,
        scoutContext: ForegroundSkillScoutContext? = nil,
        samplingPreset: PresetInfo? = nil
    ) {
        let preset = samplingPreset ?? currentPreset
        let level = thinkingLevel
        let streaming = streamEnabled
        let proto = provider.protocolName.lowercased()
        let reasoningMode: String?
        let reasoningEffort: String?
        let thinkingBudget: Int?
        if level == .off {
            reasoningMode = nil
            reasoningEffort = nil
            thinkingBudget = nil
        } else if proto == "anthropic" {
            reasoningMode = "anthropic"
            reasoningEffort = level.apiEffort
            thinkingBudget = level.thinkingBudget
        } else if proto == "ollama" {
            reasoningMode = "ollama"
            reasoningEffort = level.apiEffort
            thinkingBudget = nil
        } else if proto == "gemini" || proto == "vertex" {
            reasoningMode = "gemini"
            reasoningEffort = level.apiEffort
            thinkingBudget = level.thinkingBudget
        } else {
            // OpenAI 兼容接口：沿用 meta.json 的 thinkingMode（effort / thinking）。
            reasoningMode = thinkingMode
            reasoningEffort = level.apiEffort
            thinkingBudget = level.thinkingBudget
        }
        let usePresetSampling = preset?.usePresetSampling ?? true
        let cfg = ChatStreamConfig(
            provider: provider,
            apiKey: apiKey,
            model: model,
            temperature: usePresetSampling ? (preset?.temperature ?? 0.85) : 0.85,
            topP: usePresetSampling ? (preset?.topP ?? 0.95) : 0.95,
            maxTokens: (preset?.maxTokens ?? 0) > 0 ? preset?.maxTokens : nil,
            stream: streaming,
            reasoningMode: reasoningMode,
            reasoningEffort: reasoningEffort,
            thinkingBudget: thinkingBudget,
            topK: usePresetSampling ? preset?.effectiveTopK : nil,
            minP: usePresetSampling ? preset?.effectiveMinP : nil,
            frequencyPenalty: usePresetSampling ? preset?.effectiveFrequencyPenalty : nil,
            presencePenalty: usePresetSampling ? preset?.effectivePresencePenalty : nil,
            repetitionPenalty: usePresetSampling ? preset?.effectiveRepetitionPenalty : nil,
            seed: usePresetSampling ? preset?.seed : nil,
            stopSequences: usePresetSampling ? (preset?.effectiveStopSequences ?? []) : [],
            thinkingDisabled: level == .off
        )
        isGenerating = true
        generationStartTime = Date()
        generationFirstTokenTime = nil
        currentGenerationModel = model
        currentGenerationIsStream = streaming
        currentGenerationPromptTurns = prompt.messages
        streamingText = ""
        streamingReasoning = ""
        streamBuffer = ""
        streamReasoningBuffer = ""
        lastUsageTokens = nil
        lastStreamPublish = .distantPast
        clearCompletionPulse()
        statusBanner = nil
        pluginManager.emit("generation_started", payload: ["model": model, "chatId": sessionKey])
        STScriptAutoRunner.shared.run(event: "generation_started", store: self)
        var activePrompt = prompt
        promptSummary = makePromptSummary(prompt: activePrompt, model: model, level: level, reasoningMode: reasoningMode, streaming: streaming)

        generationTask = Task { [weak self] in
            guard let self else { return }
            if let scout = scoutContext {
                let scouted = await self.scoutForegroundSkills(sessionKey: sessionKey, context: scout, provider: provider, model: model, apiKey: apiKey)
                if !scouted {
                    let latestUser = scout.history.last(where: { $0.role == "user" })?.content ?? ""
                    self.applyForegroundSkillMentionFallback(sessionKey: sessionKey, latestText: latestUser)
                }
                if let idx = self.sessions.firstIndex(where: { $0.key == sessionKey }) {
                    activePrompt = self.buildPromptForCurrent(character: scout.character, session: self.sessions[idx], history: scout.history, extraInstruction: scout.extraInstruction, generationType: scout.generationType)
                    self.promptSummary = self.makePromptSummary(prompt: activePrompt, model: model, level: level, reasoningMode: reasoningMode, streaming: streaming)
                }
            }
            do {
                if cfg.stream {
                    let stream = ChatEngine.stream(
                        config: cfg,
                        messages: activePrompt.messages,
                        onReasoning: { reasoning in self.absorbStreamReasoning(reasoning) },
                        onUsage: { input, output in self.lastUsageTokens = (input, output) }
                    )
                    for try await delta in stream {
                        if Task.isCancelled { throw CancellationError() }
                        self.absorbStreamDelta(delta)
                    }
                    if Task.isCancelled { throw CancellationError() }
                    self.flushStreamText()
                    let full = self.streamBuffer
                    guard !full.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw ChatEngineError.emptyResponse
                    }
                    self.finishGeneration(sessionKey: sessionKey, target: target, text: full, stopped: false, reasoning: self.streamReasoningBuffer)
                } else {
                    let full = try await ChatEngine.completeWithUsage(config: cfg, messages: activePrompt.messages)
                    if let usage = full.usage { self.lastUsageTokens = (input: usage.input, output: usage.output) }
                    if Task.isCancelled { throw CancellationError() }
                    self.streamBuffer = full.text
                    self.flushStreamText()
                    guard !full.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw ChatEngineError.emptyResponse
                    }
                    self.finishGeneration(sessionKey: sessionKey, target: target, text: full.text, stopped: false, reasoning: self.streamReasoningBuffer)
                }
            } catch is CancellationError {
                self.flushStreamText()
                self.finishGeneration(sessionKey: sessionKey, target: target, text: self.streamBuffer, stopped: true, reasoning: self.streamReasoningBuffer)
            } catch let urlError as URLError where urlError.code == .cancelled {
                self.flushStreamText()
                self.finishGeneration(sessionKey: sessionKey, target: target, text: self.streamBuffer, stopped: true, reasoning: self.streamReasoningBuffer)
            } catch {
                self.flushStreamText()
                let partial = self.streamBuffer
                let usable = UpstreamNoiseFilter.strip(partial)
                if usable.isEmpty {
                    self.isGenerating = false
                    self.generationTask = nil
                    self.streamingText = ""
                    self.streamBuffer = ""
                    self.statusBanner = "生成失败：\(error.localizedDescription)"
                } else {
                    self.finishGeneration(sessionKey: sessionKey, target: target, text: partial, stopped: false, reasoning: self.streamReasoningBuffer)
                    if self.statusBanner == nil {
                        self.statusBanner = "生成中断，已保留已生成内容：\(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func absorbStreamDelta(_ delta: String) {
        if generationFirstTokenTime == nil { generationFirstTokenTime = Date() }
        streamBuffer += delta
        let now = Date()
        // 约 60fps 刷新正文，避免高频 token 更新导致卡顿，也不再以 20fps 阶梯式追赶。
        if now.timeIntervalSince(lastStreamPublish) >= 1.0 / 60.0 {
            streamingText = streamBuffer
            lastStreamPublish = now
        }
    }

    private func flushStreamText() {
        if streamingText != streamBuffer { streamingText = streamBuffer }
        if streamingReasoning != streamReasoningBuffer { streamingReasoning = streamReasoningBuffer }
    }

    private func absorbStreamReasoning(_ delta: String) {
        streamReasoningBuffer += delta
        if streamingReasoning != streamReasoningBuffer { streamingReasoning = streamReasoningBuffer }
    }

    func stopGenerating() {
        generationTask?.cancel()
        cancelPromptEnhancement()
        if isGeneratingCandidates {
            candidateTask?.cancel()
            candidateTask = nil
            isGeneratingCandidates = false
            statusBanner = "已停止生成候选项。"
        }
    }

    private func finishGeneration(sessionKey: String, target: GenerationTarget, text: String, stopped: Bool, reasoning: String = "") {
        recordGenerationPerf(text: text)
        let speaker = pendingSpeakerName ?? ""
        // P2-01：这条回复的 Token 用量（流式/非流式回调写入），并用真实 prompt_tokens 校准该模型的估算系数。
        let usageTokens = lastUsageTokens
        if let u = usageTokens, u.input > 0 {
            let estimatedPrompt = TokenEstimator.estimate(currentGenerationPromptTurns, model: currentGenerationModel)
            TokenEstimator.recordActualUsage(estimatedPromptTokens: estimatedPrompt, actualPromptTokens: u.input, model: currentGenerationModel)
        }
        // P1-08：placement 6（思考/推理）正则在存储思考正文前应用。
        var reasoningText = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        if !reasoningText.isEmpty, let session = sessions.first(where: { $0.key == sessionKey }) {
            let rules = resolvedRegexRules(for: session)
            let identity = RegexIdentity(charName: currentCharacter?.name ?? currentGroup?.name ?? "角色", userName: personaName)
            reasoningText = RegexTextEngine.apply(reasoningText, rules: rules, placement: 6, depth: 0, isMarkdown: false, identity: identity)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        defer {
            pendingSpeakerName = nil
            isGenerating = false
            generationTask = nil
            streamingText = ""
            streamingReasoning = ""
            streamBuffer = ""
            streamReasoningBuffer = ""
            lastUsageTokens = nil
            pluginManager.emit("generation_stopped", payload: ["chatId": sessionKey, "stopped": stopped])
            STScriptAutoRunner.shared.run(event: stopped ? "generation_stopped" : "generation_ended", store: self)
        }
        let rawTrimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutNoise = UpstreamNoiseFilter.strip(rawTrimmed)
        if withoutNoise.isEmpty {
            if stopped {
                statusBanner = "已停止生成。"
            } else if rawTrimmed.isEmpty {
                statusBanner = "模型没有返回任何正文内容。"
            } else {
                statusBanner = "上游模型拒绝了这次请求（可能是内容审核或服务端限制），未写入对话。可切换模型或稍后重试。"
            }
            return
        }
        let rawCleaned = withoutNoise
        let hooked = pluginManager.afterReply(applyExtensionAfterResponse(rawCleaned, speakerName: speaker), speakerName: speaker).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = resolveIdentityText(UpstreamNoiseFilter.strip(hooked), sessionKey: sessionKey).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            statusBanner = stopped ? "已停止生成。" : "模型没有返回任何正文内容。"
            return
        }
        // 扮演我：把生成结果放进输入框供玩家修改，不直接写入会话（与 SillyTavern Impersonate 一致）。
        if case .appendUser = target {
            draftText = cleaned
            statusBanner = stopped ? "已停止生成，已把已生成的部分保留到输入框。" : "已生成你的发言，可直接修改后点击发送。"
            return
        }
        let now = FormattingHelpers.nowISO()
        var didApply = false
        var generatedMessageId: String?
        mutateSession(key: sessionKey) { s in
            guard !s.isArchived else { return }
            switch target {
            case .append:
                let newId = "msg-\(UUID().uuidString.lowercased())"
                s.messages.append(ChatMessage(
                    id: newId,
                    role: "assistant",
                    content: cleaned,
                    createdAt: now,
                    speakerName: speaker,
                    reasoningContent: reasoningText,
                    inputTokens: usageTokens?.input ?? 0,
                    outputTokens: usageTokens?.output ?? 0
                ))
                generatedMessageId = newId
                didApply = true
            case .appendUser:
                break
            case .continueLast(let messageIndex):
                guard s.messages.indices.contains(messageIndex),
                      s.messages[messageIndex].role == "assistant",
                      !s.messages[messageIndex].excludeFromContext else { return }
                var targetMsg = s.messages[messageIndex]
                let merged = self.joinContinuation(existing: targetMsg.content, addition: cleaned)
                targetMsg.content = merged
                if let usageTokens {
                    targetMsg.inputTokens = usageTokens.input
                    targetMsg.outputTokens = usageTokens.output
                }
                if !targetMsg.alternatives.isEmpty, targetMsg.alternatives.indices.contains(targetMsg.alternativeIndex) {
                    targetMsg.alternatives[targetMsg.alternativeIndex] = merged
                }
                s.messages[messageIndex] = targetMsg
                generatedMessageId = targetMsg.id
                didApply = true
            case .regenerate(let messageIndex):
                guard s.messages.indices.contains(messageIndex),
                      s.messages[messageIndex].role == "assistant",
                      !s.messages[messageIndex].excludeFromContext else { return }
                var targetMsg = s.messages[messageIndex]
                var alts = targetMsg.alternatives.isEmpty ? [targetMsg.content] : targetMsg.alternatives
                alts.append(cleaned)
                targetMsg.alternatives = alts
                targetMsg.alternativeIndex = alts.count - 1
                targetMsg.content = cleaned
                targetMsg.reasoningContent = reasoningText
                targetMsg.inputTokens = usageTokens?.input ?? 0
                targetMsg.outputTokens = usageTokens?.output ?? 0
                if !speaker.isEmpty { targetMsg.speakerName = speaker }
                s.messages[messageIndex] = targetMsg
                generatedMessageId = targetMsg.id
                didApply = true
            }
            s.updatedAt = now
        }
        guard didApply else { return }
        settleMvu(sessionKey: sessionKey, messageId: generatedMessageId, persist: false)
        consumeGuidesAfterReply(sessionKey: sessionKey)
        _ = persistSession(key: sessionKey)
        if !stopped, let updated = self.sessions.first(where: { $0.key == sessionKey }) {
            let targetText = generatedMessageId.flatMap { gid in updated.messages.first(where: { $0.id == gid })?.content }
            let replyText = targetText ?? updated.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })?.content ?? ""
            let playerText = updated.messages.last(where: { $0.role == "user" && !$0.excludeFromContext })?.content ?? ""
            handleScriptAfterReply(sessionKey: sessionKey, replyText: replyText)
            pluginManager.emit("message_received", payload: ["text": replyText, "messageId": generatedMessageId ?? "", "role": "assistant"])
            STScriptAutoRunner.shared.run(event: "message_received", store: self)
            runLocalCompassBeatAudit(sessionKey: sessionKey, replyText: replyText, playerText: playerText)
            if updated.compassState.autoAudit, currentSession?.key == sessionKey {
                enqueueCompassModelAudit(manual: false)
            }
            recordMemorySnapshot(sessionKey: sessionKey, label: nil, force: false)
        }
        if !stopped, let mid = generatedMessageId {
            let allowContinue: Bool = {
                if case .append = target { return true }
                if case .regenerate = target { return true }
                return false
            }()
            let isGroup = sessions.first(where: { $0.key == sessionKey })?.characterId.hasPrefix("group:") ?? false
            maybeEnqueuePostReplyTasks(sessionKey: sessionKey, messageId: mid, allowAutoCheckContinue: allowContinue && !isGroup && !self.isGenerating)
        }
        if stopped {
            statusBanner = "已停止生成，已保留已生成内容。"
        } else {
            if galleryAutoIllustrate, let anchorId = generatedMessageId {
                startGalleryGeneration(auto: true, anchorMessageId: anchorId)
            }
            if autoNPCProfiles, let mid = generatedMessageId, let live = self.sessions.first(where: { $0.key == sessionKey }), !live.characterId.hasPrefix("group:") {
                generateNPCProfiles(for: live, messageId: mid, manual: false)
            }
            if let liveGroup = self.sessions.first(where: { $0.key == sessionKey }), liveGroup.characterId.hasPrefix("group:") {
                scheduleGroupAutoChainIfNeeded(sessionKey: sessionKey)
            }
            autoSpeakLastAssistantIfNeeded()
            flashCompletion("回复完成")
        }
    }

    /// 续写拼接：若模型把原文结尾又重复输出了一遍，剪掉重叠部分；英文单词相邻时补一个空格。
    private func joinContinuation(existing: String, addition: String) -> String {
        let add = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !add.isEmpty else { return existing }
        let maxOverlap = min(existing.count, add.count, 600)
        if maxOverlap >= 4 {
            for k in stride(from: maxOverlap, through: 4, by: -1) {
                let suffix = String(existing.suffix(k))
                if add.hasPrefix(suffix) {
                    let rest = String(add.dropFirst(k)).trimmingCharacters(in: .whitespacesAndNewlines)
                    return existing + rest
                }
            }
        }
        if let last = existing.unicodeScalars.last, let first = add.unicodeScalars.first,
           last.isASCII, first.isASCII,
           CharacterSet.letters.contains(last), CharacterSet.letters.contains(first) {
            return existing + " " + add
        }
        return existing + add
    }

    func switchAlternative(step: Int) {
        guard let id = lastAssistantMessage?.id else { return }
        switchAlternative(messageId: id, step: step)
    }

    /// 切换任意一条多版本消息的版本（消息 hover 操作条也复用此入口）。
    func switchAlternative(messageId: String, step: Int) {
        guard !isGenerating, let s = currentSession, !s.isArchived,
              let idx = s.messages.firstIndex(where: { $0.id == messageId }) else { return }
        var msg = s.messages[idx]
        guard msg.role == "assistant", msg.alternatives.count > 1 else { return }
        let next = min(max(msg.versionIndex + step, 0), msg.alternatives.count - 1)
        guard next != msg.versionIndex else { return }
        msg.alternativeIndex = next
        msg.content = msg.alternatives[next]
        let now = FormattingHelpers.nowISO()
        mutateSession(key: s.key) { session in
            session.messages[idx] = msg
            session.updatedAt = now
        }
        _ = persistSession(key: s.key)
        pluginManager.emit("message_swiped", payload: ["messageId": msg.id, "content": msg.content])
        emitSTEvent("message_swiped", text: msg.content, extra: ["messageId": msg.id])
        statusBanner = "已切换到版本 \(next + 1)/\(msg.alternatives.count)"
    }

    func copyLastAssistant() -> Bool {
        guard let msg = lastAssistantMessage else { return false }
        let copied = copyMessage(msg.id)
        if copied { statusBanner = "已复制最后一条角色回复。" }
        return copied
    }

    /// 取任意一条消息的可复制文本（清理显示用控制标签，保留当前选中的版本内容）。
    func copyableText(forMessageId messageId: String) -> String? {
        guard let msg = currentSession?.messages.first(where: { $0.id == messageId }) else { return nil }
        let shown = resolveIdentityText(MessageTextSanitizer.displayText(msg.content))
        return shown.isEmpty ? nil : shown
    }

    /// 复制任意一条消息（供消息 hover 操作条调用）。
    @discardableResult
    func copyMessage(_ messageId: String) -> Bool {
        guard currentSession?.messages.contains(where: { $0.id == messageId }) == true else {
            statusBanner = "未找到要复制的消息。"
            return false
        }
        guard let shown = copyableText(forMessageId: messageId) else {
            statusBanner = "这条消息没有可复制的正文。"
            return false
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(shown, forType: .string)
        statusBanner = "已复制这条消息。"
        return true
    }
}
