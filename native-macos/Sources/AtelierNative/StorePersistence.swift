import AppKit
import Foundation
import JavaScriptCore
import SwiftUI
import UniformTypeIdentifiers

extension Store {
    /// 使用指定开场白开始游玩：
    /// 1. 该角色已有空会话 → 直接写入并初始化状态（写前把 `<user>`/`{{user}}` 替换为玩家名）；
    /// 2. 否则新建会话；旧会话保留为「进行中」并在侧栏可切换/归档/删除，不再自动归档。
    /// 若未指定具体开场白，使用角色卡第一条非空开场白（先 firstMessage，再 alternateGreetings）。
    @discardableResult
    func startWithGreeting(_ greeting: String? = nil, for card: CharacterCard? = nil) -> Bool {
        guard !isGenerating else {
            statusBanner = "正在生成回复，请先停止后再切换开场白。"
            return false
        }
        guard let card = card ?? currentCharacter else {
            statusBanner = "当前没有可用的人物卡。"
            return false
        }
        let raw = greeting ?? card.allGreetings.first ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            statusBanner = "这张人物卡没有可用的开场白。"
            return false
        }
        if let s = sessions.first(where: { $0.characterId == card.id && !$0.isArchived && $0.messages.isEmpty }) {
            let text = MacroEngine.resolveIdentity(trimmed, charName: card.name, userName: resolvedPersonaName(for: s))
            let now = FormattingHelpers.nowISO()
            let msg = ChatMessage(id: "msg-\(UUID().uuidString.lowercased())", role: "assistant", content: text, createdAt: now)
            mutateSession(key: s.key) { session in
                session.messages = [msg]
                session.mvuStatData = [:]
                session.mvuReceipts = []
                session.updatedAt = now
            }
            selectedCharacterId = card.id
            selectedSessionKey = s.key
            sidebarSelection = "sess:\(s.key)"
            settleMvu(sessionKey: s.key, messageId: msg.id, persist: false)
            _ = persistSession(key: s.key)
            statusBanner = "已载入开场白，可以开始对话了。"
            return true
        }
        let text = MacroEngine.resolveIdentity(trimmed, charName: card.name, userName: resolvedPersonaName(for: nil))
        guard let key = createNewSession(for: card.id, greetingText: text) else {
            return false
        }
        selectedCharacterId = card.id
        selectedSessionKey = key
        hydrateMvuIfNeeded(for: key, persist: false)
        statusBanner = "已用这段开场白新建会话，可以开始对话了。"
        return true
    }

    @discardableResult
    func seedGreeting(_ greeting: String? = nil) -> Bool {
        startWithGreeting(greeting, for: currentCharacter)
    }

    func mutateSession(key: String, _ body: (inout SessionItem) -> Void) {
        guard let idx = sessions.firstIndex(where: { $0.key == key }) else { return }
        body(&sessions[idx])
    }

    /// P1-07：仅覆盖当前会话的作者注（留空 = 沿用当前预设）。
    func setSessionAuthorNote(_ text: String, sessionKey key: String? = nil) {
        let targetKeyInput: String? = key ?? selectedSessionKey
        guard let targetKey = targetKeyInput,
              let idx = sessions.firstIndex(where: { $0.key == targetKey }), !sessions[idx].isArchived else { return }
        let trimmed = text
        let old = sessions[idx].authorNoteOverride
        if old == trimmed { return }
        let sessionId = sessions[idx].id
        sessions[idx].authorNoteOverride = trimmed
        let ok = persistSession(key: targetKey, onWriteFailure: { [weak self] in
            guard let self, let i = self.sessions.firstIndex(where: { $0.key == targetKey && $0.id == sessionId }),
                  self.sessions[i].authorNoteOverride == trimmed else { return }
            self.sessions[i].authorNoteOverride = old
        })
        if !ok {
            if let i = sessions.firstIndex(where: { $0.key == targetKey && $0.id == sessionId }),
               sessions[i].authorNoteOverride == trimmed {
                sessions[i].authorNoteOverride = old
            }
            statusBanner = "本局作者注保存失败。"
        }
    }

    @discardableResult
    func persistSession(key: String, onWriteFailure: (@MainActor () -> Void)? = nil) -> Bool {
        // 先排空之前排队中的写盘：既保证 mtime 校验读取到最新磁盘状态，也能捕获外部修改冲突。
        ShardIO.flushPendingWrites()
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        guard let idx = sessions.firstIndex(where: { $0.key == key }), let session = Optional(sessions[idx]), !session.isArchived else { return false }
        guard let path = sessionFilePathByKey[key], var fileDict = rawFileDicts[path] else {
            statusBanner = "存档写入失败：找不到对应的磁盘分片。"
            return false
        }
        // 进行中会话可能位于 current（最近活跃）或 active 数组（其他未归档会话），按 id 定位实际槽位。
        var current: [String: Any]?
        var activeIndex: Int?
        if let cur = fileDict["current"] as? [String: Any], JSONField.string(cur["id"]) == session.id {
            current = cur
        } else if let active = fileDict["active"] as? [[String: Any]],
                  let slot = active.firstIndex(where: { JSONField.string($0["id"]) == session.id }) {
            current = active[slot]
            activeIndex = slot
        }
        guard var current else {
            statusBanner = "存档写入失败：找不到对应的会话槽位。"
            return false
        }
        // 外部修改保护：写前核对文件 mtime，若被其他进程/备份编辑改动则拒绝覆盖。
        let fm = FileManager.default
        if let tracked = ShardIO.recordedMtime(path: path) ?? sessionFileMtimes[path],
           let attrs = try? fm.attributesOfItem(atPath: path),
           let diskMtime = attrs[.modificationDate] as? Date,
           abs(diskMtime.timeIntervalSince(tracked)) > 0.05 {
            statusBanner = "检测到分片被外部修改，已停止写入以防覆盖。请重新读取磁盘分片后再操作。"
            return false
        }
        var oldById: [String: [String: Any]] = [:]
        for raw in JSONField.list(current["messages"]) {
            if let md = raw as? [String: Any] {
                let mid = JSONField.string(md["id"])
                if !mid.isEmpty { oldById[mid] = md }
            }
        }
        let now = isoNowString()
        current["messages"] = session.messages.map { ShardParsing.messageDict($0, old: oldById[$0.id]) }
        current["updatedAt"] = now
        if !session.title.isEmpty { current["title"] = session.title } else { current.removeValue(forKey: "title") }
        if !session.modelId.isEmpty { current["modelId"] = session.modelId }
        if !session.presetId.isEmpty { current["presetId"] = session.presetId }
        if !session.memorySummary.isEmpty { current["memorySummary"] = session.memorySummary } else { current.removeValue(forKey: "memorySummary") }
        current["memoryBook"] = ShardParsing.memoryBookDicts(session.memoryBook)
        if let timeline = session.timeline { current["timeline"] = ShardParsing.timelineDict(timeline) } else { current.removeValue(forKey: "timeline") }
        if !session.mvuStatData.isEmpty || !session.mvuReceipts.isEmpty {
            var mvu = current["mvu"] as? [String: Any] ?? [:]
            mvu["statData"] = session.mvuStatData
            mvu["receipts"] = session.mvuReceipts.suffix(30).map { $0.toDict() }
            current["mvu"] = mvu
        }
        if !session.macroVariables.isEmpty { current["macroVariables"] = session.macroVariables } else { current.removeValue(forKey: "macroVariables") }
        if !session.guideQueue.isEmpty { current["guideQueue"] = session.guideQueue.map { $0.toDict() } } else { current.removeValue(forKey: "guideQueue") }
        if let st = session.scriptState { current["scriptState"] = st.toDict() } else { current.removeValue(forKey: "scriptState") }
        if !session.compassState.routes.isEmpty { current["compassState"] = session.compassState.toDict() } else { current.removeValue(forKey: "compassState") }
        current["fatePoints"] = session.fatePoints
        if !session.memorySnapshots.isEmpty { current["memorySnapshots"] = session.memorySnapshots.map { $0.toDict() } } else { current.removeValue(forKey: "memorySnapshots") }
        if !session.compactionMetricsJSON.isEmpty { current["compactionMetricsJSON"] = session.compactionMetricsJSON } else { current.removeValue(forKey: "compactionMetricsJSON") }
        if !session.npcProfiles.isEmpty { current["npcProfiles"] = session.npcProfiles.map { $0.toDict() } } else { current.removeValue(forKey: "npcProfiles") }
        if !session.bookmarks.isEmpty { current["bookmarks"] = session.bookmarks.map { $0.toDict() } } else { current.removeValue(forKey: "bookmarks") }
        if session.isTemporary { current["isTemporary"] = true } else { current.removeValue(forKey: "isTemporary") }
        if session.autoCaptionImages { current["autoCaptionImages"] = true } else { current.removeValue(forKey: "autoCaptionImages") }
        if !session.authorNoteOverride.isEmpty { current["authorNoteOverride"] = session.authorNoteOverride } else { current.removeValue(forKey: "authorNoteOverride") }
        if !session.backgroundTasks.isEmpty { current["backgroundTasks"] = session.backgroundTasks.map { $0.toDict() } } else { current.removeValue(forKey: "backgroundTasks") }
        if !session.autoCheckResults.isEmpty { current["autoCheckResults"] = session.autoCheckResults.map { $0.toDict() } } else { current.removeValue(forKey: "autoCheckResults") }
        if !session.compactedThroughMessageId.isEmpty { current["compactedThroughMessageId"] = session.compactedThroughMessageId } else { current.removeValue(forKey: "compactedThroughMessageId") }
        if !session.regexOverrides.isEmpty { current["regexOverrides"] = session.regexOverrides } else { current.removeValue(forKey: "regexOverrides") }
        if !session.disabledWritingSkillIds.isEmpty { current["disabledWritingSkillIds"] = session.disabledWritingSkillIds } else { current.removeValue(forKey: "disabledWritingSkillIds") }
        if !session.loadedForegroundSkillIds.isEmpty { current["loadedForegroundSkillIds"] = session.loadedForegroundSkillIds } else { current.removeValue(forKey: "loadedForegroundSkillIds") }
        if !session.loadedForegroundSkillRefs.isEmpty { current["loadedForegroundSkillRefs"] = session.loadedForegroundSkillRefs } else { current.removeValue(forKey: "loadedForegroundSkillRefs") }
        if let binding = session.contextBinding {
            var bd: [String: Any] = ["personaId": binding.personaId, "worldBookIds": binding.worldBookIds, "promptOverrides": binding.promptOverrides]
            if binding.personaId.isEmpty && binding.worldBookIds.isEmpty && binding.promptOverrides.isEmpty { bd = [:] }
            if bd.isEmpty { current.removeValue(forKey: "contextBinding") } else { current["contextBinding"] = bd }
        } else { current.removeValue(forKey: "contextBinding") }
        if let activeIndex {
            var active = (fileDict["active"] as? [[String: Any]]) ?? []
            if active.indices.contains(activeIndex) { active[activeIndex] = current }
            fileDict["active"] = active
        } else {
            fileDict["current"] = current
        }
        // P2-04：主线程只更新内存快照；JSON 编码 + 原子整文件写盘在串行后台队列执行，长对话不再阻塞 UI。
        rawFileDicts[path] = fileDict
        sessions[idx].updatedAt = now
        ShardIO.enqueueWrite(path: path, dict: fileDict) { [weak self] msg in
            if let onWriteFailure {
                // P2-03：后台写盘失败时回调调用方回滚最近一次编辑/删除，避免内存与磁盘不一致。
                onWriteFailure()
                self?.statusBanner = "存档写入失败（\(msg)），已回滚本次未落盘的修改。"
            } else {
                self?.statusBanner = "存档写入失败（\(msg)），本次消息仍保留在内存中。"
            }
        }
        return true
    }


    // MARK: - 外观

    private static var lastAppliedAppearanceChoice: String? = nil

    func applyAppearance() {
        // 幂等化：外观未变化时不重复写 NSApp.appearance，避免启动时 Invalidate NSApp effectiveAppearance 引发全窗口重渲染。
        guard Self.lastAppliedAppearanceChoice != appearanceChoice else { return }
        Self.lastAppliedAppearanceChoice = appearanceChoice
        switch appearanceChoice {
        case "浅色":
            let target = NSAppearance(named: .aqua)
            if NSApp.appearance?.name != target?.name { NSApp.appearance = target }
        case "深色":
            let target = NSAppearance(named: .darkAqua)
            if NSApp.appearance?.name != target?.name { NSApp.appearance = target }
        default:
            if NSApp.appearance != nil { NSApp.appearance = nil }
        }
    }

    func openDataFolderInFinder() {
        NSWorkspace.shared.open(dataDirectory)
    }

    func exportCardJSON(_ card: CharacterCard) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(card.name).json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let fileName = card.id.data(using: .utf8)?.map { String(format: "%02x", $0) }.joined() ?? ""
        let src = shardsDirectory.appendingPathComponent("characters/\(fileName).json")
        do {
            let data = try Data(contentsOf: src)
            try data.write(to: url, options: .atomic)
            statusBanner = "已导出 \(card.name) 角色卡副本"
        } catch {
            let alert = NSAlert()
            alert.messageText = "导出失败"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}
