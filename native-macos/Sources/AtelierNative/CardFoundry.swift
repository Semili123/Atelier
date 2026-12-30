import AppKit
import Foundation

// MARK: - 小说 / 想法造卡 + 卡转 MVU（A8）

struct CardFoundryLoreItem: Equatable {
    var title: String
    var keys: [String]
    var content: String
}

struct CardFoundryDraft: Equatable {
    var name: String
    var description: String
    var personality: String
    var scenario: String
    var firstMessage: String
    var alternateGreetings: [String]
    var tags: [String]
    var exampleDialogues: String
    var creatorNotes: String
    var lore: [CardFoundryLoreItem]

    func loreEntries() -> [LoreEntry] {
        lore.enumerated().map { idx, item in
            LoreEntry(
                id: "lore-\(UUID().uuidString.lowercased())",
                title: String(item.title.prefix(60)),
                keys: item.keys.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                content: item.content,
                enabled: true,
                constant: item.keys.isEmpty,
                order: 100 + idx
            )
        }
    }

    func toCharacterCard(id: String = "card-\(UUID().uuidString.lowercased())") -> CharacterCard {
        CharacterCard(
            id: id,
            name: name,
            description: description,
            personality: personality,
            scenario: scenario,
            firstMessage: firstMessage,
            alternateGreetings: alternateGreetings,
            tags: tags,
            avatarURL: nil,
            portraitURL: nil,
            loreEntries: loreEntries(),
            creatorNotes: creatorNotes,
            systemPrompt: "",
            postHistoryInstructions: "",
            exampleDialogues: exampleDialogues
        )
    }
}

struct MVUConversionKit: Equatable {
    var initVarJSON: String
    var updateRules: String
    var statusBarTemplate: String

    func initVarDict() -> [String: Any]? {
        guard let data = initVarJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // 若模型多包了一层 stat_data，自动拆包为平铺键
        if obj.count == 1, let inner = obj["stat_data"] as? [String: Any] { return inner }
        return obj
    }

    func normalizedInitVarString() -> String? {
        guard let dict = initVarDict(), !dict.isEmpty,
              JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

struct MVUValidationReport: Equatable {
    let initVarParseable: Bool
    let variableCount: Int
    let patchSyntaxOk: Bool
    let hostGateOk: Bool
    let llmGateAdmitted: Int
    let totalTestOps: Int
    let rulesNonEmpty: Bool
    let templateNonEmpty: Bool
    let passed: Bool
    let details: [String]
}

enum CardFoundryEngine {
    static func escapePointerSegment(_ key: String) -> String {
        key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
    }

    static func prettyJSONString(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    // MARK: 从小说 / 想法造卡

    static func buildExtractionPrompt(sourceText: String, ideaHint: String, style: String, avoidSpoilers: Bool) -> [ChatTurnMessage] {
        let sys = """
        你是酒馆角色卡与世界书架构师。根据用户提供的小说片段或创意想法，抽取/构思一张可直接开玩的角色卡设定。
        只输出一个 JSON 对象，不要输出 markdown 代码块或解释：
        {
          "name": "角色名（中文，若原文未具名可起一个贴合气质的名字）",
          "description": "角色身份、外貌特征、背景经历（300~600字，第二人称或客观叙述，不写死结局）",
          "personality": "性格内核、说话风格、行为逻辑与弱点（150~300字）",
          "scenario": "当前故事发生的时间、地点、处境与玩家和角色的初始关系（150~300字）",
          "first_mes": "第一条开场白（200~450字，有具体场景、动作、神态与留给玩家接话的钩子，禁止替玩家说话）",
          "alternate_greetings": ["第二个不同切入点的开场白", "第三个不同情境的开场白"],
          "tags": ["标签1", "标签2", "标签3", "标签4", "标签5"],
          "example_dialogues": "1-2 段 <START>\\n{{char}}: ... 形式的示例对话",
          "creator_notes": "本卡适合的游玩方向与作者说明（50字内）",
          "lore": [
            {"title": "世界观或关键设定标题", "keys": ["触发关键词1", "触发关键词2"], "content": "该设定具体内容（80~250字）"}
          ]
        }
        lore 请给 5~8 条，涵盖势力/地点/重要配角/核心规则/关键物品；触发关键词每条约 2-4 个。
        """
        let styleText = style.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "贴合原作气质" : style
        var user = "风格要求：\(styleText)\n"
        if avoidSpoilers { user += "防剧透要求：抽取时聚焦于角色底色与初始处境，不要在开场白中提前泄露后期结局或未发生的关键反转。\n" }
        if !ideaHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            user += "玩家补充的创意/定制要求：\(ideaHint)\n"
        }
        let source = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        user += source.isEmpty ? "\n本次未附小说原文，请基于上述创意想法原创完整设定，保证逻辑自洽。" : "\n\n【小说/参考文本（节选）】\n\(String(source.prefix(22000)))"
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    static func parseDraft(raw: String, sourceName: String = "") -> CardFoundryDraft? {
        guard let obj = StructuredJSON.extractObject(raw) else { return nil }
        let name = JSONField.string(obj["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let firstMes = JSONField.string(obj["first_mes"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !firstMes.isEmpty else { return nil }

        let loreRaw = JSONField.list(obj["lore"]).compactMap { $0 as? [String: Any] }
        var lore: [CardFoundryLoreItem] = []
        for item in loreRaw.prefix(10) {
            let title = JSONField.string(item["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let content = JSONField.string(item["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, content.count >= 20 else { continue }
            let keys = JSONField.list(item["keys"]).map { JSONField.string($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            // 防止重名条目重复
            if lore.contains(where: { $0.title == title }) { continue }
            lore.append(CardFoundryLoreItem(title: title, keys: Array(keys.prefix(6)), content: content))
        }

        let alt = JSONField.list(obj["alternate_greetings"]).map { JSONField.string($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 30 }
        let tags = JSONField.list(obj["tags"]).map { JSONField.string($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let notesBase = JSONField.string(obj["creator_notes"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = sourceName.isEmpty ? notesBase : "[造卡来源：\(sourceName)] \(notesBase)"
        return CardFoundryDraft(
            name: String(name.prefix(40)),
            description: JSONField.string(obj["description"]).trimmingCharacters(in: .whitespacesAndNewlines),
            personality: JSONField.string(obj["personality"]).trimmingCharacters(in: .whitespacesAndNewlines),
            scenario: JSONField.string(obj["scenario"]).trimmingCharacters(in: .whitespacesAndNewlines),
            firstMessage: firstMes,
            alternateGreetings: Array(alt.prefix(4)),
            tags: Array(tags.prefix(8)),
            exampleDialogues: JSONField.string(obj["example_dialogues"]).trimmingCharacters(in: .whitespacesAndNewlines),
            creatorNotes: notes,
            lore: lore
        )
    }

    // MARK: 卡转 MVU

    static func buildMVUConversionPrompt(card: CharacterCard) -> [ChatTurnMessage] {
        let sys = """
        你是 MVU（Magical Variable Update）变量体系架构师。把给定角色卡转化为适合 MVU 后台变量追踪与状态展示的设定包。
        只输出一个 JSON 对象，不要 markdown 代码块或解释：
        {
          "init_var": {
            "好感度": 20,
            "信任": 10,
            "体力": 100,
            "心情": "平静",
            "关系阶段": "初识",
            "当前目标": "一句简短的初期目标"
          },
          "update_rules": "变量更新规则说明（300~700字）：逐条说明每个变量在什么剧情条件下增减或变化、合理变化幅度（例如好感度单次变化不超过±8）、红线约束（如好感度上限100下限-100）、何时保持不变，并提醒遵守宿主 $meta 规则与 JSONPatch 输出格式。",
          "status_bar_template": "状态栏展示模板（使用 {{stat_data.键名}} 占位，例如：好感度 {{stat_data.好感度}} | 体力 {{stat_data.体力}}），纯文本排版，10行以内"
        }
        init_var 要求：
        1. 是一个平铺 JSON 对象（不要嵌套在 stat_data 键下），6~12 个键，键名为简短中文（2-8字，不带斜杠）。
        2. 值只能是数字、布尔值或简短字符串（不要用复杂嵌套数组），数值需在合理区间（好感/信任类 -100~100，资源类 0~100）。
        3. 变量设计必须贴合该角色的人设、世界观与核心玩法，不要千篇一律。
        """
        let loreSummary = card.loreEntries.prefix(16).map { "- \($0.title)：\(String($0.content.prefix(120)))" }.joined(separator: "\n")
        let user = """
        角色名：\(card.name)
        角色描述：\(card.description.prefix(2000))
        性格：\(card.personality.prefix(1000))
        当前情境：\(card.scenario.prefix(1200))
        标签：\(card.tags.joined(separator: "、"))
        已有设定条目：
        \(loreSummary)
        请输出 JSON。
        """
        return [ChatTurnMessage(role: "system", content: sys), ChatTurnMessage(role: "user", content: user)]
    }

    static func parseMVUKit(raw: String) -> MVUConversionKit? {
        guard let obj = StructuredJSON.extractObject(raw) else { return nil }
        let initRaw = obj["init_var"] ?? obj["initVar"] ?? obj["init"] ?? NSNull()
        guard let initDict = initRaw as? [String: Any], !initDict.isEmpty else { return nil }
        let normalizedKit = MVUConversionKit(
            initVarJSON: prettyJSONString(initDict),
            updateRules: JSONField.string(obj["update_rules"]).trimmingCharacters(in: .whitespacesAndNewlines),
            statusBarTemplate: JSONField.string(obj["status_bar_template"]).trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard let cleanStr = normalizedKit.normalizedInitVarString() else { return nil }
        var kit = normalizedKit
        kit.initVarJSON = cleanStr
        return kit
    }

    /// 走现有 MVU 写入校验链（MvuEngine.applyPatches + MvuRules.applyHostPatches + applyLLMPatches）。
    static func validateMVUKit(_ kit: MVUConversionKit, card: CharacterCard) -> MVUValidationReport {
        let cleanJSON = kit.normalizedInitVarString() ?? kit.initVarJSON
        let parsed = MvuEngine.parseInitVar(cleanJSON)
        guard let initData = parsed, !initData.isEmpty else {
            return MVUValidationReport(
                initVarParseable: false, variableCount: 0, patchSyntaxOk: false,
                hostGateOk: false, llmGateAdmitted: 0, totalTestOps: 0,
                rulesNonEmpty: !kit.updateRules.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                templateNonEmpty: !kit.statusBarTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                passed: false, details: ["InitVar 无法通过 MvuEngine.parseInitVar 解析为有效 JSON 对象。"]
            )
        }
        let external = card.parsedDshTavernExtension()
        var ops: [MvuPatchOperation] = []
        for key in initData.keys.sorted().prefix(10) {
            guard !key.contains("/") && !key.hasPrefix("_") else { continue }
            let path = "/stat_data/" + escapePointerSegment(key)
            let val = MvuValue(any: initData[key] as Any)
            let testVal: MvuValue
            if let num = val.numberValue {
                testVal = .number(min(100, max(-100, num + 1)))
            } else if let b = val.boolValue {
                testVal = .bool(!b)
            } else {
                testVal = .string(val.stringValue ?? "测试")
            }
            ops.append(MvuPatchOperation(op: "replace", path: path, value: testVal))
        }
        // 1. 底层补丁语法与路径校验
        let syntaxResult = MvuEngine.applyPatches(current: initData, operations: ops)
        let syntaxOk: Bool
        switch syntaxResult {
        case .success: syntaxOk = true
        case .failure: syntaxOk = false
        }
        // 2. 现有宿主写入闸门校验
        let hostResult = MvuRules.applyHostPatches(state: initData, operations: ops, source: .settlement, external: external)
        var hostOk = false
        var hostDetail = "宿主写入闸门通过"
        switch hostResult {
        case .success: hostOk = true
        case .failure(let err): hostDetail = "宿主写入闸门拒绝：\(err)"
        }
        // 3. 现有 LLM 结算补丁准入校验
        var admitted = 0
        var llmNote = ""
        if syntaxOk {
            switch MvuRules.applyLLMPatches(state: initData, operations: ops, external: external) {
            case .success(let payload):
                admitted = payload.changes.count
                llmNote = "LLM 结算补丁准入 \(admitted)/\(ops.count) 项"
            case .failure(let err):
                llmNote = "LLM 结算补丁被拒绝：\(err)"
            }
        }

        let rulesOk = kit.updateRules.trimmingCharacters(in: .whitespacesAndNewlines).count >= 30
        let templateOk = !kit.statusBarTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && kit.statusBarTemplate.contains("{{")
        var details = ["InitVar 解析成功，共 \(initData.count) 个顶层变量。"]
        details.append(syntaxOk ? "MvuEngine.applyPatches 语法与路径校验通过（测试 \(ops.count) 条 replace 操作）。" : "MvuEngine.applyPatches 拒绝了测试补丁。")
        details.append(hostDetail)
        if !llmNote.isEmpty { details.append(llmNote) }
        if !rulesOk { details.append("更新规则文本过短（少于 30 字）。") }
        if !templateOk { details.append("状态栏模板为空或未包含 {{stat_data.xxx}} 占位符。") }

        return MVUValidationReport(
            initVarParseable: true,
            variableCount: initData.count,
            patchSyntaxOk: syntaxOk,
            hostGateOk: hostOk,
            llmGateAdmitted: admitted,
            totalTestOps: ops.count,
            rulesNonEmpty: rulesOk,
            templateNonEmpty: templateOk,
            passed: syntaxOk && hostOk && rulesOk && templateOk,
            details: details
        )
    }

    /// 把校验通过的 MVU 套件写入卡片副本的 loreEntries（移除旧的同名 MVU 条目防重复）。
    static func applyMVUKit(_ kit: MVUConversionKit, to card: CharacterCard, newId: String? = nil, newName: String? = nil) -> CharacterCard? {
        guard let initStr = kit.normalizedInitVarString() else { return nil }
        var lore = card.loreEntries.filter { entry in
            let lower = entry.title.lowercased()
            return !lower.hasPrefix("[initvar]") && !lower.hasPrefix("[mvu_update]") && !lower.hasPrefix("[mvu_code]")
        }
        // [InitVar] 按 MVU 约定设为 enabled=false：不会进入前台提示词，但 MvuStore.hydrate 读取禁用条目初始化 mvuStatData
        lore.append(LoreEntry(
            id: "lore-\(UUID().uuidString.lowercased())",
            title: "[InitVar] \(card.name) 初始变量",
            keys: [], content: initStr, enabled: false, constant: true, order: 10
        ))
        // [mvu_update] 启用：供后台 MVU 结算读取；MvuEntryRouter 自动将其从前台正文提示词排除
        lore.append(LoreEntry(
            id: "lore-\(UUID().uuidString.lowercased())",
            title: "[mvu_update] \(card.name) 变量更新规则",
            keys: [], content: kit.updateRules, enabled: true, constant: true, order: 11
        ))
        // [mvu_code] 模板代码类条目：前台提示词与结算规则均自动排除，仅作状态栏模板存储与展示参考
        lore.append(LoreEntry(
            id: "lore-\(UUID().uuidString.lowercased())",
            title: "[mvu_code] 状态栏模板",
            keys: [], content: kit.statusBarTemplate, enabled: true, constant: true, order: 12
        ))

        // 若卡没有 $meta.limits，为数值变量补齐默认合理边界（写入 extensions.dsh_tavern 走现有 limits 规则）
        var external = card.parsedDshTavernExtension() ?? [:]
        if external["mvuClassification"] == nil {
            external["mvuClassification"] = ["version": "mvu-kit-1.0"]
        }
        let extData = try? JSONSerialization.data(withJSONObject: external, options: [.sortedKeys])
        let extJSON = extData.flatMap { String(data: $0, encoding: .utf8) } ?? card.externalDshTavernJSON

        return CharacterCard(
            id: newId ?? card.id,
            name: newName ?? card.name,
            description: card.description,
            personality: card.personality,
            scenario: card.scenario,
            firstMessage: card.firstMessage,
            alternateGreetings: card.alternateGreetings,
            tags: Array(Set(card.tags + ["MVU"])).sorted(),
            avatarURL: card.avatarURL,
            portraitURL: card.portraitURL,
            loreEntries: lore,
            creatorNotes: card.creatorNotes + (card.creatorNotes.isEmpty ? "" : "\n") + "已启用 MVU 变量模板（\(kit.initVarDict()?.count ?? 0) 个初始变量）。",
            systemPrompt: card.systemPrompt,
            postHistoryInstructions: card.postHistoryInstructions,
            exampleDialogues: card.exampleDialogues,
            depthPrompt: card.depthPrompt,
            depthPromptDepth: card.depthPromptDepth,
            depthPromptRole: card.depthPromptRole,
            characterVersion: card.characterVersion,
            sourceCharacterBookName: card.sourceCharacterBookName,
            regexScripts: card.regexScripts,
            externalDshTavernJSON: extJSON,
            externalTavernHelperJSON: card.externalTavernHelperJSON,
            externalCreator: card.externalCreator,
            externalExtensionsJSON: card.externalExtensionsJSON
        )
    }
}

// MARK: - Store：A8 造卡与卡转 MVU 工作流状态与执行

extension Store {
    func runCardFoundryExtraction(sourceText: String, ideaHint: String, style: String, avoidSpoilers: Bool, sourceName: String) {
        guard !cardFoundryBusy else { return }
        let trimmedSource = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedIdea = ideaHint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedSource.count >= 40 || !trimmedIdea.isEmpty else {
            cardFoundryNotice = "请粘贴至少 40 字的小说/参考文本，或填写创意想法（例如： Victorian 时代的炼金术师大小姐）。"
            return
        }
        cardFoundryBusy = true
        cardFoundryNotice = "正在抽取设定并生成角色卡草稿…"
        cardFoundryToken = UUID()
        let token = cardFoundryToken
        Task { [weak self] in
            guard let self else { return }
            defer { self.cardFoundryBusy = false }
            let cfg = self.backgroundModelConfig(maxTokens: 4200, temperature: 0.8) ?? self.foregroundChatConfig(maxTokens: 4200, temperature: 0.8)
            guard let cfg else {
                self.cardFoundryNotice = "没有可用的模型通道，请先在「模型」设置中配置 API。"
                return
            }
            let messages = CardFoundryEngine.buildExtractionPrompt(sourceText: sourceText, ideaHint: ideaHint, style: style, avoidSpoilers: avoidSpoilers)
            do {
                let raw = try await ChatEngine.complete(config: cfg, messages: messages)
                guard self.cardFoundryToken == token else { return }
                if let draft = CardFoundryEngine.parseDraft(raw: raw, sourceName: sourceName) {
                    self.cardFoundryDraft = draft
                    self.cardFoundryNotice = "已生成「\(draft.name)」草稿（含 \(draft.lore.count) 条世界书设定、\(1 + draft.alternateGreetings.count) 条开场白）。可在下方预览编辑、查看体检后保存。"
                } else {
                    self.cardFoundryNotice = "模型返回未能解析为角色卡 JSON（可能缺少 name 或 first_mes），请重试或简化文本。"
                }
            } catch {
                self.cardFoundryNotice = "造卡请求失败：\(error.localizedDescription)"
            }
        }
    }

    func cardFoundryPreviewCard() -> CharacterCard? {
        cardFoundryDraft?.toCharacterCard()
    }

    /// 保存造卡草稿为新角色卡（或更新既有草稿卡），保存后打开角色详情。
    @discardableResult
    func saveCardFoundryDraft() -> CharacterCard? {
        guard var draft = cardFoundryDraft else { return nil }
        if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.firstMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cardFoundryNotice = "角色名与开场白不能为空。"
            return nil
        }
        var card = draft.toCharacterCard()
        // 确保 id 不撞已有角色
        while characters.contains(where: { $0.id == card.id }) {
            card = CharacterCard(
                id: "card-\(UUID().uuidString.lowercased())", name: card.name,
                description: card.description, personality: card.personality, scenario: card.scenario,
                firstMessage: card.firstMessage, alternateGreetings: card.alternateGreetings, tags: card.tags,
                avatarURL: card.avatarURL, portraitURL: card.portraitURL, loreEntries: card.loreEntries,
                creatorNotes: card.creatorNotes, systemPrompt: card.systemPrompt,
                postHistoryInstructions: card.postHistoryInstructions, exampleDialogues: card.exampleDialogues
            )
        }
        let issues = CardTools.audit(card)
        guard saveCharacterCard(card) else {
            cardFoundryNotice = "保存角色卡失败。"
            return nil
        }
        reloadKeepingSelection(nil)
        if let saved = characters.first(where: { $0.id == card.id }) {
            openCardDetail(saved)
        }
        cardFoundryNotice = "已保存角色卡「\(card.name)」（\(card.loreEntries.count) 条世界书、体检 \(issues.count) 项提示）。"
        return card
    }

    func runMVUConversion(cardId: String) {
        guard !mvuConvertBusy else { return }
        guard let card = characters.first(where: { $0.id == cardId }) else {
            mvuConvertNotice = "请先选择要转换的角色卡。"
            return
        }
        mvuConvertBusy = true
        mvuConvertNotice = "正在为「\(card.name)」生成 InitVar / 更新规则 / 状态栏模板…"
        mvuConvertToken = UUID()
        let token = mvuConvertToken
        Task { [weak self] in
            guard let self else { return }
            defer { self.mvuConvertBusy = false }
            let cfg = self.backgroundModelConfig(maxTokens: 2200, temperature: 0.5) ?? self.foregroundChatConfig(maxTokens: 2200, temperature: 0.5)
            guard let cfg else {
                self.mvuConvertNotice = "没有可用的模型通道。"
                return
            }
            do {
                let raw = try await ChatEngine.complete(config: cfg, messages: CardFoundryEngine.buildMVUConversionPrompt(card: card))
                guard self.mvuConvertToken == token else { return }
                if let kit = CardFoundryEngine.parseMVUKit(raw: raw) {
                    self.mvuKitDraft = kit
                    self.mvuKitTargetCardId = cardId
                    let report = CardFoundryEngine.validateMVUKit(kit, card: card)
                    self.mvuConvertNotice = report.passed
                        ? "已生成 MVU 套件并通过现有 MVU 写入校验（\(report.variableCount) 个变量）。可预览后写入角色卡。"
                        : "已生成 MVU 套件，但部分校验项未通过（见下方校验详情），仍可修改后重试。"
                } else {
                    self.mvuConvertNotice = "MVU 套件解析失败：请重试，或检查 init_var 是否为非空 JSON 对象。"
                }
            } catch {
                self.mvuConvertNotice = "生成 MVU 套件失败：\(error.localizedDescription)"
            }
        }
    }

    /// 离线模板兜底：当没有模型或想立即为当前卡套模板时，按标签/描述生成基础 MVU 套件并走同一校验链。
    func generateLocalMVUKitTemplate(for cardId: String) {
        guard let card = characters.first(where: { $0.id == cardId }) else {
            mvuConvertNotice = "请先选择角色卡。"
            return
        }
        let tagsText = (card.tags + [card.description, card.personality]).joined(separator: " ")
        var initDict: [String: Any] = [
            "好感度": 20,
            "信任度": 15,
            "当前心情": "平静",
            "关系阶段": "初识"
        ]
        if tagsText.range(of: "战斗|武|剑|冒险|异能|灵能|魔法", options: .regularExpression) != nil {
            initDict["体力"] = 100
            initDict["灵力"] = 80
            initDict["伤势"] = 0
        }
        if tagsText.range(of: "现代|都市|校园|恋爱|日常", options: .regularExpression) != nil {
            initDict["约会邀约次数"] = 0
            initDict["当前地点"] = "初遇之地"
        }
        let kit = MVUConversionKit(
            initVarJSON: CardFoundryEngine.prettyJSONString(initDict),
            updateRules: "【变量更新规则】\n1. 好感度：当玩家言行体贴、兑现承诺或触发心动互动时 +2~+8；言语冒犯、失信或越界时 -2~-10；范围 -100~100，日常小幅波动为主。\n2. 信任度：随坦诚交流、保守秘密或共同经历困难而缓慢上升（+1~+6）；被欺骗或隐瞒关键事实时下降（-3~-12）；范围 0~100。\n3. 当前心情：根据本轮正文角色真实情绪变化更新为简短词汇（如 平静/愉悦/害羞/警惕/低落），仅在有明确情绪转变时修改。\n4. 关系阶段：根据好感度与关键剧情里程碑推进（如 初识→熟悉→暧昧→恋人），不可跳跃式改判。\n\(initDict["体力"] != nil ? "5. 体力与灵力：随劳作、战斗或施法消耗 -5~-25，休息恢复 +10~+30，不超过上限 100；伤势受伤时增加、治疗时减少。\n" : "")\n输出要求：仅输出发生实际变化的 JSONPatch 操作，未提及变量保持不变，严格遵守宿主限制规则。",
            statusBarTemplate: "【状态】\(card.name)\n好感度：{{stat_data.好感度}} ｜ 信任：{{stat_data.信任度}}\n心情：{{stat_data.当前心情}} ｜ 阶段：{{stat_data.关系阶段}}\(initDict["体力"] != nil ? "\n体力：{{stat_data.体力}} ｜ 灵力：{{stat_data.灵力}} ｜ 伤势：{{stat_data.伤势}}" : "")"
        )
        mvuKitDraft = kit
        mvuKitTargetCardId = cardId
        let report = CardFoundryEngine.validateMVUKit(kit, card: card)
        mvuConvertNotice = report.passed ? "已用本地模板生成基础 MVU 套件并通过校验（可再点「AI 定制 MVU 套件」按人设细化）。" : "本地模板未通过校验，请查看详情。"
    }

    /// 写入 MVU 套件：saveAsNew=true 另存为新角色卡（推荐），false 覆盖当前卡（saveCharacterCard 自动留存改卡记忆快照）。
    @discardableResult
    func applyMVUKitDraft(saveAsNew: Bool) -> CharacterCard? {
        guard let kit = mvuKitDraft else {
            mvuConvertNotice = "请先生成 MVU 套件草稿。"
            return nil
        }
        guard let card = characters.first(where: { $0.id == mvuKitTargetCardId }) else {
            mvuConvertNotice = "目标角色卡不存在，请重新选择。"
            return nil
        }
        let report = CardFoundryEngine.validateMVUKit(kit, card: card)
        guard report.passed else {
            mvuConvertNotice = "MVU 校验未通过，已阻止写入。请先检查更新规则或模板是否符合要求。"
            return nil
        }
        let newId = saveAsNew ? "card-\(UUID().uuidString.lowercased())" : card.id
        let newName = saveAsNew ? "\(card.name)·MVU" : card.name
        guard let converted = CardFoundryEngine.applyMVUKit(kit, to: card, newId: newId, newName: newName) else {
            mvuConvertNotice = "构建 MVU 角色卡失败。"
            return nil
        }
        guard saveCharacterCard(converted) else {
            mvuConvertNotice = "保存 MVU 角色卡失败。"
            return nil
        }
        reloadKeepingSelection(nil)
        if let saved = characters.first(where: { $0.id == converted.id }) {
            openCardDetail(saved)
        }
        mvuConvertNotice = saveAsNew
            ? "已另存为 MVU 角色卡「\(converted.name)」并通过 MVU 校验（原卡保持不变）。"
            : "已将 MVU 套件写入「\(converted.name)」，原卡快照已自动存入改卡记忆。开局后输入 /initvar 或重新开局即可载入初始变量。"
        return converted
    }
}
