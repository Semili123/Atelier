import Foundation

// MARK: - 酒馆助手（TavernHelper）宿主桥（Swift 侧实现）
// JS 运行时与 WKWebView 沙盒通过同步/异步宿主调用访问 Atelier 的会话、变量、世界书、
// 正则与斜杠命令能力。所有写操作都直接作用于当前会话并落盘，避免"显示成功实际没保存"。

extension Store {
    func stJSONString(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    func stErrorPayload(_ message: String) -> String {
        stJSONString(["ok": false, "error": message])
    }

    /// 构造给 JS 运行时的宿主回调（捕获 Store 弱引用；必须在主线程同步调用）。
    func makeSTHostHandler() -> (String, String) -> String {
        return { [weak self] op, args in
            guard let self else { return "{}" }
            return self.handleSTHostOp(op, argsJSON: args)
        }
    }

    /// 统一宿主操作入口。op 见各 case；返回 JSON 字符串。
    func handleSTHostOp(_ op: String, argsJSON: String) -> String {
        let args: [String: Any] = {
            guard let data = argsJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            return obj
        }()
        switch op {
        case "vars.get":
            var vars: [String: Any] = [:]
            for (k, v) in (currentSession?.macroVariables ?? [:]) { vars[k] = v }
            vars["stat_data"] = currentSession?.mvuStatData ?? [:]
            return stJSONString(["ok": true, "variables": vars])
        case "vars.set":
            return stApplyVariablesSet(args)
        case "vars.global.get":
            return stJSONString(["ok": true, "variables": globalMacroVariables])
        case "vars.global.set":
            let incoming = args["variables"] as? [String: Any] ?? [:]
            func strVal(_ v: Any) -> String {
                if let s = v as? String { return s }
                if let n = v as? NSNumber { return n.stringValue }
                if let b = v as? Bool { return b ? "true" : "false" }
                if JSONSerialization.isValidJSONObject(v),
                   let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys]),
                   let s = String(data: d, encoding: .utf8) { return s }
                return String(describing: v)
            }
            var merged = globalMacroVariables
            for (k, v) in incoming {
                if v is NSNull { merged.removeValue(forKey: k) }
                else { merged[k] = strVal(v) }
            }
            globalMacroVariables = merged
            _ = persistLibrary()
            return stJSONString(["ok": true])
        case "mvu.get":
            return stJSONString(["ok": true, "statData": currentSession?.mvuStatData ?? [:]])
        case "mvu.set":
            guard let session = currentSession else { return stErrorPayload("当前没有会话") }
            guard let stat = args["statData"] as? [String: Any] else { return stErrorPayload("statData 必须是对象") }
            let key = session.key
            mutateSession(key: key) { $0.mvuStatData = stat }
            _ = persistSession(key: key)
            return stJSONString(["ok": true])
        case "chat.getMessages":
            return stJSONString(["ok": true, "messages": stChatMessageDicts(filteredBy: args)])
        case "chat.setMessages":
            return stApplyChatSet(args)
        case "chat.createMessages":
            return stApplyChatCreate(args)
        case "chat.deleteMessages":
            return stApplyChatDelete(args)
        case "worldbook.get":
            return stJSONString(["ok": true, "entries": stWorldbookEntryDicts()])
        case "worldbook.replace":
            return stApplyWorldbookReplace(args)
        case "slash.run":
            return stRunSlashCommand(String(describing: args["command"] ?? ""))
        case "regex.format":
            let text = args["text"] as? String ?? ""
            let placement = (args["placement"] as? NSNumber)?.intValue ?? 2
            let depth = (args["depth"] as? NSNumber)?.intValue ?? 0
            let isMarkdown = (args["isMarkdown"] as? Bool) ?? true
            let out = formatAsTavernRegexedString(text, placement: placement, depth: depth, isMarkdown: isMarkdown)
            return stJSONString(["ok": true, "text": out])
        case "macros.resolve":
            let text = args["text"] as? String ?? ""
            return stJSONString(["ok": true, "text": resolveSTMacros(text)])
        case "char.data":
            return stJSONString(["ok": true, "char": stCharDataDict(), "userName": personaName, "charName": currentCharacter?.name ?? ""])
        case "generate.raw", "generate.quiet":
            return stGenerateSync(args)
        case "slash.register":
            let n = (args["name"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            if let n = Optional(n), !n.isEmpty { stExtensionSlashNotice = "ST 扩展已注册斜杠命令 /\(n)" }
            return stJSONString(["ok": true])
        case "slash.unregister":
            return stJSONString(["ok": true])
        case "storage.get":
            let key = Self.stStorageUserDefaultsKey(args["key"] as? String ?? "")
            var value: Any = NSNull()
            if let saved = UserDefaults.standard.string(forKey: key) { value = saved }
            return stJSONString(["ok": true, "value": value])
        case "storage.set":
            let key = Self.stStorageUserDefaultsKey(args["key"] as? String ?? "")
            let value = args["value"] as? String ?? ""
            UserDefaults.standard.set(value, forKey: key)
            return stJSONString(["ok": true])
        case "storage.remove":
            let key = Self.stStorageUserDefaultsKey(args["key"] as? String ?? "")
            UserDefaults.standard.removeObject(forKey: key)
            return stJSONString(["ok": true])
        case "settings.save":
            let ok = persistMetaSettings()
            return stJSONString(["ok": ok])
        case "chat.save":
            guard let session = currentSession else { return stErrorPayload("当前没有会话") }
            let ok = persistSession(key: session.key)
            return stJSONString(["ok": ok])
        case "chat.reload":
            objectWillChange.send()
            return stJSONString(["ok": true])
        case "chat.sendUser", "chat.sendSystem":
            guard let session = currentSession, !session.isArchived else { return stErrorPayload("当前没有可写入的会话") }
            let text = (args["text"] as? String ?? args["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return stErrorPayload("消息内容为空") }
            let isSystem = op == "chat.sendSystem"
            let msg = ChatMessage(
                id: "msg-\(UUID().uuidString.lowercased())",
                role: isSystem ? "system" : "user",
                content: text,
                createdAt: isoNowString()
            )
            let key = session.key
            mutateSession(key: key) { $0.messages.append(msg) }
            _ = persistSession(key: key)
            return stJSONString(["ok": true, "messageId": msg.id])
        case "chat.deleteLast":
            guard let session = currentSession, !session.isArchived else { return stErrorPayload("当前没有可写入的会话") }
            let key = session.key
            var removed = false
            mutateSession(key: key) {
                if !$0.messages.isEmpty {
                    $0.messages.removeLast()
                    removed = true
                }
            }
            if removed { _ = persistSession(key: key) }
            return stJSONString(["ok": true, "removed": removed])
        default:
            return stErrorPayload("未知宿主操作：\(op)")
        }
    }

    /// P1-11：SillyTavern 扩展 localStorage 持久化到 UserDefaults（按 `atelier.stExtKV.<key>` 存放）。
    static func stStorageUserDefaultsKey(_ rawKey: String) -> String {
        "atelier.stExtKV.\(rawKey)"
    }

    // MARK: 变量写入

    private func stApplyVariablesSet(_ args: [String: Any]) -> String {
        guard let session = currentSession else { return stErrorPayload("当前没有会话") }
        let incoming = args["variables"] as? [String: Any] ?? [:]
        var newMacro: [String: String] = [:]
        var newStat: [String: Any]?
        for (k, v) in incoming {
            if k == "stat_data" {
                if let d = v as? [String: Any] { newStat = d }
                continue
            }
            if v is NSNull { continue }
            if let s = v as? String { newMacro[k] = s }
            else if let n = v as? NSNumber { newMacro[k] = n.stringValue }
            else if let b = v as? Bool { newMacro[k] = b ? "true" : "false" }
            else if JSONSerialization.isValidJSONObject(v),
                    let data = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys]),
                    let s = String(data: data, encoding: .utf8) { newMacro[k] = s }
        }
        // P1-12：与插件宿主 vars.set 保持一致，逐键合并而不是整体替换（传入单个键不会清空其他变量）。
        let key = session.key
        var merged = session.macroVariables
        for (k, v) in incoming where v is NSNull { merged.removeValue(forKey: k) }
        for (k, v) in newMacro { merged[k] = v }
        mutateSession(key: key) { s in
            s.macroVariables = merged
            if let newStat { s.mvuStatData = newStat }
        }
        _ = persistSession(key: key)
        return stJSONString(["ok": true])
    }

    // MARK: 聊天消息

    func stChatMessageDicts() -> [[String: Any]] {
        stChatMessageDicts(filteredBy: [:])
    }

    /// P1-12：按调用方传入的范围/条数/下标切片，并附带 swipes/swipe_id 等完整字段，避免大聊天每次全量传输。
    func stChatMessageDicts(filteredBy args: [String: Any]) -> [[String: Any]] {
        let charName = currentCharacter?.name ?? currentGroup?.name ?? "角色"
        let all = currentSession?.messages ?? []
        var start = 0
        var end = max(0, all.count - 1)
        var hasRange = false
        if let rangeNum = args["range"] as? NSNumber {
            let count = max(0, rangeNum.intValue)
            start = max(0, all.count - count)
            hasRange = true
        } else if let rangeStr = args["range"] as? String, !rangeStr.isEmpty {
            let parts = rangeStr.split(separator: "-").map { String($0).trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]) {
                start = min(a, b); end = max(a, b); hasRange = true
            } else if parts.count == 1, let n = Int(parts[0]) {
                start = n; end = n; hasRange = true
            }
        }
        if let idRaw = args["id"] as? NSNumber, !hasRange { start = idRaw.intValue; end = start; hasRange = true }
        if let countNum = args["count"] as? NSNumber, !hasRange {
            start = max(0, all.count - max(0, countNum.intValue)); hasRange = true
        }
        if let limitNum = args["limit"] as? NSNumber, !hasRange {
            start = max(0, all.count - max(0, limitNum.intValue)); hasRange = true
        }
        if let s = (args["start"] as? NSNumber)?.intValue { start = s; hasRange = true }
        if let e = (args["end"] as? NSNumber)?.intValue { end = e; hasRange = true }
        if args["page"] != nil, !hasRange, let page = (args["page"] as? NSNumber)?.intValue {
            let ps = max(1, (args["pageSize"] as? NSNumber)?.intValue ?? 20)
            start = page * ps; end = min(all.count - 1, start + ps - 1); hasRange = true
        }
        if all.isEmpty { return [] }
        start = max(0, min(all.count - 1, start))
        end = max(start, min(all.count - 1, end))
        var out: [[String: Any]] = []
        for idx in start...end {
            let msg = all[idx]
            let role: String = msg.role == "user" ? "user" : (msg.role == "assistant" ? "assistant" : "system")
            let name: String
            if msg.role == "user" { name = personaName }
            else if msg.role == "assistant" { name = msg.speakerName.isEmpty ? charName : msg.speakerName }
            else { name = "System" }
            let swipes = msg.alternatives.isEmpty ? [msg.content] : msg.alternatives
            out.append([
                "message_id": idx,
                "name": name,
                "role": role,
                "is_user": msg.role == "user",
                "is_system": msg.role == "system",
                "message": MessageTextSanitizer.displayText(msg.content),
                "swipes": swipes,
                "swipe_id": msg.versionIndex,
                "is_hidden": msg.excludeFromContext,
                "extra": ["type": msg.role],
                "data": ["id": msg.id]
            ])
        }
        return out
    }

    private func stApplyChatSet(_ args: [String: Any]) -> String {
        guard let session = currentSession else { return stErrorPayload("当前没有会话") }
        let list = args["messages"] as? [[String: Any]] ?? []
        let key = session.key
        var changed = 0
        mutateSession(key: key) { s in
            for item in list {
                guard let idx = (item["message_id"] as? NSNumber)?.intValue, s.messages.indices.contains(idx) else { continue }
                if let text = item["message"] as? String, s.messages[idx].content != text {
                    s.messages[idx].content = text
                    let aidx = s.messages[idx].alternativeIndex
                    if s.messages[idx].alternatives.indices.contains(aidx) { s.messages[idx].alternatives[aidx] = text }
                    changed += 1
                }
            }
        }
        if changed > 0 { _ = persistSession(key: key) }
        return stJSONString(["ok": true, "changed": changed])
    }

    private func stApplyChatCreate(_ args: [String: Any]) -> String {
        guard let session = currentSession else { return stErrorPayload("当前没有会话") }
        let list = args["messages"] as? [[String: Any]] ?? []
        let key = session.key
        let now = FormattingHelpers.nowISO()
        var created: [Int] = []
        mutateSession(key: key) { s in
            for item in list {
                guard let text = item["message"] as? String, !text.isEmpty else { continue }
                let isUser = (item["is_user"] as? Bool) ?? (item["role"] as? String == "user")
                let role = isUser ? "user" : (item["role"] as? String == "system" ? "system" : "assistant")
                let name = item["name"] as? String ?? ""
                let msg = ChatMessage(id: "msg-\(UUID().uuidString.lowercased())", role: role, content: text, createdAt: now, speakerName: isUser ? "" : name)
                s.messages.append(msg)
                created.append(s.messages.count - 1)
            }
        }
        if !created.isEmpty { _ = persistSession(key: key) }
        return stJSONString(["ok": true, "created": created])
    }

    private func stApplyChatDelete(_ args: [String: Any]) -> String {
        guard let session = currentSession else { return stErrorPayload("当前没有会话") }
        let ids: [Int] = (args["ids"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }
        guard !ids.isEmpty else { return stJSONString(["ok": true, "deleted": 0]) }
        let key = session.key
        var deleted = 0
        mutateSession(key: key) { s in
            for idx in Set(ids).sorted(by: >) where s.messages.indices.contains(idx) {
                s.messages.remove(at: idx)
                deleted += 1
            }
        }
        if deleted > 0 { _ = persistSession(key: key) }
        return stJSONString(["ok": true, "deleted": deleted])
    }

    // MARK: 世界书

    func stWorldbookEntryDicts() -> [[String: Any]] {
        let session = currentSession
        let boundIds = session?.contextBinding?.worldBookIds ?? []
        let books = boundIds.isEmpty ? worldBooks : worldBooks.filter { boundIds.contains($0.id) }
        var entries: [[String: Any]] = []
        var uid = 0
        for book in books {
            for e in book.entries {
                entries.append([
                    "uid": uid, "id": e.id, "book": book.name, "comment": e.title, "title": e.title,
                    "key": e.keys, "keysecondary": e.secondaryKeys, "content": e.content,
                    "enabled": e.enabled, "constant": e.constant, "order": e.order,
                    "position": e.position, "depth": e.depth, "role": e.role,
                    "probability": e.probability, "disable": !e.enabled
                ])
                uid += 1
            }
        }
        if let card = currentCharacter {
            for e in card.loreEntries {
                entries.append([
                    "uid": uid, "id": e.id, "book": card.name, "comment": e.title, "title": e.title,
                    "key": e.keys, "keysecondary": e.secondaryKeys, "content": e.content,
                    "enabled": e.enabled, "constant": e.constant, "order": e.order,
                    "position": e.position, "depth": e.depth, "role": e.role,
                    "probability": e.probability, "disable": !e.enabled
                ])
                uid += 1
            }
        }
        return entries
    }

    private func stApplyWorldbookReplace(_ args: [String: Any]) -> String {
        let incoming = args["entries"] as? [[String: Any]] ?? []
        guard !incoming.isEmpty else { return stJSONString(["ok": true, "updated": 0]) }
        var byId: [String: [String: Any]] = [:]
        var byUid: [Int: [String: Any]] = [:]
        let all = stWorldbookEntryDicts()
        for item in incoming {
            if let id = item["id"] as? String, !id.isEmpty { byId[id] = item }
            if let uid = (item["uid"] as? NSNumber)?.intValue { byUid[uid] = item }
            if let uid = item["uid"] as? Int { byUid[uid] = item }
        }
        func patchFor(id: String, uid: Int) -> [String: Any]? {
            byId[id] ?? byUid[uid]
        }
        // P1-12：独立更新全局世界书与角色卡内嵌世界书；不再因全局 updated == 0 而跳过内嵌词条。
        var updated = 0
        for bi in worldBooks.indices {
            for ei in worldBooks[bi].entries.indices {
                let e = worldBooks[bi].entries[ei]
                let uid = all.first(where: { $0["id"] as? String == e.id })?["uid"] as? Int ?? -1
                guard let patch = patchFor(id: e.id, uid: uid) else { continue }
                let (patched, changed) = applyLorePatch(e, patch: patch)
                if changed { worldBooks[bi].entries[ei] = patched; updated += 1 }
            }
        }
        if let ci = characters.firstIndex(where: { $0.id == currentSession?.characterId }) {
            for ei in characters[ci].loreEntries.indices {
                let e = characters[ci].loreEntries[ei]
                let uid = all.first(where: { $0["id"] as? String == e.id })?["uid"] as? Int ?? -1
                guard let patch = patchFor(id: e.id, uid: uid) else { continue }
                let (patched, changed) = applyLorePatch(e, patch: patch)
                if changed { characters[ci].loreEntries[ei] = patched; updated += 1 }
            }
        }
        let key = currentSession?.key ?? ""
        if updated > 0 {
            _ = persistLibrary()
            if !key.isEmpty { _ = persistSession(key: key) }
        }
        return stJSONString(["ok": true, "updated": updated])
    }

    private func applyLorePatch(_ e: LoreEntry, patch: [String: Any]) -> (LoreEntry, Bool) {
        var changed = false
        var content = e.content
        if let c = patch["content"] as? String, c != content { content = c; changed = true }
        var enabled = e.enabled
        if let en = patch["enabled"] as? Bool, en != enabled { enabled = en; changed = true }
        else if let dis = patch["disable"] as? Bool, dis == enabled { enabled = !dis; changed = true }
        var keys = e.keys
        if let k = patch["key"] as? [String] ?? patch["keys"] as? [String], k != keys { keys = k; changed = true }
        var secondary = e.secondaryKeys
        if let k = patch["keysecondary"] as? [String] ?? patch["secondary_keys"] as? [String], k != secondary { secondary = k; changed = true }
        var order = e.order
        if let o = (patch["order"] as? NSNumber)?.intValue ?? patch["insertion_order"] as? Int, o != order { order = o; changed = true }
        var depth = e.depth
        if let d = (patch["depth"] as? NSNumber)?.intValue, d != depth { depth = d; changed = true }
        var position = e.position
        if let p = (patch["position"] as? NSNumber)?.intValue, p != position { position = p; changed = true }
        var role = e.role
        if let r = (patch["role"] as? NSNumber)?.intValue, r != role { role = r; changed = true }
        var constant = e.constant
        if let c = patch["constant"] as? Bool, c != constant { constant = c; changed = true }
        var probability = e.probability
        if let p = (patch["probability"] as? NSNumber)?.intValue, p != probability { probability = p; changed = true }
        guard changed else { return (e, false) }
        let out = LoreEntry(
            id: e.id, title: e.title, keys: keys, content: content, enabled: enabled, constant: constant,
            secondaryKeys: secondary, selectiveLogic: e.selectiveLogic, position: position, depth: depth,
            role: role, order: order, probability: probability, group: e.group, groupWeight: e.groupWeight,
            sticky: e.sticky, cooldown: e.cooldown, delay: e.delay, caseSensitive: e.caseSensitive,
            wholeWord: e.wholeWord, excludeRecursion: e.excludeRecursion, preventRecursion: e.preventRecursion,
            triggers: e.triggers, vectorized: e.vectorized, automationId: e.automationId,
            groupOverride: e.groupOverride, useGroupScoring: e.useGroupScoring, groupScoring: e.groupScoring,
            delayUntilRecursion: e.delayUntilRecursion
        )
        return (out, true)
    }

    // MARK: 斜杠命令 / 宏 / 正则

    /// 执行 STScript 的纯变量/输出类命令（/setvar /getvar /echo 等）。
    /// 生成类动作（/send /continue 等）不在宿主调用中触发，避免在提示词构建期间递归生成。
    func stRunSlashCommand(_ command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return stJSONString(["ok": false, "error": "空命令"]) }
        let ctx = makeStScriptContext()
        let result = StScriptEngine.run(trimmed, context: ctx)
        if let session = currentSession {
            if result.chatVariables != ctx.chatVariables {
                let key = session.key
                let updated = result.chatVariables
                mutateSession(key: key) { $0.macroVariables = updated }
                _ = persistSession(key: key)
            }
            if result.globalVariables != ctx.globalVariables {
                globalMacroVariables = result.globalVariables
                _ = persistLibrary()
            }
        }
        let output = !result.output.isEmpty ? result.output : result.pipe
        // P0-05：生成类动作（/send /sys /continue /regenerate /impersonate）真正交给统一动作执行器，不再假成功。
        var triggered = false
        var actionNote = ""
        if result.errors.isEmpty && !result.actions.isEmpty {
            let outcome = executeSlashActions(result.actions)
            triggered = outcome.triggered
            actionNote = outcome.note
        }
        return stJSONString([
            "ok": result.errors.isEmpty && actionNote.isEmpty,
            "output": output,
            "result": output,
            "error": result.errors.isEmpty ? actionNote : result.errors.joined(separator: "；"),
            "executed": result.executed,
            "triggered": triggered,
            "deferredActions": 0
        ])
    }

    /// 解析 ST 宏（{{char}} / {{user}} / 变量等）。
    func resolveSTMacros(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        let session = currentSession
        let char = currentCharacter
        var ctx = MacroContext(
            charName: char?.name ?? currentGroup?.name ?? "角色",
            userName: personaName,
            description: char?.description ?? "",
            personality: char?.personality ?? "",
            scenario: char?.scenario ?? "",
            persona: userPersonas.first(where: { $0.id == (session?.contextBinding?.personaId ?? defaultPersonaId) })?.description ?? "",
            systemPrompt: char?.systemPrompt ?? "",
            postHistory: char?.postHistoryInstructions ?? "",
            examples: char?.exampleDialogues ?? "",
            variables: globalMacroVariables
                .merging(session?.macroVariables ?? [:]) { _, new in new }
                .merging(MvuEngine.flattenStatVariables(session?.mvuStatData ?? [:])) { _, new in new },
            firstMessage: char?.firstMessage ?? ""
        )
        return MacroEngine.resolve(text, context: &ctx)
    }

    /// SillyTavern 前端正则格式化（formatAsTavernRegexedString）。
    /// placement：1 用户输入 / 2 AI 输出 / 3 斜杠命令 / 5 世界书 / 6 思考。
    func formatAsTavernRegexedString(_ text: String, placement: Int, depth: Int = 0, isMarkdown: Bool = true, isEdit: Bool = false) -> String {
        guard !text.isEmpty else { return text }
        let rules = resolvedRegexRules(for: currentSession)
        let identity = RegexIdentity(charName: currentCharacter?.name ?? "", userName: personaName)
        let res = RegexTextEngine.applyDetailed(text, rules: rules, placement: placement, depth: depth, isMarkdown: isMarkdown, isEdit: isEdit, identity: identity)
        return res.text
    }

    func stCharDataDict() -> [String: Any] {
        guard let c = currentCharacter else { return ["name": currentGroup?.name ?? ""] }
        return [
            "name": c.name, "description": c.description, "personality": c.personality,
            "scenario": c.scenario, "firstMessage": c.firstMessage,
            "systemPrompt": c.systemPrompt, "postHistoryInstructions": c.postHistoryInstructions,
            "exampleDialogues": c.exampleDialogues
        ]
    }
}