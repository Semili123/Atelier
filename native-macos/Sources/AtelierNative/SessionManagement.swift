import AppKit
import Foundation

enum ShardIO {
    static let lock = NSRecursiveLock()
    /// P2-04：会话分片的 JSON 编码与整文件写盘统一放到串行后台队列，避免长对话保存阻塞主线程。
    static let writeQueue = DispatchQueue(label: "com.atelier.shard.write", qos: .utility)
    private static let metaLock = NSLock()
    private static var pendingTokens: [String: UUID] = [:]
    private static var latestMtimes: [String: Date] = [:]

    /// 等待所有已排队的后台写盘完成（重载/备份/导入/退出前调用，保证读取到最新落盘数据）。
    static func flushPendingWrites() {
        writeQueue.sync {}
    }

    static func beginWrite(path: String) -> UUID {
        let token = UUID()
        metaLock.lock(); pendingTokens[path] = token; metaLock.unlock()
        return token
    }

    static func completeWrite(path: String, token: UUID, mtime: Date?) {
        metaLock.lock()
        if pendingTokens[path] == token {
            pendingTokens.removeValue(forKey: path)
            if let mtime { latestMtimes[path] = mtime }
        }
        metaLock.unlock()
    }

    static func isPending(path: String) -> Bool {
        metaLock.lock(); defer { metaLock.unlock() }
        return pendingTokens[path] != nil
    }

    static func recordedMtime(path: String) -> Date? {
        metaLock.lock(); defer { metaLock.unlock() }
        return latestMtimes[path]
    }

    /// 重新读盘/导入后，用磁盘真实 mtime 覆盖缓存，避免把外部修改误判为本次会话写入。
    static func seedMtimes(_ mtimes: [String: Date]) {
        metaLock.lock()
        latestMtimes = mtimes
        pendingTokens.removeAll()
        metaLock.unlock()
    }

    /// 后台编码并原子写入；完成后记录新 mtime 并清理 pending 标记。
    static func enqueueWrite(path: String, dict: [String: Any], onError: @escaping @MainActor (String) -> Void) {
        let token = beginWrite(path: path)
        writeQueue.async {
            do {
                let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                let url = URL(fileURLWithPath: path)
                try data.write(to: url, options: .atomic)
                let mt = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
                completeWrite(path: path, token: token, mtime: mt)
            } catch {
                completeWrite(path: path, token: token, mtime: nil)
                let msg = error.localizedDescription
                Task { @MainActor in onError(msg) }
            }
        }
    }
}

extension Store {
    // MARK: - 会话文件定位与重载

    func sessionShardPath(for characterId: String) -> URL {
        if let existing = sessionFilePathByKey.first(where: { key, _ in key.hasPrefix(characterId + ":") })?.value {
            return URL(fileURLWithPath: existing)
        }
        let hex = characterId.utf8.map { String(format: "%02x", $0) }.joined()
        return shardsDirectory.appendingPathComponent("sessions").appendingPathComponent("\(hex).json")
    }

    func readSessionShard(for characterId: String) -> [String: Any] {
        let url = sessionShardPath(for: characterId)
        if let data = try? Data(contentsOf: url),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var out = dict
            out["characterId"] = characterId
            if out["archived"] == nil { out["archived"] = [] }
            return out
        }
        return ["characterId": characterId, "archived": []]
    }

    func writeSessionShard(_ dict: [String: Any], for characterId: String) -> Bool {
        let url = sessionShardPath(for: characterId)
        // P2-04：分片的编码与整文件写盘交给串行后台队列；此处仅同步更新内存字典并排队写入。
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            statusBanner = "会话分片写入失败：\(error.localizedDescription)"
            return false
        }
        rawFileDicts[url.path] = dict
        ShardIO.enqueueWrite(path: url.path, dict: dict) { [weak self] msg in
            self?.statusBanner = "会话分片写入失败：\(msg)"
        }
        return true
    }

    func reloadKeepingSelection(_ key: String? = nil) {
        ShardIO.flushPendingWrites()
        loadFromDisk()
        if let key, let s = sessions.first(where: { $0.key == key }) {
            selectedSessionKey = s.key
            selectedCharacterId = s.characterId
            sidebarSelection = "sess:\(s.key)"
        } else if let cur = currentSession, sessions.contains(where: { $0.key == cur.key }) {
            selectedSessionKey = cur.key
            sidebarSelection = "sess:\(cur.key)"
        } else if let first = sessions.first(where: { !$0.isArchived }) ?? sessions.first {
            selectedSessionKey = first.key
            selectedCharacterId = first.characterId
            sidebarSelection = "sess:\(first.key)"
        } else {
            selectedSessionKey = nil
            sidebarSelection = nil
        }
        syncStructuredCandidatesForCurrentSession()
    }

    // MARK: - 会话身份宏（{{user}} / <user> / {{char}}）

    /// 解析某个会话绑定的玩家名字：会话级人格绑定优先，其次默认人格，最后回退 current persona。
    func resolvedPersonaName(for session: SessionItem?) -> String {
        if let pid = session?.contextBinding?.personaId, !pid.isEmpty,
           let p = userPersonas.first(where: { $0.id == pid }),
           !p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return p.name
        }
        if let p = userPersonas.first(where: { $0.id == defaultPersonaId }) ?? userPersonas.first,
           !p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return p.name
        }
        let fallback = personaName.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "玩家" : fallback
    }

    func resolvedCharacterName(for session: SessionItem?) -> String {
        guard let session else { return currentCharacter?.name ?? "角色" }
        if session.characterId.hasPrefix("group:") {
            return currentGroup?.name ?? "群聊"
        }
        if let c = characters.first(where: { $0.id == session.characterId }) { return c.name }
        return currentCharacter?.name ?? "角色"
    }

    /// 把正文/提示词历史中的 `{{user}}`/`<user>`/`{{char}}`/`<char>` 替换成真实名字。
    func resolveIdentityText(_ raw: String, sessionKey: String? = nil) -> String {
        let session = sessionKey.flatMap { key in sessions.first(where: { $0.key == key }) } ?? currentSession
        return MacroEngine.resolveIdentity(raw, charName: resolvedCharacterName(for: session), userName: resolvedPersonaName(for: session))
    }

    // MARK: - 会话管理

    /// 为角色卡新建游玩会话（旧 current 移入 active 继续「进行中」，不再自动归档；归档只由用户手动触发）。
    @discardableResult
    func createNewSession(
        for characterId: String,
        greetingText: String? = nil,
        title: String = "",
        copyMessages: [ChatMessage]? = nil,
        copyMemorySummary: String = "",
        copyMemoryBook: [MemoryFact] = [],
        presetId overridePreset: String? = nil,
        copyScriptState: ScriptSessionState? = nil,
        copyCompassState: CompassState? = nil,
        copyFatePoints: Int? = nil,
        copyMemorySnapshots: [MemoryRoundSnapshot]? = nil
    ) -> String? {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        var file = readSessionShard(for: characterId)
        var activeList = (file["active"] as? [[String: Any]]) ?? JSONField.list(file["active"]).compactMap { $0 as? [String: Any] }
        if let cur = file["current"] as? [String: Any] {
            let curId = JSONField.string(cur["id"])
            activeList.removeAll { JSONField.string($0["id"]) == curId }
            if !curId.isEmpty { activeList.insert(cur, at: 0) }
            file.removeValue(forKey: "current")
        }
        if activeList.isEmpty { file.removeValue(forKey: "active") } else { file["active"] = activeList }
        let now = isoNowString()
        let sid = "sess-\(UUID().uuidString.lowercased())"
        var messagesDicts: [[String: Any]] = []
        if let copyMessages {
            let key = selectedSessionKey
            let oldMsgs: [String: Any] = currentSessionRawMessages(key: key) ?? [:]
            messagesDicts = copyMessages.map { ShardParsing.messageDict($0, old: oldMsgs[$0.id] as? [String: Any]) }
        } else if let greetingText, !greetingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let msg = ChatMessage(id: "msg-\(UUID().uuidString.lowercased())", role: "assistant", content: greetingText, createdAt: now)
            messagesDicts = [ShardParsing.messageDict(msg, old: nil)]
        }
        let modelId = activeModel
        var current: [String: Any] = [
            "id": sid,
            "createdAt": now,
            "updatedAt": now,
            "messages": messagesDicts,
            "modelId": modelId,
            "presetId": overridePreset ?? activePresetId
        ]
        if !title.isEmpty { current["title"] = title }
        if !copyMemorySummary.isEmpty { current["memorySummary"] = copyMemorySummary }
        if !copyMemoryBook.isEmpty { current["memoryBook"] = ShardParsing.memoryBookDicts(copyMemoryBook) }
        if let ss = copyScriptState { current["scriptState"] = ss.toDict() }
        if let cs = copyCompassState, !cs.routes.isEmpty { current["compassState"] = cs.toDict() }
        if let fp = copyFatePoints { current["fatePoints"] = fp }
        if let ms = copyMemorySnapshots, !ms.isEmpty { current["memorySnapshots"] = ms.map { $0.toDict() } }
        file["current"] = current
        guard writeSessionShard(file, for: characterId) else { return nil }
        let key = "\(characterId):\(sid)"
        reloadKeepingSelection(key)
        statusBanner = copyMessages == nil ? "已新建会话。" : "已创建分支会话。"
        return key
    }

    private func currentSessionRawMessages(key: String?) -> [String: Any]? {
        // P2-14：从磁盘分片当前会话槽位读取原始消息字典，供分支复制/编辑往返透传未知元数据。
        guard let key else { return nil }
        guard let path = sessionFilePathByKey[key], let fileDict = rawFileDicts[path] else { return nil }
        let cur: [String: Any]?
        if let c = fileDict["current"] as? [String: Any], JSONField.string(c["id"]) == key.components(separatedBy: ":").last {
            cur = c
        } else if let active = fileDict["active"] as? [[String: Any]],
                  let slot = active.first(where: { JSONField.string($0["id"]) == key.components(separatedBy: ":").last }) {
            cur = slot
        } else {
            cur = fileDict["current"] as? [String: Any]
        }
        guard let cur else { return nil }
        var map: [String: Any] = [:]
        for raw in JSONField.list(cur["messages"]) {
            if let md = raw as? [String: Any] {
                let mid = JSONField.string(md["id"])
                if !mid.isEmpty { map[mid] = md }
            }
        }
        return map
    }

    @discardableResult
    func createBranch(from session: SessionItem, upTo index: Int?, title: String? = nil) -> String? {
        let end: Int
        if let index { end = min(max(index, 0), max(session.messages.count - 1, 0)) }
        else { end = max(session.messages.count - 1, 0) }
        guard !session.messages.isEmpty, end >= 0 else {
            statusBanner = "当前会话没有可分支的消息。"
            return nil
        }
        emitTimelineEvent(.fork, sessionKey: session.key)
        let prefix = Array(session.messages.prefix(end + 1))
        let branchTitle = title ?? "分支：\(session.displayTitle)"
        // 先把源会话（若为 current）落盘，避免后续移动 current 丢失未写内容。
        if !session.isArchived, currentSession?.key == session.key { _ = persistSession(key: session.key) }
        return createNewSession(
            for: session.characterId,
            title: branchTitle,
            copyMessages: prefix,
            copyMemorySummary: session.memorySummary,
            copyMemoryBook: session.memoryBook,
            presetId: session.presetId,
            copyScriptState: session.scriptState,
            copyCompassState: session.compassState,
            copyFatePoints: session.fatePoints,
            copyMemorySnapshots: session.memorySnapshots
        )
    }

    @discardableResult
    func createEditedBranch(from session: SessionItem, messageId: String, newContent: String) -> String? {
        guard let idx = session.messages.firstIndex(where: { $0.id == messageId }) else { return nil }
        emitTimelineEvent(.fork, sessionKey: session.key)
        var prefix = Array(session.messages.prefix(idx + 1))
        if !prefix.isEmpty {
            let old = prefix[idx]
            prefix[idx] = ChatMessage(
                id: old.id, role: old.role, content: newContent, createdAt: old.createdAt,
                imageURLs: old.imageURLs, imageRefs: old.imageRefs, imageMeta: old.imageMeta,
                excludeFromContext: old.excludeFromContext, alternatives: [], alternativeIndex: 0, speakerName: old.speakerName
            )
        }
        if !session.isArchived, currentSession?.key == session.key { _ = persistSession(key: session.key) }
        return createNewSession(
            for: session.characterId,
            title: "编辑分支：\(session.displayTitle)",
            copyMessages: prefix,
            copyMemorySummary: session.memorySummary,
            copyMemoryBook: session.memoryBook,
            presetId: session.presetId,
            copyScriptState: session.scriptState,
            copyCompassState: session.compassState,
            copyFatePoints: session.fatePoints,
            copyMemorySnapshots: session.memorySnapshots
        )
    }

    @discardableResult
    func renameSession(_ session: SessionItem, title: String) -> Bool {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var file = readSessionShard(for: session.characterId)
        var current = file["current"] as? [String: Any]
        var active = (file["active"] as? [[String: Any]]) ?? JSONField.list(file["active"]).compactMap { $0 as? [String: Any] }
        var archived = (file["archived"] as? [[String: Any]]) ?? []
        let now = isoNowString()
        var found = false
        func applyTitle(_ dict: inout [String: Any]) {
            if trimmed.isEmpty {
                dict.removeValue(forKey: "title")
            } else {
                dict["title"] = trimmed
            }
            dict["updatedAt"] = now
        }
        if !session.isArchived, JSONField.string(current?["id"]) == session.id {
            var copy = current ?? [:]
            applyTitle(&copy)
            current = copy
            file["current"] = current
            found = true
        } else if let idx = active.firstIndex(where: { JSONField.string($0["id"]) == session.id }) {
            applyTitle(&active[idx])
            archived.removeAll { JSONField.string($0["id"]) == session.id }
            file["active"] = active
            found = true
        } else if let idx = archived.firstIndex(where: { JSONField.string($0["id"]) == session.id }) {
            applyTitle(&archived[idx])
            file["archived"] = archived
            found = true
        }
        guard found else {
            statusBanner = "未找到要重命名的会话。"
            return false
        }
        guard writeSessionShard(file, for: session.characterId) else { return false }
        if let idx = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[idx].title = trimmed
            sessions[idx].updatedAt = now
        }
        statusBanner = "已重命名会话。"
        return true
    }

    /// 归档或取消归档。
    /// - 归档：从 current/active 移入 archived（只读保留）；若归档的是 current，则自动把 active 中最近会话提升为 current。
    /// - 恢复：从 archived 移回 active；若当前没有 current 则直接成为 current，否则保留现有 current 并把恢复的会话接入 active。
    @discardableResult
    func toggleArchive(_ session: SessionItem) -> Bool {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        if !session.isArchived, currentSession?.key == session.key { _ = persistSession(key: session.key) }
        var file = readSessionShard(for: session.characterId)
        var current = file["current"] as? [String: Any]
        var active = (file["active"] as? [[String: Any]]) ?? JSONField.list(file["active"]).compactMap { $0 as? [String: Any] }
        var archived = (file["archived"] as? [[String: Any]]) ?? []
        var tieToSelect: String? = nil
        if !session.isArchived {
            if let cur = current, JSONField.string(cur["id"]) == session.id {
                archived.insert(cur, at: 0)
                current = nil
                active.sort { JSONField.string($0["updatedAt"], default: JSONField.string($0["createdAt"])) > JSONField.string($1["updatedAt"], default: JSONField.string($1["createdAt"])) }
                if !active.isEmpty { current = active.removeFirst() }
            } else if let idx = active.firstIndex(where: { JSONField.string($0["id"]) == session.id }) {
                archived.insert(active.remove(at: idx), at: 0)
            } else {
                statusBanner = "未找到要归档的会话。"
                return false
            }
        } else if let idx = archived.firstIndex(where: { JSONField.string($0["id"]) == session.id }) {
            let target = archived.remove(at: idx)
            if current == nil {
                current = target
            } else {
                active.insert(target, at: 0)
            }
            tieToSelect = "\(session.characterId):\(session.id)"
        } else {
            statusBanner = "未找到要恢复的会话。"
            return false
        }
        active.removeAll { item in JSONField.string(item["id"]) == JSONField.string(current?["id"]) }
        if let current { file["current"] = current } else { file.removeValue(forKey: "current") }
        if active.isEmpty { file.removeValue(forKey: "active") } else { file["active"] = active }
        file["archived"] = archived
        guard writeSessionShard(file, for: session.characterId) else { return false }
        let fallbackKey = current.map { "\(session.characterId):\(JSONField.string($0["id"]))" }
        // 恢复归档时选中恢复后的会话；归档当前正在查看的会话时切到新的 current/进行中会话；
        // 归档/恢复其他会话时保持用户当前选中的会话不变。
        let preferred: String?
        if session.isArchived {
            preferred = tieToSelect
        } else if selectedSessionKey == session.key {
            preferred = fallbackKey
        } else {
            preferred = selectedSessionKey
        }
        reloadKeepingSelection(preferred ?? fallbackKey)
        statusBanner = session.isArchived ? "已恢复会话到进行中。" : "已归档会话（只读保留）。"
        return true
    }

    /// 删除会话（任意 current / active / archived 槽位）；若删除 current 则提升 active 中最近的会话。
    @discardableResult
    func deleteSession(_ session: SessionItem) -> Bool {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        var file = readSessionShard(for: session.characterId)
        var current = file["current"] as? [String: Any]
        var active = (file["active"] as? [[String: Any]]) ?? JSONField.list(file["active"]).compactMap { $0 as? [String: Any] }
        var archived = (file["archived"] as? [[String: Any]]) ?? []
        if !session.isArchived, let cur = current, JSONField.string(cur["id"]) == session.id {
            current = nil
            active.sort { JSONField.string($0["updatedAt"], default: JSONField.string($0["createdAt"])) > JSONField.string($1["updatedAt"], default: JSONField.string($1["createdAt"])) }
            if !active.isEmpty { current = active.removeFirst() }
        } else if !session.isArchived, let idx = active.firstIndex(where: { JSONField.string($0["id"]) == session.id }) {
            active.remove(at: idx)
        } else if let idx = archived.firstIndex(where: { JSONField.string($0["id"]) == session.id }) {
            archived.remove(at: idx)
        } else {
            return false
        }
        active.removeAll { item in JSONField.string(item["id"]) == JSONField.string(current?["id"]) }
        if let current { file["current"] = current } else { file.removeValue(forKey: "current") }
        if active.isEmpty { file.removeValue(forKey: "active") } else { file["active"] = active }
        file["archived"] = archived
        let url = sessionShardPath(for: session.characterId)
        let currentKey = current.map { "\(session.characterId):\(JSONField.string($0["id"]))" }
        let deletedKey = "\(session.characterId):\(session.id)\(session.isArchived ? ":archived" : "")"
        let deletedSelected = selectedSessionKey == deletedKey
        let preferred = deletedSelected ? currentKey : selectedSessionKey
        if current == nil && active.isEmpty && archived.isEmpty {
            try? FileManager.default.removeItem(at: url)
            rawFileDicts.removeValue(forKey: url.path)
            sessionFileMtimes.removeValue(forKey: url.path)
            reloadKeepingSelection(preferred ?? currentKey)
        } else {
            guard writeSessionShard(file, for: session.characterId) else { return false }
            reloadKeepingSelection(preferred ?? currentKey)
        }
        statusBanner = "已删除会话「\(session.displayTitle)」。"
        return true
    }

    // MARK: - 消息编辑 / 删除

    @discardableResult
    func editMessage(_ messageId: String, newContent: String) -> Bool {
        guard let session = currentSession, !session.isArchived else { return false }
        guard let idx = session.messages.firstIndex(where: { $0.id == messageId }) else { return false }
        captureAutoCheckpoint("编辑前 · \(session.displayTitle)")
        let now = isoNowString()
        // P1-08：编辑消息时应用 runOnEdit 正则（ST edit 语义），再写回正文。
        let editedRole = session.messages[idx].role
        let editRules = resolvedRegexRules(for: session)
        let editIdentity = RegexIdentity(charName: currentCharacter?.name ?? currentGroup?.name ?? "角色", userName: personaName)
        let finalContent = RegexTextEngine.apply(newContent, rules: editRules, placement: editedRole == "user" ? 1 : 2, depth: 0, isMarkdown: false, isEdit: true, identity: editIdentity)
        let prevContent = session.messages[idx].content
        let prevAlternatives = session.messages[idx].alternatives
        let prevAltIndex = session.messages[idx].alternativeIndex
        let prevChecks = session.autoCheckResults
        mutateSession(key: session.key) { s in
            s.messages[idx].content = finalContent
            s.messages[idx].alternatives = []
            s.messages[idx].alternativeIndex = 0
            s.autoCheckResults.removeAll { $0.messageId == messageId }
            s.updatedAt = now
        }
        emitTimelineEvent(.edit, sessionKey: session.key)
        let editKey = session.key
        let rollbackEdit: @MainActor () -> Void = { [weak self] in
            guard let self, let cur = self.sessions.first(where: { $0.key == editKey }) else { return }
            // 仅当当前内容仍是本次写盘的编辑结果时才回滚，避免覆盖之后的新编辑。
            guard cur.messages.first(where: { $0.id == messageId })?.content == finalContent else { return }
            self.mutateSession(key: editKey) { s in
                if let i = s.messages.firstIndex(where: { $0.id == messageId }) {
                    s.messages[i].content = prevContent
                    s.messages[i].alternatives = prevAlternatives
                    s.messages[i].alternativeIndex = prevAltIndex
                }
                if s.autoCheckResults.isEmpty { s.autoCheckResults = prevChecks }
            }
        }
        guard persistSession(key: editKey, onWriteFailure: rollbackEdit) else {
            // P2-03：同步失败（磁盘冲突等）立即回滚内存编辑，保留磁盘冲突提示。
            let hadNote = (statusBanner ?? "").contains("外部修改")
            rollbackEdit()
            if !hadNote { statusBanner = "存档写入失败，已回滚本次编辑。" }
            return false
        }
        if session.messages[idx].role == "assistant" { settleMvu(sessionKey: session.key, messageId: messageId, persist: true) }
        pluginManager.emit("message_edited", payload: ["messageId": messageId, "content": finalContent])
        emitSTEvent("message_edited", text: finalContent, extra: ["messageId": messageId])
        statusBanner = "已保存消息编辑并创建回滚检查点。"
        return true
    }

    @discardableResult
    func deleteMessage(_ messageId: String) -> Bool {
        guard let session = currentSession, !session.isArchived else { return false }
        guard session.messages.contains(where: { $0.id == messageId }) else { return false }
        captureAutoCheckpoint("删除消息前 · \(session.displayTitle)")
        let now = isoNowString()
        let prevMessages = session.messages
        let prevChecks = session.autoCheckResults
        let prevUpdatedAt = session.updatedAt
        mutateSession(key: session.key) { s in
            s.messages.removeAll { $0.id == messageId }
            s.autoCheckResults.removeAll { $0.messageId == messageId }
            s.updatedAt = now
        }
        emitTimelineEvent(.delete, sessionKey: session.key)
        rebuildMvuState(sessionKey: session.key, excludingMessageId: nil)
        let deleteKey = session.key
        let expectedIds = prevMessages.filter { $0.id != messageId }.map(\.id)
        let rollbackDelete: @MainActor () -> Void = { [weak self] in
            guard let self, let cur = self.sessions.first(where: { $0.key == deleteKey }) else { return }
            // 仅当删除后没有新消息追加时才恢复，避免覆盖之后的对话。
            guard cur.messages.map(\.id) == expectedIds else { return }
            self.mutateSession(key: deleteKey) { s in
                s.messages = prevMessages
                s.autoCheckResults = prevChecks
                s.updatedAt = prevUpdatedAt
            }
        }
        guard persistSession(key: deleteKey, onWriteFailure: rollbackDelete) else {
            // P2-03：同步失败时恢复内存消息，保留磁盘冲突提示。
            let hadNote = (statusBanner ?? "").contains("外部修改")
            rollbackDelete()
            if !hadNote { statusBanner = "存档写入失败，已回滚本次删除。" }
            return false
        }
        pluginManager.emit("message_deleted", payload: ["messageId": messageId])
        emitSTEvent("message_deleted", extra: ["messageId": messageId])
        statusBanner = "已删除消息，可从时间线检查点回滚。"
        return true
    }

    // MARK: - 时间线检查点

    /// 把当前 MVU 变量与回执打包成 JSON 字符串，供检查点保存与回滚恢复（MvuReceipt 非 Hashable，用 JSON 快照）。
    private func mvuSnapshotJSON(of session: SessionItem) -> String? {
        if session.mvuStatData.isEmpty && session.mvuReceipts.isEmpty { return nil }
        let payload: [String: Any] = [
            "statData": session.mvuStatData,
            "receipts": session.mvuReceipts.map { $0.toDict() }
        ]
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    func restoreMvuSnapshotJSON(_ json: String, into session: inout SessionItem) -> Bool {
        guard !json.isEmpty,
              let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        let stat = (obj["statData"] as? [String: Any]) ?? [:]
        let receipts = MvuEngine.parseReceipts(obj["receipts"])
        // 检查点恢复/撤销属于整状态宿主写入：与其它入口共用统一写闸门，clamp 越界值而非绕过 limits。
        let ext = characters.first(where: { $0.id == session.characterId })?.parsedDshTavernExtension()
        let diffs = MvuRules.diffValueChanges(before: session.mvuStatData, after: stat)
        switch MvuRules.admitWrite(before: session.mvuStatData, after: stat, changes: diffs, source: .checkpoint, external: ext) {
        case .failure:
            return false
        case .success(let gated):
            session.mvuStatData = gated.next
            session.mvuReceipts = receipts
            return !gated.next.isEmpty || !receipts.isEmpty
        }
    }

    private func snapshot(of session: SessionItem, label: String) -> TimelineCheckpoint {
        TimelineCheckpoint(
            id: "cp-\(UUID().uuidString.lowercased())",
            at: isoNowString(),
            label: label,
            branchId: session.timeline?.branchId ?? "",
            revision: session.timeline?.revision ?? 0,
            messages: session.messages,
            memorySummary: session.memorySummary,
            memoryBook: session.memoryBook,
            greetingIndex: nil,
            mvuSnapshotJSON: mvuSnapshotJSON(of: session),
            guideQueue: session.guideQueue,
            compactedThroughMessageId: session.compactedThroughMessageId,
            autoCheckResults: session.autoCheckResults,
            scriptState: session.scriptState,
            compassState: session.compassState
        )
    }

    private func newBranchId() -> String {
        "branch-\(UUID().uuidString.prefix(8).lowercased())"
    }

    func captureAutoCheckpoint(_ label: String) {
        guard let idx = sessions.firstIndex(where: { $0.key == selectedSessionKey }), !sessions[idx].isArchived else { return }
        var s = sessions[idx]
        var timeline = s.timeline ?? SessionTimeline(branchId: newBranchId(), revision: 0, lastStoryChangeRevision: 0, checkpoints: [], undo: nil)
        if timeline.branchId.isEmpty { timeline.branchId = newBranchId() }
        timeline.checkpoints.append(snapshot(of: s, label: label))
        if timeline.checkpoints.count > 30 { timeline.checkpoints.removeFirst(timeline.checkpoints.count - 30) }
        timeline.revision += 1
        timeline.lastStoryChangeRevision = timeline.revision
        s.timeline = timeline
        s.updatedAt = isoNowString()
        sessions[idx] = s
        _ = persistSession(key: s.key)
    }

    @discardableResult
    func addManualCheckpoint(label: String = "") -> Bool {
        guard let idx = sessions.firstIndex(where: { $0.key == selectedSessionKey }), !sessions[idx].isArchived else { return false }
        var s = sessions[idx]
        var timeline = s.timeline ?? SessionTimeline(branchId: newBranchId(), revision: 0, lastStoryChangeRevision: 0, checkpoints: [], undo: nil)
        if timeline.branchId.isEmpty { timeline.branchId = newBranchId() }
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cpLabel = trimmed.isEmpty ? "手动检查点 · 第 \(timeline.revision + 1) 版" : trimmed
        timeline.checkpoints.append(snapshot(of: s, label: cpLabel))
        if timeline.checkpoints.count > 30 { timeline.checkpoints.removeFirst(timeline.checkpoints.count - 30) }
        timeline.revision += 1
        timeline.lastStoryChangeRevision = timeline.revision
        timeline.branchId = newBranchId()
        s.timeline = timeline
        s.updatedAt = isoNowString()
        sessions[idx] = s
        guard persistSession(key: s.key) else { return false }
        statusBanner = "已添加检查点「\(cpLabel)」。"
        return true
    }

    @discardableResult
    func rollbackToCheckpoint(_ checkpointId: String? = nil) -> Bool {
        guard let idx = sessions.firstIndex(where: { $0.key == selectedSessionKey }), !sessions[idx].isArchived else { return false }
        var s = sessions[idx]
        guard var timeline = s.timeline, !timeline.checkpoints.isEmpty else {
            statusBanner = "当前会话还没有可回滚的检查点。"
            return false
        }
        let cpIndex: Int
        if let checkpointId {
            guard let found = timeline.checkpoints.firstIndex(where: { $0.id == checkpointId }) else {
                statusBanner = "所选检查点已不存在。"
                return false
            }
            cpIndex = found
        } else {
            cpIndex = timeline.checkpoints.count - 1
        }
        let target = timeline.checkpoints[cpIndex]
        let undo = snapshot(of: s, label: "回退撤销前 · 第 \(timeline.revision) 版")
        s.messages = target.messages
        s.memorySummary = target.memorySummary
        s.memoryBook = target.memoryBook
        s.guideQueue = target.guideQueue
        s.compactedThroughMessageId = target.compactedThroughMessageId
        s.autoCheckResults = target.autoCheckResults
        s.scriptState = target.scriptState
        s.compassState = target.compassState
        if let mvuJSON = target.mvuSnapshotJSON {
            _ = restoreMvuSnapshotJSON(mvuJSON, into: &s)
        } else {
            s.mvuStatData = [:]
            s.mvuReceipts = []
            hydrateMvuIfNeeded(for: s.key, persist: false)
        }
        emitTimelineEvent(.rollback, sessionKey: s.key)
        timeline.checkpoints.removeSubrange(cpIndex...)
        timeline.branchId = newBranchId()
        timeline.revision += 1
        timeline.lastStoryChangeRevision = timeline.revision
        timeline.undo = undo
        s.timeline = timeline
        s.updatedAt = isoNowString()
        sessions[idx] = s
        guard persistSession(key: s.key) else { return false }
        statusBanner = "已回滚到检查点「\(target.label)」，可撤销。"
        return true
    }

    @discardableResult
    func undoLastRollback() -> Bool {
        guard let idx = sessions.firstIndex(where: { $0.key == selectedSessionKey }), !sessions[idx].isArchived else { return false }
        var s = sessions[idx]
        guard var timeline = s.timeline, let undo = timeline.undo else {
            statusBanner = "没有可撤销的回退。"
            return false
        }
        s.messages = undo.messages
        s.memorySummary = undo.memorySummary
        s.memoryBook = undo.memoryBook
        s.guideQueue = undo.guideQueue
        s.compactedThroughMessageId = undo.compactedThroughMessageId
        s.autoCheckResults = undo.autoCheckResults
        s.scriptState = undo.scriptState
        s.compassState = undo.compassState
        if let mvuJSON = undo.mvuSnapshotJSON {
            _ = restoreMvuSnapshotJSON(mvuJSON, into: &s)
        } else {
            s.mvuStatData = [:]
            s.mvuReceipts = []
            hydrateMvuIfNeeded(for: s.key, persist: false)
        }
        emitTimelineEvent(.undoRollback, sessionKey: s.key)
        timeline.undo = nil
        timeline.branchId = newBranchId()
        timeline.revision += 1
        timeline.lastStoryChangeRevision = timeline.revision
        s.timeline = timeline
        s.updatedAt = isoNowString()
        sessions[idx] = s
        guard persistSession(key: s.key) else { return false }
        statusBanner = "已撤销上次回退。"
        return true
    }

    // MARK: - 自动备份 / 导入导出 / 恢复

    var backupsDirectory: URL { dataDirectory.appendingPathComponent("backups") }

    func listAutoBackups() -> [URL] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: backupsDirectory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { $0.lastPathComponent.hasPrefix("auto-") || $0.lastPathComponent.hasPrefix("manual-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func recordAutoBackupIfNeeded() {
        // 同一批运行中自动备份已存在（10 分钟内）则跳过，避免每次 reloadFromDisk 产生冗余。
        let now = Date()
        if let newest = listAutoBackups().first(where: { $0.lastPathComponent.hasPrefix("auto-") }),
           let attrs = try? FileManager.default.attributesOfItem(atPath: newest.path),
           let mt = attrs[.modificationDate] as? Date,
           now.timeIntervalSince(mt) < 600 {
            lastAutoBackupAt = mt
            return
        }
        _ = createLocalBackup(prefix: "auto", keepAuto: 5, silent: true)
    }

    @discardableResult
    func createLocalBackup(prefix: String = "manual", keepAuto: Int = 5, silent: Bool = false) -> URL? {
        // 备份前先落盘所有排队中的会话分片。
        ShardIO.flushPendingWrites()
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        let fm = FileManager.default
        guard fm.fileExists(atPath: shardsDirectory.path) else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let dir = backupsDirectory.appendingPathComponent("\(prefix)-\(df.string(from: Date()))")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let shardDst = dir.appendingPathComponent("shards")
            try fm.copyItem(at: shardsDirectory, to: shardDst)
            let mediaSrc = dataDirectory.appendingPathComponent("media")
            if fm.fileExists(atPath: mediaSrc.path) {
                // P2-04：媒体文件优先使用硬链接去重（同一卷上不重复占用空间），失败时回退为复制。
                let mediaDst = dir.appendingPathComponent("media")
                try fm.createDirectory(at: mediaDst, withIntermediateDirectories: true)
                let files = (try? fm.contentsOfDirectory(at: mediaSrc, includingPropertiesForKeys: nil)) ?? []
                for file in files {
                    let target = mediaDst.appendingPathComponent(file.lastPathComponent)
                    do { try fm.linkItem(at: file, to: target) }
                    catch { try? fm.copyItem(at: file, to: target) }
                }
            }
            // 仅保留最近 N 份 auto 备份
            let autos = (try? fm.contentsOfDirectory(at: backupsDirectory, includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent.hasPrefix("auto-") }.sorted { $0.lastPathComponent > $1.lastPathComponent } ?? []
            for old in autos.dropFirst(max(1, keepAuto)) { try? fm.removeItem(at: old) }
            // P2-04：手动备份也限制保留份数，避免媒体目录无限复制膨胀。
            let manuals = (try? fm.contentsOfDirectory(at: backupsDirectory, includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent.hasPrefix("manual-") }.sorted { $0.lastPathComponent > $1.lastPathComponent } ?? []
            let manualKeep = max(1, keepAuto)
            for old in manuals.dropFirst(manualKeep) { try? fm.removeItem(at: old) }
            if prefix == "auto" { lastAutoBackupAt = Date() }
            if !silent { statusBanner = "已创建本地备份：\(dir.lastPathComponent)" }
            return dir
        } catch {
            statusBanner = "创建备份失败：\(error.localizedDescription)"
            return nil
        }
    }

    func buildBackupPackage() throws -> [String: Any] {
        ShardIO.flushPendingWrites()
        let fm = FileManager.default
        var shards: [String: String] = [:]
        if fm.fileExists(atPath: shardsDirectory.path) {
            let rootPath = shardsDirectory.resolvingSymlinksInPath().path
            let enumerator = fm.enumerator(at: shardsDirectory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            while let url = enumerator?.nextObject() as? URL {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let full = url.resolvingSymlinksInPath().path
                guard full.hasPrefix(rootPath + "/") else { continue }
                let rel = String(full.dropFirst(rootPath.count + 1))
                shards[rel] = try Data(contentsOf: url).base64EncodedString()
            }
        }
        var media: [String: String] = [:]
        let mediaDir = dataDirectory.appendingPathComponent("media")
        if fm.fileExists(atPath: mediaDir.path) {
            let files = (try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: nil)) ?? []
            for url in files where url.hasRegularFile {
                media[url.lastPathComponent] = try Data(contentsOf: url).base64EncodedString()
            }
        }
        // P0-04：备份范围补齐数据根目录下的酒馆助手脚本与插件目录（含插件 storage.json）。
        var extras: [String: String] = [:]
        let helperScripts = dataDirectory.appendingPathComponent(STHelperScriptCodec.fileName)
        if fm.fileExists(atPath: helperScripts.path), let d = try? Data(contentsOf: helperScripts) {
            extras[STHelperScriptCodec.fileName] = d.base64EncodedString()
        }
        let pluginsRoot = dataDirectory.appendingPathComponent("plugins", isDirectory: true)
        if fm.fileExists(atPath: pluginsRoot.path) {
            let rootPath = pluginsRoot.resolvingSymlinksInPath().path
            let enumerator = fm.enumerator(at: pluginsRoot, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            while let url = enumerator?.nextObject() as? URL {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let full = url.resolvingSymlinksInPath().path
                guard full.hasPrefix(rootPath + "/") else { continue }
                let rel = "plugins/" + String(full.dropFirst(rootPath.count + 1))
                if let d = try? Data(contentsOf: url) { extras[rel] = d.base64EncodedString() }
            }
        }
        return [
            "format": "atelier-backup",
            "version": 1,
            "native": true,
            "exportedAt": isoNowString(),
            "shards": shards,
            "media": media,
            "extras": extras
        ]
    }

    @discardableResult
    func exportBackup(to url: URL) -> Bool {
        do {
            let pkg = try buildBackupPackage()
            let data = try JSONSerialization.data(withJSONObject: pkg, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            statusBanner = "已导出完整备份（含角色、会话、设置与图片）：\(url.lastPathComponent)"
            return true
        } catch {
            statusBanner = "导出备份失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func importBackup(from url: URL, skipSafetyBackup: Bool = false) -> Bool {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        let fm = FileManager.default
        do {
            let data = try Data(contentsOf: url)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  JSONField.string(root["format"]) == "atelier-backup" else {
                throw NSError(domain: "AtelierNative", code: 2, userInfo: [NSLocalizedDescriptionKey: "这不是灯下（Fablewick）备份文件。"])
            }
            if root["state"] != nil {
                throw NSError(domain: "AtelierNative", code: 3, userInfo: [NSLocalizedDescriptionKey: "这是旧版状态备份格式，原生版不再支持直接导入，请使用原生备份包。"])
            }
            func bad(_ msg: String) -> NSError {
                NSError(domain: "AtelierNative", code: 4, userInfo: [NSLocalizedDescriptionKey: msg])
            }
            guard JSONField.int(root["version"], default: 0) == 1,
                  let shardsAny = root["shards"] as? [String: Any] else {
                throw bad("备份内容不完整（缺少 shards 分片表）。")
            }
            // P0-04：全量校验备份分片与引用完整性，拒绝假 JSON、损坏分片和悬空引用。
            var shardData: [String: Data] = [:]
            for (rel, value) in shardsAny {
                guard let b64 = value as? String else { throw bad("备份分片数据类型损坏：\(rel)") }
                guard !rel.isEmpty, !rel.contains(".."), !rel.hasPrefix("/") else { throw bad("备份包含非法分片路径：\(rel)") }
                guard let d = Data(base64Encoded: b64) else { throw bad("备份分片无法解码：\(rel)") }
                shardData[rel] = d
            }
            var shardObjs: [String: [String: Any]] = [:]
            for (rel, d) in shardData where rel.hasSuffix(".json") {
                guard let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                    throw bad("备份分片不是有效的 JSON 对象：\(rel)")
                }
                shardObjs[rel] = obj
            }
            guard let metaObj = shardObjs["meta.json"] else {
                throw bad("备份内容不完整（缺少 meta.json 或格式损坏）。")
            }
            guard metaObj["settings"] is [String: Any] else {
                throw bad("备份的 meta.json 缺少有效的 settings 对象。")
            }
            if let providers = metaObj["providers"], !(providers is [Any]) {
                throw bad("备份的 meta.json 中 providers 不是数组。")
            }
            guard let libObj = shardObjs["library.json"] else {
                throw bad("备份缺少有效的 library.json。")
            }
            if let presets = libObj["presets"], !(presets is [Any]) { throw bad("备份的 library.json 中 presets 不是数组。") }
            if let books = libObj["worldBooks"], !(books is [Any]) { throw bad("备份的 library.json 中 worldBooks 不是数组。") }
            func validateSessionSlot(_ raw: Any, label: String) throws {
                guard let slot = raw as? [String: Any] else { throw bad("备份会话结构损坏：\(label)") }
                guard let sid = slot["id"] as? String, !sid.isEmpty else { throw bad("备份会话缺少 id：\(label)") }
                guard let msgs = slot["messages"] as? [Any] else { throw bad("备份会话缺少 messages 数组：\(label)") }
                for (mi, rawMsg) in msgs.enumerated() {
                    guard let md = rawMsg as? [String: Any],
                          let role = md["role"] as? String, !role.isEmpty,
                          md["content"] is String else {
                        throw bad("备份会话消息结构损坏：\(label) 第 \(mi + 1) 条")
                    }
                    if let mid = md["id"], !(mid is String) { throw bad("备份会话消息 id 类型错误：\(label) 第 \(mi + 1) 条") }
                    if let imgs = md["images"], !(imgs is [Any]) { throw bad("备份会话消息图片字段类型错误：\(label) 第 \(mi + 1) 条") }
                }
            }
            var characterIds = Set<String>()
            for (rel, obj) in shardObjs where rel.hasPrefix("characters/") && rel.hasSuffix(".json") {
                guard let cid = obj["id"] as? String, !cid.isEmpty,
                      let name = obj["name"] as? String, !name.isEmpty else {
                    throw bad("备份中的角色卡缺少 id 或 name：\(rel)")
                }
                characterIds.insert(cid)
            }
            for (rel, obj) in shardObjs where rel.hasPrefix("sessions/") && rel.hasSuffix(".json") {
                guard let cid = obj["characterId"] as? String, !cid.isEmpty else {
                    throw bad("备份会话分片缺少 characterId：\(rel)")
                }
                if let cur = obj["current"] { try validateSessionSlot(cur, label: "\(rel) current") }
                if let active = obj["active"] {
                    guard let arr = active as? [Any] else { throw bad("备份会话分片 active 不是数组：\(rel)") }
                    for (i, item) in arr.enumerated() { try validateSessionSlot(item, label: "\(rel) active[\(i)]") }
                }
                if let archived = obj["archived"], !(archived is Bool), !(archived is NSNull) {
                    guard let arr = archived as? [Any] else { throw bad("备份会话分片 archived 不是数组：\(rel)") }
                    for (i, item) in arr.enumerated() { try validateSessionSlot(item, label: "\(rel) archived[\(i)]") }
                }
            }
            let activeCharId = JSONField.string(metaObj["activeCharacterId"])
            if !activeCharId.isEmpty, !characterIds.contains(activeCharId) {
                throw bad("备份引用的当前角色不存在：\(activeCharId)")
            }
            let activeGroupId = JSONField.string(metaObj["activeGroupId"])
            if !activeGroupId.isEmpty {
                let groupIds = JSONField.list(metaObj["groups"]).compactMap { ($0 as? [String: Any]).map { JSONField.string($0["id"]) } }
                guard groupIds.contains(activeGroupId) else { throw bad("备份引用的当前群聊不存在：\(activeGroupId)") }
            }
            let activePresetId = JSONField.string(metaObj["activePresetId"])
            if !activePresetId.isEmpty {
                let presetIds = Set(JSONField.list(libObj["presets"]).compactMap { ($0 as? [String: Any]).map { JSONField.string($0["id"]) } } + BuiltInPromptPreset.all.map(\.id))
                guard presetIds.contains(activePresetId) else { throw bad("备份引用的当前预设不存在：\(activePresetId)") }
            }
            // 先写临时目录校验，再替换，避免半途失败破坏当前数据。
            let staging = fm.temporaryDirectory.appendingPathComponent("atelier-import-\(UUID().uuidString)")
            let stageShards = staging.appendingPathComponent("shards")
            let stageMedia = staging.appendingPathComponent("media")
            let stagePlugins = staging.appendingPathComponent("plugins")
            try fm.createDirectory(at: stageShards, withIntermediateDirectories: true)
            try fm.createDirectory(at: stageMedia, withIntermediateDirectories: true)
            try fm.createDirectory(at: stagePlugins, withIntermediateDirectories: true)
            for (rel, d) in shardData {
                let target = stageShards.appendingPathComponent(rel)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try d.write(to: target, options: .atomic)
            }
            if let media = root["media"] as? [String: String] {
                for (name, b64) in media {
                    guard !name.contains("/"), !name.contains(".."), let d = Data(base64Encoded: b64) else { continue }
                    try d.write(to: stageMedia.appendingPathComponent(name), options: .atomic)
                }
            }
            // 恢复 extras（酒馆助手脚本、插件目录/插件 storage.json）；备份未包含时也清空旧 extras。
            let extras = root["extras"] as? [String: String] ?? [:]
            var stageHelper: URL? = nil
            if extras[STHelperScriptCodec.fileName] != nil { stageHelper = staging.appendingPathComponent(STHelperScriptCodec.fileName) }
            for (rel, b64) in extras {
                guard !rel.contains(".."), !rel.hasPrefix("/"), let d = Data(base64Encoded: b64) else { continue }
                if rel == STHelperScriptCodec.fileName {
                    try d.write(to: staging.appendingPathComponent(rel), options: .atomic)
                } else if rel.hasPrefix("plugins/") {
                    let target = stagePlugins.appendingPathComponent(String(rel.dropFirst("plugins/".count)))
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try d.write(to: target, options: .atomic)
                }
            }
            if !skipSafetyBackup { _ = createLocalBackup(prefix: "manual", silent: true) }
            // P0-04：目录交换改为“.old 保留 → move → 失败回滚”。只有 moveItem 全部成功后才删除旧目录。
            let token = UUID().uuidString
            var swapped: [(target: URL, backup: URL, had: Bool)] = []
            func swapDir(stage: URL, target: URL, tag: String) throws {
                let backup = target.deletingLastPathComponent().appendingPathComponent("\(target.lastPathComponent).old-\(tag)-\(token)")
                let had = fm.fileExists(atPath: target.path)
                if had { try fm.moveItem(at: target, to: backup) }
                swapped.append((target, backup, had))
                try fm.moveItem(at: stage, to: target)
            }
            func rollbackSwaps() {
                for item in swapped.reversed() {
                    if fm.fileExists(atPath: item.target.path) { try? fm.removeItem(at: item.target) }
                    if item.had, fm.fileExists(atPath: item.backup.path) { try? fm.moveItem(at: item.backup, to: item.target) }
                }
            }
            let targetHelper = dataDirectory.appendingPathComponent(STHelperScriptCodec.fileName)
            let backupHelper = dataDirectory.appendingPathComponent("tavern_helper_scripts.old-\(token).json")
            let hadHelper = fm.fileExists(atPath: targetHelper.path)
            var helperOldMoved = false
            var helperNewInstalled = false
            do {
                try swapDir(stage: stageShards, target: shardsDirectory, tag: "shards")
                // P3-02：备份不含 media 时也要用空目录替换，清掉旧聊天遗留的孤儿媒体，防止串图。
                try swapDir(stage: stageMedia, target: dataDirectory.appendingPathComponent("media"), tag: "media")
                // P0-04：即使备份没有 plugins/，也用空 staging 替换，清理不在备份内的旧插件。
                try swapDir(stage: stagePlugins, target: dataDirectory.appendingPathComponent("plugins", isDirectory: true), tag: "plugins")
                if hadHelper {
                    try fm.moveItem(at: targetHelper, to: backupHelper)
                    helperOldMoved = true
                }
                if let stageHelper {
                    try fm.moveItem(at: stageHelper, to: targetHelper)
                    helperNewInstalled = true
                }
            } catch {
                if helperNewInstalled, fm.fileExists(atPath: targetHelper.path) { try? fm.removeItem(at: targetHelper) }
                if helperOldMoved, fm.fileExists(atPath: backupHelper.path) { try? fm.moveItem(at: backupHelper, to: targetHelper) }
                rollbackSwaps()
                throw error
            }
            if hadHelper { try? fm.removeItem(at: backupHelper) }
            for item in swapped where item.had { try? fm.removeItem(at: item.backup) }
            try? fm.removeItem(at: staging)
            sessionFileMtimes.removeAll()
            loadFromDisk()
            statusBanner = "已从备份恢复全部数据，并重新读取分片。"
            return true
        } catch {
            statusBanner = "导入备份失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func restoreLatestAutoBackup() -> Bool {
        guard let newest = listAutoBackups().first else {
            statusBanner = "还没有自动备份可恢复。"
            return false
        }
        let fm = FileManager.default
        let srcShards = newest.appendingPathComponent("shards")
        let srcMedia = newest.appendingPathComponent("media")
        guard fm.fileExists(atPath: srcShards.path) else { return false }
        _ = createLocalBackup(prefix: "manual", silent: true)
        let tmp = fm.temporaryDirectory.appendingPathComponent("atelier-restore-\(UUID().uuidString)")
        let token = UUID().uuidString
        let oldShards = dataDirectory.appendingPathComponent("shards.restore-old-\(token)")
        let oldMedia = dataDirectory.appendingPathComponent("media.restore-old-\(token)")
        let mediaDir = dataDirectory.appendingPathComponent("media")
        let hadShards = fm.fileExists(atPath: shardsDirectory.path)
        let hadMedia = fm.fileExists(atPath: mediaDir.path)
        do {
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            let stageShards = tmp.appendingPathComponent("shards")
            try fm.copyItem(at: srcShards, to: stageShards)
            let stageMedia = tmp.appendingPathComponent("media")
            if fm.fileExists(atPath: srcMedia.path) {
                try fm.copyItem(at: srcMedia, to: stageMedia)
            } else {
                try fm.createDirectory(at: stageMedia, withIntermediateDirectories: true)
            }
            // P0-04：显式记录每一步移动状态，失败时按分支回滚，任何路径都不丢失现有数据。
            var oldShardsMoved = false
            var newShardsInstalled = false
            var oldMediaMoved = false
            var newMediaInstalled = false
            do {
                if hadShards {
                    try fm.moveItem(at: shardsDirectory, to: oldShards)
                    oldShardsMoved = true
                }
                try fm.moveItem(at: stageShards, to: shardsDirectory)
                newShardsInstalled = true
                if hadMedia {
                    try fm.moveItem(at: mediaDir, to: oldMedia)
                    oldMediaMoved = true
                }
                try fm.moveItem(at: stageMedia, to: mediaDir)
                newMediaInstalled = true
            } catch {
                if newMediaInstalled, fm.fileExists(atPath: mediaDir.path) { try? fm.removeItem(at: mediaDir) }
                if oldMediaMoved, fm.fileExists(atPath: oldMedia.path) { try? fm.moveItem(at: oldMedia, to: mediaDir) }
                if newShardsInstalled, fm.fileExists(atPath: shardsDirectory.path) { try? fm.removeItem(at: shardsDirectory) }
                if oldShardsMoved, fm.fileExists(atPath: oldShards.path) { try? fm.moveItem(at: oldShards, to: shardsDirectory) }
                throw error
            }
            if hadShards { try? fm.removeItem(at: oldShards) }
            if hadMedia { try? fm.removeItem(at: oldMedia) }
            try? fm.removeItem(at: tmp)
            sessionFileMtimes.removeAll()
            loadFromDisk()
            statusBanner = "已从自动备份「\(newest.lastPathComponent)」恢复。"
            return true
        } catch {
            try? fm.removeItem(at: tmp)
            statusBanner = "恢复自动备份失败：\(error.localizedDescription)"
            return false
        }
    }
}

private extension URL {
    var hasRegularFile: Bool {
        (try? resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
}
