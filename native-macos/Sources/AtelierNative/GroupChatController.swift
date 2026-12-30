import Foundation

extension Store {
    var currentGroup: GroupInfo? {
        guard let cid = currentSession?.characterId, cid.hasPrefix("group:") else { return nil }
        let gid = String(cid.dropFirst("group:".count))
        return groups.first(where: { $0.id == gid })
    }

    func groupMembers(_ group: GroupInfo) -> [CharacterCard] {
        group.memberIds.compactMap { id in characters.first(where: { $0.id == id }) }
    }

    @discardableResult
    func createGroup(name: String, memberIds: [String]) -> GroupInfo? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, memberIds.count >= 2 else {
            statusBanner = "创建群聊至少需要 2 名成员。"
            return nil
        }
        let group = GroupInfo(id: "group-\(UUID().uuidString.lowercased().prefix(8))", name: trimmed, memberIds: memberIds, speakingMode: "roundRobin", currentSpeakerId: memberIds[0], combinedWorldBook: true, enableAllMembers: true)
        groups.append(group)
        _ = persistMetaSettings()
        openGroupSession(group)
        statusBanner = "已创建群聊「\(trimmed)」，共 \(memberIds.count) 名成员。"
        return group
    }

    func openGroupSession(_ group: GroupInfo) {
        let cid = "group:\(group.id)"
        if let existing = sessions.first(where: { $0.characterId == cid && !$0.isArchived }) {
            selectSession(existing)
            return
        }
        _ = createNewSession(for: cid, title: group.name)
    }

    func updateGroup(_ group: GroupInfo, persist: Bool = true) {
        if let i = groups.firstIndex(where: { $0.id == group.id }) {
            var g = group
            if !g.memberIds.contains(g.currentSpeakerId) { g.currentSpeakerId = g.memberIds.first ?? "" }
            groups[i] = g
            if persist { _ = persistMetaSettings() }
        }
    }

    func deleteGroup(_ group: GroupInfo) {
        let cid = "group:\(group.id)"
        let related = sessions.filter { $0.characterId == cid }
        for s in related { _ = deleteSession(s) }
        groups.removeAll { $0.id == group.id }
        _ = persistMetaSettings()
        statusBanner = "已删除群聊「\(group.name)」。"
    }

    func selectGroupSpeaker(_ groupId: String, speakerId: String) {
        guard let group = groups.first(where: { $0.id == groupId }) else { return }
        var g = group
        g.currentSpeakerId = speakerId
        updateGroup(g)
    }

    private func sessionLastSpeakerId(forGroup group: GroupInfo) -> String? {
        guard let s = currentSession, s.characterId == "group:\(group.id)" else { return nil }
        let lastName = s.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })?.speakerName ?? ""
        return groupMembers(group).first(where: { $0.name == lastName })?.id ?? group.currentSpeakerId
    }

    private func chooseGroupSpeaker(_ group: GroupInfo, text: String, explicit: String?) -> CharacterCard? {
        let members = groupMembers(group)
        guard !members.isEmpty else { return nil }
        if let explicit, let m = members.first(where: { $0.id == explicit }) { return m }
        // @点名 或直接写出成员名
        for m in members where text.contains("@\(m.name)") || text.contains("【\(m.name)】") { return m }
        if group.speakingMode == "manual" {
            return members.first(where: { $0.id == group.currentSpeakerId }) ?? members[0]
        }
        // P1-18：补齐 random / natural / pooled 发言策略。
        // random：按成员权重随机；natural：优先回应被提到名字/话题相关的成员，否则避开上一位；pooled：随机但尽量不连续同一人。
        func weightedPick(_ candidates: [CharacterCard], seed: Int) -> CharacterCard {
            guard !candidates.isEmpty else { return members[0] }
            let total = candidates.reduce(0) { $0 + max(1, group.memberWeights[$1.id] ?? 100) }
            var draw = seed % max(1, total)
            for m in candidates {
                draw -= max(1, group.memberWeights[m.id] ?? 100)
                if draw < 0 { return m }
            }
            return candidates[candidates.count - 1]
        }
        let seed = abs((text + "|" + String(Date().timeIntervalSince1970 * 1000)).hashValue)
        switch group.speakingMode {
        case "random":
            return weightedPick(members, seed: seed)
        case "pooled":
            let others = members.filter { $0.id != sessionLastSpeakerId(forGroup: group) }
            return weightedPick(others.isEmpty ? members : others, seed: seed)
        case "natural":
            // 名称出现在文本中最长的成员优先（如“阿雨，你怎么看”）。
            if let named = members.sorted(by: { $0.name.count > $1.name.count }).first(where: { !$0.name.isEmpty && text.contains($0.name) }) {
                return named
            }
            let others = members.filter { $0.id != sessionLastSpeakerId(forGroup: group) }
            return weightedPick(others.isEmpty ? members : others, seed: seed)
        default:
            break
        }
        if group.speakingMode == "roundRobin" || group.speakingMode == "auto" {
            let orderedIds = GroupChatEngine.orderedMembers(group, memberIds: members.map { $0.id })
            let ordered = orderedIds.compactMap { id in members.first(where: { $0.id == id }) }
            guard !ordered.isEmpty else { return members.first }
            if let cur = ordered.firstIndex(where: { $0.id == group.currentSpeakerId }) {
                let weights = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.offset, group.memberWeights[$0.element.id] ?? 100) })
                if group.speakingMode == "auto" || weights.values.contains(where: { $0 != 100 }) {
                    let idx = GroupChatEngine.nextSpeakerIndex(current: cur, order: Array(ordered.indices), weights: weights, seed: text.count * 31 + ordered.count)
                    return ordered[min(max(0, idx), ordered.count - 1)]
                }
                return ordered[(cur + 1) % ordered.count]
            }
            return ordered[0]
        }
        return members.first
    }

    func refreshGroupDiagnostics() {
        guard let session = currentSession, let group = currentGroup, let speaker = chooseGroupSpeaker(group, text: "", explicit: nil) else {
            statusBanner = "当前群聊没有可用成员。"
            return
        }
        let built = buildGroupPrompt(group: group, session: session, speaker: speaker, history: session.messages)
        promptDiagnostics = built.diagnostics
        statusBanner = "已生成群聊提示词诊断（发言者：\(speaker.name)）。"
    }

    func regenerateLastGroup(extraInstruction: String = "") {
        guard !isGenerating, let session = currentSession, !session.isArchived, let group = currentGroup else { return }
        guard let assistantIndex = session.messages.lastIndex(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
            statusBanner = "最后一条不是角色回复，无法重新生成。"
            return
        }
        let members = groupMembers(group)
        guard !members.isEmpty else { statusBanner = "群聊没有可用成员。"; return }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        let lastName = session.messages[assistantIndex].speakerName
        let speaker = members.first(where: { $0.name == lastName }) ?? members.first(where: { $0.id == group.currentSpeakerId }) ?? members[0]
        captureAutoCheckpoint("群聊重新生成前")
        let history = session.messages.enumerated().filter { $0.offset != assistantIndex }.map { $0.element }
        let built = buildGroupPrompt(group: group, session: session, speaker: speaker, history: history)
        promptDiagnostics = built.diagnostics
        pendingSpeakerName = speaker.name
        beginGeneration(sessionKey: session.key, target: .regenerate(messageIndex: assistantIndex), prompt: built, provider: provider, model: model, apiKey: key)
    }

    /// 群聊续写：接续最后一条群成员回复（与单聊 continueLastMessage 对齐）。
    func continueLastGroup(extraInstruction: String = "") {
        guard !isGenerating, let session = currentSession, !session.isArchived, let group = currentGroup else { return }
        guard let assistantIndex = session.messages.lastIndex(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
            statusBanner = "还没有角色回复可以续写。"
            return
        }
        let members = groupMembers(group)
        guard !members.isEmpty else { statusBanner = "群聊没有可用成员。"; return }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        let lastName = session.messages[assistantIndex].speakerName
        let speaker = members.first(where: { $0.name == lastName }) ?? members.first(where: { $0.id == group.currentSpeakerId }) ?? members[0]
        captureAutoCheckpoint("群聊续写前")
        let combinedExtra = consumePendingSystemInstruction(extraInstruction)
        // 与单聊一致：历史截止到被续写的 assistant 消息，保证模型自然接着写。
        let history = Array(session.messages.prefix(through: assistantIndex))
        let built = buildGroupPrompt(group: group, session: session, speaker: speaker, history: history, extraInstruction: combinedExtra)
        promptDiagnostics = built.diagnostics
        pendingSpeakerName = speaker.name
        clearCandidateReplies()
        beginGeneration(
            sessionKey: session.key,
            target: .continueLast(messageIndex: assistantIndex),
            prompt: built,
            provider: provider, model: model, apiKey: key
        )
    }

    func buildGroupPrompt(group: GroupInfo, session: SessionItem, speaker: CharacterCard, history: [ChatMessage], extraInstruction: String = "") -> PromptBuilder.Result {
        let members = groupMembers(group)
        var lines: [String] = []
        for m in members {
            var block = "【\(m.name)】"
            if !m.description.isEmpty { block += "\n" + m.description }
            if !m.personality.isEmpty { block += "\n性格：" + m.personality }
            if !m.scenario.isEmpty { block += "\n背景：" + m.scenario }
            if let extra = group.memberPersonas[m.id], !extra.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                block += "\n群聊人设补充：" + extra
            }
            lines.append(block)
        }
        // P1-17：enableAllMembers/combinedWorldBook 任一开启都合并全员世界书（原逻辑 enableAllMembers=true 反而清空）。
        let mergedLore = (group.combinedWorldBook || group.enableAllMembers) ? members.flatMap { $0.loreEntries } : speaker.loreEntries
        // 保留当前发言者自己的完整角色卡资料，群聊成员列表作为补充追加，不再用成员列表覆盖说话者本身。
        var speakerDesc = speaker.description.trimmingCharacters(in: .whitespacesAndNewlines)
        speakerDesc += (speakerDesc.isEmpty ? "" : "\n\n") + "群聊「\(group.name)」成员如下：\n" + lines.joined(separator: "\n\n")
        let syntheticCard = CharacterCard(
            id: speaker.id, name: speaker.name,
            description: speakerDesc,
            personality: speaker.personality,
            scenario: speaker.scenario.isEmpty ? "多人角色群聊场景，当前发言者：\(speaker.name)" : speaker.scenario,
            firstMessage: speaker.firstMessage,
            alternateGreetings: speaker.alternateGreetings,
            tags: speaker.tags, avatarURL: speaker.avatarURL, portraitURL: speaker.portraitURL,
            loreEntries: mergedLore, creatorNotes: speaker.creatorNotes,
            systemPrompt: speaker.systemPrompt,
            postHistoryInstructions: speaker.postHistoryInstructions,
            exampleDialogues: speaker.exampleDialogues,
            depthPrompt: speaker.depthPrompt, depthPromptDepth: speaker.depthPromptDepth, depthPromptRole: speaker.depthPromptRole,
            characterVersion: speaker.characterVersion,
            sourceCharacterBookName: speaker.sourceCharacterBookName,
            regexScripts: speaker.regexScripts, externalDshTavernJSON: speaker.externalDshTavernJSON,
            externalTavernHelperJSON: speaker.externalTavernHelperJSON, externalCreator: speaker.externalCreator
        )
        let basePreset = currentPreset ?? PresetInfo(id: "group-default", name: "群聊默认", temperature: 0.8, topP: 0.95, systemPrompt: PromptBuilder.defaultSystemPrompt, authorNote: "", worldEntries: [])
        var groupPreset = basePreset
        let baseText = basePreset.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? PromptBuilder.defaultSystemPrompt : basePreset.systemPrompt
        let speakerNames = members.map { $0.name }.joined(separator: "、")
        let groupInstruction = "这是多人角色群聊，成员：\(speakerNames)。每条历史消息若带【名字】前缀表示该成员发言。本轮只以【\(speaker.name)】的身份和口吻回复，不要替其他成员或玩家发言，不要写成员名字列表式的旁白。"
        groupPreset.systemPrompt = baseText + "\n\n" + groupInstruction
        groupPreset.prompts = groupPreset.prompts.map { item in
            // 群聊中不让预设里的单个 {{char}} 宏覆盖为群名；PromptEngine 用当前发言者作为 char 名。
            item
        }
        let persona = userPersonas.first(where: { $0.id == (session.contextBinding?.personaId ?? defaultPersonaId) }) ?? userPersonas.first
        let fgSkillBlocks = foregroundSkillPromptBlocks(for: session)
        return PromptEngine.assemble(PromptEngine.Input(
            card: syntheticCard, preset: groupPreset,
            userName: persona?.name ?? personaName, userDescription: persona?.description ?? "",
            history: history, contextLength: contextLength, extraInstruction: extraInstruction,
            worldBooks: worldBooks, sessionWorldBookIds: session.contextBinding?.worldBookIds ?? [],
            memorySummary: session.memorySummary, memoryBook: session.memoryBook,
            ragDocuments: ragEnabled ? ragDocuments : [],
            sessionMacroVariables: session.macroVariables, globalMacroVariables: globalMacroVariables,
            extensions: extensions, textRules: resolvedRegexRules(for: session), model: currentModelForSession,
            contextBudgetRatio: max(0.5, contextBudgetRatio), ragTopK: ragTopK,
            vectorEnabled: vectorSearchEnabled, sessionMessages: history,
            loreScanDepth: loreScanDepth, loreBudgetRatio: loreBudgetRatio, loreMaxEntries: loreMaxEntries,
            injections: activePromptInjections(for: session) + pluginManager.beforePromptInjections(),
            writingSkillBlock: fgSkillBlocks.block,
            writingSkillCatalog: fgSkillBlocks.catalog,
            fullVisibleHistory: fullVisibleHistory,
            activeAutomationIds: Set(activeAutomationIdsText.split(whereSeparator: { ",， ".contains($0) }).map(String.init))
        ))
    }

    func sendGroupMessage(_ rawText: String, explicitSpeakerId: String? = nil, extraInstruction: String = "") {
        guard !isGenerating else { return }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let session = currentSession, !session.isArchived, let group = currentGroup else { return }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        guard let speaker = chooseGroupSpeaker(group, text: text, explicit: explicitSpeakerId) else {
            statusBanner = "群聊没有可用成员。"
            return
        }
        // 推进轮询指针
        let members = groupMembers(group)
        if let idx = members.firstIndex(where: { $0.id == speaker.id }), group.speakingMode == "roundRobin" || group.speakingMode == "auto" {
            var g = group
            let orderedIds = GroupChatEngine.orderedMembers(group, memberIds: members.map { $0.id })
            let ordered = orderedIds.compactMap { id in members.first(where: { $0.id == id }) }
            if let oi = ordered.firstIndex(where: { $0.id == speaker.id }) {
                g.currentSpeakerId = ordered[(oi + 1) % ordered.count].id
            } else {
                g.currentSpeakerId = members[(idx + 1) % members.count].id
            }
            updateGroup(g)
        } else if group.currentSpeakerId != speaker.id {
            var g = group; g.currentSpeakerId = speaker.id; updateGroup(g)
        }
        captureAutoCheckpoint("群聊发言前 · \(session.displayTitle)")
        let now = isoNowString()
        let userMsg = ChatMessage(id: "msg-\(UUID().uuidString.lowercased())", role: "user", content: text, createdAt: now)
        mutateSession(key: session.key) { s in
            s.messages.append(userMsg)
            s.updatedAt = now
            if s.title.isEmpty || s.title == "新对话" { s.title = String(text.prefix(24)) }
        }
        guard let updated = sessions.first(where: { $0.key == session.key }) else { return }
        _ = persistSession(key: session.key)
        pluginManager.emit("message_sent", payload: ["text": text, "messageId": userMsg.id, "role": "user"])
        emitSTEvent("message_sent", text: text, extra: ["messageId": userMsg.id])
        draftText = ""
        // P1-16：manual 模式只记录玩家消息，需显式选择成员（@或指定 speaker）才生成回复。
        if group.speakingMode == "manual" && explicitSpeakerId == nil {
            statusBanner = "手动模式：已记录你的发言，请选择一位成员再让 TA 回复。"
            promptDiagnostics = nil
            return
        }
        let built = buildGroupPrompt(group: group, session: updated, speaker: speaker, history: updated.messages)
        promptDiagnostics = built.diagnostics
        pendingSpeakerName = speaker.name
        beginGeneration(sessionKey: session.key, target: .append, prompt: built, provider: provider, model: model, apiKey: key)
    }
}
