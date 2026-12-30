import Foundation

import Foundation

enum PromptEngine {
    struct Input {
        let card: CharacterCard?
        let preset: PresetInfo?
        let userName: String
        let userDescription: String
        let history: [ChatMessage]
        let contextLength: Int
        let extraInstruction: String
        let worldBooks: [WorldBookInfo]
        let sessionWorldBookIds: [String]
        let memorySummary: String
        let memoryBook: [MemoryFact]
        let ragDocuments: [RagDocument]
        let sessionMacroVariables: [String: String]
        let globalMacroVariables: [String: String]
        /// P1-07：会话级作者注覆盖（非空时优先于预设作者注）。
        var sessionAuthorNote: String = ""
        let extensions: [ExtensionInfo]
        let textRules: [TextRule]
        let model: String
        let contextBudgetRatio: Double
        let ragTopK: Int
        let vectorEnabled: Bool
        let sessionMessages: [ChatMessage]
        /// 世界书扫描最近 N 条消息。
        var loreScanDepth: Int = 12
        /// 世界书 Token 预算占上下文上限的比例。
        var loreBudgetRatio: Double = 0.25
        /// 单轮最多注入的世界书条目数。
        var loreMaxEntries: Int = 24
        /// P1-04：酒馆全局递归扫描开关（默认关）
        var loreRecursive: Bool = false
        /// normal / continue / impersonate / swipe / regenerate / quiet
        var generationType: String = "normal"
        /// 已结算的 MVU 变量快照（由 MvuEngine.buildContextPrompt 生成）
        var mvuSnapshot: String = ""
        /// 已结算的 MVU 原始变量树（用于 EJS 世界书条件、getvar 与变量宏展开）
        var mvuStatData: [String: Any] = [:]
        /// 真实 Embedding API 的查询向量（仅当索引与配置模型一致时提供）
        var queryEmbedding: [Double]? = nil
        /// 世界书条目 / RAG 文档的预计算向量（key 为条目或文档 id）
        var worldEmbeddings: [String: [Double]] = [:]
        var ragEmbeddings: [String: [Double]] = [:]
        /// 扩展注入的提示词段落（Guide 队列、权威检定结果等），按优先级分配预算并按 position 注入 system / depth。
        var injections: [PromptInjection] = []
        /// 本局已按需加载的前台 Skill 合并正文（自定义 foreground + 世界书 [skill] 条目）
        var writingSkillBlock: String = ""
        /// `<available_skills>` 前台 Skill 目录（只列名称/简介/参考文件，不含正文）
        var writingSkillCatalog: String = ""
        /// B3：完整可见历史（不做 Token 预算裁剪，STcontext「完整可见历史」等价开关）
        var fullVisibleHistory: Bool = false
        /// B2：生效中的 ST automationId 集合
        var activeAutomationIds: Set<String> = []
    }

    static func assemble(_ input: Input) -> PromptBuilder.Result {
        let card = input.card
        let preset = input.preset
        let model = input.model
        let cardName = card?.name ?? "角色"
        let totalBudget = max(2048, input.contextLength)
        let budgetRatio = min(0.85, max(0.15, input.contextBudgetRatio))
        let historyBudget = max(512, Int(Double(totalBudget) * budgetRatio))
        let loreBudget = max(200, min(6000, Int(Double(totalBudget) * min(0.6, max(0.05, input.loreBudgetRatio)))))

        let cleanHistory = input.history.filter { !$0.excludeFromContext && ($0.role == "user" || $0.role == "assistant") }
        // B3：ST 预设内嵌正则脚本（runOnPrompt）与全局规则合并，按 id 去重后完整参与提示词渲染
        var effectiveRules = input.textRules
        for r in (preset?.regexScripts ?? []) where r.enabled {
            if !effectiveRules.contains(where: { $0.id == r.id }) { effectiveRules.append(r) }
        }
        let latest = cleanHistory.last
        let lastUser = cleanHistory.last(where: { $0.role == "user" })?.content ?? ""
        let lastChar = cleanHistory.last(where: { $0.role == "assistant" })?.content ?? ""
        var ctx = MacroContext(
            charName: cardName,
            userName: input.userName.isEmpty ? "玩家" : input.userName,
            description: card?.description ?? "",
            personality: card?.personality ?? "",
            scenario: card?.scenario ?? "",
            persona: input.userDescription,
            systemPrompt: card?.systemPrompt ?? "",
            postHistory: card?.postHistoryInstructions ?? "",
            examples: card?.exampleDialogues ?? "",
            charVersion: card?.characterVersion ?? "",
            creatorNotes: card?.creatorNotes ?? "",
            lastMessage: latest?.content ?? "",
            lastUserMessage: lastUser,
            lastCharMessage: lastChar,
            variables: input.globalMacroVariables
                .merging(input.sessionMacroVariables) { _, new in new }
                .merging(MvuEngine.flattenStatVariables(input.mvuStatData)) { _, new in new },
            firstMessage: card?.firstMessage ?? "",
            lastMessageId: max(0, input.history.count - 1),
            messageCount: input.history.filter { !$0.excludeFromContext }.count,
            userPersona: input.userDescription,
            idleDurationSeconds: 0,
            isGroup: false
        )
        func expand(_ text: String) -> String {
            guard !text.isEmpty else { return text }
            var body = PromptTemplateEngine.renderWithFallback(text, statData: input.mvuStatData, variables: ctx.variables, charName: cardName, userName: input.userName.isEmpty ? "玩家" : input.userName)
            body = CardTemplateEngine.replaceMessageVariableMacros(body, statData: input.mvuStatData)
            body = MacroEngine.applyVariableDirectives(body, context: &ctx)
            body = MacroEngine.resolve(body, context: &ctx)
            return body
        }

        var sections: [PromptSectionDiag] = []
        func addSection(_ id: String, _ name: String, _ text: String, included: Bool = true, detail: String = "") {
            sections.append(PromptSectionDiag(id: id, name: name, chars: text.count, tokens: TokenEstimator.estimate(text, model: model), included: included && !text.isEmpty, detail: detail))
        }

        // 1) 基础系统提示词：角色卡 system_prompt 覆盖；其次酒馆式 main 提示词块；再次预设系统提示词；最后内置默认。
        let enabledPrompts = (preset?.prompts ?? []).filter { $0.enabled }
        let hasCustomPromptFlow = !enabledPrompts.isEmpty
        let mainPromptItem = enabledPrompts.first(where: { !$0.isMarker && ["main", "systemprompt"].contains($0.identifier.lowercased()) })
        let jailbreakPromptItem = enabledPrompts.first(where: { !$0.isMarker && ["jailbreak", "post_history_instructions", "posthistoryinstructions"].contains($0.identifier.lowercased()) })
        let mainPromptRaw = mainPromptItem?.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let presetBase = (preset?.systemPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cardBase = (card?.systemPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidCardOverride = mainPromptItem?.forbidOverwrite == true
        let baseRaw = (!forbidCardOverride && !cardBase.isEmpty) ? cardBase : (!mainPromptRaw.isEmpty ? mainPromptRaw : (!presetBase.isEmpty ? presetBase : PromptBuilder.defaultSystemPrompt))
        let basePrompt = expand(baseRaw)
        addSection("base", (forbidCardOverride || cardBase.isEmpty) ? "系统提示词（预设/默认）" : "系统提示词（角色卡覆盖）", basePrompt, detail: forbidCardOverride ? "预设块禁止覆盖" : "")

        // 2) 预设提示词块（旧式无 prompt 顺序的预设沿用原逻辑：全部非 marker 条目顺序加入系统提示词）
        var legacyPresetParts: [(name: String, text: String)] = []
        for item in enabledPrompts where !item.isMarker && !item.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if ["jailbreak", "post_history_instructions", "posthistoryinstructions"].contains(item.identifier.lowercased()) { continue }
            legacyPresetParts.append(("预设条目 · \(item.name)", expand(item.content)))
        }

        // 3) 世界书匹配（角色卡 + 预设 + 会话绑定世界书 + 扩展）
        var linked: [LoreEntry] = []
        if !input.sessionWorldBookIds.isEmpty {
            linked = input.worldBooks.filter { input.sessionWorldBookIds.contains($0.id) }.flatMap { $0.entries }
        }
        let extensionWorld = input.extensions.filter { $0.enabled }.flatMap { $0.worldEntries }
        // [mvu_code]（程序变量规则，0 Token）与 [mvu_update]（只给后台变量结算）永不进入前台正文提示词。
        let rawPool = ((card?.loreEntries ?? []) + (preset?.worldEntries ?? []) + linked + extensionWorld)
            .filter { !MvuEntryRouter.isForegroundExcluded($0.title) }
        let dynamicLoreIDs = Set(rawPool.filter { $0.content.contains("<%") }.map { $0.id })
        // 先按当前状态变量渲染世界书里的 EJS 条件分支，再交给世界书引擎做预算/深度注入，
        // 避免未渲染的 multi-branch 模板撑爆 Token 预算或被整条丢弃。
        let pool: [LoreEntry] = rawPool.map { entry in
            guard entry.content.contains("<%") else { return entry }
            var rendered = entry
            rendered.content = PromptTemplateEngine.renderWithFallback(entry.content, statData: input.mvuStatData, variables: ctx.variables, charName: cardName, userName: input.userName.isEmpty ? "玩家" : input.userName)
            return rendered
        }
        func lowerContent(_ e: LoreEntry) -> String { e.content.lowercased() }
        let protocolFormatIDs = Set(pool.filter { e in
            let c = lowerContent(e)
            return c.contains("<updatevariable") || c.contains("<jsonpatch") || c.contains("<status_current_variables") || c.contains("format_message_variable::")
        }.map { $0.id })
        let protocolRuleIDs = Set(pool.filter { e in
            if protocolFormatIDs.contains(e.id) { return false }
            let c = e.content
            let t = e.title.lowercased()
            return c.contains("<变量更新规则>") || c.contains("变量更新规则") || t.contains("变量更新规则") || t.contains("变量处理指令") || t.contains("mvu")
        }.map { $0.id })
        let hasMvuLore = !input.mvuStatData.isEmpty || !protocolFormatIDs.isEmpty || !protocolRuleIDs.isEmpty
        // MVU 卡的状态协议与阶段分支配件往往依赖大段规则；在不挤占历史预算的前提下放宽世界书预算，
        // 否则 25% 预算会先被低优先级风味常驻占满，导致模型收不到变量输出指令。
        let mvuLoreBudget = min(12000, max(0, totalBudget - historyBudget - 600))
        let effectiveLoreBudget = hasMvuLore ? max(loreBudget, mvuLoreBudget) : loreBudget
        let scanDepth = max(1, input.loreScanDepth)
        let scanMessages = Array(cleanHistory.suffix(scanDepth))
        let regexIdentity = RegexIdentity(charName: cardName, userName: input.userName)
        let scanText = scanMessages.map { msg -> String in
            let base = MessageTextSanitizer.displayText(msg.content)
            return applyPromptRules(base, rules: effectiveRules, role: msg.role, depth: 0, identity: regexIdentity)
        }.joined(separator: "\n")
        let world = WorldEngine.resolve(
            entries: pool, scanText: scanText, vectorQuery: scanText, vectorEnabled: input.vectorEnabled,
            tokenBudget: effectiveLoreBudget, maxEntries: max(1, input.loreMaxEntries),
            messageCount: cleanHistory.count, generationType: input.generationType,
            queryEmbedding: input.queryEmbedding, entryEmbeddings: input.worldEmbeddings,
            protocolFormatIDs: protocolFormatIDs, protocolRuleIDs: protocolRuleIDs, dynamicIDs: dynamicLoreIDs,
            automationIds: input.activeAutomationIds,
            groupScoringSeed: scanText,
            model: model,
            historyTexts: cleanHistory.map { MessageTextSanitizer.displayText($0.content) },
            scanDepth: scanDepth,
            recursive: input.loreRecursive)
        let matchedTitles = world.selected.map { $0.title }

        func loreText(_ entries: [LoreEntry]) -> String {
            entries.map { e -> String in
                let expanded = expand(e.content)
                let ruled = RegexTextEngine.applyWorldbook(expanded, rules: effectiveRules, depth: max(0, e.depth), charName: cardName, userName: input.userName)
                return "【\(e.title)】\(ruled)"
            }.joined(separator: "\n")
        }
        func sortLore(_ entries: [LoreEntry]) -> [LoreEntry] {
            entries.sorted { a, b in
                if a.constant != b.constant { return a.constant && !b.constant }
                if a.order != b.order { return a.order > b.order }
                return a.title < b.title
            }
        }
        func normPos(_ e: LoreEntry) -> Int { (0...7).contains(e.position) ? e.position : 0 }
        // 酒馆 position：0 角色前 / 1 角色后 / 2 作者注顶 / 3 作者注底 / 4 深度注入 / 5 示例顶 / 6 示例底 / 7 outlet
        let loreBeforeChar = loreText(sortLore(world.selected.filter { normPos($0) == 0 }))
        let loreAfterChar = loreText(sortLore(world.selected.filter { normPos($0) == 1 }))
        let loreANTop = loreText(sortLore(world.selected.filter { normPos($0) == 2 }))
        let loreANBottom = loreText(sortLore(world.selected.filter { normPos($0) == 3 }))
        let loreExampleTop = loreText(sortLore(world.selected.filter { normPos($0) == 5 }))
        let loreExampleBottom = loreText(sortLore(world.selected.filter { normPos($0) == 6 }))
        let loreBefore = loreText(sortLore(world.selected.filter { ![4, 5, 6].contains(normPos($0)) }))

        // 4) 角色设定
        let descExpanded = expand(card?.description.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        let personalityExpanded = expand(card?.personality.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        let scenarioExpanded = expand(card?.scenario.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        var cardLines: [String] = []
        if let card {
            if !card.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { cardLines.append("角色描述：\(descExpanded)") }
            if !card.personality.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { cardLines.append("性格：\(personalityExpanded)") }
            if !card.scenario.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { cardLines.append("背景场景：\(scenarioExpanded)") }
        }
        let cardBlock = cardLines.isEmpty ? "" : "[角色设定]\n" + cardLines.joined(separator: "\n")
        addSection("card", "角色设定", cardBlock)

        // 5) 示例对话
        let exampleRaw = card?.exampleDialogues.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let exampleExpanded = exampleRaw.isEmpty ? "" : expand(exampleRaw)
        let exampleBlock = [loreExampleTop, exampleExpanded, loreExampleBottom].filter { !$0.isEmpty }.joined(separator: "\n")
        addSection("examples", "示例对话", exampleBlock)

        // 6) 玩家人格
        let personaBlock: String
        if !input.userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var p = "[玩家]\n姓名：\(input.userName)\n请称呼玩家为“\(input.userName)”。"
            if !input.userDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                p += "\n玩家设定：\(expand(input.userDescription))"
            }
            personaBlock = p
        } else { personaBlock = "" }
        addSection("persona", "玩家人格", personaBlock)

        // 7) 记忆总结 / 记忆簿 / RAG 文档 / 历史召回 / 向量世界书
        let memoryBlock: String
        do {
            var lines: [String] = []
            if !input.memorySummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("【剧情记忆总结】\n\(expand(input.memorySummary))")
            }
            let facts = MemoryEngine.recallFacts(input.memoryBook, query: scanText, limit: 8)
            if !facts.isEmpty {
                lines.append("【事实记忆簿】\n" + facts.map { "- \($0.content)" }.joined(separator: "\n"))
            }
            memoryBlock = lines.joined(separator: "\n\n")
        }
        addSection("memory", "记忆（总结+事实簿）", memoryBlock)

        let ragDocs = MemoryEngine.recallDocuments(
            input.ragDocuments, query: scanText, topK: min(4, input.ragTopK), vectorEnabled: input.vectorEnabled,
            queryEmbedding: input.queryEmbedding, docEmbeddings: input.ragEmbeddings
        )
        let ragBlock = ragDocs.isEmpty ? "" : "[知识库资料]\n" + ragDocs.map { "【\($0.title)】\(expand($0.content))" }.joined(separator: "\n")
        addSection("rag", "RAG 文档召回", ragBlock, detail: ragDocs.map { $0.title }.joined(separator: "、"))

        // 8) 作者注 / 扩展提示词 / 本轮指令
        // P1-07：会话级作者注优先于预设；作者注默认按 ST @D 语义注入到历史深度 4（system 角色），而非顶部系统提示。
        let sessionAuthorRaw = input.sessionAuthorNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let authorRaw = sessionAuthorRaw.isEmpty ? (preset?.authorNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : sessionAuthorRaw
        let authorRole: String = {
            let r = (preset?.authorNoteRole ?? "system").lowercased()
            return (r == "user" || r == "assistant") ? r : "system"
        }()
        let authorDepth = max(0, preset?.authorNoteDepth ?? 4)
        let authorText = authorRaw.isEmpty ? "" : expand(authorRaw)
        let authorBlock = authorText.isEmpty ? "" : "[作者注]\n" + authorText
        addSection("author", "作者注", authorBlock, detail: authorText.isEmpty ? "" : "深度 \(authorDepth) · \(authorRole)")

        // P2-10：扩展提示词与注入段共享同一 token 预算（totalBudget 的 3%，120..2000），按顺序先到先得。
        var extBudget = max(120, min(2000, totalBudget / 100 * 3))
        var extParts: [String] = []
        for ext in input.extensions where ext.enabled && !ext.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let body = expand(ext.prompt).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            let block = "【扩展：\(ext.name)】\n" + body
            let cost = TokenEstimator.estimate(block, model: model)
            if cost > extBudget {
                addSection("ext-\(ext.id)", "扩展 · \(ext.name)", block, included: false, detail: "超出扩展提示词预算")
                continue
            }
            extBudget -= cost
            extParts.append(block)
        }
        let extText = extParts.joined(separator: "\n\n")
        addSection("extensions", "扩展提示词", extText)

        let extra = expand(input.extraInstruction.trimmingCharacters(in: .whitespacesAndNewlines))
        let extraBlock = extra.isEmpty ? "" : "[本轮指令]\n" + extra
        addSection("extra", "本轮指令", extraBlock)
        // 续写 / 扮演我：把指令作为最后一条 user 轮次发送，保证请求以 user 结尾，
        // 避免部分上游（DeepSeek 代理等）拒绝以 assistant 结尾的请求或把请求误判为续写角色台词。
        let directiveAsFinalUserTurn = ["continue", "impersonate"].contains(input.generationType.lowercased()) && !extra.isEmpty
        let extraSystemBlock = directiveAsFinalUserTurn ? "" : extraBlock

        let mvuBlock = input.mvuSnapshot.trimmingCharacters(in: .whitespacesAndNewlines)
        addSection("mvu", "当前状态变量", mvuBlock)
        let writingSkillCatalogText = input.writingSkillCatalog.trimmingCharacters(in: .whitespacesAndNewlines)
        addSection("skill-catalog", "可用写作 Skill 目录", writingSkillCatalogText)
        let writingSkillText = input.writingSkillBlock.trimmingCharacters(in: .whitespacesAndNewlines)
        addSection("writing-skills", "已加载的写作 Skill", writingSkillText)

        // 8.5) 扩展注入段落：按优先级排序分配 token 预算，position=system 进入系统提示词，position=depth 进入聊天历史深度注入
        var injectionBudget = max(120, min(2000, totalBudget / 100 * 3))
        var injectionSystemParts: [String] = []
        var injectionDepthBlocks: [InjectionBlock] = []
        for inj in input.injections.sorted(by: { $0.priority > $1.priority }).prefix(24) {
            let body = expand(inj.content).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            let maxChars = max(60, min(inj.maxTokens, 1200) * 2)
            let wasTruncated = body.count > maxChars
            let capped = wasTruncated ? String(body.prefix(maxChars)) + "…" : body
            // P2-10：截断不再静默发生，在诊断分段中明确标注原字数/上限/已截断。
            let truncNote = wasTruncated ? " · 已按 maxTokens 截断（原 \(body.count) 字 → \(maxChars) 字）" : ""
            let secText = "[\(inj.title)]\n" + capped
            let cost = TokenEstimator.estimate(secText, model: model)
            if cost > injectionBudget {
                addSection("injection-\(inj.id)", "注入 · \(inj.title)", secText, included: false, detail: "超出注入预算（需 \(cost) / 余 \(injectionBudget) token）\(truncNote)")
                continue
            }
            injectionBudget -= cost
            if inj.position == "depth" {
                let role = inj.role.lowercased()
                let normalizedRole: String = (role == "user" || role == "assistant") ? role : "system"
                injectionDepthBlocks.append(InjectionBlock(content: secText, depth: max(0, inj.depth), role: normalizedRole, name: "注入 · \(inj.title)", regexPlacement: 5))
                addSection("injection-\(inj.id)", "注入 · \(inj.title)", secText, detail: "depth \(max(0, inj.depth)) · \(normalizedRole) · 优先级 \(inj.priority)\(truncNote)")
            } else {
                injectionSystemParts.append(secText)
                addSection("injection-\(inj.id)", "注入 · \(inj.title)", secText, detail: "system · 优先级 \(inj.priority)\(truncNote)")
            }
        }

        // 9) 历史窗口与长程召回：先按预算估算固定内容，再挑近聊，最后从被舍弃的旧消息里召回相关片段
        var presetTokenSource = legacyPresetParts.map { $0.text }.joined(separator: "\n")
        if hasCustomPromptFlow {
            presetTokenSource = enabledPrompts.filter { !$0.isMarker }.map { expand($0.content) }.joined(separator: "\n")
        }
        let systemPreTokens = sections.reduce(0) { $0 + $1.tokens } + TokenEstimator.estimate(presetTokenSource + "\n" + loreBefore + "\n" + cardBlock, model: model)
        let availableHistoryTokens = max(256, historyBudget - systemPreTokens)

        var keptReversed: [ChatMessage] = []
        var used = 0
        var droppedMessages: [ChatMessage] = []
        let identityChar = cardName
        let identityUser = input.userName
        for (offset, msg) in cleanHistory.reversed().enumerated() {
            let base = MacroEngine.resolveIdentity(MessageTextSanitizer.displayText(msg.content), charName: identityChar, userName: identityUser)
            let content = applyPromptRules(base, rules: effectiveRules, role: msg.role, depth: offset, identity: regexIdentity)
            guard !content.isEmpty else { continue }
            let display = msg.speakerName.isEmpty ? content : "【\(msg.speakerName)】\(content)"
            let cost = TokenEstimator.estimate(display, model: model) + 4
            if !input.fullVisibleHistory && !keptReversed.isEmpty && used + cost > availableHistoryTokens {
                droppedMessages.append(msg)
                continue
            }
            keptReversed.append(msg)
            used += cost
        }
        let keptMessages = Array(keptReversed.reversed())
        let recalledSnippets = MemoryEngine.recallHistory(droppedMessages, query: scanText, topK: 3)
        let recallBlock = recalledSnippets.isEmpty ? "" : "[更早对话的相关片段]\n" + recalledSnippets.map { "- \(expand($0))" }.joined(separator: "\n")
        addSection("history-recall", "历史原文召回", recallBlock)

        // 10) 组装 system 与聊天轮次
        var systemParts: [String] = []
        var preHistoryTurns: [ChatTurnMessage] = []
        var postHistoryTurns: [ChatTurnMessage] = []
        var depthBlocks: [InjectionBlock] = world.atDepth
        // P1-07：作者注统一作为深度注入块（默认深度 4 / system，可由预设配置），不再落到顶部系统提示。
        if !authorBlock.isEmpty {
            depthBlocks.append(InjectionBlock(content: authorBlock, depth: authorDepth, role: authorRole, name: "作者注", regexPlacement: 5))
        }

        if !hasCustomPromptFlow {
            // 旧式预设：保持既有顺序与文案，保证旧分片/旧测试完全兼容
            systemParts = [basePrompt]
            systemParts.append(contentsOf: legacyPresetParts.map { $0.text })
            if !loreBefore.isEmpty { systemParts.append("[世界书设定]\n" + loreBefore) }
            if !cardBlock.isEmpty { systemParts.append(cardBlock) }
            if !exampleBlock.isEmpty { systemParts.append("[示例对话]\n" + exampleBlock) }
            if !personaBlock.isEmpty { systemParts.append(personaBlock) }
            if !memoryBlock.isEmpty { systemParts.append(memoryBlock) }
            if !ragBlock.isEmpty { systemParts.append(ragBlock) }
            if !recallBlock.isEmpty { systemParts.append(recallBlock) }
            if !extText.isEmpty { systemParts.append(extText) }
            if !extraSystemBlock.isEmpty { systemParts.append(extraSystemBlock) }
            if !mvuBlock.isEmpty { systemParts.append(mvuBlock) }
            if !writingSkillText.isEmpty { systemParts.append(writingSkillText) }
            systemParts.append(contentsOf: injectionSystemParts)
            for (idx, p) in legacyPresetParts.enumerated() {
                sections.append(PromptSectionDiag(id: "preset-\(idx)", name: p.name, chars: p.text.count, tokens: TokenEstimator.estimate(p.text, model: model), included: true, detail: ""))
            }
        } else {
            // 酒馆 / dsh-tavern 风格：按预设提示词块顺序组装，并按 chatHistory 标记切分前后历史。
            var historySeen = false
            var baseInserted = false
            var sawWorldBefore = false
            var sawWorldAfter = false
            var sawCard = false
            var sawExamples = false
            var sawPersona = false

            func pushText(_ text: String) {
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { systemParts.append(t) }
            }
            func pushContent(_ text: String, role: String, name: String) {
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return }
                let r = role.lowercased()
                if r == "user" || r == "assistant" {
                    let turn = ChatTurnMessage(role: r, content: t)
                    if historySeen { postHistoryTurns.append(turn) } else { preHistoryTurns.append(turn) }
                } else if historySeen {
                    postHistoryTurns.append(ChatTurnMessage(role: "system", content: t))
                } else {
                    pushText(t)
                }
                sections.append(PromptSectionDiag(id: "prompt-\(name)-\(sections.count)", name: "提示词块 · \(name)", chars: t.count, tokens: TokenEstimator.estimate(t, model: model), included: true, detail: historySeen ? "历史后" : "历史前"))
            }

            for item in (preset?.prompts ?? []) where item.enabled {
                let ident = item.identifier.lowercased()
                if item.isMarker {
                    switch ident {
                    case "chathistory", "chat_history":
                        historySeen = true
                    case "main", "systemprompt", "system_prompt":
                        if !baseInserted { pushText(basePrompt); baseInserted = true }
                    case "worldinfobefore", "world_info_before":
                        sawWorldBefore = true
                        // P1-06：before 标记同时承载 position 0（角色前）与 2（作者注顶）。
                        pushText([loreBeforeChar, loreANTop].filter { !$0.isEmpty }.joined(separator: "\n"))
                    case "worldinfoafter", "world_info_after":
                        sawWorldAfter = true
                        // P1-06：after 标记只承载 position 1（角色后）与 3（作者注底）；示例前后词条归 dialogueExamples。
                        pushText([loreAfterChar, loreANBottom].filter { !$0.isEmpty }.joined(separator: "\n"))
                    case "worldinfodepth", "world_info_depth":
                        break
                    case "chardescription", "char_description":
                        sawCard = true; pushText(descExpanded)
                    case "charpersonality", "char_personality":
                        sawCard = true; pushText(personalityExpanded)
                    case "scenario":
                        sawCard = true; pushText(scenarioExpanded)
                    case "personadescription", "persona_description":
                        sawPersona = true; pushText(personaBlock)
                    case "dialogueexamples", "dialogue_examples":
                        sawExamples = true
                        // P1-06：示例前后（position 5/6）与示例对话一起放在 dialogueExamples 标记处。
                        pushText([loreExampleTop, exampleExpanded.isEmpty ? "" : "[示例对话]\n" + exampleExpanded, loreExampleBottom].filter { !$0.isEmpty }.joined(separator: "\n"))
                    case "authornote", "author_note", "authornotetop", "author_note_top", "authornotebottom", "author_note_bottom":
                        // P1-07：作者注已统一加入 depthBlocks（按预设深度/角色），标记处不重复写入。
                        break
                    case "jailbreak":
                        break
                    default:
                        break
                    }
                    continue
                }
                if ["jailbreak", "post_history_instructions", "posthistoryinstructions"].contains(ident) { continue }
                let expanded = expand(item.content).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !expanded.isEmpty else { continue }
                if ["main", "systemprompt", "system_prompt"].contains(ident) {
                    if !baseInserted { pushText(basePrompt); baseInserted = true }
                    continue
                }
                if item.injectionPosition == 1 {
                    let role = item.role.lowercased() == "user" || item.role.lowercased() == "assistant" ? item.role.lowercased() : "system"
                    depthBlocks.append(InjectionBlock(content: expanded, depth: max(0, item.injectionDepth), role: role, name: item.name.isEmpty ? "预设块" : item.name, regexPlacement: 5))
                    sections.append(PromptSectionDiag(id: "prompt-\(item.id)", name: "提示词块 · \(item.name)", chars: expanded.count, tokens: TokenEstimator.estimate(expanded, model: model), included: true, detail: "深度 \(item.injectionDepth) · \(role)"))
                    continue
                }
                pushContent(expanded, role: item.role, name: item.name.isEmpty ? "未命名" : item.name)
            }
            if !baseInserted { systemParts.insert(basePrompt, at: 0) }

            // 未被提示词块标记覆盖的内置内容仍然补齐，避免自定义预设意外丢失角色卡/世界书/记忆。
            if !sawWorldBefore && !sawWorldAfter && !loreBefore.isEmpty { pushText("[世界书设定]\n" + loreBefore) }
            else {
                // 预设只含 worldInfoBefore 或 worldInfoAfter 其中一侧标记时，补齐另一侧与作者注/示例位置词条。
                if !sawWorldBefore && !loreBeforeChar.isEmpty { pushText(loreBeforeChar) }
                if !sawWorldBefore && !loreANTop.isEmpty { pushText(loreANTop) }
                if !sawWorldAfter && !loreAfterChar.isEmpty { pushText(loreAfterChar) }
                if !sawWorldAfter && !loreANBottom.isEmpty { pushText(loreANBottom) }
            }
            if !sawCard && !cardBlock.isEmpty { pushText(cardBlock) }
            if !sawExamples {
                // P1-06：即使示例正文为空，position 5/6 词条也要随示例标记一起补齐；未设标记时同样兜底。
                let fallbackExamples = [loreExampleTop, exampleExpanded.isEmpty ? "" : "[示例对话]\n" + exampleExpanded, loreExampleBottom].filter { !$0.isEmpty }.joined(separator: "\n")
                pushText(fallbackExamples)
            }
            if !sawPersona && !personaBlock.isEmpty { pushText(personaBlock) }
            if !memoryBlock.isEmpty { pushText(memoryBlock) }
            if !ragBlock.isEmpty { pushText(ragBlock) }
            if !recallBlock.isEmpty { pushText(recallBlock) }
            if !extText.isEmpty { pushText(extText) }
            if !extraSystemBlock.isEmpty { pushText(extraSystemBlock) }
            if !mvuBlock.isEmpty { pushText(mvuBlock) }
            if !writingSkillText.isEmpty { pushText(writingSkillText) }
            for p in injectionSystemParts { pushText(p) }
        }

        addSection("lore", "世界书设定", loreBefore, detail: matchedTitles.isEmpty ? "无命中" : "命中 \(matchedTitles.count) 条：\(matchedTitles.joined(separator: "、"))")
        let system = systemParts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")

        // 聊天轮次
        var chatTurns: [ChatTurnMessage] = []
        chatTurns.append(contentsOf: preHistoryTurns)
        for (idx, msg) in keptMessages.enumerated() {
            let base = MacroEngine.resolveIdentity(MessageTextSanitizer.displayText(msg.content), charName: identityChar, userName: identityUser)
            let content = applyPromptRules(base, rules: effectiveRules, role: msg.role, depth: keptMessages.count - 1 - idx, identity: regexIdentity)
            guard !content.isEmpty else { continue }
            let display = msg.speakerName.isEmpty ? content : "【\(msg.speakerName)】\(content)"
            var turnImages: [String] = []
            if msg.role.lowercased() == "user" {
                turnImages = msg.imageURLs.compactMap { url -> String? in
                    if url.isFileURL {
                        guard let data = try? Data(contentsOf: url), data.count <= 12 * 1024 * 1024 else { return nil }
                        let ext = url.pathExtension.lowercased()
                        let mime = ext == "jpg" || ext == "jpeg" ? "image/jpeg" : (ext == "webp" ? "image/webp" : (ext == "gif" ? "image/gif" : "image/png"))
                        return "data:\(mime);base64,\(data.base64EncodedString())"
                    }
                    return url.absoluteString.isEmpty ? nil : url.absoluteString
                }
            }
            chatTurns.append(ChatTurnMessage(role: msg.role.lowercased(), content: display, images: turnImages))
        }
        chatTurns.append(contentsOf: postHistoryTurns)

        // 深度注入：世界书 position=4、预设 injection_position=1、角色卡 depth prompt、postHistoryInstructions
        var injections: [InjectionBlock] = depthBlocks + injectionDepthBlocks
        let cardDepth = card?.depthPrompt.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cardDepth.isEmpty {
            injections.append(InjectionBlock(content: expand(cardDepth), depth: max(0, card?.depthPromptDepth ?? 4), role: WorldEngine.roleName(card?.depthPromptRole ?? 0), name: "角色卡深度提示", regexPlacement: 5))
        }
        let cardPostHistory = card?.postHistoryInstructions.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let presetJailbreakRaw = jailbreakPromptItem?.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let jailbreakForbid = jailbreakPromptItem?.forbidOverwrite == true
        let postHistoryText: String
        let postHistoryName: String
        if !cardPostHistory.isEmpty && !jailbreakForbid {
            postHistoryText = expand(cardPostHistory)
            postHistoryName = "角色卡后置指令"
        } else if !presetJailbreakRaw.isEmpty {
            postHistoryText = expand(presetJailbreakRaw)
            postHistoryName = jailbreakForbid ? "预设后置指令（禁止覆盖）" : "预设后置指令"
        } else if !cardPostHistory.isEmpty {
            postHistoryText = expand(cardPostHistory)
            postHistoryName = "角色卡后置指令"
        } else {
            postHistoryText = ""
            postHistoryName = ""
        }
        if !postHistoryText.isEmpty {
            injections.append(InjectionBlock(content: postHistoryText, depth: 0, role: "system", name: postHistoryName))
        }
        // P1-07：所有深度注入按下标从后往前插，位置只按原始历史长度计算，互不漂移。
        struct PendingInjection { let text: String; let role: String; let target: Int; let order: Int; let block: InjectionBlock }
        let baseTurnCount = chatTurns.count
        var pendingInjections: [PendingInjection] = []
        for (order, block) in injections.enumerated() {
            let text = applyPromptRules(expand(block.content), rules: effectiveRules, role: block.role, depth: block.depth, identity: regexIdentity, placementOverride: block.regexPlacement)
            guard !text.isEmpty else { continue }
            let target = max(0, min(baseTurnCount, baseTurnCount - max(0, block.depth)))
            pendingInjections.append(PendingInjection(text: text, role: block.role, target: target, order: order, block: block))
        }
        pendingInjections.sort { a, b in
            if a.target != b.target { return a.target > b.target }
            return a.order > b.order
        }
        for item in pendingInjections {
            chatTurns.insert(ChatTurnMessage(role: item.role, content: item.text), at: max(0, min(chatTurns.count, item.target)))
            sections.append(PromptSectionDiag(id: "inject-\(item.block.name)-\(sections.count)", name: item.block.name, chars: item.text.count, tokens: TokenEstimator.estimate(item.text, model: model), included: true, detail: "深度 \(item.block.depth) · \(item.block.role)"))
        }

        if directiveAsFinalUserTurn {
            chatTurns.append(ChatTurnMessage(role: "user", content: extra))
            sections.append(PromptSectionDiag(id: "extra-final-user", name: "本轮指令（末尾 user 轮次）", chars: extra.count, tokens: TokenEstimator.estimate(extra, model: model), included: true, detail: "续写/扮演我"))
        }

        var rawTurns: [ChatTurnMessage] = [ChatTurnMessage(role: "system", content: system)]
        rawTurns.append(contentsOf: chatTurns)
        var turns = PromptPostProcessor.apply(rawTurns, mode: preset?.postProcessing ?? "", charName: cardName, userName: input.userName)
        if !world.outlets.isEmpty {
            // P3-01：展开 {{outlet::名称}}（支持 {{outlet::名称}} 与大小写不敏感匹配）。
            let outletToken = try? NSRegularExpression(pattern: "\\{\\{\\s*outlet::([^}]+?)\\s*\\}\\}", options: [.caseInsensitive])
            if let outletToken {
                turns = turns.map { turn in
                    guard turn.content.contains("{{"), let ns = turn.content as NSString? else { return turn }
                    let matches = outletToken.matches(in: turn.content, options: [], range: NSRange(location: 0, length: ns.length))
                    guard !matches.isEmpty else { return turn }
                    var out = turn.content
                    for m in matches.reversed() {
                        let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                        let value = world.outlets[name] ?? world.outlets.first(where: { $0.key.lowercased() == name.lowercased() })?.value ?? ""
                        if let r = out.range(of: ns.substring(with: m.range), options: .backwards) { out.replaceSubrange(r, with: value) }
                    }
                    var t = turn; t.content = out; return t
                }
            }
        }

        let droppedCount = max(0, cleanHistory.count - keptMessages.count)
        let totalTokens = TokenEstimator.estimate(turns, model: model)
        let diagnostics = PromptDiagnostics(
            generatedAt: isoNowString(),
            model: input.model,
            estimatedTokens: totalTokens,
            maxContextTokens: totalBudget,
            sections: sections,
            matchedLore: matchedTitles,
            skippedLore: world.skipped,
            recalledMemoryFacts: MemoryEngine.recallFacts(input.memoryBook, query: scanText, limit: 8).map { $0.content },
            recalledHistorySnippets: recalledSnippets,
            recalledDocuments: ragDocs.map { $0.title },
            droppedHistory: droppedCount
        )
        return PromptBuilder.Result(
            messages: turns,
            matchedLoreTitles: matchedTitles,
            droppedHistoryCount: droppedCount,
            systemPromptChars: system.count,
            diagnostics: diagnostics
        )
    }

    static func regexPlacement(forRole role: String) -> Int {
        switch role.lowercased() {
        case "user": return 1
        case "assistant": return 2
        case "reasoning": return 6
        default: return 0
        }
    }

    static func applyPromptRules(_ text: String, rules: [TextRule], role: String = "assistant", depth: Int, identity: RegexIdentity, placementOverride: Int? = nil) -> String {
        let placement = placementOverride ?? regexPlacement(forRole: role)
        return RegexTextEngine.apply(text, rules: rules, placement: placement, depth: depth, isMarkdown: false, identity: identity)
    }
}

extension PromptEngine {
    /// 兼容旧版测试/调用的世界书匹配入口：只返回词条，不修改其它提示词结构。
    static func matchLore(card: CharacterCard?, preset: PresetInfo?, history: [ChatMessage], scanLimit: Int = 6, charBudget: Int = .max) -> [LoreEntry] {
        let pool = ((preset?.worldEntries ?? []) + (card?.loreEntries ?? [])).filter { !MvuEntryRouter.isForegroundExcluded($0.title) }
        let scan = history.suffix(max(1, scanLimit)).map { MessageTextSanitizer.displayText($0.content) }.joined(separator: "\n")
        let budget = charBudget == .max ? 2000 : max(50, charBudget / 2)
        return WorldEngine.resolve(entries: pool, scanText: scan, vectorQuery: scan, vectorEnabled: false, tokenBudget: budget).selected
    }
}
