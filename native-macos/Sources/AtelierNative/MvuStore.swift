import Foundation

extension Store {
    // MARK: - MVU 状态初始化与结算

    /// 从开场白/角色卡中提取 <initvar> 等初始变量（仅在会话尚未有变量时）。
    func hydrateMvuIfNeeded(for sessionKey: String, persist: Bool = false) {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }) else { return }
        guard sessions[idx].mvuStatData.isEmpty else { return }
        var candidates: [String] = sessions[idx].messages.filter { $0.role == "assistant" && !$0.excludeFromContext }.map { $0.content }
        if let c = characters.first(where: { $0.id == sessions[idx].characterId }) {
            candidates.append(c.firstMessage)
            candidates.append(contentsOf: c.alternateGreetings)
        }
        var initial: [String: Any]?
        for text in candidates {
            if let data = MvuEngine.parseInitFromText(text) {
                initial = data
                break
            }
        }
        guard let data = initial else { return }
        applyMvuInitialState(data, to: idx)
        if persist { _ = persistSession(key: sessionKey) }
    }

    private func applyMvuInitialState(_ data: [String: Any], to idx: Int) {
        sessions[idx].mvuStatData = data
        let now = FormattingHelpers.nowISO()
        let changes: [MvuChange] = data.keys.sorted().prefix(12).map { key in
            MvuChange(
                path: "/stat_data/" + MvuEngine.escapeSegment(key),
                op: "add",
                before: nil,
                after: MvuValue(any: data[key] ?? NSNull())
            )
        }
        let receipt = MvuReceipt(
            id: "mvu-\(UUID().uuidString.lowercased())",
            at: now,
            messageId: "",
            analysis: "从开场白/角色卡初始化变量",
            changes: changes
        )
        sessions[idx].mvuReceipts.append(receipt)
        trimMvuReceipts(&sessions[idx])
    }

    private func trimMvuReceipts(_ session: inout SessionItem) {
        if session.mvuReceipts.count > 30 {
            session.mvuReceipts.removeFirst(session.mvuReceipts.count - 30)
        }
    }

    /// 启动/回读分片后，为尚未初始化变量的已有会话补一次开场白初始化（只改内存，下一次写入时落盘）。
    func hydrateAllMvuIfNeeded() {
        for i in sessions.indices where sessions[i].mvuStatData.isEmpty {
            let key = sessions[i].key
            hydrateMvuIfNeeded(for: key, persist: false)
        }
    }

    /// 结算一条角色回复（或开场白）中的 `<UpdateVariable>` / `<JSONPatch>`。
    /// 任何校验失败时保持原变量不变并记录 `mvuNotice`，不影响正文保存。
    @discardableResult
    func settleMvu(sessionKey: String, messageId: String? = nil, persist: Bool = true) -> Bool {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].isArchived else { return false }
        let msg: ChatMessage? = {
            if let messageId, let found = sessions[idx].messages.first(where: { $0.id == messageId }) { return found }
            return sessions[idx].messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })
        }()
        guard let msg else { return false }

        // 没有变量时先尝试从本条/开场白初始化
        if sessions[idx].mvuStatData.isEmpty {
            hydrateMvuIfNeeded(for: sessionKey, persist: false)
        }

        var changed = false
        switch MvuEngine.parsePatches(inMessage: msg.content) {
        case .none:
            break
        case .failure(let message):
            mvuNotice = "MVU 变量结算失败：\(message)"
        case .success(let analysis, let operations):
            guard !operations.isEmpty else {
                if sessions[idx].mvuStatData.isEmpty { mvuNotice = nil }
                break
            }
            let result = MvuEngine.applyPatches(current: sessions[idx].mvuStatData, operations: operations)
            switch result {
            case .failure(let error):
                mvuNotice = "MVU 变量结算失败：\(error.localizedDescription)"
            case .success(let payload):
                sessions[idx].mvuStatData = payload.next
                let receipt = MvuReceipt(
                    id: "mvu-\(UUID().uuidString.lowercased())",
                    at: FormattingHelpers.nowISO(),
                    messageId: msg.id,
                    analysis: analysis ?? "",
                    changes: payload.changes
                )
                sessions[idx].mvuReceipts.append(receipt)
                trimMvuReceipts(&sessions[idx])
                changed = true
                mvuNotice = payload.changes.isEmpty ? "本轮变量没有实际变化" : "已结算变量：\(payload.changes.count) 项变更"
            }
        }
        if changed && persist { _ = persistSession(key: sessionKey) }
        return changed
    }

    /// 手动清空当前会话的已结算变量与回执（用于重开一局或变量写坏时恢复）。
    func resetMvuState(sessionKey: String) {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].isArchived else { return }
        sessions[idx].mvuStatData = [:]
        sessions[idx].mvuReceipts = []
        mvuNotice = "已清空当前会话的剧情变量；发送或载入开场白后会重新初始化。"
        _ = persistSession(key: sessionKey)
        hydrateMvuIfNeeded(for: sessionKey, persist: true)
    }
}