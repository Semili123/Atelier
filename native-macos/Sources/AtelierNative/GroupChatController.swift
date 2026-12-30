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
        let group = GroupInfo(id: "group-\(UUID().uuidString.lowercased().prefix(8))", name: trimmed, memberIds: memberIds, speakingMode: "roundRobin", currentSpeakerId: memberIds[0], combinedWorldBook: false, enableAllMembers: false, allowSelfResponses: false, scenarioOverride: "")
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
        groupNaturalPendingSpeakerIds.removeValue(forKey: group.id)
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
        guard let s = currentSession, s.characterId == "group:\(group.id)" else { return group.currentSpeakerId.isEmpty ? nil : group.currentSpeakerId }
        let lastName = s.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })?.speakerName ?? ""
        return groupMembers(group).first(where: { $0.name == lastName })?.id ?? (group.currentSpeakerId.isEmpty ? nil : group.currentSpeakerId)
    }

    private func isMuted(_ member: CharacterCard, in group: GroupInfo) -> Bool {
        group.mutedMemberIds.contains(member.id)
    }

    /// 点名识别：@名字 / 【名字】总是有效；requireAt=false 时允许裸名字（natural 用整词匹配）。
    private func groupMentionedMember(in text: String, members: [CharacterCard], requireAt: Bool, wholeWord: Bool) -> CharacterCard? {
        let sorted = members.sorted { $0.name.count > $1.name.count }
        let ns = text as NSString
        for m in sorted where !m.name.isEmpty {
            if text.contains("@\(m.name)") || text.contains("【\(m.name)】") { return m }
            if requireAt { continue }
            if !wholeWord {
                if text.contains(m.name) { return m }
            } else if m.name.unicodeScalars.allSatisfy({ $0.isASCII }) {
                let pat = "\\b\(NSRegularExpression.escapedPattern(for: m.name))\\b"
                if let re = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
                   re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil { return m }
            } else if text.contains(m.name) {
                return m
            }
        }
        return nil
    }

    func chooseGroupSpeaker(_ group: GroupInfo, text: String, explicit: String?, queueNatural: Bool = false) -> CharacterCard? {
        let allMembers = groupMembers(group)
        // P1-18：静音成员不参与自动与点名选择。
        let members = allMembers.filter { !isMuted($0, in: group) }
        guard !members.isEmpty else { return nil }
        if let explicit, let m = members.first(where: { $0.id == explicit }) { return m }
        if let mentioned = groupMentionedMember(in: text, members: members, requireAt: true, wholeWord: false) { return mentioned }
        if group.speakingMode == "manual" {
            // P1-16：手动模式下仅 @点名 / 【名字】 / 强制点名触发，不再回退到 currentSpeakerId。
            return nil
        }
        if group.speakingMode == "natural" {
            if let named = groupMentionedMember(in: text, members: members, requireAt: false, wholeWord: true) { return named }
        } else if let named = groupMentionedMember(in: text, members: members, requireAt: false, wholeWord: false) {
            return named
        }
        func talkativeness(_ m: CharacterCard) -> Int { max(0, min(100, group.memberTalkativeness[m.id] ?? 50)) }
        func weightedPick(_ candidates: [CharacterCard]) -> CharacterCard {
            guard !candidates.isEmpty else { return members[0] }
            let weights = candidates.map { max(1, group.memberWeights[$0.id] ?? 100) }
            let total = weights.reduce(0, +)
            var draw = Int.random(in: 0..<max(1, total))
            for (i, m) in candidates.enumerated() {
                draw -= weights[i]
                if draw < 0 { return m }
            }
            return candidates[candidates.count - 1]
        }
        let lastId = sessionLastSpeakerId(forGroup: group)
        switch group.speakingMode {
        case "roundRobin", "list":
            // P1-18：严格按成员顺序绕过静音成员，currentSpeakerId 记录上一位实际发言者。
            let ordered = group.memberIds.compactMap { id in members.first(where: { $0.id == id }) }
            guard !ordered.isEmpty else { return members.first }
            if let cur = ordered.firstIndex(where: { $0.id == group.currentSpeakerId }) {
                return ordered[(cur + 1) % ordered.count]
            }
            return ordered[0]
        case "natural":
            // P1-18：健谈度独立概率激活；被激活的多名成员按群成员顺序依次各回一轮（队列跨自动续写保留）；
            // 无人激活时在可发言成员中随机兜底；默认避免连续自回复。
            if queueNatural && !text.isEmpty {
                groupNaturalPendingSpeakerIds[group.id] = []
            }
            if var pending = groupNaturalPendingSpeakerIds[group.id], !pending.isEmpty {
                while !pending.isEmpty {
                    let nextId = pending.removeFirst()
                    groupNaturalPendingSpeakerIds[group.id] = pending
                    if let m = members.first(where: { $0.id == nextId }) { return m }
                }
                groupNaturalPendingSpeakerIds[group.id] = []
            }
            let base = members.filter { group.allowSelfResponses || $0.id != lastId }
            let candidates = base.isEmpty ? members : base
            let active = candidates.filter { m in
                let t = talkativeness(m)
                return t > 0 && Int.random(in: 0..<100) < t
            }
            let picks: [CharacterCard]
            if active.isEmpty {
                picks = [weightedPick(candidates)]
            } else {
                // 按 group.memberIds 顺序排队，保证“多人依次各回一轮”。
                let byId = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
                let ordered = group.memberIds.compactMap { byId[$0] }
                picks = ordered.isEmpty ? active : ordered
            }
            if queueNatural && picks.count > 1 {
                groupNaturalPendingSpeakerIds[group.id] = Array(picks.dropFirst().map(\.id))
            }
            return picks[0]
        case "pooled":
            // 上次玩家消息后尚未发言的成员优先。
            let msgs = currentSession?.messages ?? []
            let lastUserIdx = msgs.lastIndex(where: { $0.role == "user" }) ?? -1
            let spokenAfter = Set(msgs.enumerated().filter { $0.offset > lastUserIdx && $0.element.role == "assistant" && !$0.element.excludeFromContext }.map { $0.element.speakerName })
            var pool = members.filter { !spokenAfter.contains($0.name) }
            if pool.isEmpty { pool = members.filter { group.allowSelfResponses || $0.id != lastId } }
            return weightedPick(pool.isEmpty ? members : pool)
        case "random", "auto":
            let base = members.filter { group.allowSelfResponses || $0.id != lastId }
            return weightedPick(base.isEmpty ? members : base)
        default:
            // 未知模式按顺序轮转兜底。
            let ordered = group.memberIds.compactMap { id in members.first(where: { $0.id == id }) }
            if let cur = ordered.firstIndex(where: { $0.id == group.currentSpeakerId }), ordered.count > 1 {
                return ordered[(cur + 1) % ordered.count]
            }
            return ordered.first ?? members.first
        }
    }

    func refreshGroupDiagnostics() {
        guard let session = currentSession, let group = currentGroup else {
            statusBanner = "当前没有进行中的群聊会话。"
            return
        }
        guard let speaker = chooseGroupSpeaker(group, text: "", explicit: nil) else {
            if group.speakingMode == "manual" {
                statusBanner = "群聊处于手动点名模式：请先 @成员名 或点击成员的「让TA发言」，再生成提示词诊断。"
            } else {
                statusBanner = "群聊没有可用成员（可能全部被静音，或成员角色卡已被删除）。"
            }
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
        // P1-17：默认 Swap —— 只保留当前发言者完整角色卡（description/personality/scenario/systemPrompt/示例/后置指令）。
        // enableAllMembers 为 Join 模式：仅此时才把其他成员的 description/personality/scenario/人设补充/示例合并进来。
        var speakerDesc = speaker.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if let extra = group.memberPersonas[speaker.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !extra.isEmpty {
            speakerDesc += (speakerDesc.isEmpty ? "" : "\n\n") + "群聊人设补充：" + extra
        }
        if group.enableAllMembers {
            var otherBlocks: [String] = []
            for m in members where m.id != speaker.id {
                var parts: [String] = []
                let d = m.description.trimmingCharacters(in: .whitespacesAndNewlines)
                if !d.isEmpty { parts.append(d) }
                let p = m.personality.trimmingCharacters(in: .whitespacesAndNewlines)
                if !p.isEmpty { parts.append("性格：" + p) }
                let s = m.scenario.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { parts.append("场景：" + s) }
                if let extra = group.memberPersonas[m.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !extra.isEmpty {
                    parts.append("群聊人设补充：" + extra)
                }
                let dp = m.depthPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                if !dp.isEmpty { parts.append("角色备注／深度提示（depth \(m.depthPromptDepth)，\(m.depthPromptRole)）：\n" + dp) }
                let ex = m.exampleDialogues.trimmingCharacters(in: .whitespacesAndNewlines)
                if !ex.isEmpty { parts.append("示例对话：\n" + ex) }
                if !parts.isEmpty { otherBlocks.append("【\(m.name)】\n" + parts.joined(separator: "\n")) }
            }
            if !otherBlocks.isEmpty {
                speakerDesc += (speakerDesc.isEmpty ? "" : "\n\n") + "[其他成员设定]\n" + otherBlocks.joined(separator: "\n\n")
            }
        }
        // P1-17：combinedWorldBook 才合并全员世界书；否则只用当前发言者自己的世界书。
        let mergedLore = group.combinedWorldBook ? members.flatMap { $0.loreEntries } : speaker.loreEntries
        let overrideScenario = group.scenarioOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let scenarioText: String = {
            if !overrideScenario.isEmpty { return overrideScenario }
            let own = speaker.scenario.trimmingCharacters(in: .whitespacesAndNewlines)
            return own.isEmpty ? "多人角色群聊场景，当前发言者：\(speaker.name)" : own
        }()
        let syntheticCard = CharacterCard(
            id: speaker.id, name: speaker.name,
            description: speakerDesc,
            personality: speaker.personality,
            scenario: scenarioText,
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
            externalTavernHelperJSON: speaker.externalTavernHelperJSON, externalCreator: speaker.externalCreator, externalExtensionsJSON: speaker.externalExtensionsJSON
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
            loreScanDepth: loreScanDepth, loreBudgetRatio: loreBudgetRatio, loreMaxEntries: loreMaxEntries, loreRecursive: loreRecursive,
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
        // P1-16：manual 模式允许文本 @点名；没有点名且没有 explicitSpeakerId 时只记录玩家消息。
        let speaker = chooseGroupSpeaker(group, text: text, explicit: explicitSpeakerId, queueNatural: true)
        var validated: (ProviderConfig, String, String)?
        if speaker != nil {
            guard let v = validateProviderAndKey() else { return }
            validated = v
        }
        captureAutoCheckpoint("群聊发言前 · \(session.displayTitle)")
        let now = isoNowString()
        let attached = pendingUserImages
        let userMsg = ChatMessage(id: "msg-\(UUID().uuidString.lowercased())", role: "user", content: text, createdAt: now, imageURLs: attached.map(\.url), imageRefs: attached.map(\.ref))
        mutateSession(key: session.key) { s in
            s.messages.append(userMsg)
            s.updatedAt = now
            if s.title.isEmpty || s.title == "新对话" { s.title = String(text.prefix(24)) }
        }
        guard let updated = sessions.first(where: { $0.key == session.key }) else { return }
        _ = persistSession(key: session.key)
        if !attached.isEmpty { pendingUserImages.removeAll() }
        pluginManager.emit("message_sent", payload: ["text": text, "messageId": userMsg.id, "role": "user"])
        emitSTEvent("message_sent", text: text, extra: ["messageId": userMsg.id])
        draftText = ""
        guard let speaker, let (provider, model, key) = validated else {
            statusBanner = group.speakingMode == "manual"
                ? "手动模式：已记录你的发言，请输入 @成员名 / 【成员名】 点名，或点击「让TA发言」让某位成员回复。"
                : "群聊没有可用成员（可能全部被静音），已记录你的发言。"
            promptDiagnostics = nil
            return
        }
        var g = group
        g.currentSpeakerId = speaker.id
        updateGroup(g)
        let built = buildGroupPrompt(group: g, session: updated, speaker: speaker, history: updated.messages, extraInstruction: extraInstruction)
        promptDiagnostics = built.diagnostics
        pendingSpeakerName = speaker.name
        beginGeneration(sessionKey: session.key, target: .append, prompt: built, provider: provider, model: model, apiKey: key)
    }

    /// P1-16：群聊「让TA发言」：有草稿时发送并指定该成员，无草稿时直接基于当前历史生成。
    func forceGroupMemberReply(_ memberId: String) {
        guard !isGenerating, let session = currentSession, !session.isArchived, let group = currentGroup else { return }
        guard let member = groupMembers(group).first(where: { $0.id == memberId }) else { return }
        if group.mutedMemberIds.contains(memberId) {
            statusBanner = "成员「\(member.name)」已静音，请先取消静音再让其发言。"
            return
        }
        let draft = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty {
            sendGroupMessage(draft, explicitSpeakerId: memberId)
            return
        }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        var g = group
        g.currentSpeakerId = memberId
        updateGroup(g)
        captureAutoCheckpoint("群聊点名发言前 · \(session.displayTitle)")
        let built = buildGroupPrompt(group: g, session: session, speaker: member, history: session.messages)
        promptDiagnostics = built.diagnostics
        pendingSpeakerName = member.name
        beginGeneration(sessionKey: session.key, target: .append, prompt: built, provider: provider, model: model, apiKey: key)
    }
}
