import Foundation

// MARK: - 预设、提示词块与世界书的可编辑持久化

extension Store {
    static let standardPromptTemplate: [(id: String, name: String, role: String, marker: Bool)] = [
        ("main", "主提示词", "system", true),
        ("worldInfoBefore", "世界书（角色前）", "system", true),
        ("charDescription", "角色描述", "system", true),
        ("charPersonality", "角色性格", "system", true),
        ("scenario", "场景", "system", true),
        ("personaDescription", "玩家人格", "system", true),
        ("worldInfoAfter", "世界书（角色后）", "system", true),
        ("dialogueExamples", "示例对话", "system", true),
        ("chatHistory", "聊天历史", "system", true),
        ("authorNote", "作者注", "system", true)
    ]

    // MARK: 预设

    @discardableResult
    func updatePreset(_ id: String, _ body: (inout PresetInfo) -> Void) -> Bool {
        guard let idx = presets.firstIndex(where: { $0.id == id }) else { return false }
        var p = presets[idx]
        body(&p)
        presets[idx] = p
        return persistLibrary()
    }

    func setActivePreset(_ id: String) {
        guard presets.contains(where: { $0.id == id }) else { return }
        activePresetId = id
        _ = persistMetaSettings()
    }

    @discardableResult
    func addPreset(name: String, systemPrompt: String = "", useStandardBlocks: Bool = true) -> PresetInfo {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "新预设" : trimmed
        var prompts: [PresetPromptItem] = []
        if useStandardBlocks {
            prompts = Store.standardPromptTemplate.map { t in
                PresetPromptItem(
                    id: UUID().uuidString,
                    identifier: t.id,
                    name: t.name,
                    role: t.marker ? "marker" : t.role,
                    content: "",
                    enabled: true,
                    marker: t.marker
                )
            }
        }
        let p = PresetInfo(
            id: "preset-\(UUID().uuidString.prefix(8))",
            name: finalName,
            temperature: 0.8,
            topP: 0.95,
            systemPrompt: systemPrompt,
            authorNote: "",
            worldEntries: [],
            prompts: prompts,
            usePresetSampling: true,
            contextBudgetRatio: 0.35
        )
        presets.append(p)
        _ = persistLibrary()
        return p
    }

    @discardableResult
    func deletePreset(_ id: String) -> Bool {
        guard presets.count > 1, presets.contains(where: { $0.id == id }) else { return false }
        presets.removeAll { $0.id == id }
        if activePresetId == id { activePresetId = presets.first?.id ?? "" }
        _ = persistLibrary()
        _ = persistMetaSettings()
        return true
    }

    @discardableResult
    func seedStandardPromptBlocks(presetId: String) -> Bool {
        updatePreset(presetId) { p in
            let existing = Set(p.prompts.map { $0.identifier.lowercased() })
            let seeded = Store.standardPromptTemplate.compactMap { t -> PresetPromptItem? in
                if existing.contains(t.id.lowercased()) { return nil }
                return PresetPromptItem(identifier: t.id, name: t.name, role: t.marker ? "marker" : t.role, content: "", enabled: true, marker: t.marker)
            }
            if p.prompts.isEmpty {
                p.prompts = seeded
            } else {
                // 把缺失的标准标记插到 chatHistory 前或末尾，保持已有自定义块顺序。
                var result = p.prompts
                let insertAt = result.firstIndex(where: { $0.identifier.lowercased() == "chathistory" }) ?? result.count
                result.insert(contentsOf: seeded, at: insertAt)
                p.prompts = result
            }
        }
    }

    @discardableResult
    func addPresetPrompt(presetId: String, item: PresetPromptItem, afterId: String? = nil) -> Bool {
        updatePreset(presetId) { p in
            if let afterId, let idx = p.prompts.firstIndex(where: { $0.id == afterId }) {
                p.prompts.insert(item, at: idx + 1)
            } else {
                p.prompts.append(item)
            }
        }
    }

    @discardableResult
    func updatePresetPrompt(presetId: String, itemId: String, _ body: (inout PresetPromptItem) -> Void) -> Bool {
        updatePreset(presetId) { p in
            guard let idx = p.prompts.firstIndex(where: { $0.id == itemId }) else { return }
            var item = p.prompts[idx]
            body(&item)
            p.prompts[idx] = PresetPromptItem(
                id: item.id, identifier: item.identifier, name: item.name, role: item.role,
                content: item.content, enabled: item.enabled, injectionPosition: item.injectionPosition,
                injectionDepth: item.injectionDepth, marker: item.isMarker
            )
        }
    }

    @discardableResult
    func deletePresetPrompt(presetId: String, itemId: String) -> Bool {
        updatePreset(presetId) { p in p.prompts.removeAll { $0.id == itemId } }
    }

    @discardableResult
    func movePresetPrompt(presetId: String, itemId: String, delta: Int) -> Bool {
        updatePreset(presetId) { p in
            guard let idx = p.prompts.firstIndex(where: { $0.id == itemId }) else { return }
            let target = idx + delta
            guard target >= 0, target < p.prompts.count else { return }
            p.prompts.swapAt(idx, target)
        }
    }

    // MARK: 预设 JSON 导入导出（兼容 SillyTavern / dsh-tavern chat completion 预设）

    /// 把 SillyTavern / dsh-tavern chat completion 预设 JSON 解析成 PresetInfo（不写入任何库）。
    func parsePresetJSON(_ data: Data, fallbackName: String = "导入预设", idPrefix: String = "preset") -> PresetInfo? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let raw: [String: Any]
        if let d = obj as? [String: Any] { raw = d }
        else { return nil }
        var prompts = ShardParsing.parsePresetPrompts(raw["prompts"], presetId: "import-\(UUID().uuidString.prefix(6))")
        if let orders = raw["prompt_order"] as? [[String: Any]], let first = orders.first,
           let orderItems = first["order"] as? [[String: Any]] {
            var ordered: [PresetPromptItem] = []
            var used = Set<String>()
            for o in orderItems {
                let ident = JSONField.string(o["identifier"])
                guard !ident.isEmpty, let idx = prompts.firstIndex(where: { $0.identifier.caseInsensitiveCompare(ident) == .orderedSame || $0.name.caseInsensitiveCompare(ident) == .orderedSame }) else { continue }
                var item = prompts[idx]
                used.insert(item.id)
                let enabled = JSONField.bool(o["enabled"], default: item.enabled)
                ordered.append(PresetPromptItem(id: item.id, identifier: item.identifier, name: item.name, role: item.role, content: item.content, enabled: enabled, injectionPosition: item.injectionPosition, injectionDepth: item.injectionDepth, marker: item.isMarker, forbidOverwrite: item.forbidOverwrite))
            }
            ordered.append(contentsOf: prompts.filter { !used.contains($0.id) })
            if !ordered.isEmpty { prompts = ordered }
        }
        let systemRaw = JSONField.string(raw["systemPrompt"]).isEmpty ? JSONField.string(raw["system_prompt"]) : JSONField.string(raw["systemPrompt"])
        let authorRaw: String
        if let d = raw["authorNote"] as? [String: Any] { authorRaw = JSONField.string(d["content"]) }
        else { authorRaw = JSONField.string(raw["authorNote"]).isEmpty ? JSONField.string(raw["author_note"]) : JSONField.string(raw["authorNote"]) }
        let world = ShardParsing.parseLoreEntries(from: raw["worldInfo"] ?? raw["world_info"] ?? raw["character_book"], prefix: "import-wi")
        let name = JSONField.string(raw["name"]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallbackName : JSONField.string(raw["name"])
        let temp = JSONField.double(raw["temperature"], default: 0.8)
        let topP = raw["topP"] != nil ? JSONField.double(raw["topP"], default: 0.95) : JSONField.double(raw["top_p"], default: 0.95)
        // SillyTavern Chat Completion 预设中的高级采样字段
        let rawSeed = raw["seed"] == nil ? nil : JSONField.int(raw["seed"], default: -1)
        let parsedSeed: Int? = (rawSeed ?? -1) < 0 ? nil : rawSeed
        let rawStops = JSONField.list(raw["stop"] ?? raw["stop_sequences"]).map { JSONField.string($0) }.filter { !$0.isEmpty }
        return PresetInfo(
            id: "\(idPrefix)-\(UUID().uuidString.prefix(8))",
            name: name,
            temperature: max(0, min(2, temp)),
            topP: max(0, min(1, topP)),
            systemPrompt: systemRaw,
            authorNote: authorRaw,
            worldEntries: world,
            prompts: prompts,
            usePresetSampling: true,
            contextBudgetRatio: max(0.1, min(0.7, JSONField.double(raw["contextBudgetRatio"], default: 0.35))),
            topK: max(0, JSONField.int(raw["top_k"] ?? raw["topK"], default: 0)),
            minP: max(0, min(1, JSONField.double(raw["min_p"] ?? raw["minP"], default: 0))),
            frequencyPenalty: max(-2, min(2, JSONField.double(raw["frequency_penalty"] ?? raw["frequencyPenalty"], default: 0))),
            presencePenalty: max(-2, min(2, JSONField.double(raw["presence_penalty"] ?? raw["presencePenalty"], default: 0))),
            repetitionPenalty: max(0.5, min(2, JSONField.double(raw["repetition_penalty"] ?? raw["repetitionPenalty"], default: 1.0))),
            seed: parsedSeed,
            stopSequences: rawStops,
            regexScripts: RegexRuleCodec.parseRules(JSONField.dict(raw["extensions"])["regex_scripts"] ?? raw["regex_scripts"], idPrefix: "\(idPrefix)-regex"),
            postProcessing: JSONField.string(raw["post_processing"]).isEmpty ? JSONField.string(raw["postProcessing"]) : JSONField.string(raw["post_processing"]),
            maxTokens: max(0, JSONField.int(raw["maxTokens"] ?? raw["max_tokens"] ?? raw["openai_max_tokens"], default: 0)),
            authorNoteDepth: max(0, JSONField.int((raw["authorNote"] as? [String: Any])?["depth"] ?? (raw["author_note"] as? [String: Any])?["depth"], default: 4)),
            authorNoteRole: {
                let an = (raw["authorNote"] as? [String: Any]) ?? (raw["author_note"] as? [String: Any]) ?? [:]
                if let s = an["role"] as? String, !s.isEmpty { return s }
                switch JSONField.int(an["role"], default: 0) {
                case 1: return "user"
                case 2: return "assistant"
                default: return "system"
                }
            }()
        )
    }

    @discardableResult
    func importPresetJSON(_ data: Data, fallbackName: String = "导入预设") -> PresetInfo? {
        guard var preset = parsePresetJSON(data, fallbackName: fallbackName) else { return nil }
        preset.name = uniquePresetName(preset.name, among: presets)
        presets.append(preset)
        _ = persistLibrary()
        return preset
    }

    func uniquePresetName(_ base: String, among existing: [PresetInfo]) -> String {
        let name = base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "导入预设" : base
        if !existing.contains(where: { $0.name == name }) { return name }
        var i = 2
        while existing.contains(where: { $0.name == "\(name) \(i)" }) { i += 1 }
        return "\(name) \(i)"
    }

    func exportPresetJSON(_ preset: PresetInfo) -> Data? {
        let promptDicts: [[String: Any]] = preset.prompts.enumerated().map { idx, item in
            var d: [String: Any] = [
                "identifier": item.identifier,
                "name": item.name,
                "role": item.role,
                "content": item.content,
                "enabled": item.enabled,
                "injection_position": item.injectionPosition,
                "injection_depth": item.injectionDepth,
                "marker": item.isMarker
            ]
            d["id"] = item.id
            d["order"] = idx
            d["forbid_overrides"] = item.forbidOverwrite
            if item.forbidOverwrite { d["forbid_overwrite"] = true }
            return d
        }
        let orderItems: [[String: Any]] = preset.prompts.enumerated().map { idx, item in
            ["identifier": item.identifier.isEmpty ? item.name : item.identifier, "enabled": item.enabled, "order": idx]
        }
        var dict: [String: Any] = [
            "name": preset.name,
            "temperature": preset.temperature,
            "top_p": preset.topP,
            "systemPrompt": preset.systemPrompt,
            "authorNote": ["content": preset.authorNote, "depth": preset.authorNoteDepth, "role": preset.authorNoteRole],
            "prompts": promptDicts,
            "prompt_order": [["character_id": 100001, "order": orderItems]],
            "worldInfo": preset.worldEntries.map { loreToDict($0) },
            "usePresetSampling": preset.usePresetSampling,
            "contextBudgetRatio": preset.contextBudgetRatio
        ]
        if !preset.postProcessing.isEmpty { dict["post_processing"] = preset.postProcessing }
        if preset.maxTokens > 0 { dict["max_tokens"] = preset.maxTokens }
        if preset.maxTokens > 0 { dict["openai_max_tokens"] = preset.maxTokens }
        if !preset.regexScripts.isEmpty {
            var ext = JSONField.dict(dict["extensions"])
            ext["regex_scripts"] = RegexRuleCodec.exportSTArray(preset.regexScripts)
            dict["extensions"] = ext
        }
        if preset.topK > 0 { dict["top_k"] = preset.topK }
        if preset.minP > 0 { dict["min_p"] = preset.minP }
        if abs(preset.frequencyPenalty) > 0.0001 { dict["frequency_penalty"] = preset.frequencyPenalty }
        if abs(preset.presencePenalty) > 0.0001 { dict["presence_penalty"] = preset.presencePenalty }
        if abs(preset.repetitionPenalty - 1.0) > 0.0001 { dict["repetition_penalty"] = preset.repetitionPenalty }
        if let seed = preset.seed { dict["seed"] = seed }
        if !preset.effectiveStopSequences.isEmpty { dict["stop"] = preset.effectiveStopSequences }
        return try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    // MARK: 世界书与词条

    @discardableResult
    func updateWorldBook(_ id: String, _ body: (inout WorldBookInfo) -> Void) -> Bool {
        guard let idx = worldBooks.firstIndex(where: { $0.id == id }) else { return false }
        var wb = worldBooks[idx]
        body(&wb)
        worldBooks[idx] = wb
        return persistLibrary()
    }

    @discardableResult
    func addWorldBook(name: String, entries: [LoreEntry] = []) -> WorldBookInfo {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let wb = WorldBookInfo(id: "wb-\(UUID().uuidString.prefix(8))", name: trimmed.isEmpty ? "新世界书" : trimmed, entries: entries)
        worldBooks.append(wb)
        _ = persistLibrary()
        return wb
    }

    @discardableResult
    func deleteWorldBook(_ id: String) -> Bool {
        let before = worldBooks.count
        worldBooks.removeAll { $0.id == id }
        guard worldBooks.count != before else { return false }
        return persistLibrary()
    }

    @discardableResult
    func saveCharacterLoreEntries(characterId: String, entries: [LoreEntry]) -> Bool {
        guard var card = characters.first(where: { $0.id == characterId }) else { return false }
        card.loreEntries = entries
        return saveCharacterCard(card)
    }

    @discardableResult
    func updateCurrentSessionWorldBookBinding(ids: [String]) -> Bool {
        guard let session = currentSession else { return false }
        let key = session.key
        mutateSession(key: key) { s in
            var b = s.contextBinding ?? SessionContextBinding(personaId: "", worldBookIds: [], promptOverrides: [:])
            b.worldBookIds = ids
            s.contextBinding = b
        }
        return persistSession(key: key)
    }

    /// 解析 SillyTavern World Info JSON：支持 `{name, entries: [...]}`、`{entries: {uid: {...}}}` 与纯数组。
    @discardableResult
    func importWorldBookJSON(_ data: Data, fallbackName: String = "导入世界书") -> [WorldBookInfo] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var rawList: [[String: Any]] = []
        if let arr = obj as? [[String: Any]] { rawList = arr }
        else if let d = obj as? [String: Any] { rawList = [d] }
        var out: [WorldBookInfo] = []
        for raw in rawList {
            let entriesRaw = raw["entries"] ?? raw["worldInfo"] ?? raw["character_book"]
            let entries = ShardParsing.parseLoreEntries(from: entriesRaw, prefix: "wb-\(UUID().uuidString.prefix(6))")
            guard !entries.isEmpty else { continue }
            var name = JSONField.string(raw["name"])
            if name.isEmpty, let orig = raw["originalData"] as? [String: Any] { name = JSONField.string(orig["name"]) }
            if name.isEmpty, let cb = raw["character_book"] as? [String: Any] { name = JSONField.string(cb["name"]) }
            if name.isEmpty { name = fallbackName }
            let wb = WorldBookInfo(id: "wb-\(UUID().uuidString.prefix(8))", name: name, entries: entries)
            worldBooks.append(wb)
            out.append(wb)
        }
        if !out.isEmpty { _ = persistLibrary() }
        return out
    }

    func exportWorldBookJSON(_ wb: WorldBookInfo) -> Data? {
        var entries: [String: Any] = [:]
        for (idx, e) in wb.entries.enumerated() {
            entries[String(idx)] = [
                "uid": idx, "comment": e.title, "key": e.keys, "keysecondary": e.secondaryKeys,
                "content": e.content, "constant": e.constant, "selectiveLogic": e.selectiveLogic,
                "position": e.position, "depth": e.depth, "role": e.role, "order": e.order,
                "probability": e.probability, "useProbability": e.probability < 100,
                "group": e.group, "groupWeight": e.groupWeight, "disable": !e.enabled,
                "excludeRecursion": e.excludeRecursion, "preventRecursion": e.preventRecursion,
                "caseSensitive": e.caseSensitive, "matchWholeWords": e.wholeWord,
                "sticky": e.sticky, "cooldown": e.cooldown, "delay": e.delay,
                "triggers": e.triggers, "vectorized": e.vectorized
            ]
        }
        let dict: [String: Any] = ["name": wb.name, "entries": entries]
        return try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

// MARK: - 删除人物卡

extension Store {
    /// 删除人物卡：移除 characters 与对应分片 JSON，同时清理该角色的游玩会话分片、
    /// 群聊成员引用与当前选中状态。媒体原图/头像文件保守保留，不删除用户图片。
    @discardableResult
    func deleteCharacterCard(_ card: CharacterCard) -> Bool {
        guard characters.contains(where: { $0.id == card.id }) else { return false }
        if selectedCharacterId == card.id || cardDetailId == card.id || cardEditorId == card.id {
            if isGenerating { stopGenerating() }
        }
        let relatedSessions = sessions.filter { $0.characterId == card.id }
        let selectedWasRelated = selectedSessionKey.map { key in relatedSessions.contains(where: { $0.key == key }) } ?? false

        ShardIO.lock.lock()
        let sessionURL = sessionShardPath(for: card.id)
        let cardURL = characterShardURL(for: card.id)
        if FileManager.default.fileExists(atPath: sessionURL.path) {
            try? FileManager.default.removeItem(at: sessionURL)
        }
        if let files = try? FileManager.default.contentsOfDirectory(at: characterShardURL(for: card.id).deletingLastPathComponent(), includingPropertiesForKeys: nil) {
            for url in files where url.pathExtension == "json" && url.standardizedFileURL == cardURL.standardizedFileURL {
                try? FileManager.default.removeItem(at: url)
            }
        }
        if FileManager.default.fileExists(atPath: cardURL.path) {
            try? FileManager.default.removeItem(at: cardURL)
        }
        rawFileDicts.removeValue(forKey: sessionURL.path)
        sessionFileMtimes.removeValue(forKey: sessionURL.path)
        let keysToDrop = sessionFilePathByKey.filter { $0.key.hasPrefix(card.id + ":") }.map { $0.key }
        for k in keysToDrop { sessionFilePathByKey.removeValue(forKey: k) }
        ShardIO.lock.unlock()

        characters.removeAll { $0.id == card.id }
        sessions.removeAll { $0.characterId == card.id }
        // 群聊成员移除；失去最后一名成员的群聊一并移除。
        var groupChanged = false
        var keptGroups: [GroupInfo] = []
        for var g in groups {
            if g.memberIds.contains(card.id) {
                g.memberIds.removeAll { $0 == card.id }
                groupChanged = true
                if g.memberIds.isEmpty { continue }
                if g.currentSpeakerId == card.id { g.currentSpeakerId = g.memberIds.first ?? "" }
            }
            if !g.memberIds.isEmpty || !groups.contains(where: { $0.id == g.id && $0.memberIds.isEmpty }) {
                keptGroups.append(g)
            }
        }
        if groupChanged { groups = keptGroups }
        if cardDetailId == card.id { cardDetailId = nil }
        if cardEditorId == card.id { cardEditorId = nil }
        if selectedCharacterId == card.id { selectedCharacterId = nil }
        if selectedWasRelated {
            selectedSessionKey = nil
            sidebarSelection = nil
        }
        if groupChanged { _ = persistMetaSettings() }
        if selectedWasRelated || currentSession == nil {
            reloadKeepingSelection(nil)
        }
        statusBanner = "已删除人物卡「\(card.name)」\(relatedSessions.isEmpty ? "" : "及 \(relatedSessions.count) 条游玩会话")（图片原文件已保留）。"
        return true
    }
}
