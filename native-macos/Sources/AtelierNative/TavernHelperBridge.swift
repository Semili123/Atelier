import Foundation

// MARK: - 酒馆助手（TavernHelper）宿主桥（Swift 侧实现）
// JS 运行时与 WKWebView 沙盒通过同步/异步宿主调用访问 Atelier 的会话、变量、世界书、
// 正则与斜杠命令能力。所有写操作都直接作用于当前会话并落盘，避免"显示成功实际没保存"。

extension Store {
    private func stJSONString(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    private func stErrorPayload(_ message: String) -> String {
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
            return stJSONString(["ok": true, "messages": stChatMessageDicts()])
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
        default:
            return stErrorPayload("未知宿主操作：\(op)")
        }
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
        let key = session.key
        mutateSession(key: key) { s in
            s.macroVariables = newMacro
            if let newStat { s.mvuStatData = newStat }
        }
        _ = persistSession(key: key)
        return stJSONString(["ok": true])
    }

    // MARK: 聊天消息

    func stChatMessageDicts() -> [[String: Any]] {
        let charName = currentCharacter?.name ?? currentGroup?.name ?? "角色"
        let messages = currentSession?.messages ?? []
        return messages.enumerated().map { idx, msg in
            let role: String = msg.role == "user" ? "user" : (msg.role == "assistant" ? "assistant" : "system")
            let name: String
            if msg.role == "user" { name = personaName }
            else if msg.role == "assistant" { name = msg.speakerName.isEmpty ? charName : msg.speakerName }
            else { name = "System" }
            return [
                "message_id": idx,
                "name": name,
                "role": role,
                "is_user": msg.role == "user",
                "is_system": msg.role == "system",
                "message": MessageTextSanitizer.displayText(msg.content),
                "data": ["id": msg.id]
            ]
        }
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
        for item in incoming {
            if let id = item["id"] as? String, !id.isEmpty { byId[id] = item }
            else if let uid = (item["uid"] as? NSNumber)?.intValue {
                let all = stWorldbookEntryDicts()
                if all.indices.contains(uid), let id = all[uid]["id"] as? String { byId[id] = item }
            }
        }
        var updated = 0
        for bi in worldBooks.indices {
            for ei in worldBooks[bi].entries.indices {
                let id = worldBooks[bi].entries[ei].id
                guard let patch = byId[id] else { continue }
                if let content = patch["content"] as? String, worldBooks[bi].entries[ei].content != content {
                    worldBooks[bi].entries[ei].content = content
                    updated += 1
                }
                if let enabled = patch["enabled"] as? Bool, worldBooks[bi].entries[ei].enabled != enabled {
                    worldBooks[bi].entries[ei].enabled = enabled
                    updated += 1
                } else if let disable = patch["disable"] as? Bool, worldBooks[bi].entries[ei].enabled == disable {
                    worldBooks[bi].entries[ei].enabled = !disable
                    updated += 1
                }
            }
        }
        let key = currentSession?.key ?? ""
        if updated > 0 {
            if let ci = characters.firstIndex(where: { $0.id == currentSession?.characterId }) {
                for ei in characters[ci].loreEntries.indices {
                    let id = characters[ci].loreEntries[ei].id
                    guard let patch = byId[id] else { continue }
                    if let content = patch["content"] as? String, characters[ci].loreEntries[ei].content != content {
                        characters[ci].loreEntries[ei].content = content
                        updated += 1
                    }
                    if let enabled = patch["enabled"] as? Bool {
                        characters[ci].loreEntries[ei].enabled = enabled
                    } else if let disable = patch["disable"] as? Bool {
                        characters[ci].loreEntries[ei].enabled = !disable
                    }
                }
            }
            _ = persistLibrary()
            if !key.isEmpty { _ = persistSession(key: key) }
        }
        return stJSONString(["ok": true, "updated": updated])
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
        return stJSONString([
            "ok": result.errors.isEmpty,
            "output": output,
            "error": result.errors.joined(separator: "；"),
            "executed": result.executed,
            "deferredActions": result.actions.count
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