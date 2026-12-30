import Foundation

/// 原生分片与 SillyTavern 及既有数据格式之间的解析、序列化工具。
enum ShardParsing {
    static func parseLoreEntries(from raw: Any?, prefix: String) -> [LoreEntry] {
        var items: [(String, [String: Any])] = []
        if let arr = raw as? [[String: Any]] {
            items = arr.enumerated().map { (String($0.offset), $0.element) }
        } else if let arr = raw as? [Any] {
            items = arr.enumerated().compactMap { idx, v in (v as? [String: Any]).map { (String(idx), $0) } }
        } else if let dict = raw as? [String: Any] {
            items = dict.keys.sorted().compactMap { k in (dict[k] as? [String: Any]).map { (k, $0) } }
        }
        return items.compactMap { key, e in
            let content = JSONField.string(e["content"])
            guard !content.isEmpty || JSONField.bool(e["enabled"], default: true) else { return nil }
            let rawId = JSONField.string(e["id"], default: key)
            let titleRaw = JSONField.string(e["comment"]).isEmpty ? JSONField.string(e["name"]).isEmpty ? JSONField.string(e["title"]) : JSONField.string(e["name"]) : JSONField.string(e["comment"])
            let title = titleRaw.isEmpty ? "条目 \(key)" : titleRaw
            // SillyTavern World Info 使用 key / keysecondary（数组或逗号字符串），旧分片使用 keys。
            let primaryKeyRaw: Any? = e["keys"] ?? e["key"]
            var keys = JSONField.list(primaryKeyRaw).map { JSONField.string($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if keys.isEmpty {
                let single = JSONField.string(primaryKeyRaw)
                if !single.isEmpty { keys = single.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" }).map { String($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty } }
            }
            let secondary = JSONField.list(e["secondaryKeys"]).isEmpty ? JSONField.list(e["keysecondary"]).isEmpty ? JSONField.list(e["secondary_keys"]) : JSONField.list(e["keysecondary"]) : JSONField.list(e["secondaryKeys"])
            let secondaryResolved: [Any] = secondary.isEmpty ? JSONField.string(e["keysecondary"]).split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" }).map { String($0.trimmingCharacters(in: .whitespaces)) } : secondary
            let triggers = JSONField.list(e["triggers"]).map { JSONField.string($0) }.filter { !$0.isEmpty }
            let ext = JSONField.dict(e["extensions"])
            func extValue(_ camel: String, _ snake: String) -> Any? {
                if let v = e[camel] { return v }
                if let v = e[snake] { return v }
                if let v = ext[camel] { return v }
                return ext[snake]
            }
            let automationIdRaw = JSONField.string(extValue("automationId", "automation_id"))
            let groupOverrideRaw = JSONField.bool(extValue("groupOverride", "group_override"), default: false)
            let useGroupScoringRaw = JSONField.bool(extValue("useGroupScoring", "use_group_scoring"), default: false)
            let groupScoringRaw = JSONField.string(extValue("groupScoring", "group_scoring"))
            let groupWeightRaw = extValue("groupWeight", "group_weight")
            let delayRaw = extValue("delayUntilRecursion", "delay_until_recursion")
            let delayUntilRecursion: Int = {
                if let n = delayRaw as? NSNumber {
                    if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? 1 : 0 }
                    return max(0, n.intValue)
                }
                if let b = delayRaw as? Bool { return b ? 1 : 0 }
                return max(0, JSONField.int(delayRaw, default: 0))
            }()
            let groupRaw = extValue("group", "group")
            let groupName = JSONField.string(groupRaw).isEmpty ? JSONField.string(e["group"]) : JSONField.string(groupRaw)
            let probabilityRaw: Any? = e["useProbability"] == nil ? e["probability"] : (JSONField.bool(e["useProbability"]) ? e["probability"] : 100)
            let probability = max(1, min(100, JSONField.int(probabilityRaw, default: 100)))
            let enabled: Bool
            if e["enabled"] != nil { enabled = JSONField.bool(e["enabled"], default: true) }
            else if e["disable"] != nil { enabled = !JSONField.bool(e["disable"], default: false) }
            else { enabled = true }
            return LoreEntry(
                id: "\(prefix)-lore-\(rawId)",
                title: title,
                keys: keys,
                content: content,
                enabled: enabled,
                constant: JSONField.bool(e["constant"], default: false),
                secondaryKeys: secondaryResolved.map { JSONField.string($0) }.filter { !$0.isEmpty },
                selectiveLogic: JSONField.int(e["selectiveLogic"], default: 0),
                position: parseLorePosition(e["position"]),
                depth: JSONField.int(e["depth"], default: 4),
                role: JSONField.int(e["role"], default: 0),
                order: JSONField.int(e["order"], default: JSONField.int(e["insertion_order"], default: 100)),
                probability: probability,
                useProbability: e["useProbability"] == nil ? true : JSONField.bool(e["useProbability"], default: true),
                group: groupName,
                groupWeight: max(1, JSONField.int(groupWeightRaw ?? e["groupWeight"], default: 100)),
                sticky: max(0, JSONField.int(e["sticky"], default: 0)),
                cooldown: max(0, JSONField.int(e["cooldown"], default: 0)),
                delay: max(0, JSONField.int(e["delay"], default: 0)),
                caseSensitive: JSONField.bool(e["caseSensitive"], default: JSONField.bool(ext["case_sensitive"], default: JSONField.bool(e["case_sensitive"], default: false))),
                wholeWord: JSONField.bool(e["wholeWord"], default: JSONField.bool(e["matchWholeWords"], default: JSONField.bool(e["match_whole_words"], default: false))),
                excludeRecursion: JSONField.bool(e["excludeRecursion"], default: false),
                preventRecursion: JSONField.bool(e["preventRecursion"], default: false),
                triggers: triggers,
                vectorized: JSONField.bool(e["vectorized"], default: false),
                automationId: automationIdRaw,
                groupOverride: groupOverrideRaw,
                useGroupScoring: useGroupScoringRaw,
                groupScoring: groupScoringRaw,
                delayUntilRecursion: delayUntilRecursion
            )
        }
    }

    /// P0-08：兼容 V2 Character Book 的字符串 position（"before_char"/"after_char"）与旧整数位置。
    static func parseLorePosition(_ raw: Any?) -> Int {
        if let s = raw as? String {
            switch s.lowercased() {
            case "before_char": return 0
            case "after_char": return 1
            default: break
            }
        }
        return JSONField.int(raw, default: 0)
    }

    static func parsePresetPrompts(_ raw: Any?, presetId: String) -> [PresetPromptItem] {
        JSONField.list(raw).enumerated().compactMap { idx, item in
            guard let p = item as? [String: Any] else { return nil }
            let marker = JSONField.bool(p["marker"]) || JSONField.string(p["role"]).lowercased() == "marker"
            let content = JSONField.string(p["content"])
            let role = JSONField.string(p["role"], default: marker ? "marker" : "system").lowercased()
            return PresetPromptItem(
                id: JSONField.string(p["id"], default: "\(presetId)-prompt-\(idx)"),
                identifier: JSONField.string(p["identifier"]),
                name: JSONField.string(p["name"], default: "条目 \(idx + 1)"),
                role: role,
                content: content,
                enabled: JSONField.bool(p["enabled"], default: true),
                injectionPosition: JSONField.int(p["injection_position"], default: 0),
                injectionDepth: JSONField.int(p["injection_depth"], default: 0),
                marker: marker,
                forbidOverwrite: JSONField.bool(p["forbid_overrides"], default: JSONField.bool(p["forbidOverrides"], default: JSONField.bool(p["forbid_overwrite"], default: JSONField.bool(p["forbidOverwrite"], default: false))))
            )
        }
    }

    static func parseMessages(_ raw: Any?, defaultCreated: String, resolveMedia: (String) -> URL?) -> [ChatMessage] {
        var out: [ChatMessage] = []
        for item in JSONField.list(raw) {
            guard let md = item as? [String: Any] else { continue }
            var imgs: [URL] = []
            var refs: [String] = []
            for r in JSONField.list(md["images"]) {
                let str = JSONField.string(r)
                guard !str.isEmpty else { continue }
                if str.hasPrefix("media://") || str.hasPrefix("file://") {
                    if !refs.contains(str) { refs.append(str) }
                    if let u = resolveMedia(str), !imgs.contains(u) { imgs.append(u) }
                }
            }
            let metaDict = JSONField.dict(md["imageMeta"])
            let meta: MessageImageMeta? = metaDict.isEmpty ? nil : MessageImageMeta(
                prompt: JSONField.string(metaDict["prompt"]),
                model: JSONField.string(metaDict["model"]),
                size: JSONField.string(metaDict["size"]),
                negativePrompt: JSONField.string(metaDict["negativePrompt"]),
                caption: JSONField.string(metaDict["caption"], default: "剧情配图")
            )
            // P2-14：收集未识别的原始字段（swipe_info / extra / 扩展字段等），写回时原样透传。
            let knownKeys: Set<String> = ["id","role","content","createdAt","images","imageMeta","excludeFromContext","alternatives","alternativeIndex","speakerName","translation","reasoningContent","rawExtraJSON","usage","inputTokens","outputTokens"]
            let usageDict = JSONField.dict(md["usage"])
            let parsedInputTokens = JSONField.int(usageDict["prompt_tokens"] ?? usageDict["input_tokens"] ?? usageDict["input"] ?? md["inputTokens"], default: 0)
            let parsedOutputTokens = JSONField.int(usageDict["completion_tokens"] ?? usageDict["output_tokens"] ?? usageDict["output"] ?? md["outputTokens"], default: 0)
            let extras = md.filter { !knownKeys.contains($0.key) }
            let extraJSON: String = {
                guard !extras.isEmpty, let data = try? JSONSerialization.data(withJSONObject: extras, options: [.sortedKeys]),
                      let str = String(data: data, encoding: .utf8) else { return "" }
                return str
            }()
            out.append(ChatMessage(
                id: JSONField.string(md["id"], default: UUID().uuidString),
                role: JSONField.string(md["role"], default: "assistant"),
                content: JSONField.string(md["content"]),
                createdAt: JSONField.string(md["createdAt"], default: defaultCreated),
                imageURLs: imgs,
                imageRefs: refs,
                imageMeta: meta,
                excludeFromContext: JSONField.bool(md["excludeFromContext"]),
                alternatives: JSONField.list(md["alternatives"]).map { JSONField.string($0) },
                alternativeIndex: JSONField.int(md["alternativeIndex"], default: 0),
                speakerName: JSONField.string(md["speakerName"]),
                translation: JSONField.string(md["translation"]),
                reasoningContent: JSONField.string(md["reasoningContent"]),
                rawExtraJSON: extraJSON,
                inputTokens: max(0, parsedInputTokens),
                outputTokens: max(0, parsedOutputTokens)
            ))
        }
        return out
    }

    static func messageDict(_ msg: ChatMessage, old: [String: Any]?) -> [String: Any] {
        var d = old ?? ["id": msg.id, "role": msg.role, "createdAt": msg.createdAt]
        // P2-14：先铺回原始未知字段，再由已知字段覆盖权威值。
        if !msg.rawExtraJSON.isEmpty, let data = msg.rawExtraJSON.data(using: .utf8),
           let extra = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in extra where d[k] == nil { d[k] = v }
        }
        d["id"] = msg.id
        d["role"] = msg.role
        d["content"] = msg.content
        if d["createdAt"] == nil { d["createdAt"] = msg.createdAt }
        if !msg.imageRefs.isEmpty { d["images"] = msg.imageRefs } else { d.removeValue(forKey: "images") }
        if let meta = msg.imageMeta {
            d["imageMeta"] = ["prompt": meta.prompt, "model": meta.model, "size": meta.size, "negativePrompt": meta.negativePrompt, "caption": meta.caption]
        } else { d.removeValue(forKey: "imageMeta") }
        if msg.excludeFromContext { d["excludeFromContext"] = true } else { d.removeValue(forKey: "excludeFromContext") }
        if msg.role == "assistant" {
            if msg.alternatives.isEmpty {
                d.removeValue(forKey: "alternatives")
                d.removeValue(forKey: "alternativeIndex")
            } else {
                d["alternatives"] = msg.alternatives
                d["alternativeIndex"] = msg.versionIndex
            }
        }
        if !msg.speakerName.isEmpty { d["speakerName"] = msg.speakerName } else { d.removeValue(forKey: "speakerName") }
        if !msg.translation.isEmpty { d["translation"] = msg.translation } else { d.removeValue(forKey: "translation") }
        if !msg.reasoningContent.isEmpty { d["reasoningContent"] = msg.reasoningContent } else { d.removeValue(forKey: "reasoningContent") }
        if msg.inputTokens > 0 || msg.outputTokens > 0 {
            d["usage"] = ["input": msg.inputTokens, "output": msg.outputTokens, "total": msg.inputTokens + msg.outputTokens]
            d.removeValue(forKey: "inputTokens")
            d.removeValue(forKey: "outputTokens")
        }
        return d
    }

    static func parseMemoryBook(_ raw: Any?) -> [MemoryFact] {
        JSONField.list(raw).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let content = JSONField.string(d["content"])
            guard !content.isEmpty else { return nil }
            let now = isoNowString()
            return MemoryFact(
                id: JSONField.string(d["id"], default: UUID().uuidString),
                content: content,
                category: JSONField.string(d["category"], default: "fact"),
                pinned: JSONField.bool(d["pinned"]),
                enabled: JSONField.bool(d["enabled"], default: true),
                sourceMessageId: JSONField.string(d["sourceMessageId"]).isEmpty ? nil : JSONField.string(d["sourceMessageId"]),
                createdAt: JSONField.string(d["createdAt"], default: now),
                updatedAt: JSONField.string(d["updatedAt"], default: now)
            )
        }
    }

    static func memoryBookDicts(_ facts: [MemoryFact]) -> [[String: Any]] {
        facts.map { f in
            var d: [String: Any] = ["id": f.id, "content": f.content, "category": f.category, "pinned": f.pinned, "enabled": f.enabled, "createdAt": f.createdAt, "updatedAt": f.updatedAt]
            if let sid = f.sourceMessageId { d["sourceMessageId"] = sid }
            return d
        }
    }

    static func parseTimeline(_ raw: Any?, defaultCreated: String, resolveMedia: (String) -> URL?) -> SessionTimeline? {
        guard let t = raw as? [String: Any] else { return nil }
        func checkpoint(_ obj: Any?) -> TimelineCheckpoint? {
            guard let d = obj as? [String: Any] else { return nil }
            return TimelineCheckpoint(
                id: JSONField.string(d["id"], default: UUID().uuidString),
                at: JSONField.string(d["at"], default: defaultCreated),
                label: JSONField.string(d["label"], default: "检查点"),
                branchId: JSONField.string(d["branchId"], default: ""),
                revision: JSONField.int(d["revision"], default: 0),
                messages: parseMessages(d["messages"], defaultCreated: defaultCreated, resolveMedia: resolveMedia),
                memorySummary: JSONField.string(d["memorySummary"]),
                memoryBook: parseMemoryBook(d["memoryBook"]),
                greetingIndex: d["greetingIndex"] == nil ? nil : JSONField.int(d["greetingIndex"]),
                mvuSnapshotJSON: { let m = JSONField.string(d["mvuSnapshotJSON"]); return m.isEmpty ? nil : m }(),
                guideQueue: GuideItem.parseList(d["guideQueue"]),
                compactedThroughMessageId: JSONField.string(d["compactedThroughMessageId"]),
                autoCheckResults: AutoCheckResult.parseList(d["autoCheckResults"]),
                scriptState: ScriptSessionState.parse(d["scriptState"]),
                compassState: CompassState.parse(d["compassState"])
            )
        }
        let cps = JSONField.list(t["checkpoints"]).compactMap { checkpoint($0) }
        return SessionTimeline(
            branchId: JSONField.string(t["branchId"]),
            revision: JSONField.int(t["revision"], default: 0),
            lastStoryChangeRevision: JSONField.int(t["lastStoryChangeRevision"], default: 0),
            checkpoints: cps,
            undo: checkpoint(t["undo"])
        )
    }

    static func timelineDict(_ t: SessionTimeline) -> [String: Any] {
        func cp(_ c: TimelineCheckpoint) -> [String: Any] {
            var d: [String: Any] = [
                "id": c.id, "at": c.at, "label": c.label, "branchId": c.branchId, "revision": c.revision,
                "messages": c.messages.map { messageDict($0, old: nil) },
                "memorySummary": c.memorySummary,
                "memoryBook": memoryBookDicts(c.memoryBook)
            ]
            if let g = c.greetingIndex { d["greetingIndex"] = g }
            if let m = c.mvuSnapshotJSON, !m.isEmpty { d["mvuSnapshotJSON"] = m }
            if !c.guideQueue.isEmpty { d["guideQueue"] = c.guideQueue.map { $0.toDict() } }
            if !c.compactedThroughMessageId.isEmpty { d["compactedThroughMessageId"] = c.compactedThroughMessageId }
            if !c.autoCheckResults.isEmpty { d["autoCheckResults"] = c.autoCheckResults.map { $0.toDict() } }
            if let ss = c.scriptState { d["scriptState"] = ss.toDict() }
            if !c.compassState.routes.isEmpty { d["compassState"] = c.compassState.toDict() }
            return d
        }
        var d: [String: Any] = ["branchId": t.branchId, "revision": t.revision, "lastStoryChangeRevision": t.lastStoryChangeRevision, "checkpoints": t.checkpoints.map(cp)]
        if let undo = t.undo { d["undo"] = cp(undo) }
        return d
    }

    static func parseTTSModels(_ raw: Any?) -> [LocalTTSModel] {
        JSONField.list(raw).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let name = JSONField.string(d["name"])
            let kind = JSONField.string(d["kind"], default: "piper")
            guard !name.isEmpty else { return nil }
            return LocalTTSModel(
                id: JSONField.string(d["id"], default: UUID().uuidString),
                name: name,
                kind: kind,
                modelPath: JSONField.string(d["modelPath"]),
                modelName: JSONField.string(d["modelName"]),
                executablePath: JSONField.string(d["executablePath"]),
                endpoint: JSONField.string(d["endpoint"]),
                voice: JSONField.string(d["voice"]),
                referenceAudio: JSONField.string(d["referenceAudio"]),
                referenceText: JSONField.string(d["referenceText"]),
                promptLang: JSONField.string(d["promptLang"], default: "zh"),
                notes: JSONField.string(d["notes"]),
                importedAt: JSONField.string(d["importedAt"], default: isoNowString())
            )
        }
    }

    static func parseCloudTTSModels(_ raw: Any?) -> [CloudTTSModel] {
        JSONField.list(raw).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let name = JSONField.string(d["name"])
            let base = JSONField.string(d["baseURL"])
            guard !name.isEmpty, !base.isEmpty else { return nil }
            let kind = JSONField.string(d["kind"], default: "openai").lowercased()
            return CloudTTSModel(
                id: JSONField.string(d["id"], default: UUID().uuidString),
                name: name,
                kind: ["openai", "elevenlabs", "azure"].contains(kind) ? kind : "openai",
                baseURL: base,
                modelName: JSONField.string(d["modelName"]),
                voice: JSONField.string(d["voice"]),
                notes: JSONField.string(d["notes"]),
                importedAt: JSONField.string(d["importedAt"], default: isoNowString())
            )
        }
    }

    static func cloudTTSModelDict(_ m: CloudTTSModel) -> [String: Any] {
        [
            "id": m.id, "name": m.name, "kind": m.kind, "baseURL": m.baseURL,
            "modelName": m.modelName, "voice": m.voice, "notes": m.notes, "importedAt": m.importedAt
        ]
    }

    static func ttsModelDict(_ m: LocalTTSModel) -> [String: Any] {
        [
            "id": m.id, "name": m.name, "kind": m.kind, "modelPath": m.modelPath, "modelName": m.modelName,
            "executablePath": m.executablePath, "endpoint": m.endpoint, "voice": m.voice,
            "referenceAudio": m.referenceAudio, "referenceText": m.referenceText,
            "promptLang": m.promptLang, "notes": m.notes, "importedAt": m.importedAt
        ]
    }
}
