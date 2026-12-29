import Foundation

// MARK: - 独立卡片工作台聊天区：持久化会话与工作区模式

enum WorkspaceMode: String {
    case play
    case cardWorkbench
}

struct CardWorkbenchConversation: Identifiable, Equatable {
    let id: String
    var title: String
    var targetCardId: String
    var messages: [WorkbenchMessage]
    var proposals: [WorkbenchAction]
    var lastUserPrompt: String
    var createdAt: String
    var updatedAt: String

    var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "未命名改卡对话" : t
    }
}

extension WorkbenchMessage {
    func toStoredDict() -> [String: Any] {
        ["id": id, "role": role, "content": content, "createdAt": createdAt]
    }

    static func fromStoredDict(_ raw: [String: Any]) -> WorkbenchMessage? {
        let id = JSONField.string(raw["id"])
        let content = JSONField.string(raw["content"])
        guard !id.isEmpty else { return nil }
        return WorkbenchMessage(
            id: id,
            role: JSONField.string(raw["role"], default: "note"),
            content: content,
            createdAt: JSONField.string(raw["createdAt"], default: isoNowString())
        )
    }
}

extension WorkbenchAction {
    func toStoredDict() -> [String: Any] {
        [
            "id": id, "kind": kind.rawValue, "title": title, "targetId": targetId,
            "summary": summary, "before": before, "after": after, "payload": payload
        ]
    }

    static func fromStoredDict(_ raw: [String: Any]) -> WorkbenchAction? {
        let id = JSONField.string(raw["id"])
        let kindRaw = JSONField.string(raw["kind"])
        guard !id.isEmpty, let kind = WorkbenchAction.Kind(rawValue: kindRaw) else { return nil }
        var payload: [String: String] = [:]
        for (k, v) in JSONField.dict(raw["payload"]) { payload[k] = JSONField.string(v) }
        return WorkbenchAction(
            id: id,
            kind: kind,
            title: JSONField.string(raw["title"]),
            targetId: JSONField.string(raw["targetId"]),
            summary: JSONField.string(raw["summary"]),
            before: JSONField.string(raw["before"]),
            after: JSONField.string(raw["after"]),
            payload: payload
        )
    }
}

extension Store {
    // MARK: 磁盘持久化（shards/card-workbench.json）

    var cardWorkbenchFileURL: URL { shardsDirectory.appendingPathComponent("card-workbench.json") }

    func loadCardWorkbench() {
        let url = cardWorkbenchFileURL
        guard let data = try? Data(contentsOf: url),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            cardWorkbenchConversations = []
            cardWorkbenchActiveId = nil
            cardWorkbenchMessages = []
            cardWorkbenchProposals = []
            if cardWorkbenchTargetCardId.isEmpty { cardWorkbenchTargetCardId = currentCharacter?.id ?? "" }
            return
        }
        let parsed: [CardWorkbenchConversation] = JSONField.list(dict["conversations"]).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            let cid = JSONField.string(d["id"])
            guard !cid.isEmpty else { return nil }
            let msgs = JSONField.list(d["messages"]).compactMap { ($0 as? [String: Any]).flatMap(WorkbenchMessage.fromStoredDict) }
            let props = JSONField.list(d["proposals"]).compactMap { ($0 as? [String: Any]).flatMap(WorkbenchAction.fromStoredDict) }
            let created = JSONField.string(d["createdAt"], default: isoNowString())
            return CardWorkbenchConversation(
                id: cid,
                title: JSONField.string(d["title"], default: "改卡对话"),
                targetCardId: JSONField.string(d["targetCardId"]),
                messages: msgs,
                proposals: props,
                lastUserPrompt: JSONField.string(d["lastUserPrompt"]),
                createdAt: created,
                updatedAt: JSONField.string(d["updatedAt"], default: created)
            )
        }
        cardWorkbenchConversations = parsed
        let storedActive = JSONField.string(dict["activeId"])
        if let active = parsed.first(where: { $0.id == storedActive }) {
            cardWorkbenchActiveId = active.id
            cardWorkbenchMessages = active.messages
            cardWorkbenchProposals = active.proposals
            if !active.targetCardId.isEmpty { cardWorkbenchTargetCardId = active.targetCardId }
        } else {
            cardWorkbenchActiveId = nil
            cardWorkbenchMessages = []
            cardWorkbenchProposals = []
        }
        if cardWorkbenchTargetCardId.isEmpty { cardWorkbenchTargetCardId = currentCharacter?.id ?? "" }
    }

    @discardableResult
    func persistCardWorkbench() -> Bool {
        ShardIO.lock.lock()
        defer { ShardIO.lock.unlock() }
        let dict: [String: Any] = [
            "version": 1,
            "activeId": cardWorkbenchActiveId ?? "",
            "conversations": cardWorkbenchConversations.map { c -> [String: Any] in
                [
                    "id": c.id, "title": c.title, "targetCardId": c.targetCardId,
                    "messages": c.messages.map { $0.toStoredDict() },
                    "proposals": c.proposals.map { $0.toStoredDict() },
                    "lastUserPrompt": c.lastUserPrompt,
                    "createdAt": c.createdAt, "updatedAt": c.updatedAt
                ]
            }
        ]
        do {
            try FileManager.default.createDirectory(at: shardsDirectory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: cardWorkbenchFileURL, options: .atomic)
            return true
        } catch {
            cardWorkbenchNotice = "保存卡片工作台历史失败：\(error.localizedDescription)"
            return false
        }
    }

    // MARK: 目标卡与会话

    /// 当前工作台正在改的角色卡（优先使用工作区目标卡，而不是游玩会话的当前卡）。
    func cardWorkbenchTargetCard() -> CharacterCard? {
        if let c = characters.first(where: { $0.id == cardWorkbenchTargetCardId }) { return c }
        if let active = cardWorkbenchConversations.first(where: { $0.id == cardWorkbenchActiveId }),
           let c = characters.first(where: { $0.id == active.targetCardId }) { return c }
        return currentCharacter ?? characters.first
    }

    func cardWorkbenchTargetSession() -> SessionItem? {
        let cid = cardWorkbenchTargetCard()?.id ?? ""
        if let cur = currentSession, cur.characterId == cid, !cur.isArchived { return cur }
        return sessions.filter { $0.characterId == cid && !$0.isArchived }.max(by: { $0.updatedAt < $1.updatedAt })
    }

    var sortedCardWorkbenchConversations: [CardWorkbenchConversation] {
        cardWorkbenchConversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    // MARK: 切换 / 新建 / 删除 / 同步

    private func makeCardWorkbenchConversation(targetCardId: String) -> CardWorkbenchConversation {
        let now = isoNowString()
        let cardName = characters.first(where: { $0.id == targetCardId })?.name
        let title = cardName.map { "\($0) · 改卡" } ?? "新改卡对话"
        return CardWorkbenchConversation(
            id: "wbc-\(UUID().uuidString.lowercased())",
            title: title,
            targetCardId: targetCardId,
            messages: [],
            proposals: [],
            lastUserPrompt: "",
            createdAt: now,
            updatedAt: now
        )
    }

    /// 打开独立卡片工作台聊天区。默认新建一条对话（会清理此前遗留的空白草稿对话）。
    func openCardWorkbench(cardId: String? = nil, reuseEmpty: Bool = false) {
        let preferred = cardId ?? currentCharacter?.id ?? (cardWorkbenchTargetCardId.isEmpty ? nil : cardWorkbenchTargetCardId)
        let targetId = preferred ?? characters.first?.id ?? ""
        if reuseEmpty,
           let active = cardWorkbenchConversations.first(where: { $0.id == cardWorkbenchActiveId }),
           active.targetCardId == targetId, active.messages.isEmpty, active.proposals.isEmpty {
            cardWorkbenchMessages = []
            cardWorkbenchProposals = []
        } else {
            cardWorkbenchConversations.removeAll { $0.messages.isEmpty && $0.proposals.isEmpty }
            let conv = makeCardWorkbenchConversation(targetCardId: targetId)
            cardWorkbenchConversations.insert(conv, at: 0)
            cardWorkbenchActiveId = conv.id
            cardWorkbenchMessages = []
            cardWorkbenchProposals = []
        }
        cardWorkbenchTargetCardId = targetId
        cardWorkbenchNotice = ""
        isCardWorkbenchRunning = false
        showCardWorkbench = true
        workspaceMode = .cardWorkbench
        _ = persistCardWorkbench()
    }

    /// 不新建对话，直接进入工作台并恢复上一次选中的对话（没有就新建）。
    func enterCardWorkbench() {
        if cardWorkbenchConversations.isEmpty || cardWorkbenchActiveId == nil {
            openCardWorkbench()
            return
        }
        if let active = cardWorkbenchConversations.first(where: { $0.id == cardWorkbenchActiveId }) {
            cardWorkbenchMessages = active.messages
            cardWorkbenchProposals = active.proposals
            cardWorkbenchTargetCardId = active.targetCardId.isEmpty ? (currentCharacter?.id ?? "") : active.targetCardId
        }
        cardWorkbenchNotice = ""
        showCardWorkbench = true
        workspaceMode = .cardWorkbench
    }

    func exitCardWorkbench() {
        syncActiveCardWorkbenchConversation(persist: true)
        workspaceMode = .play
        showCardWorkbench = false
    }

    func newCardWorkbenchConversation(targetCardId: String? = nil) {
        guard !isCardWorkbenchRunning else {
            cardWorkbenchNotice = "改卡 Agent 正在运行，请等待本轮结束或取消后再切换对话。"
            return
        }
        syncActiveCardWorkbenchConversation(persist: false)
        let cardId = targetCardId ?? cardWorkbenchTargetCard()?.id ?? ""
        let conv = makeCardWorkbenchConversation(targetCardId: cardId)
        cardWorkbenchConversations.insert(conv, at: 0)
        cardWorkbenchActiveId = conv.id
        cardWorkbenchMessages = []
        cardWorkbenchProposals = []
        cardWorkbenchTargetCardId = cardId
        cardWorkbenchNotice = ""
        workspaceMode = .cardWorkbench
        showCardWorkbench = true
        _ = persistCardWorkbench()
    }

    func selectCardWorkbenchConversation(_ id: String) {
        guard !isCardWorkbenchRunning else {
            cardWorkbenchNotice = "改卡 Agent 正在运行，请等待本轮结束或取消后再切换对话。"
            return
        }
        guard let conv = cardWorkbenchConversations.first(where: { $0.id == id }) else { return }
        syncActiveCardWorkbenchConversation(persist: false)
        cardWorkbenchActiveId = conv.id
        cardWorkbenchMessages = conv.messages
        cardWorkbenchProposals = conv.proposals
        if !conv.targetCardId.isEmpty { cardWorkbenchTargetCardId = conv.targetCardId }
        cardWorkbenchNotice = ""
        workspaceMode = .cardWorkbench
        showCardWorkbench = true
        _ = persistCardWorkbench()
    }

    func deleteCardWorkbenchConversation(_ id: String) {
        guard !isCardWorkbenchRunning else {
            cardWorkbenchNotice = "改卡 Agent 正在运行，暂时不能删除对话。"
            return
        }
        cardWorkbenchConversations.removeAll { $0.id == id }
        if cardWorkbenchActiveId == id {
            if let next = cardWorkbenchConversations.sorted(by: { $0.updatedAt > $1.updatedAt }).first {
                cardWorkbenchActiveId = next.id
                cardWorkbenchMessages = next.messages
                cardWorkbenchProposals = next.proposals
                if !next.targetCardId.isEmpty { cardWorkbenchTargetCardId = next.targetCardId }
            } else {
                let cardId = cardWorkbenchTargetCard()?.id ?? ""
                let conv = makeCardWorkbenchConversation(targetCardId: cardId)
                cardWorkbenchConversations = [conv]
                cardWorkbenchActiveId = conv.id
                cardWorkbenchMessages = []
                cardWorkbenchProposals = []
            }
        }
        _ = persistCardWorkbench()
    }

    func renameCardWorkbenchConversation(_ id: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = cardWorkbenchConversations.firstIndex(where: { $0.id == id }) else { return }
        cardWorkbenchConversations[idx].title = trimmed
        cardWorkbenchConversations[idx].updatedAt = isoNowString()
        _ = persistCardWorkbench()
    }

    func setCardWorkbenchTargetCard(_ cardId: String) {
        guard characters.contains(where: { $0.id == cardId }) else { return }
        cardWorkbenchTargetCardId = cardId
        if let id = cardWorkbenchActiveId, let idx = cardWorkbenchConversations.firstIndex(where: { $0.id == id }) {
            cardWorkbenchConversations[idx].targetCardId = cardId
            cardWorkbenchConversations[idx].updatedAt = isoNowString()
        }
        _ = persistCardWorkbench()
    }

    /// 把工作区当前消息 / 提案 / 目标卡写回活动对话记录。
    func syncActiveCardWorkbenchConversation(persist: Bool = true) {
        guard let id = cardWorkbenchActiveId, let idx = cardWorkbenchConversations.firstIndex(where: { $0.id == id }) else { return }
        cardWorkbenchConversations[idx].messages = cardWorkbenchMessages
        cardWorkbenchConversations[idx].proposals = cardWorkbenchProposals
        if !cardWorkbenchTargetCardId.isEmpty {
            cardWorkbenchConversations[idx].targetCardId = cardWorkbenchTargetCardId
        }
        cardWorkbenchConversations[idx].updatedAt = isoNowString()
        if persist { _ = persistCardWorkbench() }
    }

    func ensureActiveCardWorkbenchConversation() -> String {
        if let id = cardWorkbenchActiveId, cardWorkbenchConversations.contains(where: { $0.id == id }) { return id }
        let cardId = cardWorkbenchTargetCard()?.id ?? ""
        let conv = makeCardWorkbenchConversation(targetCardId: cardId)
        cardWorkbenchConversations.insert(conv, at: 0)
        cardWorkbenchActiveId = conv.id
        cardWorkbenchMessages = []
        cardWorkbenchProposals = []
        cardWorkbenchTargetCardId = cardId
        _ = persistCardWorkbench()
        return conv.id
    }

    func appendCardWorkbenchMessage(_ message: WorkbenchMessage) {
        let id = ensureActiveCardWorkbenchConversation()
        cardWorkbenchMessages.append(message)
        if let idx = cardWorkbenchConversations.firstIndex(where: { $0.id == id }) {
            if message.role == "user", cardWorkbenchConversations[idx].lastUserPrompt.isEmpty {
                let cardName = characters.first(where: { $0.id == cardWorkbenchConversations[idx].targetCardId })?.name
                let snippet = String(message.content.replacingOccurrences(of: "\n", with: " ").prefix(18))
                cardWorkbenchConversations[idx].title = cardName.map { "\($0) · \(snippet)" } ?? snippet
                cardWorkbenchConversations[idx].lastUserPrompt = message.content
            }
            cardWorkbenchConversations[idx].updatedAt = isoNowString()
        }
        syncActiveCardWorkbenchConversation(persist: true)
    }

    /// 某个对话结束后（即使活动对话已切换）也能安全追加一条消息。
    func appendCardWorkbenchMessage(_ message: WorkbenchMessage, conversationId: String?) {
        guard let conversationId, conversationId != cardWorkbenchActiveId,
              let idx = cardWorkbenchConversations.firstIndex(where: { $0.id == conversationId }) else {
            appendCardWorkbenchMessage(message)
            return
        }
        cardWorkbenchConversations[idx].messages.append(message)
        cardWorkbenchConversations[idx].updatedAt = isoNowString()
        _ = persistCardWorkbench()
    }
}
