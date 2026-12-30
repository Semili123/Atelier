import AppKit
import Foundation

extension Store {
    // MARK: - 世界书 / 预设序列化

    func loreToDict(_ e: LoreEntry) -> [String: Any] {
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

    func persistLibrary() -> Bool {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        let url = shardsDirectory.appendingPathComponent("library.json")
        var lib = rawLibraryDict
        if let data = try? Data(contentsOf: url), let fresh = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            lib = fresh
        }
        lib["presets"] = presets.map { p -> [String: Any] in
            var d: [String: Any] = [
                "id": p.id, "name": p.name, "temperature": p.temperature, "topP": p.topP,
                "systemPrompt": p.systemPrompt, "authorNote": ["content": p.authorNote, "depth": p.authorNoteDepth, "role": p.authorNoteRole],
                "worldInfo": p.worldEntries.map { loreToDict($0) },
                "usePresetSampling": p.usePresetSampling, "contextBudgetRatio": p.contextBudgetRatio,
                "topK": p.topK, "minP": p.minP,
                "frequencyPenalty": p.frequencyPenalty, "presencePenalty": p.presencePenalty,
                "repetitionPenalty": p.repetitionPenalty,
                "stopSequences": p.stopSequences
            ]
            if let seed = p.seed { d["seed"] = seed }
            if !p.regexScripts.isEmpty { d["regexScripts"] = RegexRuleCodec.storedArray(p.regexScripts) }
            if !p.postProcessing.isEmpty { d["post_processing"] = p.postProcessing }
            if p.maxTokens > 0 { d["max_tokens"] = p.maxTokens; d["openai_max_tokens"] = p.maxTokens }
            d["prompts"] = p.prompts.map { item -> [String: Any] in
                var pd: [String: Any] = [
                    "id": item.id, "identifier": item.identifier, "name": item.name, "role": item.role, "content": item.content,
                    "enabled": item.enabled, "injection_position": item.injectionPosition,
                    "injection_depth": item.injectionDepth
                ]
                if item.marker { pd["marker"] = true }
                if item.forbidOverwrite { pd["forbid_overwrite"] = true; pd["forbid_overrides"] = true }
                return pd
            }
            return d
        }
        lib["stContextPresets"] = stContextPresets.compactMap { STContextEngine.presetToStoredDict($0) }
        lib["worldBooks"] = worldBooks.map { wb -> [String: Any] in
            ["id": wb.id, "name": wb.name, "entries": wb.entries.map { loreToDict($0) }]
        }
        lib["ragDocuments"] = ragDocuments.map { d -> [String: Any] in
            ["id": d.id, "title": d.title, "content": d.content, "source": d.source, "tags": d.tags, "enabled": d.enabled]
        }
        lib["extensions"] = extensions.map { e -> [String: Any] in
            var d: [String: Any] = ["version": 1, "id": e.id, "name": e.name, "description": e.description, "prompt": e.prompt, "permissions": e.permissions, "worldInfo": e.worldEntries.map { loreToDict($0) }, "enabled": e.enabled]
            if !e.script.isEmpty { d["script"] = e.script }
            if e.source != "atelier" { d["source"] = e.source }
            if !e.version.isEmpty { d["version"] = e.version }
            if !e.author.isEmpty { d["author"] = e.author }
            if !e.homePage.isEmpty { d["homePage"] = e.homePage }
            if !e.installFolder.isEmpty { d["installFolder"] = e.installFolder }
            if !e.entryJS.isEmpty { d["entryJS"] = e.entryJS }
            if !e.entryCSS.isEmpty { d["entryCSS"] = e.entryCSS }
            if e.loadingOrder != 100 { d["loadingOrder"] = e.loadingOrder }
            if !e.manifestHooks.isEmpty { d["manifestHooks"] = e.manifestHooks }
            if !e.stRequires.isEmpty { d["stRequires"] = e.stRequires }
            if !e.stOptional.isEmpty { d["stOptional"] = e.stOptional }
            if !e.stDependencies.isEmpty { d["stDependencies"] = e.stDependencies }
            return d
        }
        lib["textRules"] = RegexRuleCodec.storedArray(textRules)
        lib["userPersonas"] = userPersonas.map { p -> [String: Any] in
            ["id": p.id, "name": p.name, "description": p.description, "placement": p.placement, "depth": p.depth]
        }
        lib["defaultPersonaId"] = defaultPersonaId
        do {
            try FileManager.default.createDirectory(at: shardsDirectory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: lib, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            rawLibraryDict = lib
            return true
        } catch {
            statusBanner = "写入 library.json 失败：\(error.localizedDescription)"
            return false
        }
    }

    func persistMetaSettings() -> Bool {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        let url = shardsDirectory.appendingPathComponent("meta.json")
        var meta = rawMetaDict
        if let data = try? Data(contentsOf: url), let fresh = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            meta = fresh
        }
        var settings = JSONField.dict(meta["settings"])
        settings["contextBudgetRatio"] = contextBudgetRatio
        settings["memoryEnhancement"] = memoryEnhancement
        settings["ragEnabled"] = ragEnabled
        settings["ragTopK"] = ragTopK
        settings["vectorSearchEnabled"] = vectorSearchEnabled
        settings["embeddingProviderId"] = embeddingProviderId
        settings["embeddingModel"] = embeddingModel
        settings["quickReplies"] = quickReplies.map { $0.toDict() }
        settings["quickReplyBarVisible"] = quickReplyBarVisible
        settings["preSendGate"] = preSendGateSettings.toDict()
        settings["candidateDisplayMode"] = candidateDisplayMode
        settings["loreScanDepth"] = loreScanDepth
        settings["loreBudgetRatio"] = loreBudgetRatio
        settings["loreMaxEntries"] = loreMaxEntries
        settings["loreRecursive"] = loreRecursive
        settings["ttsAutoRead"] = ttsAutoRead
        settings["ttsSpeed"] = ttsSpeed
        settings["ttsEngineKind"] = ttsEngineKind
        settings["ttsSystemVoice"] = ttsSystemVoice
        settings["ttsSelectedModelId"] = ttsSelectedModelId
        settings["ttsLocalModels"] = ttsLocalModels.map { ShardParsing.ttsModelDict($0) }
        settings["ttsCloudModels"] = ttsCloudModels.map { ShardParsing.cloudTTSModelDict($0) }
        settings["ttsCloudSelectedModelId"] = ttsCloudSelectedModelId
        settings["ttsCharacterVoices"] = ttsCharacterVoices
        settings["fullVisibleHistory"] = fullVisibleHistory
        settings["stContext"] = stContextConfig.toDict()
        settings["galleryProviderKind"] = galleryProviderKind
        settings["galleryComfyEndpoint"] = galleryComfyEndpoint
        settings["galleryComfyWorkflow"] = galleryComfyWorkflow
        settings["galleryComfyModel"] = galleryComfyModel
        settings["galleryComfyReferenceImagePath"] = galleryComfyReferenceImagePath
        settings["galleryComfyLoRAName"] = galleryComfyLoRAName
        settings["galleryComfyLoRAStrength"] = galleryComfyLoRAStrength
        settings["galleryImageCustomEndpoint"] = galleryImageCustomEndpoint
        settings["galleryImageCustomBody"] = galleryImageCustomBody
        settings["galleryGeminiEndpoint"] = galleryGeminiEndpoint
        settings["galleryNovelAIEndpoint"] = galleryNovelAIEndpoint
        settings["autoNPCProfiles"] = autoNPCProfiles
        settings["npcProfileInjection"] = npcProfileInjection
        settings["audiobookAutoNext"] = audiobookAutoNext
        settings["autoCaptionImages"] = autoCaptionImages
        settings["tempChatBackupSessionKey"] = tempChatBackupSessionKey ?? ""
        settings["perfRecords"] = perfRecords.map { $0.toDict() }
        settings["dialogueHighlight"] = dialogueHighlight
        settings["dialogueHighlightStyle"] = dialogueHighlightStyle
        settings["backgroundEngine"] = backgroundPreferences.toDict()
        settings["cardMemories"] = cardMemoriesDict()
        settings["guideLibraryTemplates"] = guideLibraryTemplates.map { g -> [String: Any] in
            ["id": g.id, "text": g.text, "remainingTurns": g.remainingTurns, "createdAt": g.createdAt]
        }
        settings["customSkills"] = customSkillsArray()
        settings["sideDirector"] = sideDirectorDict()
        meta["settings"] = settings
        meta["activePresetId"] = activePresetId
        meta["globalMacroVariables"] = globalMacroVariables
        meta["groups"] = groups.map { g -> [String: Any] in
            var d: [String: Any] = ["id": g.id, "name": g.name, "memberIds": g.memberIds, "speakingMode": g.speakingMode, "currentSpeakerId": g.currentSpeakerId, "combinedWorldBook": g.combinedWorldBook, "enableAllMembers": g.enableAllMembers]
            if g.autoChain { d["autoChain"] = true; d["autoChainReplies"] = g.autoChainReplies }
            if !g.replyOrder.isEmpty { d["replyOrder"] = g.replyOrder }
            if !g.memberWeights.isEmpty { d["memberWeights"] = g.memberWeights }
            if !g.memberPersonas.isEmpty { d["memberPersonas"] = g.memberPersonas }
            if !g.mutedMemberIds.isEmpty { d["mutedMemberIds"] = g.mutedMemberIds }
            if !g.memberTalkativeness.isEmpty { d["memberTalkativeness"] = g.memberTalkativeness }
            if g.allowSelfResponses { d["allowSelfResponses"] = true }
            if !g.scenarioOverride.isEmpty { d["scenarioOverride"] = g.scenarioOverride }
            return d
        }
        do {
            try FileManager.default.createDirectory(at: shardsDirectory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            rawMetaDict = meta
            return true
        } catch {
            statusBanner = "写入 meta.json 失败：\(error.localizedDescription)"
            return false
        }
    }

    // MARK: - 角色分片

    func characterShardURL(for id: String) -> URL {
        let dir = shardsDirectory.appendingPathComponent("characters")
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for url in files where url.pathExtension == "json" && url.deletingPathExtension().lastPathComponent != "index" {
                if let data = try? Data(contentsOf: url),
                   let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   JSONField.string(dict["id"]) == id { return url }
            }
        }
        let hex = id.utf8.map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("\(hex).json")
    }

    func cardToShardDict(_ card: CharacterCard, existing: [String: Any]? = nil) -> [String: Any] {
        var d = existing ?? [:]
        d["id"] = card.id
        d["name"] = card.name
        d["description"] = card.description
        d["personality"] = card.personality
        d["scenario"] = card.scenario
        d["firstMessage"] = card.firstMessage
        d["alternateGreetings"] = card.alternateGreetings
        d["exampleDialogues"] = card.exampleDialogues
        d["tags"] = card.tags
        d["depthPrompt"] = card.depthPrompt
        d["depthPromptDepth"] = card.depthPromptDepth
        d["depthPromptRole"] = card.depthPromptRole
        var promptConfig = JSONField.dict(d["promptConfig"])
        promptConfig["systemPrompt"] = card.systemPrompt
        promptConfig["postHistoryInstructions"] = card.postHistoryInstructions
        d["promptConfig"] = promptConfig
        var src = JSONField.dict(d["sourceData"])
        src["system_prompt"] = card.systemPrompt
        src["post_history_instructions"] = card.postHistoryInstructions
        src["mes_example"] = card.exampleDialogues
        src["creator_notes"] = card.creatorNotes
        if !card.characterVersion.isEmpty { src["character_version"] = card.characterVersion }
        var ext: [String: Any] = {
            if let data = card.externalExtensionsJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return obj }
            return JSONField.dict(src["extensions"])
        }()
        if !card.depthPrompt.isEmpty {
            ext["depth_prompt"] = ["prompt": card.depthPrompt, "depth": card.depthPromptDepth, "role": card.depthPromptRole]
        } else {
            ext.removeValue(forKey: "depth_prompt")
        }
        if let dshData = card.externalDshTavernJSON.data(using: .utf8), let dshObj = try? JSONSerialization.jsonObject(with: dshData) as? [String: Any], !dshObj.isEmpty {
            ext["dsh_tavern"] = dshObj
        } else {
            ext.removeValue(forKey: "dsh_tavern")
        }
        if let thData = card.externalTavernHelperJSON.data(using: .utf8), let thObj = try? JSONSerialization.jsonObject(with: thData) as? [String: Any], !thObj.isEmpty {
            ext["tavern_helper"] = thObj
        } else {
            ext.removeValue(forKey: "tavern_helper")
        }
        src["extensions"] = ext
        d["sourceData"] = src
        if !card.externalExtensionsJSON.isEmpty { d["externalExtensionsJSON"] = card.externalExtensionsJSON } else { d.removeValue(forKey: "externalExtensionsJSON") }
        if !card.externalDshTavernJSON.isEmpty { d["externalDshTavernJSON"] = card.externalDshTavernJSON } else { d.removeValue(forKey: "externalDshTavernJSON") }
        if !card.externalTavernHelperJSON.isEmpty { d["externalTavernHelperJSON"] = card.externalTavernHelperJSON } else { d.removeValue(forKey: "externalTavernHelperJSON") }
        if !card.externalCreator.isEmpty { d["externalCreator"] = card.externalCreator } else { d.removeValue(forKey: "externalCreator") }
        if !card.regexScripts.isEmpty { d["regexScripts"] = RegexRuleCodec.storedArray(card.regexScripts) } else { d.removeValue(forKey: "regexScripts") }
        if let v = card.avatarURL?.absoluteString, !v.isEmpty { d["avatarUrl"] = v }
        if let v = card.portraitURL?.absoluteString, !v.isEmpty { d["portraitUrl"] = v }
        if d["createdAt"] == nil { d["createdAt"] = isoNowString() }
        return d
    }

    @discardableResult
    func saveCharacterCard(_ card: CharacterCard) -> Bool {
        let previous = characters.first(where: { $0.id == card.id })
        var written = false
        var writeError: String?
        ShardIO.lock.lock()
        let url = characterShardURL(for: card.id)
        var existing: [String: Any] = [:]
        if let data = try? Data(contentsOf: url), let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            existing = dict
        }
        let dict = cardToShardDict(card, existing: existing)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            written = true
        } catch {
            writeError = error.localizedDescription
        }
        ShardIO.lock.unlock()
        if written {
            if let idx = characters.firstIndex(where: { $0.id == card.id }) { characters[idx] = card }
            else { characters.append(card) }
            characters.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            // 改卡记忆：保存前版本快照（仅当内容确有变化）。persistMetaSettings 需要 ShardIO.lock，故放在解锁之后。
            if let previous, previous != card {
                recordCardMemory(cardId: card.id, previous: previous, label: "保存前快照")
            }
            return true
        }
        statusBanner = "保存人物卡失败：\(writeError ?? "未知错误")"
        return false
    }

    func cardWithEdits(_ original: CharacterCard, name: String, description: String, personality: String, scenario: String, firstMessage: String, alternateGreetings: [String], exampleDialogues: String, systemPrompt: String, postHistoryInstructions: String, depthPrompt: String, depthPromptDepth: Int, depthPromptRole: Int, tags: [String]) -> CharacterCard {
        CharacterCard(
            id: original.id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? original.name : name,
            description: description, personality: personality, scenario: scenario,
            firstMessage: firstMessage, alternateGreetings: alternateGreetings,
            tags: tags, avatarURL: original.avatarURL, portraitURL: original.portraitURL,
            loreEntries: original.loreEntries, creatorNotes: original.creatorNotes,
            systemPrompt: systemPrompt, postHistoryInstructions: postHistoryInstructions,
            exampleDialogues: exampleDialogues, depthPrompt: depthPrompt,
            depthPromptDepth: depthPromptDepth, depthPromptRole: depthPromptRole,
            characterVersion: original.characterVersion, sourceCharacterBookName: original.sourceCharacterBookName,
            regexScripts: original.regexScripts,
            externalDshTavernJSON: original.externalDshTavernJSON,
            externalTavernHelperJSON: original.externalTavernHelperJSON,
            externalCreator: original.externalCreator,
            externalExtensionsJSON: original.externalExtensionsJSON
        )
    }
}
