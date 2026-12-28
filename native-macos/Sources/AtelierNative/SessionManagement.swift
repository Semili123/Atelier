import AppKit
import Foundation

enum ShardIO {
    static let lock = NSRecursiveLock()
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
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            rawFileDicts[url.path] = dict
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), let mt = attrs[.modificationDate] as? Date {
                sessionFileMtimes[url.path] = mt
            }
            return true
        } catch {
            statusBanner = "会话分片写入失败：\(error.localizedDescription)"
            return false
        }
    }

    func reloadKeepingSelection(_ key: String? = nil) {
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
    }

    // MARK: - 会话管理

    /// 为角色卡新建游玩会话（旧 current 自动移入 archived 保留）。
    @discardableResult
    func createNewSession(
        for characterId: String,
        greetingText: String? = nil,
        title: String = "",
        copyMessages: [ChatMessage]? = nil,
        copyMemorySummary: String = "",
        copyMemoryBook: [MemoryFact] = [],
        presetId overridePreset: String? = nil
    ) -> String? {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        var file = readSessionShard(for: characterId)
        if let cur = file["current"] as? [String: Any] {
            var archived = (file["archived"] as? [[String: Any]]) ?? JSONField.list(file["archived"]).compactMap { $0 as? [String: Any] }
            archived.insert(cur, at: 0)
            file["archived"] = archived
            file.removeValue(forKey: "current")
        }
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
        file["current"] = current
        guard writeSessionShard(file, for: characterId) else { return nil }
        let key = "\(characterId):\(sid)"
        reloadKeepingSelection(key)
        statusBanner = copyMessages == nil ? "已新建会话。" : "已创建分支会话。"
        return key
    }

    private func currentSessionRawMessages(key: String?) -> [String: Any]? {
        // 分支复制暂时不依赖旧消息未知字段；保留占位以便后续优化。
        return nil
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
            presetId: session.presetId
        )
    }

    @discardableResult
    func createEditedBranch(from session: SessionItem, messageId: String, newContent: String) -> String? {
        guard let idx = session.messages.firstIndex(where: { $0.id == messageId }) else { return nil }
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
            presetId: session.presetId
        )
    }

    @discardableResult
    func renameSession(_ session: SessionItem, title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var file = readSessionShard(for: session.characterId)
        var current = file["current"] as? [String: Any]
        var archived = (file["archived"] as? [[String: Any]]) ?? []
        let now = isoNowString()
        if !session.isArchived, JSONField.string(current?["id"]) == session.id {
            if trimmed.isEmpty { current?.removeValue(forKey: "title") } else { current?["title"] = trimmed }
            current?["updatedAt"] = now
            file["current"] = current
        } else if let idx = archived.firstIndex(where: { JSONField.string($0["id"]) == session.id }) {
            if trimmed.isEmpty { archived[idx].removeValue(forKey: "title") } else { archived[idx]["title"] = trimmed }
            archived[idx]["updatedAt"] = now
            file["archived"] = archived
        }
        guard writeSessionShard(file, for: session.characterId) else { return false }
        if let idx = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[idx].title = trimmed
            sessions[idx].updatedAt = now
        }
        statusBanner = "已重命名会话。"
        return true
    }

    /// 归档或取消归档；取消归档时若已有 current，则把原 current 移入 archived。
    @discardableResult
    func toggleArchive(_ session: SessionItem) -> Bool {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        if !session.isArchived && currentSession?.key == session.key { _ = persistSession(key: session.key) }
        var file = readSessionShard(for: session.characterId)
        var current = file["current"] as? [String: Any]
        var archived = (file["archived"] as? [[String: Any]]) ?? []
        if !session.isArchived, JSONField.string(current?["id"]) == session.id {
            guard let moved = current else { return false }
            archived.insert(moved, at: 0)
            file.removeValue(forKey: "current")
            file["archived"] = archived
        } else if session.isArchived, let idx = archived.firstIndex(where: { JSONField.string($0["id"]) == session.id }) {
            let target = archived.remove(at: idx)
            if let cur = current { archived.insert(cur, at: 0) }
            current = target
            file["current"] = current
            file["archived"] = archived
        } else {
            statusBanner = "未找到要归档的会话。"
            return false
        }
        guard writeSessionShard(file, for: session.characterId) else { return false }
        reloadKeepingSelection(current.map { "\(session.characterId):\(JSONField.string($0["id"]))" } ?? nil)
        statusBanner = session.isArchived ? "已恢复会话到进行中。" : "已归档会话（只读保留）。"
        return true
    }

    @discardableResult
    func deleteSession(_ session: SessionItem) -> Bool {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        var file = readSessionShard(for: session.characterId)
        var current = file["current"] as? [String: Any]
        var archived = (file["archived"] as? [[String: Any]]) ?? []
        if !session.isArchived, JSONField.string(current?["id"]) == session.id {
            current = nil
            // 若还有归档，提升最新一条为 current；否则角色回到无会话状态。
            if !archived.isEmpty {
                archived.sort { JSONField.string($0["updatedAt"], default: JSONField.string($0["createdAt"])) > JSONField.string($1["updatedAt"], default: JSONField.string($1["createdAt"])) }
                current = archived.removeFirst()
            }
        } else if let idx = archived.firstIndex(where: { JSONField.string($0["id"]) == session.id }) {
            archived.remove(at: idx)
        } else {
            return false
        }
        if let current { file["current"] = current } else { file.removeValue(forKey: "current") }
        file["archived"] = archived
        let url = sessionShardPath(for: session.characterId)
        if current == nil && archived.isEmpty {
            try? FileManager.default.removeItem(at: url)
            rawFileDicts.removeValue(forKey: url.path)
            sessionFileMtimes.removeValue(forKey: url.path)
            let newKey = current.map { "\(session.characterId):\(JSONField.string($0["id"]))" }
            reloadKeepingSelection(newKey)
        } else {
            guard writeSessionShard(file, for: session.characterId) else { return false }
            reloadKeepingSelection(current.map { "\(session.characterId):\(JSONField.string($0["id"]))" } ?? nil)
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
        mutateSession(key: session.key) { s in
            s.messages[idx].content = newContent
            s.messages[idx].alternatives = []
            s.messages[idx].alternativeIndex = 0
            s.updatedAt = now
        }
        guard persistSession(key: session.key) else { return false }
        statusBanner = "已保存消息编辑并创建回滚检查点。"
        return true
    }

    @discardableResult
    func deleteMessage(_ messageId: String) -> Bool {
        guard let session = currentSession, !session.isArchived else { return false }
        guard session.messages.contains(where: { $0.id == messageId }) else { return false }
        captureAutoCheckpoint("删除消息前 · \(session.displayTitle)")
        let now = isoNowString()
        mutateSession(key: session.key) { s in
            s.messages.removeAll { $0.id == messageId }
            s.updatedAt = now
        }
        guard persistSession(key: session.key) else { return false }
        statusBanner = "已删除消息，可从时间线检查点回滚。"
        return true
    }

    // MARK: - 时间线检查点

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
            greetingIndex: nil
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
                try fm.copyItem(at: mediaSrc, to: dir.appendingPathComponent("media"))
            }
            // 仅保留最近 N 份 auto 备份
            let autos = (try? fm.contentsOfDirectory(at: backupsDirectory, includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent.hasPrefix("auto-") }.sorted { $0.lastPathComponent > $1.lastPathComponent } ?? []
            for old in autos.dropFirst(max(1, keepAuto)) { try? fm.removeItem(at: old) }
            if prefix == "auto" { lastAutoBackupAt = Date() }
            if !silent { statusBanner = "已创建本地备份：\(dir.lastPathComponent)" }
            return dir
        } catch {
            statusBanner = "创建备份失败：\(error.localizedDescription)"
            return nil
        }
    }

    func buildBackupPackage() throws -> [String: Any] {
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
        return [
            "format": "atelier-backup",
            "version": 1,
            "native": true,
            "exportedAt": isoNowString(),
            "shards": shards,
            "media": media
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
                throw NSError(domain: "AtelierNative", code: 3, userInfo: [NSLocalizedDescriptionKey: "这是旧 Tauri 状态备份，请在旧版导入后使用原生版重新导出备份。"])
            }
            guard JSONField.int(root["version"], default: 0) == 1,
                  let shards = root["shards"] as? [String: String],
                  let metaB64 = shards["meta.json"],
                  let metaData = Data(base64Encoded: metaB64),
                  (try? JSONSerialization.jsonObject(with: metaData)) != nil else {
                throw NSError(domain: "AtelierNative", code: 4, userInfo: [NSLocalizedDescriptionKey: "备份内容不完整（缺少 meta.json 或格式损坏）。"])
            }
            // 先写临时目录校验，再替换，避免半途失败破坏当前数据。
            let staging = fm.temporaryDirectory.appendingPathComponent("atelier-import-\(UUID().uuidString)")
            let stageShards = staging.appendingPathComponent("shards")
            let stageMedia = staging.appendingPathComponent("media")
            try fm.createDirectory(at: stageShards, withIntermediateDirectories: true)
            try fm.createDirectory(at: stageMedia, withIntermediateDirectories: true)
            for (rel, b64) in shards {
                guard !rel.contains(".."), !rel.hasPrefix("/"), let d = Data(base64Encoded: b64) else { continue }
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
            if !skipSafetyBackup { _ = createLocalBackup(prefix: "manual", silent: true) }
            // 交换 shards/media：旧目录重命名为 .pre-import，失败可恢复。
            let token = UUID().uuidString
            let oldShards = dataDirectory.appendingPathComponent("shards.pre-import-\(token)")
            let oldMedia = dataDirectory.appendingPathComponent("media.pre-import-\(token)")
            let hadShards = fm.fileExists(atPath: shardsDirectory.path)
            let hadMedia = fm.fileExists(atPath: dataDirectory.appendingPathComponent("media").path)
            do {
                if hadShards { try fm.moveItem(at: shardsDirectory, to: oldShards) }
                try fm.moveItem(at: stageShards, to: shardsDirectory)
                if hadMedia { try fm.moveItem(at: dataDirectory.appendingPathComponent("media"), to: oldMedia) }
                try fm.moveItem(at: stageMedia, to: dataDirectory.appendingPathComponent("media"))
            } catch {
                // 回滚交换
                if fm.fileExists(atPath: shardsDirectory.path) { try? fm.removeItem(at: shardsDirectory) }
                if hadShards, fm.fileExists(atPath: oldShards.path) { try? fm.moveItem(at: oldShards, to: shardsDirectory) }
                if fm.fileExists(atPath: dataDirectory.appendingPathComponent("media").path) { try? fm.removeItem(at: dataDirectory.appendingPathComponent("media")) }
                if hadMedia, fm.fileExists(atPath: oldMedia.path) { try? fm.moveItem(at: oldMedia, to: dataDirectory.appendingPathComponent("media")) }
                throw error
            }
            if hadShards { try? fm.removeItem(at: oldShards) }
            if hadMedia { try? fm.removeItem(at: oldMedia) }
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
        do {
            let tmp = fm.temporaryDirectory.appendingPathComponent("atelier-restore-\(UUID().uuidString)")
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            let stageShards = tmp.appendingPathComponent("shards")
            try fm.copyItem(at: srcShards, to: stageShards)
            var stageMedia: URL? = nil
            if fm.fileExists(atPath: srcMedia.path) {
                let sm = tmp.appendingPathComponent("media")
                try fm.copyItem(at: srcMedia, to: sm)
                stageMedia = sm
            }
            try fm.removeItem(at: shardsDirectory)
            try fm.moveItem(at: stageShards, to: shardsDirectory)
            let mediaDir = dataDirectory.appendingPathComponent("media")
            if let stageMedia {
                if fm.fileExists(atPath: mediaDir.path) { try fm.removeItem(at: mediaDir) }
                try fm.moveItem(at: stageMedia, to: mediaDir)
            }
            try? fm.removeItem(at: tmp)
            sessionFileMtimes.removeAll()
            loadFromDisk()
            statusBanner = "已从自动备份「\(newest.lastPathComponent)」恢复。"
            return true
        } catch {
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
