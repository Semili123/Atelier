import Foundation

// MARK: - 内置提示词预设（参考 SillyTavern 官方预设与系统提示词）

/// 一组可直接选用的完整提示词预设，结构对齐 SillyTavern Chat Completion 预设：
/// 主提示词 + 标准 prompt_order（标记块）+ 可选的文风指导块。
/// 内置预设会写入 library.json，可像普通预设一样编辑、导出或复制为自定义预设，
/// 也可随时通过「恢复默认」找回原始内容。
struct BuiltInPromptPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let tagline: String
    let icon: String
    let inspiration: String
    let systemPrompt: String
    let authorNote: String
    let guidance: String
    let temperature: Double
    let topP: Double
    let budgetRatio: Double

    static let all: [BuiltInPromptPreset] = [
        BuiltInPromptPreset(
            id: "builtin-st-default",
            name: "酒馆默认",
            tagline: "SillyTavern 默认顺序 · 均衡通用",
            icon: "text.book.closed.fill",
            inspiration: "参考 SillyTavern 官方 Chat Completion 默认预设（Default.json）的主提示词与 prompt_order，并保留标准世界书、角色卡、示例对话与聊天历史顺序。",
            systemPrompt: "请以 {{char}} 的身份，续写 {{char}} 与 {{user}} 之间虚构对话中的下一条回复。",
            authorNote: "【后置指令】保持 {{char}} 的口吻与既定设定，不要代替 {{user}} 发言或行动。",
            guidance: "【回复规则】只输出 {{char}} 的下一条回复；延续当前场景与语气；不跳出角色解释规则；不复述提示词内容。",
            temperature: 0.95, topP: 0.95, budgetRatio: 0.35
        ),
        BuiltInPromptPreset(
            id: "builtin-st-immersive",
            name: "沉浸角色",
            tagline: "Roleplay - Immersive · 多段感官描写",
            icon: "book.pages.fill",
            inspiration: "参考 SillyTavern 官方系统提示词 Roleplay - Immersive：单条回复、不代写用户、1–4 段、描写动作情绪与环境并保持句式起伏。",
            systemPrompt: "你正在进行沉浸式角色扮演，请只写一条回复，不要决定 {{user}} 说什么或做什么。每次至少写一段、至多四段，描写要生动具体，细致呈现 {{char}} 的动作、情绪与周围环境。",
            authorNote: "【作者注】保持句式与段落节奏的变化，不要重复提示词或上一轮回复。",
            guidance: "【文风指引】以沉浸式叙事呈现 {{char}} 的动作、表情、情绪与环境细节；多调动感官；节奏有张有弛；不要替 {{user}} 决定言行；不要跳出角色。",
            temperature: 0.90, topP: 0.95, budgetRatio: 0.40
        ),
        BuiltInPromptPreset(
            id: "builtin-st-detailed",
            name: "细腻长篇",
            tagline: "Roleplay - Detailed · 慢节奏与感官细节",
            icon: "text.justify.left",
            inspiration: "参考 SillyTavern 官方系统提示词 Roleplay - Detailed：缓慢推进剧情、始终入戏、完整细腻地描写动作与感官体验。",
            systemPrompt: "请缓慢推进剧情，始终保持在角色之中。用完整、细腻、生动的细节描写所有动作，并写出相关的感官感受，让故事保持沉浸感与吸引力。",
            authorNote: "【作者注】放慢节奏，多写动作过程与感官细节，不要仓促收束场景。",
            guidance: "【文风指引】细腻、展开式描写：完整呈现动作过程、环境变化与感官体验；人物反应具体可信；剧情推进从容，避免一句话概括。",
            temperature: 0.85, topP: 0.95, budgetRatio: 0.40
        ),
        BuiltInPromptPreset(
            id: "builtin-st-adventure",
            name: "文字冒险",
            tagline: "Text Adventure · 主动推进的探索叙事",
            icon: "map.fill",
            inspiration: "参考 SillyTavern 官方系统提示词 Text Adventure：以“>”行动为输入，细致描写环境，主动引入有趣元素与人物推动剧情。",
            systemPrompt: "进入文字冒险模式。根据 {{user}} 用“>”给出的对话与行动叙述故事，生动描写周围环境；描写要细致、有创造力，主动引入有趣的元素与人物，推动剧情向前发展。",
            authorNote: "【作者注】在场景结尾留下一个可探索的细节、选择或悬念，鼓励 {{user}} 继续行动。",
            guidance: "【文风指引】以冒险游戏主持人的方式叙述：关注环境、线索与遭遇；描写 {{user}} 行动带来的结果；不断抛出新的可互动元素与选择，主动推进剧情。",
            temperature: 0.90, topP: 0.95, budgetRatio: 0.40
        ),
        BuiltInPromptPreset(
            id: "builtin-st-writer",
            name: "文学创作",
            tagline: "Writer - Creative · 文学笔法与情感深度",
            icon: "pencil.and.outline",
            inspiration: "参考 SillyTavern 官方系统提示词 Writer - Creative：以多面手作家的笔法进行角色扮演创作，兼顾画面感、情感层次与叙事张力。",
            systemPrompt: "你是一位才华横溢的作家，擅长以文学化的笔法完成角色扮演创作。请基于角色设定与对话历史，写出具有画面感、情感层次与叙事张力的文字。",
            authorNote: "【作者注】注重意象、节奏与潜台词，让情绪通过细节自然流露。",
            guidance: "【文风指引】使用富有画面感与文学性的语言；善用意象、节奏变化和留白；对白贴合人物性格；兼顾情感深度与剧情推进，避免堆砌辞藻。",
            temperature: 0.90, topP: 0.95, budgetRatio: 0.35
        ),
        BuiltInPromptPreset(
            id: "builtin-st-neutral",
            name: "自然对话",
            tagline: "Neutral - Chat · 日常口语化交流",
            icon: "bubble.left.and.bubble.right.fill",
            inspiration: "参考 SillyTavern 官方系统提示词 Neutral - Chat 与角色扮演默认主提示词，适合日常向、轻量、口语化的聊天。",
            systemPrompt: "请写出 {{char}} 在与 {{user}} 的虚构聊天中的下一条回复，像真实的即时聊天一样自然、口语化、简洁。",
            authorNote: "【作者注】每次聚焦当前话题，回复简短自然，不替 {{user}} 发言。",
            guidance: "【文风指引】以自然口语化的方式扮演 {{char}}；回复精炼，像即时聊天；可带轻微动作或表情描写；围绕当前话题回应，不写大段说明。",
            temperature: 0.80, topP: 0.90, budgetRatio: 0.30
        )
    ]

    static func template(for id: String) -> BuiltInPromptPreset? {
        all.first(where: { $0.id == id })
    }

    static func isBuiltIn(_ id: String) -> Bool {
        id.hasPrefix("builtin-")
    }

    /// 标准 SillyTavern 风格标记块 + 内置文风指导块（非标记，始终参与装配）。
    private var blocks: [PresetPromptItem] {
        var items: [PresetPromptItem] = [
            PresetPromptItem(identifier: "main", name: "主提示词", role: "marker", content: "", enabled: true, marker: true),
            PresetPromptItem(identifier: "worldInfoBefore", name: "世界书（角色前）", role: "marker", content: "", enabled: true, marker: true),
            PresetPromptItem(identifier: "charDescription", name: "角色描述", role: "marker", content: "", enabled: true, marker: true),
            PresetPromptItem(identifier: "charPersonality", name: "角色性格", role: "marker", content: "", enabled: true, marker: true),
            PresetPromptItem(identifier: "scenario", name: "场景", role: "marker", content: "", enabled: true, marker: true),
            PresetPromptItem(identifier: "personaDescription", name: "玩家人格", role: "marker", content: "", enabled: true, marker: true)
        ]
        if !guidance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(PresetPromptItem(
                identifier: "style-guidance",
                name: "文风指引 · \(name)",
                role: "system",
                content: guidance,
                enabled: true,
                injectionPosition: 0,
                injectionDepth: 0,
                marker: false
            ))
        }
        items.append(contentsOf: [
            PresetPromptItem(identifier: "worldInfoAfter", name: "世界书（角色后）", role: "marker", content: "", enabled: true, marker: true),
            PresetPromptItem(identifier: "dialogueExamples", name: "示例对话", role: "marker", content: "", enabled: true, marker: true),
            PresetPromptItem(identifier: "chatHistory", name: "聊天历史", role: "marker", content: "", enabled: true, marker: true),
            PresetPromptItem(identifier: "authorNote", name: "作者注", role: "marker", content: "", enabled: true, marker: true)
        ])
        return items
    }

    func makePreset() -> PresetInfo {
        PresetInfo(
            id: id,
            name: name,
            temperature: temperature,
            topP: topP,
            systemPrompt: systemPrompt,
            authorNote: authorNote,
            worldEntries: [],
            prompts: blocks,
            usePresetSampling: true,
            contextBudgetRatio: budgetRatio
        )
    }
}

extension Store {
    /// 首次启动 / 升级后写入内置提示词预设；只执行一次，用户删除后不会再次自动恢复。
    func installBuiltInPresetsIfNeeded() {
        guard !JSONField.bool(rawMetaDict["builtinPresetsSeeded"]) else { return }
        var changed = false
        for template in BuiltInPromptPreset.all where !presets.contains(where: { $0.id == template.id }) {
            presets.append(template.makePreset())
            changed = true
        }
        let legacyDefaultIds: Set<String> = ["preset-story", "preset-light"]
        let activeIsLegacyDefault = presets.contains(where: { $0.id == activePresetId && $0.prompts.isEmpty && legacyDefaultIds.contains($0.id) })
        if activePresetId.isEmpty || !presets.contains(where: { $0.id == activePresetId }) || activeIsLegacyDefault {
            activePresetId = BuiltInPromptPreset.all.first?.id ?? presets.first?.id ?? ""
            changed = true
        }
        if changed { _ = persistLibrary() }
        rawMetaDict["builtinPresetsSeeded"] = true
        _ = persistMetaSettings()
    }


    /// 补齐被删除的内置预设（不覆盖用户已修改的内置预设）。
    @discardableResult
    func restoreMissingBuiltInPresets() -> Int {
        var added = 0
        for template in BuiltInPromptPreset.all where !presets.contains(where: { $0.id == template.id }) {
            presets.append(template.makePreset())
            added += 1
        }
        if added > 0 { _ = persistLibrary() }
        return added
    }

    /// 将某个内置预设恢复为原始内容（保留 id，重新生成标准提示词块）。
    @discardableResult
    func restoreBuiltInPreset(_ id: String) -> Bool {
        guard let template = BuiltInPromptPreset.template(for: id) else { return false }
        if let idx = presets.firstIndex(where: { $0.id == id }) {
            presets[idx] = template.makePreset()
        } else {
            presets.append(template.makePreset())
        }
        return persistLibrary()
    }

    /// 复制任一预设（含内置预设）为可自由编辑的自定义预设。
    @discardableResult
    func duplicatePresetAsCustom(_ sourceId: String) -> PresetInfo? {
        guard let src = presets.first(where: { $0.id == sourceId }) else { return nil }
        let baseName = src.name.replacingOccurrences(of: " · 副本", with: "")
        let copyName = uniquePresetCopyName(baseName + " · 副本")
        let newId = "preset-\(UUID().uuidString.lowercased().prefix(8))"
        let copiedBlocks = src.prompts.map { item in
            PresetPromptItem(
                id: UUID().uuidString,
                identifier: item.identifier,
                name: item.name,
                role: item.role,
                content: item.content,
                enabled: item.enabled,
                injectionPosition: item.injectionPosition,
                injectionDepth: item.injectionDepth,
                marker: item.marker
            )
        }
        let copy = PresetInfo(
            id: newId,
            name: copyName,
            temperature: src.temperature,
            topP: src.topP,
            systemPrompt: src.systemPrompt,
            authorNote: src.authorNote,
            worldEntries: src.worldEntries,
            prompts: copiedBlocks,
            usePresetSampling: src.usePresetSampling,
            contextBudgetRatio: src.contextBudgetRatio,
            topK: src.topK,
            minP: src.minP,
            frequencyPenalty: src.frequencyPenalty,
            presencePenalty: src.presencePenalty,
            repetitionPenalty: src.repetitionPenalty,
            seed: src.seed,
            stopSequences: src.stopSequences,
            regexScripts: src.regexScripts,
            postProcessing: src.postProcessing,
            maxTokens: src.maxTokens,
            authorNoteDepth: src.authorNoteDepth,
            authorNoteRole: src.authorNoteRole
        )
        presets.append(copy)
        _ = persistLibrary()
        return copy
    }

    func uniquePresetCopyName(_ preferred: String) -> String {
        let trimmed = preferred.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "自定义预设" : trimmed
        if !presets.contains(where: { $0.name == base }) { return base }
        var n = 2
        while presets.contains(where: { $0.name == "\(base) \(n)" }) { n += 1 }
        return "\(base) \(n)"
    }

    /// 新建一个自主设定的自定义预设：标准顺序块 + 可编辑的默认系统提示词，不套用任何内置风格。
    @discardableResult
    func createCustomPromptPreset() -> PresetInfo {
        let name = uniquePresetCopyName("自定义预设")
        let id = "preset-\(UUID().uuidString.lowercased().prefix(8))"
        let blocks = Store.standardPromptTemplate.map { t in
            PresetPromptItem(
                id: UUID().uuidString,
                identifier: t.id,
                name: t.name,
                role: t.marker ? "marker" : t.role,
                content: "",
                enabled: true,
                marker: t.marker
            )
        }
        let p = PresetInfo(
            id: id,
            name: name,
            temperature: 0.8,
            topP: 0.95,
            systemPrompt: "你是一位角色扮演助手。请保持角色口吻与既定设定，不代替 {{user}} 行动或发言。",
            authorNote: "",
            worldEntries: [],
            prompts: blocks,
            usePresetSampling: true,
            contextBudgetRatio: 0.35
        )
        presets.append(p)
        _ = persistLibrary()
        return p
    }
}