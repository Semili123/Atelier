import Foundation

enum WorkbenchApplyError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

// MARK: - 对话式改卡工作台 & 调试 Agent（P2）

extension Store {
    // MARK: 角色卡改卡工作台

    private func cardWorkbenchSystemPrompt() -> String {
        let card = cardWorkbenchTargetCard()
        let cardLine = card.map { "当前目标角色卡：《\($0.name)》 id=\($0.id)" } ?? "当前没有选中角色卡"
        let sessionLine = cardWorkbenchTargetSession() == nil
            ? "该角色卡还没有进行中的游玩会话，历史/变量类只读工具可能返回空；仍可读写角色卡、世界书、预设与正则。"
            : "可读取该角色卡最近进行中的会话历史与变量。"
        return """
        你是 Atelier 的「卡片工作台」改卡 Agent。\(cardLine)
        \(sessionLine)
        工作方式：
        1) 先用只读工具了解现状：read_card、read_worldbook、read_preset、read_regex、read_history、read_diagnostics、load_skill（可加载 card-authoring / mvu-authoring / regex-authoring / preset-authoring / card-polish / skill-authoring / writing-skill-authoring 指南；精修/润色/审稿人物卡前先加载 card-polish）。
        2) 用户提出修改需求后，用 propose_card_patch / propose_lore_entry / propose_worldbook_entry / propose_preset_prompt / propose_regex_rule 生成修改提案。
        3) 提案只会展示给用户预览 diff，用户点击确认后才会应用，你不能直接写入，也不要声称已经保存或已经生效。
        4) 每次先查后改，改动尽量小且具体；一次回复最多给 2-3 条强相关提案。
        5) 用中文简洁回答：说明你看了什么、准备改什么、为什么。
        """
    }

    /// 发送一条卡片工作台消息，运行 Agent 循环并追加助手回复；消息与提案写入当前持久化对话。
    @MainActor
    func sendCardWorkbenchMessage(_ rawText: String) async {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isCardWorkbenchRunning else { return }
        let convId = ensureActiveCardWorkbenchConversation()
        guard cardWorkbenchTargetCard() != nil else {
            appendCardWorkbenchMessage(WorkbenchMessage(role: "note", content: "当前没有可修改的角色卡，请先新建或选择一张人物卡。"), conversationId: convId)
            return
        }
        guard let config = backgroundModelConfig(maxTokens: max(700, backgroundPreferences.maxTokens), temperature: 0.3) else {
            appendCardWorkbenchMessage(WorkbenchMessage(role: "note", content: "没有可用的模型通道或 API Key，无法启动改卡 Agent。请先到「设置 → STcontext 引擎」或「检查器 → 后台」配置模型。"), conversationId: convId)
            return
        }
        appendCardWorkbenchMessage(WorkbenchMessage(role: "user", content: text), conversationId: convId)
        isCardWorkbenchRunning = true
        defer {
            isCardWorkbenchRunning = false
            syncActiveCardWorkbenchConversation(persist: true)
        }

        let history = cardWorkbenchMessages.filter { $0.role == "user" || $0.role == "assistant" }
        let targetSessionKey = cardWorkbenchTargetSession()?.key ?? "__none__"
        do {
            let result = try await AgentLoop.run(
                config: config,
                systemPrompt: cardWorkbenchSystemPrompt(),
                history: history,
                sessionKey: targetSessionKey,
                sink: .card,
                store: self
            )
            appendCardWorkbenchMessage(WorkbenchMessage(role: "assistant", content: result.finalText), conversationId: convId)
            if !result.trace.isEmpty {
                appendCardWorkbenchMessage(WorkbenchMessage(role: "tool", content: "工具调用（\(result.toolCallCount) 次，\(result.usedProtocol)）：\n" + result.trace.joined(separator: "\n")), conversationId: convId)
            }
        } catch is CancellationError {
            appendCardWorkbenchMessage(WorkbenchMessage(role: "note", content: "改卡 Agent 已取消。"), conversationId: convId)
        } catch {
            appendCardWorkbenchMessage(WorkbenchMessage(role: "note", content: "改卡 Agent 运行失败：\(error.localizedDescription)"), conversationId: convId)
        }
    }

    @discardableResult
    func confirmCardWorkbenchAction(_ action: WorkbenchAction) -> Bool {
        switch applyWorkbenchAction(action) {
        case .success(let msg):
            let before = cardWorkbenchProposals.count
            cardWorkbenchProposals.removeAll { $0.id == action.id }
            if cardWorkbenchProposals.count != before {
                cardWorkbenchMessages.append(WorkbenchMessage(role: "note", content: "已应用提案：\(msg)"))
            }
            syncActiveCardWorkbenchConversation(persist: true)
            statusBanner = msg
            return true
        case .failure(let err):
            cardWorkbenchMessages.append(WorkbenchMessage(role: "note", content: "应用提案失败：\(err.localizedDescription)"))
            syncActiveCardWorkbenchConversation(persist: true)
            statusBanner = "应用提案失败：\(err.localizedDescription)"
            return false
        }
    }

    func dismissCardWorkbenchAction(_ action: WorkbenchAction) {
        cardWorkbenchProposals.removeAll { $0.id == action.id }
        syncActiveCardWorkbenchConversation(persist: true)
    }

    // MARK: 调试 Agent

    func openDebugAgent() {
        debugAgentMessages = []
        debugAgentProposals = []
        isDebugAgentRunning = false
        showDebugAgent = true
    }

    private func debugAgentSystemPrompt() -> String {
        let diagLine = promptDiagnostics == nil ? "目前还没有最近一次提示词诊断，可先调用 read_diagnostics 查看情况。" : "已有最近一次提示词诊断，可用 read_diagnostics 读取。"
        return """
        你是 Atelier 的「调试 Agent」，负责定位提示词、世界书、预设、正则、变量与扩展相关问题。\(diagLine)
        工作方式：
        1) 先调用 read_diagnostics、read_card、read_worldbook、read_preset、read_regex、read_history、get_vars 收集证据；精修/润色/审稿人物卡前先 load_skill("card-polish")。
        2) 给出简洁的问题诊断（现象 → 证据 → 根因），不要猜测未读取到的数据。
        3) 需要修复时，用 propose_regex_rule / propose_preset_prompt / propose_card_patch / propose_lore_entry / propose_worldbook_entry 生成最小修复提案，由用户确认后应用；不要直接修改数据或声称已经修复。
        4) 用中文分点回答。
        """
    }

    @MainActor
    func sendDebugAgentMessage(_ rawText: String) async {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isDebugAgentRunning else { return }
        guard let config = backgroundModelConfig(maxTokens: max(700, backgroundPreferences.maxTokens), temperature: 0.2) else {
            debugAgentMessages.append(WorkbenchMessage(role: "note", content: "没有可用的模型通道或 API Key，无法启动调试 Agent。"))
            return
        }
        debugAgentMessages.append(WorkbenchMessage(role: "user", content: text))
        isDebugAgentRunning = true
        defer { isDebugAgentRunning = false }

        let history = debugAgentMessages.filter { $0.role == "user" || $0.role == "assistant" }
        do {
            let result = try await AgentLoop.run(
                config: config,
                systemPrompt: debugAgentSystemPrompt(),
                history: history,
                sessionKey: currentSession?.key,
                sink: .debug,
                store: self
            )
            debugAgentMessages.append(WorkbenchMessage(role: "assistant", content: result.finalText))
            if !result.trace.isEmpty {
                debugAgentMessages.append(WorkbenchMessage(role: "tool", content: "工具调用（\(result.toolCallCount) 次，\(result.usedProtocol)）：\n" + result.trace.joined(separator: "\n")))
            }
        } catch is CancellationError {
            debugAgentMessages.append(WorkbenchMessage(role: "note", content: "调试 Agent 已取消。"))
        } catch {
            debugAgentMessages.append(WorkbenchMessage(role: "note", content: "调试 Agent 运行失败：\(error.localizedDescription)"))
        }
    }

    @discardableResult
    func confirmDebugAgentAction(_ action: WorkbenchAction) -> Bool {
        switch applyWorkbenchAction(action) {
        case .success(let msg):
            debugAgentProposals.removeAll { $0.id == action.id }
            debugAgentMessages.append(WorkbenchMessage(role: "note", content: "已应用提案：\(msg)"))
            statusBanner = msg
            return true
        case .failure(let err):
            debugAgentMessages.append(WorkbenchMessage(role: "note", content: "应用提案失败：\(err.localizedDescription)"))
            statusBanner = "应用提案失败：\(err.localizedDescription)"
            return false
        }
    }

    func dismissDebugAgentAction(_ action: WorkbenchAction) {
        debugAgentProposals.removeAll { $0.id == action.id }
    }

    // MARK: 提案应用（用户确认后才执行）

    private func splitKeys(_ raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" || $0 == "\n" })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func rebuildLoreEntry(_ old: LoreEntry, title: String, content: String, keys: [String]) -> LoreEntry {
        LoreEntry(
            id: old.id, title: title, keys: keys, content: content, enabled: old.enabled,
            constant: old.constant, secondaryKeys: old.secondaryKeys, selectiveLogic: old.selectiveLogic,
            position: old.position, depth: old.depth, role: old.role, order: old.order,
            probability: old.probability, group: old.group, groupWeight: old.groupWeight,
            sticky: old.sticky, cooldown: old.cooldown, delay: old.delay,
            caseSensitive: old.caseSensitive, wholeWord: old.wholeWord,
            excludeRecursion: old.excludeRecursion, preventRecursion: old.preventRecursion,
            triggers: old.triggers, vectorized: old.vectorized
        )
    }

    func applyWorkbenchAction(_ action: WorkbenchAction) -> Result<String, WorkbenchApplyError> {
        let p = action.payload
        switch action.kind {
        case .cardPatch:
            let cid = p["characterId"] ?? ""
            guard let card = characters.first(where: { $0.id == cid }) else {
                return .failure(.message("未找到角色卡（可能已被删除）"))
            }
            let field = p["field"] ?? ""
            let op = p["op"] ?? "replace"
            let value = p["value"] ?? ""
            let updated = CardTools.applyPatch([CardPatchOp(op: op, field: field, value: value)], to: card)
            guard saveCharacterCard(updated) else { return .failure(.message("保存角色卡失败")) }
            return .success("已更新角色卡《\(card.name)》的\(cardFieldLabel(field))")

        case .loreEntry:
            let cid = p["characterId"] ?? ""
            guard let card = characters.first(where: { $0.id == cid }) else {
                return .failure(.message("未找到角色卡（可能已被删除）"))
            }
            let entryId = p["entryId"] ?? ""
            let title = p["title"] ?? ""
            let content = p["content"] ?? ""
            let keys = splitKeys(p["keys"] ?? "")
            var entries = card.loreEntries
            if entryId.isEmpty {
                let entry = LoreEntry(id: "lore-\(UUID().uuidString.lowercased())", title: title, keys: keys, content: content, constant: keys.isEmpty)
                entries.append(entry)
            } else if let idx = entries.firstIndex(where: { $0.id == entryId }) {
                entries[idx] = rebuildLoreEntry(entries[idx], title: title, content: content, keys: keys)
            } else {
                return .failure(.message("未找到世界书条目 \(entryId)"))
            }
            guard saveCharacterLoreEntries(characterId: cid, entries: entries) else {
                return .failure(.message("保存角色卡世界书失败"))
            }
            return .success("已保存角色卡世界书条目《\(title)》")

        case .worldBookEntry:
            let wbId = p["worldBookId"] ?? ""
            guard let wb = worldBooks.first(where: { $0.id == wbId }) else {
                return .failure(.message("未找到世界书（可能已被删除）"))
            }
            let entryId = p["entryId"] ?? ""
            let title = p["title"] ?? ""
            let content = p["content"] ?? ""
            let keys = splitKeys(p["keys"] ?? "")
            if !entryId.isEmpty && !wb.entries.contains(where: { $0.id == entryId }) {
                return .failure(.message("未找到世界书条目 \(entryId)"))
            }
            let ok = updateWorldBook(wbId) { book in
                if entryId.isEmpty {
                    book.entries.append(LoreEntry(id: "lore-\(UUID().uuidString.lowercased())", title: title, keys: keys, content: content, constant: keys.isEmpty))
                } else if let idx = book.entries.firstIndex(where: { $0.id == entryId }) {
                    book.entries[idx] = rebuildLoreEntry(book.entries[idx], title: title, content: content, keys: keys)
                }
            }
            guard ok else { return .failure(.message("保存世界书失败")) }
            return .success("已保存世界书《\(wb.name)》条目《\(title)》")

        case .presetPrompt:
            let presetId = p["presetId"] ?? ""
            let promptId = p["promptId"] ?? ""
            let newContent = p["content"] ?? ""
            guard let preset = presets.first(where: { $0.id == presetId }),
                  let idx = preset.prompts.firstIndex(where: { $0.id == promptId }) else {
                return .failure(.message("未找到预设或提示词块"))
            }
            let item = preset.prompts[idx]
            let ok = updatePreset(presetId) { pre in
                guard let i = pre.prompts.firstIndex(where: { $0.id == promptId }) else { return }
                let old = pre.prompts[i]
                pre.prompts[i] = PresetPromptItem(
                    id: old.id, identifier: old.identifier, name: old.name, role: old.role,
                    content: newContent, enabled: old.enabled, injectionPosition: old.injectionPosition,
                    injectionDepth: old.injectionDepth, marker: old.isMarker
                )
            }
            guard ok else { return .failure(.message("保存预设失败")) }
            return .success("已更新预设《\(preset.name)》的提示词块「\(item.name)」")

        case .regexRule:
            let ruleId = p["ruleId"] ?? ""
            let name = p["name"] ?? ""
            let pattern = p["pattern"] ?? ""
            let flags = p["flags"] ?? "g"
            let replacement = p["replacement"] ?? ""
            let scope = p["scope"] ?? "display"
            if (try? NSRegularExpression(pattern: pattern)) == nil {
                return .failure(.message("正则表达式语法无效，未应用"))
            }
            if ruleId.isEmpty {
                addTextRule(
                    name: name, pattern: pattern, flags: flags, replacement: replacement, scope: scope,
                    runOnPrompt: scope == "prompt" || scope == "both",
                    runOnDisplay: scope == "display" || scope == "both"
                )
                return .success("已新增正则规则「\(name)」")
            }
            guard textRules.contains(where: { $0.id == ruleId }) else {
                return .failure(.message("未找到正则规则 \(ruleId)"))
            }
            updateTextRule(ruleId) { r in
                r.name = name
                r.pattern = pattern
                r.flags = flags
                r.replacement = replacement
                r.scope = scope
                r.runOnPrompt = scope == "prompt" || scope == "both"
                r.runOnDisplay = scope == "display" || scope == "both"
            }
            return .success("已更新正则规则「\(name)」")
        }
    }
}