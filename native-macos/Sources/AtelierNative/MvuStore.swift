import Foundation

extension Store {
    // MARK: - 角色状态变量（MVU）初始化与结算

    /// 粗检测角色卡是否声明了 MVU / 状态变量协议，用于未初始化时给出更准确的引导。
    func cardUsesMvu(_ card: CharacterCard?) -> Bool {
        guard let card else { return false }
        // P1-20：只检测首条开场白 + 世界书（以及当前会话的首条助手消息），不再把未选中的 alternateGreetings 算作已启用 MVU。
        var texts = [card.firstMessage] + card.loreEntries.map { $0.title + "\n" + $0.content }
        if let session = currentSession, session.characterId == card.id,
           let opening = session.messages.first(where: { $0.role == "assistant" }) {
            texts.append(opening.content)
        }
        for text in texts where !text.isEmpty {
            if text.range(of: "<\\s*(UpdateVariable|JSONPatch|initvar|status_current_variables)\\b", options: [.regularExpression, .caseInsensitive]) != nil { return true }
            if MvuEngine.isInitVarEntry(text) { return true }
        }
        return false
    }

    private enum MvuInitOrigin {
        case greetingTag
        case initVarEntry
        case greetingPatch
        case historyPatch

        var label: String {
            switch self {
            case .greetingTag: return "开场白 <initvar>"
            case .initVarEntry: return "[InitVar] 世界书"
            case .greetingPatch: return "开场白 <UpdateVariable>"
            case .historyPatch: return "历史消息补丁"
            }
        }
    }

    /// 为尚未初始化的会话补齐状态变量：
    /// 1. 解析 `<initvar>` / `<status_current_variables>`（JSON 或 YAML）作为底稿；
    /// 2. 没有显式底稿时读取角色卡/绑定世界书里的 `[InitVar]` 世界书条目（YAML / JSON）；
    /// 3. 按时间顺序回放开场白与历史助手消息里的 `<UpdateVariable><JSONPatch>`，
    ///    这样使用「开场白内 JSONPatch 初始化」的真实 MVU 卡（如母上攻略）也能直接进入已结算状态。
    func hydrateMvuIfNeeded(for sessionKey: String, persist: Bool = false) {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }) else { return }
        guard sessions[idx].mvuStatData.isEmpty else { return }
        let session = sessions[idx]
        let card = characters.first(where: { $0.id == session.characterId })
        let dshExt = card?.parsedDshTavernExtension()
        let linkedIds = session.contextBinding?.worldBookIds ?? []
        let linkedEntries = worldBooks.filter { linkedIds.contains($0.id) }.flatMap { $0.entries }
        let cardEntries = card?.loreEntries ?? []
        let initVarEntries = (cardEntries + linkedEntries).filter { MvuEngine.isInitVarEntry($0.title) }

        // P1-20：excludeFromContext 只影响提示词上下文，不影响状态初始化回放；否则首轮隐藏的初始化消息会被跳过。
        let assistantMessages = session.messages.filter { $0.role == "assistant" }
        // P1-20：只按会话实际选中的开场白初始化与回放，未选中的 alternateGreetings 不能被回放。
        let selectedGreeting: String? = {
            guard let c = card else { return nil }
            let candidates = ([c.firstMessage] + c.alternateGreetings).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard let opening = assistantMessages.first else {
                return c.firstMessage.isEmpty ? nil : c.firstMessage
            }
            if let exact = candidates.first(where: { $0 == opening.content }) { return exact }
            // 开场白被用户编辑过（尾部追加/替换少量内容）时，仍视为选中该开场白。
            if let contained = candidates.first(where: { $0.count > 20 && opening.content.contains($0) }) { return contained }
            if let reverse = candidates.first(where: { $0.count > 20 && $0.contains(opening.content) }) { return reverse }
            return nil
        }()
        var greetingCandidates: [String] = []
        if let g = selectedGreeting { greetingCandidates.append(g) }
        for m in assistantMessages where !greetingCandidates.contains(m.content) {
            greetingCandidates.append(m.content)
        }

        // 1) 显式初始化标签
        var base: [String: Any]?
        var origin: MvuInitOrigin = .greetingPatch
        for text in greetingCandidates {
            if text.range(of: "<\\s*initvar\\b", options: [.regularExpression, .caseInsensitive]) != nil,
               let parsed = MvuEngine.parseInitVar(text) {
                base = parsed
                origin = .greetingTag
                break
            }
            if let parsed = MvuEngine.parseInitFromText(text) {
                base = parsed
                origin = .greetingTag
                break
            }
        }
        // 2) [InitVar] 世界书兜底（即使条目被禁用也会读取，符合 MVU 约定）
        if base == nil {
            for entry in initVarEntries {
                if let parsed = MvuEngine.parseInitVar(entry.content) {
                    base = parsed
                    origin = .initVarEntry
                    break
                }
            }
        }

        var state = base ?? [:]
        var receipts: [MvuReceipt] = []
        let baseOrigin = origin
        var recallNotice: String?
        if !state.isEmpty {
            let changes: [MvuChange] = state.keys.sorted().prefix(12).map { key in
                MvuChange(
                    path: "/stat_data/" + MvuEngine.escapeSegment(key),
                    op: "add",
                    before: nil,
                    after: MvuValue(any: state[key] ?? NSNull())
                )
            }
            receipts.append(MvuReceipt(
                id: "mvu-\(UUID().uuidString.lowercased())",
                at: FormattingHelpers.nowISO(),
                messageId: "",
                analysis: baseOrigin == .initVarEntry ? "从 [InitVar] 世界书初始化变量" : "从开场白初始化变量",
                changes: changes
            ))
        }

        // 3) 按顺序回放消息里的 JSONPatch（开场白 + 尚未结算的后续回复）
        var patchApplied = false
        for msg in assistantMessages {
            switch MvuEngine.parsePatches(inMessage: msg.content) {
            case .none:
                continue
            case .failure(let message):
                recallNotice = "变量解析失败：\(message)"
                continue
            case .success(let analysis, let operations):
                guard !operations.isEmpty else { continue }
                // 开场白 / [InitVar] 属于宿主初始化写入：不经过 LLM 分类清洗，但同样通过统一写闸门（clamp 可收回）。
                var result = MvuRules.applyHostPatches(state: state, operations: operations, source: .opening, external: dshExt)
                // 底稿与开场白补丁结构冲突时，回退为空状态应用一次，保证新开一局仍可运行。
                if case .failure = result, !state.isEmpty,
                   case .success(let retry) = MvuRules.applyHostPatches(state: [:], operations: operations, source: .opening, external: dshExt) {
                    result = .success(retry)
                }
                switch result {
                case .failure(let error):
                    recallNotice = "变量结算失败：\(error.localizedDescription)"
                case .success(let payload):
                    state = payload.next
                    patchApplied = true
                    receipts.append(MvuReceipt(
                        id: "mvu-\(UUID().uuidString.lowercased())",
                        at: FormattingHelpers.nowISO(),
                        messageId: msg.id,
                        analysis: analysis ?? "",
                        changes: payload.changes
                    ))
                }
            }
        }

        // P1-20（补充）：会话里还没有任何助手消息（开场白未保存为消息）时，只回放实际选中的开场白（无消息时回退 firstMessage）。
        if assistantMessages.isEmpty, let greeting = selectedGreeting {
            if case .success(let analysis, let operations) = MvuEngine.parsePatches(inMessage: greeting), !operations.isEmpty {
                var result = MvuRules.applyHostPatches(state: state, operations: operations, source: .opening, external: dshExt)
                if case .failure = result, !state.isEmpty,
                   case .success(let retry) = MvuRules.applyHostPatches(state: [:], operations: operations, source: .opening, external: dshExt) {
                    result = .success(retry)
                }
                switch result {
                case .failure(let error):
                    recallNotice = "变量结算失败：\(error.localizedDescription)"
                case .success(let payload):
                    state = payload.next
                    patchApplied = true
                    receipts.append(MvuReceipt(
                        id: "mvu-\(UUID().uuidString.lowercased())",
                        at: FormattingHelpers.nowISO(),
                        messageId: "opening",
                        analysis: analysis ?? "",
                        changes: payload.changes
                    ))
                }
            }
        }

        guard !state.isEmpty else {
            if persist, let notice = recallNotice { mvuNotice = notice }
            return
        }
        sessions[idx].mvuStatData = state
        sessions[idx].mvuReceipts.append(contentsOf: receipts)
        trimMvuReceipts(&sessions[idx])

        if persist {
            let sourceLabel = base == nil ? (patchApplied ? MvuInitOrigin.greetingPatch.label : "角色卡") : baseOrigin.label
            let total = receipts.reduce(0) { $0 + $1.changes.count }
            if let notice = recallNotice {
                mvuNotice = "\(notice)（已载入 \(sourceLabel)）"
            } else {
                mvuNotice = "已从 \(sourceLabel) 读取状态变量：\(total) 项"
            }
            _ = persistSession(key: sessionKey)
        }
    }

    func trimMvuReceipts(_ session: inout SessionItem) {
        MvuRules.cleanupSnapshots(&session)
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
        let dshExt = characters.first(where: { $0.id == sessions[idx].characterId })?.parsedDshTavernExtension()

        // 没有变量时先尝试从开场白 / [InitVar] / 历史 Patch 初始化；初始化会同时应用本条消息的 Patch。
        if sessions[idx].mvuStatData.isEmpty {
            hydrateMvuIfNeeded(for: sessionKey, persist: false)
        }
        // 同一条消息已经结算过（包括开场白在 hydrate 中的初始化回放）时不再重复应用 delta。
        if !msg.id.isEmpty, sessions[idx].mvuReceipts.contains(where: { $0.messageId == msg.id }) {
            return false
        }

        var changed = false
        switch MvuEngine.parsePatches(inMessage: msg.content) {
        case .none:
            break
        case .failure(let message):
            mvuNotice = "状态变量结算失败：\(message)"
        case .success(let analysis, let operations):
            guard !operations.isEmpty else {
                if sessions[idx].mvuStatData.isEmpty { mvuNotice = nil }
                break
            }
            let result = MvuRules.applyLLMPatches(state: sessions[idx].mvuStatData, operations: operations, external: dshExt)
            switch result {
            case .failure(let error):
                mvuNotice = "状态变量结算失败：\(error.localizedDescription)"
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
                mvuNotice = payload.changes.isEmpty ? "本轮变量没有实际变化" : "已结算状态变量：\(payload.changes.count) 项变更"
            }
        }
        if changed && persist { _ = persistSession(key: sessionKey) }
        return changed
    }

    /// 回滚/删除/重新生成后从头重放变量：临时移除被排除的消息，再从开场白 / [InitVar] / 其余历史补丁重建状态。
    func rebuildMvuState(sessionKey: String, excludingMessageId: String?) {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].isArchived else { return }
        let excluded = excludingMessageId ?? ""
        var removed: (Int, ChatMessage)?
        if !excluded.isEmpty, let midx = sessions[idx].messages.firstIndex(where: { $0.id == excluded }) {
            removed = (midx, sessions[idx].messages.remove(at: midx))
        }
        sessions[idx].mvuStatData = [:]
        sessions[idx].mvuReceipts = []
        hydrateMvuIfNeeded(for: sessionKey, persist: false)
        if let (midx, msg) = removed {
            let at = min(midx, sessions[idx].messages.count)
            sessions[idx].messages.insert(msg, at: at)
        }
        _ = persistSession(key: sessionKey)
    }

    /// 手动编辑状态变量：隐藏字段/$meta/只读字段锁定不写入；写入仍受 limits 校验与 clamp 约束；记录一条手动回执。
    @discardableResult
    func applyMvuManualEdits(sessionKey: String, edits: [String: MvuValue]) -> Result<Int, MvuError> {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].isArchived else {
            return .failure(.message("会话已归档或不存在"))
        }
        let state = sessions[idx].mvuStatData
        let dshExt = characters.first(where: { $0.id == sessions[idx].characterId })?.parsedDshTavernExtension()
        var ops: [MvuPatchOperation] = []
        for (path, value) in edits.sorted(by: { $0.key < $1.key }) {
            let segs = MvuRules.pointerSegments(path)
            guard !segs.isEmpty else { continue }
            if MvuRules.isLockedForManualEdit(statData: state, path: path, external: dshExt) { continue }
            ops.append(MvuPatchOperation(op: "replace", path: MvuRules.pointerString(segs, rooted: true), value: value))
        }
        guard !ops.isEmpty else { return .success(0) }
        switch MvuRules.applyHostPatches(state: state, operations: ops, source: .panel, external: dshExt) {
        case .failure(let e):
            mvuNotice = "手动编辑被 limits 拒绝：\(e.localizedDescription)"
            return .failure(e)
        case .success(let payload):
            sessions[idx].mvuStatData = payload.next
            let clampNote = payload.clamped.isEmpty ? "" : "（\(payload.clamped.count) 项越界已收回边界）"
            let clampedByPath = Dictionary(payload.clamped.map { ($0.path, $0) }, uniquingKeysWith: { _, last in last })
            let receiptChanges = payload.changes.map { c -> MvuChange in
                guard let fixed = clampedByPath[c.path] else { return c }
                return MvuChange(path: c.path, op: c.op, before: c.before, after: fixed.after, displayNote: "已收回边界")
            }
            sessions[idx].mvuReceipts.append(MvuReceipt(
                id: "mvu-\(UUID().uuidString.lowercased())",
                at: FormattingHelpers.nowISO(),
                messageId: "",
                analysis: "手动编辑 \(payload.changes.count) 项变量" + clampNote,
                changes: receiptChanges
            ))
            trimMvuReceipts(&sessions[idx])
            mvuNotice = "已手动更新 \(payload.changes.count) 项变量" + clampNote
            _ = persistSession(key: sessionKey)
            return .success(payload.changes.count)
        }
    }

    /// 手动清空当前会话的已结算变量与回执，并立刻从开场白 / [InitVar] 重新读取。
    func resetMvuState(sessionKey: String) {
        guard let idx = sessions.firstIndex(where: { $0.key == sessionKey }), !sessions[idx].isArchived else { return }
        sessions[idx].mvuStatData = [:]
        sessions[idx].mvuReceipts = []
        mvuNotice = nil
        _ = persistSession(key: sessionKey)
        hydrateMvuIfNeeded(for: sessionKey, persist: true)
        if sessions[idx].mvuStatData.isEmpty {
            mvuNotice = "已清空状态变量；这张角色卡的开场白与世界书中没有可读取的初始化变量。"
            _ = persistSession(key: sessionKey)
        }
    }
}