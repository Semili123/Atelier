import Foundation

// MARK: - 侧边导演（v0.8.23）
// 在正文对话之外，与后台模型单独讨论剧情、人物与节奏；导演输出的 <Guide turns="N">…</Guide>
// 会被解析成可一键写入当前会话 Guide 队列的草稿。

struct SideDirectorDraft: Identifiable, Equatable {
    let id: String
    var text: String
    var turns: Int
    var accepted: Bool
}

extension Store {
    // MARK: 持久化

    func loadSideDirector(from settings: [String: Any]) {
        var out: [String: [WorkbenchMessage]] = [:]
        if let raw = settings["sideDirector"] as? [String: Any] {
            for (key, value) in raw {
                let list = (value as? [[String: Any]]) ?? []
                let msgs: [WorkbenchMessage] = list.compactMap { d in
                    let content = JSONField.string(d["content"])
                    let role = JSONField.string(d["role"])
                    guard !content.isEmpty, role == "user" || role == "assistant" else { return nil }
                    return WorkbenchMessage(id: JSONField.string(d["id"], default: "sd-\(UUID().uuidString.lowercased())"), role: role, content: content, createdAt: JSONField.string(d["createdAt"], default: isoNowString()))
                }
                if !msgs.isEmpty { out[String(key)] = msgs }
            }
        }
        sideDirectorMessages = out
    }

    func sideDirectorDict() -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, list) in sideDirectorMessages {
            out[key] = list.map { ["id": $0.id, "role": $0.role, "content": $0.content, "createdAt": $0.createdAt] }
        }
        return out
    }

    var sideDirectorSessionKey: String { selectedSessionKey ?? "global" }
    var sideDirectorActiveMessages: [WorkbenchMessage] { sideDirectorMessages[sideDirectorSessionKey] ?? [] }

    func clearSideDirector() {
        sideDirectorMessages[sideDirectorSessionKey] = []
        sideDirectorDrafts = []
        sideDirectorError = nil
        _ = persistMetaSettings()
    }

    /// 把导演给出的一条建议写入当前会话的 Guide 队列。
    func acceptSideDirectorDraft(_ id: String) {
        guard let idx = sideDirectorDrafts.firstIndex(where: { $0.id == id }), !sideDirectorDrafts[idx].accepted else { return }
        if addGuide(sideDirectorDrafts[idx].text, turns: sideDirectorDrafts[idx].turns) {
            sideDirectorDrafts[idx].accepted = true
        }
    }

    // MARK: 提示词与草稿解析

    func buildSideDirectorPrompt() -> String {
        var lines: [String] = []
        lines.append("你是 Atelier 的「侧边导演」：在正文对话之外，与用户讨论剧情走向、人物动机、节奏与伏笔。你只做策划与点评，不替玩家或角色写正文，也不要调用任何工具。")
        if let card = currentCharacter {
            lines.append("当前角色卡：《\(card.name)》")
            if !card.description.isEmpty { lines.append("角色简介：" + String(card.description.prefix(420))) }
            if !card.personality.isEmpty { lines.append("性格：" + String(card.personality.prefix(200))) }
            let lore = card.loreEntries.filter { $0.enabled }.prefix(4).map { "【\($0.title)】\($0.content.prefix(80))" }
            if !lore.isEmpty { lines.append("世界书要点：" + lore.joined(separator: "；")) }
        }
        if let session = currentSession {
            let active = activeHistoryMessages(for: session)
            let recent = active.suffix(6).compactMap { m -> String? in
                let txt = MessageTextSanitizer.displayText(m.content)
                guard !txt.isEmpty else { return nil }
                let who = m.role == "user" ? (personaName.isEmpty ? "玩家" : personaName) : (currentCharacter?.name ?? "AI")
                return "[\(who)] " + String(txt.prefix(220)).replacingOccurrences(of: "\n", with: " ")
            }
            if !recent.isEmpty { lines.append("最近正文：\n" + recent.joined(separator: "\n")) }
            if !session.guideQueue.isEmpty {
                lines.append("当前 Guide 队列：" + session.guideQueue.prefix(8).map { "\($0.text)（剩 \($0.remainingTurns) 轮）" }.joined(separator: "；"))
            }
        }
        lines.append("输出要求：回答简洁，先给判断再给可执行方案；需要让建议在接下来的正文里生效时，用 <Guide turns=\"N\">指引内容</Guide> 输出（N 为 1~9 的生效轮数，每条不超过 80 字，最多 3 条）。不要编造未发生过的剧情。")
        return lines.joined(separator: "\n\n")
    }

    static func parseSideDirectorDrafts(from text: String) -> [SideDirectorDraft] {
        guard let re = try? NSRegularExpression(pattern: "<Guide(?:\\s+[^>]*?turns\\s*=\\s*[\"']?(\\d+)[\"']?[^>]*)?>([\\s\\S]*?)</Guide>", options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        var out: [SideDirectorDraft] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if out.count >= 5 { break }
            let turnsRaw = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ""
            let body = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            out.append(SideDirectorDraft(id: "sd-draft-\(UUID().uuidString.lowercased().prefix(8))", text: String(body.prefix(200)), turns: max(1, min(9, Int(turnsRaw) ?? 1)), accepted: false))
        }
        return out
    }

    // MARK: 讨论

    @MainActor
    func sendSideDirectorMessage(_ rawText: String) async {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sideDirectorBusy else { return }
        let key = sideDirectorSessionKey
        sideDirectorError = nil
        sideDirectorDrafts = []
        var list = sideDirectorMessages[key] ?? []
        list.append(WorkbenchMessage(role: "user", content: text))
        if list.count > 40 { list = Array(list.suffix(40)) }
        sideDirectorMessages[key] = list
        _ = persistMetaSettings()
        guard let config = backgroundModelConfig(maxTokens: 1000, temperature: 0.7) else {
            sideDirectorError = "没有可用的后台模型：请先在「设置 → 模型」配置服务商和模型。"
            return
        }
        sideDirectorBusy = true
        defer { sideDirectorBusy = false }
        let system = buildSideDirectorPrompt()
        var turns: [ChatTurnMessage] = [ChatTurnMessage(role: "system", content: system)]
        for m in list.suffix(10) where m.role == "user" || m.role == "assistant" {
            turns.append(ChatTurnMessage(role: m.role, content: String(m.content.prefix(1500))))
        }
        do {
            let reply = try await ChatEngine.complete(config: config, messages: turns)
            let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                sideDirectorError = "导演模型返回了空内容。"
                return
            }
            var cur = sideDirectorMessages[key] ?? []
            cur.append(WorkbenchMessage(role: "assistant", content: trimmed))
            if cur.count > 40 { cur = Array(cur.suffix(40)) }
            sideDirectorMessages[key] = cur
            _ = persistMetaSettings()
            sideDirectorDrafts = Self.parseSideDirectorDrafts(from: trimmed)
        } catch {
            sideDirectorError = "导演调用失败：\(error.localizedDescription)"
        }
    }
}