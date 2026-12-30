import AppKit
import Foundation

struct LoreEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let keys: [String]
    var content: String
    var enabled: Bool
    let constant: Bool
    // 批次2：世界书完整匹配字段（兼容 SillyTavern 与既有分片格式）
    let secondaryKeys: [String]
    let selectiveLogic: Int
    let position: Int
    let depth: Int
    let role: Int
    let order: Int
    let probability: Int
    /// P1-05：是否启用概率触发（ST useProbability，默认 true）。
    let useProbability: Bool
    let group: String
    let groupWeight: Int
    let sticky: Int
    let cooldown: Int
    let delay: Int
    let caseSensitive: Bool
    let wholeWord: Bool
    let excludeRecursion: Bool
    let preventRecursion: Bool
    let triggers: [String]
    let vectorized: Bool
    // 中等项 B2：SillyTavern 世界书长尾字段
    let automationId: String
    let groupOverride: Bool
    let useGroupScoring: Bool
    let groupScoring: String
    let delayUntilRecursion: Int

    init(
        id: String,
        title: String,
        keys: [String],
        content: String,
        enabled: Bool = true,
        constant: Bool = false,
        secondaryKeys: [String] = [],
        selectiveLogic: Int = 0,
        position: Int = 0,
        depth: Int = 4,
        role: Int = 0,
        order: Int = 100,
        probability: Int = 100,
        useProbability: Bool = true,
        group: String = "",
        groupWeight: Int = 100,
        sticky: Int = 0,
        cooldown: Int = 0,
        delay: Int = 0,
        caseSensitive: Bool = false,
        wholeWord: Bool = false,
        excludeRecursion: Bool = false,
        preventRecursion: Bool = false,
        triggers: [String] = [],
        vectorized: Bool = false,
        automationId: String = "",
        groupOverride: Bool = false,
        useGroupScoring: Bool = false,
        groupScoring: String = "",
        delayUntilRecursion: Int = 0
    ) {
        self.id = id
        self.title = title
        self.keys = keys
        self.content = content
        self.enabled = enabled
        self.constant = constant
        self.secondaryKeys = secondaryKeys
        self.selectiveLogic = selectiveLogic
        self.position = position
        self.depth = depth
        self.role = role
        self.order = order
        self.probability = probability
        self.useProbability = useProbability
        self.group = group
        self.groupWeight = groupWeight
        self.sticky = sticky
        self.cooldown = cooldown
        self.delay = delay
        self.caseSensitive = caseSensitive
        self.wholeWord = wholeWord
        self.excludeRecursion = excludeRecursion
        self.preventRecursion = preventRecursion
        self.triggers = triggers
        self.vectorized = vectorized
        self.automationId = automationId
        self.groupOverride = groupOverride
        self.useGroupScoring = useGroupScoring
        self.groupScoring = groupScoring
        self.delayUntilRecursion = delayUntilRecursion
    }
}

struct CharacterCard: Identifiable, Hashable {
    let id: String
    var name: String
    var description: String
    var personality: String
    var scenario: String
    var firstMessage: String
    var alternateGreetings: [String]
    var tags: [String]
    let avatarURL: URL?
    let portraitURL: URL?
    var loreEntries: [LoreEntry]
    var creatorNotes: String
    // 批次2/5：角色卡高级提示字段
    var systemPrompt: String
    var postHistoryInstructions: String
    var exampleDialogues: String
    var depthPrompt: String
    var depthPromptDepth: Int
    var depthPromptRole: Int
    var characterVersion: String
    var sourceCharacterBookName: String
    /// 角色卡自带的正则脚本（SillyTavern extensions.regex_scripts）
    var regexScripts: [TextRule] = []
    /// 外部扩展 extensions.dsh_tavern 的原始 JSON（mvuClassification / mvuVisibility 等），保留以便导入导出往返。
    var externalDshTavernJSON: String = ""
    /// 外部扩展 extensions.tavern_helper 的原始 JSON（酒馆助手脚本库：scripts 等），保留以便导入导出往返与脚本导入。
    var externalTavernHelperJSON: String = ""
    /// P0-08：原卡顶层 creator，导出时原样保留，避免把其他作者署名改成 Fablewick。
    var externalCreator: String = ""
    /// P0-08：原卡 extensions 原始 JSON（保留 expressions 等未建模字段），导出时在其基础上覆盖当前字段。
    var externalExtensionsJSON: String = ""

    init(
        id: String,
        name: String,
        description: String,
        personality: String,
        scenario: String,
        firstMessage: String,
        alternateGreetings: [String],
        tags: [String],
        avatarURL: URL?,
        portraitURL: URL?,
        loreEntries: [LoreEntry],
        creatorNotes: String,
        systemPrompt: String = "",
        postHistoryInstructions: String = "",
        exampleDialogues: String = "",
        depthPrompt: String = "",
        depthPromptDepth: Int = 4,
        depthPromptRole: Int = 0,
        characterVersion: String = "",
        sourceCharacterBookName: String = "",
        regexScripts: [TextRule] = [],
        externalDshTavernJSON: String = "",
        externalTavernHelperJSON: String = "",
        externalCreator: String = "",
        externalExtensionsJSON: String = ""
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.personality = personality
        self.scenario = scenario
        self.firstMessage = firstMessage
        self.alternateGreetings = alternateGreetings
        self.tags = tags
        self.avatarURL = avatarURL
        self.portraitURL = portraitURL
        self.loreEntries = loreEntries
        self.creatorNotes = creatorNotes
        self.systemPrompt = systemPrompt
        self.postHistoryInstructions = postHistoryInstructions
        self.exampleDialogues = exampleDialogues
        self.depthPrompt = depthPrompt
        self.depthPromptDepth = depthPromptDepth
        self.depthPromptRole = depthPromptRole
        self.characterVersion = characterVersion
        self.sourceCharacterBookName = sourceCharacterBookName
        self.regexScripts = regexScripts
        self.externalDshTavernJSON = externalDshTavernJSON
        self.externalTavernHelperJSON = externalTavernHelperJSON
        self.externalCreator = externalCreator
        self.externalExtensionsJSON = externalExtensionsJSON
    }

    var allGreetings: [String] {
        ([firstMessage] + alternateGreetings).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var worldBookTitle: String {
        "\(loreEntries.count) 条世界书"
    }
}

struct MessageImageMeta: Hashable {
    var prompt: String
    var model: String
    var size: String
    var negativePrompt: String
    var caption: String
}

struct ChatMessage: Identifiable, Hashable {
    let id: String
    let role: String
    var content: String
    let createdAt: String
    var imageURLs: [URL]
    /// 持久化的 media:// 引用（与既有数据格式兼容）
    var imageRefs: [String]
    var imageMeta: MessageImageMeta?
    /// AI 配图等独立展示消息不进入模型上下文
    let excludeFromContext: Bool
    /// 多版本回复（对齐 SillyTavern swipes，兼容既有 alternatives / alternativeIndex 字段）
    var alternatives: [String]
    var alternativeIndex: Int
    /// 群聊发言者（单聊为空）
    var speakerName: String
    /// B7：AI 翻译（按消息 id 持久化到分片）
    var translation: String = ""
    /// P1-01：模型思考正文（reasoning_content / thinking_delta / thought part），与正文分开存储与展示。
    var reasoningContent: String = ""
    /// P2-14：原始分片里未识别的字段（JSON 对象字符串），编辑/分支写回时透传，避免丢失 ST 元数据。
    var rawExtraJSON: String = ""
    /// P2-01：本条回复的模型 Token 用量（来自流式/非流式响应 usage），随消息分片持久化与展示。
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var totalTokens: Int { inputTokens + outputTokens }

    init(
        id: String,
        role: String,
        content: String,
        createdAt: String,
        imageURLs: [URL] = [],
        imageRefs: [String] = [],
        imageMeta: MessageImageMeta? = nil,
        excludeFromContext: Bool = false,
        alternatives: [String] = [],
        alternativeIndex: Int = 0,
        speakerName: String = "",
        translation: String = "",
        reasoningContent: String = "",
        rawExtraJSON: String = "",
        inputTokens: Int = 0,
        outputTokens: Int = 0
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.imageURLs = imageURLs
        self.imageRefs = imageRefs
        self.imageMeta = imageMeta
        self.excludeFromContext = excludeFromContext
        self.alternatives = alternatives
        self.alternativeIndex = alternativeIndex
        self.speakerName = speakerName
        self.translation = translation
        self.reasoningContent = reasoningContent
        self.rawExtraJSON = rawExtraJSON
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }

    var versionCount: Int { max(alternatives.count, 1) }

    var versionIndex: Int {
        guard !alternatives.isEmpty else { return 0 }
        return min(max(alternativeIndex, 0), alternatives.count - 1)
    }
}

struct PendingUserImage: Identifiable, Hashable {
    let id: String
    let ref: String
    let url: URL
}

struct TimelineCheckpoint: Identifiable, Hashable {
    let id: String
    let at: String
    let label: String
    let branchId: String
    let revision: Int
    let messages: [ChatMessage]
    let memorySummary: String
    let memoryBook: [MemoryFact]
    let greetingIndex: Int?
    /// MVU 状态快照（JSON：{statData, receipts}）；nil 表示旧检查点未记录，回滚时保持当前变量。
    var mvuSnapshotJSON: String? = nil
    var guideQueue: [GuideItem] = []
    var compactedThroughMessageId: String = ""
    var autoCheckResults: [AutoCheckResult] = []
    var scriptState: ScriptSessionState? = nil
    var compassState: CompassState = CompassState()
}

struct SessionTimeline: Hashable {
    var branchId: String
    var revision: Int
    var lastStoryChangeRevision: Int
    var checkpoints: [TimelineCheckpoint]
    var undo: TimelineCheckpoint?
}

struct SessionItem: Identifiable, Hashable {
    let id: String
    var characterId: String
    var title: String
    let createdAt: String
    var updatedAt: String
    var messages: [ChatMessage]
    var isArchived: Bool
    var mvuStatData: [String: Any]
    var mvuReceipts: [MvuReceipt] = []
    var modelId: String
    var presetId: String
    var timeline: SessionTimeline?
    var memorySummary: String
    var memoryBook: [MemoryFact]
    var macroVariables: [String: String]
    var contextBinding: SessionContextBinding?
    /// 故事导演 Guide 队列（按轮消耗）
    var guideQueue: [GuideItem] = []
    /// 后台任务回执（最近 40 条）
    var backgroundTasks: [BackgroundTaskRecord] = []
    /// 自动检定结果
    var autoCheckResults: [AutoCheckResult] = []
    /// 上下文压缩生效截止消息：只把此消息之后的历史原文送入前台提示词
    var compactedThroughMessageId: String = ""
    /// 会话级正则启停覆盖：键为 "preset#<索引>" / "card#<索引>"，值 true 启用 / false 停用
    var regexOverrides: [String: Bool] = [:]
    /// 本局停用的写作 Skill（自定义 Skill id 或世界书 Skill id）
    var disabledWritingSkillIds: [String] = []
    /// 前台按需加载的写作 Skill id（由 skill 工具选择或用户显式加载；只有已加载的才注入完整正文）
    var loadedForegroundSkillIds: [String] = []
    /// 已读取的前台 Skill 参考文件，格式 "<skillId>|<references/xxx.md>"
    var loadedForegroundSkillRefs: [String] = []
    /// A1 剧本模式会话进度
    var scriptState: ScriptSessionState? = nil
    /// A2 剧情罗盘 2.0 路线与核对状态
    var compassState: CompassState = CompassState()
    /// A3 本局命运点（用于发前闸门重投）
    var fatePoints: Int = 3
    /// A6 记忆簿按轮快照（最近 30 条）
    var memorySnapshots: [MemoryRoundSnapshot] = []
    /// A6 最近一次上下文压缩质量指标 JSON
    var compactionMetricsJSON: String = ""
    /// B8 人物档案（自动/手动提取，去重注入）
    var npcProfiles: [NPCProfile] = []
    /// B11 会话书签
    var bookmarks: [SessionBookmark] = []
    /// B11 临时聊天（退出时删除）
    var isTemporary: Bool = false
    /// B7 图片描述扩展
    var autoCaptionImages: Bool = false
    /// P1-07：本局作者注覆盖（空串表示沿用预设作者注）。
    var authorNoteOverride: String = ""

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(isArchived)
    }

    static func == (lhs: SessionItem, rhs: SessionItem) -> Bool {
        lhs.id == rhs.id && lhs.isArchived == rhs.isArchived && lhs.title == rhs.title
            && lhs.updatedAt == rhs.updatedAt && lhs.messages.count == rhs.messages.count
            && lhs.memorySummary == rhs.memorySummary && lhs.memoryBook.count == rhs.memoryBook.count
    }

    var displayTitle: String {
        if !title.isEmpty && title != "新对话" { return title }
        return formattedDate(createdAt, style: .short) + " 开局"
    }

    var timeLabel: String {
        formattedDate(createdAt, style: .monthDayTime)
    }

    var previewLine: String {
        for msg in messages.reversed() {
            let shown = MessageTextSanitizer.displayText(msg.content)
            guard !shown.isEmpty else { continue }
            let flat = shown.replacingOccurrences(of: "\n", with: " ")
            return String(flat.prefix(46))
        }
        return "尚未开始"
    }
}

extension SessionItem {
    /// 会话在当前角色分片内的稳定键：characterId + 会话 id + 归档标记
    var key: String { "\(characterId):\(id)\(isArchived ? ":archived" : "")" }
}

struct PresetPromptItem: Identifiable, Hashable {
    let id: String
    let name: String
    /// SillyTavern / dsh-tavern 风格的提示词块标识（如 main、chatHistory、charDescription、worldInfoBefore 等）。
    let identifier: String
    /// system / user / assistant / marker
    let role: String
    let content: String
    let enabled: Bool
    let injectionPosition: Int
    let injectionDepth: Int
    let marker: Bool
    /// SillyTavern 预设块「禁止覆盖」：为 true 时该块不会被角色卡 system_prompt 覆盖（B2）
    let forbidOverwrite: Bool

    init(
        id: String = UUID().uuidString,
        identifier: String = "",
        name: String,
        role: String = "system",
        content: String = "",
        enabled: Bool = true,
        injectionPosition: Int = 0,
        injectionDepth: Int = 0,
        marker: Bool = false,
        forbidOverwrite: Bool = false
    ) {
        self.id = id
        self.identifier = identifier
        self.name = name
        self.role = role
        self.content = content
        self.enabled = enabled
        self.injectionPosition = injectionPosition
        self.injectionDepth = injectionDepth
        self.marker = marker
        self.forbidOverwrite = forbidOverwrite
    }

    var isMarker: Bool { marker || role.lowercased() == "marker" }
}

/// P2：云端 TTS 预设（OpenAI 兼容 / ElevenLabs / Azure OpenAI）。
struct CloudTTSModel: Identifiable, Hashable {
    let id: String
    var name: String
    /// openai / elevenlabs / azure
    var kind: String
    var baseURL: String
    var modelName: String
    var voice: String
    var notes: String
    let importedAt: String

    init(
        id: String = UUID().uuidString,
        name: String,
        kind: String = "openai",
        baseURL: String,
        modelName: String = "",
        voice: String = "",
        notes: String = "",
        importedAt: String = isoNowString()
    ) {
        self.id = id; self.name = name; self.kind = kind; self.baseURL = baseURL
        self.modelName = modelName; self.voice = voice; self.notes = notes; self.importedAt = importedAt
    }

    var kindLabel: String {
        switch kind.lowercased() {
        case "elevenlabs": return "ElevenLabs"
        case "azure": return "Azure OpenAI"
        case "openai": return "OpenAI 兼容"
        default: return kind
        }
    }

    static func preset(_ kind: String) -> CloudTTSModel {
        switch kind.lowercased() {
        case "elevenlabs":
            return CloudTTSModel(name: "ElevenLabs", kind: "elevenlabs", baseURL: "https://api.elevenlabs.io", modelName: "eleven_multilingual_v2", voice: "21m00Tcm4TlvDq8ikWAM", notes: "语音 ID 可在 ElevenLabs 控制台复制")
        case "azure":
            return CloudTTSModel(name: "Azure OpenAI TTS", kind: "azure", baseURL: "https://your-resource.openai.azure.com", modelName: "tts-deployment", voice: "alloy", notes: "模型一栏填写 Azure 部署名，端点填写资源地址")
        default:
            return CloudTTSModel(name: "OpenAI TTS", kind: "openai", baseURL: "https://api.openai.com/v1", modelName: "tts-1", voice: "alloy", notes: "也适用于任何 OpenAI 兼容 /audio/speech 云端服务")
        }
    }
}

/// 导入到本地的 TTS 模型描述：模型文件路径或本地推理接口。
struct LocalTTSModel: Identifiable, Hashable {
    let id: String
    var name: String
    /// piper / gpt-sovits / openai-local
    var kind: String
    var modelPath: String
    var modelName: String
    var executablePath: String
    var endpoint: String
    var voice: String
    var referenceAudio: String
    var referenceText: String
    var promptLang: String
    var notes: String
    let importedAt: String

    init(
        id: String = UUID().uuidString,
        name: String,
        kind: String,
        modelPath: String = "",
        modelName: String = "",
        executablePath: String = "",
        endpoint: String = "",
        voice: String = "",
        referenceAudio: String = "",
        referenceText: String = "",
        promptLang: String = "zh",
        notes: String = "",
        importedAt: String = isoNowString()
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.modelPath = modelPath
        self.modelName = modelName
        self.executablePath = executablePath
        self.endpoint = endpoint
        self.voice = voice
        self.referenceAudio = referenceAudio
        self.referenceText = referenceText
        self.promptLang = promptLang
        self.notes = notes
        self.importedAt = importedAt
    }

    var kindLabel: String {
        switch kind.lowercased() {
        case "piper": return "Piper ONNX"
        case "gpt-sovits": return "GPT-SoVITS"
        case "openai-local": return "本地 OpenAI 兼容"
        default: return kind
        }
    }
}

struct PresetInfo: Identifiable, Hashable {
    let id: String
    var name: String
    var temperature: Double
    var topP: Double
    var systemPrompt: String
    var authorNote: String
    var worldEntries: [LoreEntry]
    var prompts: [PresetPromptItem]
    var usePresetSampling: Bool
    var contextBudgetRatio: Double
    /// 酒馆 / 常见 OpenAI 兼容端点的高级采样参数。0 / 默认值表示不向下游发送。
    var topK: Int = 0
    var minP: Double = 0
    var frequencyPenalty: Double = 0
    var presencePenalty: Double = 0
    /// 1.0 为中性；非 1.0 才发送（Ollama options.repeat_penalty / 兼容端点 repetition_penalty）。
    var repetitionPenalty: Double = 1.0
    /// nil 表示随机种子不固定。
    var seed: Int? = nil
    /// 停止词（OpenAI stop / Anthropic stop_sequences / Ollama options.stop）。
    var stopSequences: [String] = []
    /// 预设自带的正则脚本（SillyTavern extensions.regex_scripts）
    var regexScripts: [TextRule] = []
    /// 预设提示词后处理（SillyTavern post_processing：merge/semi/strict/single 及 *_tools）
    var postProcessing: String = ""
    /// P1-02：主对话最大输出 token；0 表示交给渠道默认。
    var maxTokens: Int = 0
    /// P1-07：作者注深度注入位置（SillyTavern @D），默认深度 4、system 角色。
    var authorNoteDepth: Int = 4
    var authorNoteRole: String = "system"

    init(
        id: String,
        name: String,
        temperature: Double,
        topP: Double,
        systemPrompt: String,
        authorNote: String,
        worldEntries: [LoreEntry],
        prompts: [PresetPromptItem] = [],
        usePresetSampling: Bool = false,
        contextBudgetRatio: Double = 0.35,
        topK: Int = 0,
        minP: Double = 0,
        frequencyPenalty: Double = 0,
        presencePenalty: Double = 0,
        repetitionPenalty: Double = 1.0,
        seed: Int? = nil,
        stopSequences: [String] = [],
        regexScripts: [TextRule] = [],
        postProcessing: String = "",
        maxTokens: Int = 0,
        authorNoteDepth: Int = 4,
        authorNoteRole: String = "system"
    ) {
        self.id = id
        self.name = name
        self.temperature = temperature
        self.topP = topP
        self.systemPrompt = systemPrompt
        self.authorNote = authorNote
        self.worldEntries = worldEntries
        self.prompts = prompts
        self.usePresetSampling = usePresetSampling
        self.contextBudgetRatio = contextBudgetRatio
        self.topK = topK
        self.minP = minP
        self.frequencyPenalty = frequencyPenalty
        self.presencePenalty = presencePenalty
        self.repetitionPenalty = repetitionPenalty
        self.seed = seed
        self.stopSequences = stopSequences
        self.regexScripts = regexScripts
        self.postProcessing = postProcessing
        self.maxTokens = maxTokens
        self.authorNoteDepth = authorNoteDepth
        self.authorNoteRole = authorNoteRole
    }
}

extension PresetInfo {
    var effectiveTopK: Int? { topK > 0 ? topK : nil }
    var effectiveMinP: Double? { minP > 0 ? minP : nil }
    var effectiveFrequencyPenalty: Double? { abs(frequencyPenalty) > 0.0001 ? frequencyPenalty : nil }
    var effectivePresencePenalty: Double? { abs(presencePenalty) > 0.0001 ? presencePenalty : nil }
    var effectiveRepetitionPenalty: Double? { abs(repetitionPenalty - 1.0) > 0.0001 ? repetitionPenalty : nil }
    var effectiveStopSequences: [String] {
        stopSequences.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

struct MemoryFact: Identifiable, Hashable {
    let id: String
    var content: String
    var category: String
    var pinned: Bool
    var enabled: Bool
    var sourceMessageId: String?
    let createdAt: String
    var updatedAt: String

    init(
        id: String = UUID().uuidString,
        content: String,
        category: String = "fact",
        pinned: Bool = false,
        enabled: Bool = true,
        sourceMessageId: String? = nil,
        createdAt: String = isoNowString(),
        updatedAt: String = isoNowString()
    ) {
        self.id = id
        self.content = content
        self.category = category
        self.pinned = pinned
        self.enabled = enabled
        self.sourceMessageId = sourceMessageId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

struct RagDocument: Identifiable, Hashable {
    let id: String
    var title: String
    var content: String
    var source: String
    var tags: [String]
    var enabled: Bool
}

struct WorldBookInfo: Identifiable, Hashable {
    let id: String
    var name: String
    var entries: [LoreEntry]
}

struct UserPersona: Identifiable, Hashable {
    let id: String
    var name: String
    var description: String
    var placement: String
    var depth: Int
}

struct TextRule: Identifiable, Hashable {
    let id: String
    var name: String
    var pattern: String
    var flags: String
    var replacement: String
    var enabled: Bool
    var scope: String
    var runOnPrompt: Bool
    var runOnDisplay: Bool
    var minDepth: Int?
    var maxDepth: Int?
    /// SillyTavern placement：1 用户输入 / 2 AI 输出 / 3 斜杠命令 / 5 世界书 / 6 思考；为空时回退 scope
    var placements: [Int] = []
    /// 替换前从捕获值中删除的字面字符串
    var trimStrings: [String] = []
    /// 0 不替换 / 1 RAW / 2 ESCAPED：在正则表达式中替换 {{char}}/{{user}} 身份词
    var substituteRegex: Int = 0
    /// 编辑消息时是否也生效
    var runOnEdit: Bool = false
}

struct ExtensionInfo: Identifiable, Hashable {
    let id: String
    var name: String
    var description: String
    var prompt: String
    var script: String
    var permissions: [String]
    var worldEntries: [LoreEntry]
    var enabled: Bool
    // SillyTavern 扩展兼容字段（本地 Atelier JSON 扩展保持默认值）
    var source: String
    var version: String
    var author: String
    var homePage: String
    var installFolder: String
    var entryJS: String
    var entryCSS: String
    var loadingOrder: Int
    var manifestHooks: [String: String]
    var stRequires: [String]
    var stOptional: [String]
    var stDependencies: [String]

    init(
        id: String,
        name: String,
        description: String,
        prompt: String,
        script: String,
        permissions: [String],
        worldEntries: [LoreEntry],
        enabled: Bool,
        source: String = "atelier",
        version: String = "",
        author: String = "",
        homePage: String = "",
        installFolder: String = "",
        entryJS: String = "",
        entryCSS: String = "",
        loadingOrder: Int = 100,
        manifestHooks: [String: String] = [:],
        stRequires: [String] = [],
        stOptional: [String] = [],
        stDependencies: [String] = []
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.prompt = prompt
        self.script = script
        self.permissions = permissions
        self.worldEntries = worldEntries
        self.enabled = enabled
        self.source = source
        self.version = version
        self.author = author
        self.homePage = homePage
        self.installFolder = installFolder
        self.entryJS = entryJS
        self.entryCSS = entryCSS
        self.loadingOrder = loadingOrder
        self.manifestHooks = manifestHooks
        self.stRequires = stRequires
        self.stOptional = stOptional
        self.stDependencies = stDependencies
    }

    var isSillyTavern: Bool { source == "sillytavern" }
}

struct SessionContextBinding: Hashable {
    var personaId: String
    var worldBookIds: [String]
    var promptOverrides: [String: String]
}

struct PromptSectionDiag: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let chars: Int
    let tokens: Int
    let included: Bool
    let detail: String
}

struct LoreSkipDiag: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let reason: String
}

struct PromptDiagnostics: Codable, Hashable {
    let generatedAt: String
    let model: String
    let estimatedTokens: Int
    let maxContextTokens: Int
    let sections: [PromptSectionDiag]
    let matchedLore: [String]
    let skippedLore: [LoreSkipDiag]
    let recalledMemoryFacts: [String]
    let recalledHistorySnippets: [String]
    let recalledDocuments: [String]
    let droppedHistory: Int
}

struct ProviderConfig: Identifiable, Hashable {
    let id: String
    let name: String
    let protocolName: String
    let baseURL: String
    let models: [String]
    /// 在对话框模型菜单中隐藏的模型（仍保留在通道配置里，可随时重新勾选显示）。
    let hiddenModels: [String]

    init(
        id: String,
        name: String,
        protocolName: String,
        baseURL: String,
        models: [String],
        hiddenModels: [String] = []
    ) {
        self.id = id
        self.name = name
        self.protocolName = protocolName
        self.baseURL = baseURL
        self.models = models
        self.hiddenModels = hiddenModels
    }

    var hiddenModelSet: Set<String> { Set(hiddenModels) }
    var visibleModels: [String] { models.filter { !hiddenModelSet.contains($0) } }
}

struct QuickPhrase: Identifiable, Hashable {
    let id: String
    let name: String
    let text: String
}

struct QuickCommand: Identifiable, Hashable {
    let id: String
    let name: String
    let mode: String
    let text: String
    let prompt: String
    let rewrite: Bool
    let keepPrompt: Bool
    let temporary: Bool
}

/// 一轮对话送入模型的消息（纯值，便于自检与 SSE 区分层测试）
struct ChatTurnMessage: Codable, Equatable {
    let role: String
    var content: String
    /// P1-24：多模态图片输入（data URL 或 https URL）。
    var images: [String] = []

    init(role: String, content: String, images: [String] = []) {
        self.role = role
        self.content = content
        self.images = images
    }

    enum CodingKeys: String, CodingKey { case role, content, images }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decode(String.self, forKey: .role)
        content = try c.decode(String.self, forKey: .content)
        images = try c.decodeIfPresent([String].self, forKey: .images) ?? []
    }
}

struct PromptSummary: Equatable {
    let messageCount: Int
    let systemPromptChars: Int
    let matchedLoreTitles: [String]
    let droppedHistoryCount: Int
    let model: String
    let generatedAt: String
    let streamed: Bool
    let thinking: String
    let diagnostics: PromptDiagnostics?

    init(messageCount: Int, systemPromptChars: Int, matchedLoreTitles: [String], droppedHistoryCount: Int, model: String, generatedAt: String, streamed: Bool, thinking: String, diagnostics: PromptDiagnostics? = nil) {
        self.messageCount = messageCount
        self.systemPromptChars = systemPromptChars
        self.matchedLoreTitles = matchedLoreTitles
        self.droppedHistoryCount = droppedHistoryCount
        self.model = model
        self.generatedAt = generatedAt
        self.streamed = streamed
        self.thinking = thinking
        self.diagnostics = diagnostics
    }
}

enum MainContentTab: String, CaseIterable {
    case chat = "对话"
    case gallery = "画廊"
}

enum InspectorTab: String, CaseIterable {
    case status = "状态星盘"
    case session = "本局设置"
    case diagnostics = "提示词诊断"
    case background = "后台"
    case tools = "工具"

    /// 右栏顶层只保留两个高频主标签，其余统一收进「更多」菜单，避免 290pt 窄栏下文字截断。
    static let primaryTabs: [InspectorTab] = [.status, .session]
    static let moreTabs: [InspectorTab] = [.diagnostics, .background, .tools]
    var isPrimary: Bool { Self.primaryTabs.contains(self) }

    /// 窄栏下「更多」菜单当前项的短标题。
    var compactLabel: String {
        switch self {
        case .status: return "状态"
        case .session: return "本局"
        case .diagnostics: return "诊断"
        case .background: return "后台"
        case .tools: return "工具"
        }
    }

    var symbolName: String {
        switch self {
        case .status: return "sparkles.rectangle.stack"
        case .session: return "slider.horizontal.3"
        case .diagnostics: return "stethoscope"
        case .background: return "gearshape.2"
        case .tools: return "wrench.and.screwdriver"
        }
    }
}

/// 对话框内的思考等级：关闭 / 低 / 中 / 高。
/// OpenAI 兼容接口映射为 reasoning_effort（或 meta.json 的 thinking 兼容模式），
/// Anthropic 映射为 thinking.budget_tokens，Ollama 映射为 think 字段。
enum ThinkingLevel: String, CaseIterable, Identifiable {
    case off = "关闭"
    case low = "低"
    case medium = "中"
    case high = "高"

    var id: String { rawValue }

    var apiEffort: String? {
        switch self {
        case .off: return nil
        case .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        }
    }

    var thinkingBudget: Int? {
        switch self {
        case .off: return nil
        case .low: return 1024
        case .medium: return 4096
        case .high: return 8192
        }
    }

    static func fromAPIEffort(_ raw: String) -> ThinkingLevel {
        switch raw.lowercased() {
        case "low": return .low
        case "high": return .high
        default: return .medium
        }
    }

    var summaryLabel: String {
        self == .off ? "关闭" : "开启 · \(rawValue)"
    }
}

enum FormattingHelpers {
    static let fullFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func nowISO() -> String {
        fullFormatter.string(from: Date())
    }

    static func parseDate(_ raw: String) -> Date? {
        if raw.isEmpty { return nil }
        if let d = fullFormatter.date(from: raw) { return d }
        let plain = ISO8601DateFormatter()
        if let d = plain.date(from: raw) { return d }
        let num = Double(raw)
        if let t = num {
            return t > 10_000_000_000 ? Date(timeIntervalSince1970: t / 1000) : Date(timeIntervalSince1970: t)
        }
        return nil
    }

    static func formattedDate(_ raw: String, style: DateStyleKind) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        switch style {
        case .short:
            df.dateFormat = "M/d"
        case .monthDayTime:
            df.dateFormat = "M/d HH:mm"
        case .full:
            df.dateFormat = "M月d日 HH:mm"
        }
        guard let d = parseDate(raw) else { return raw.isEmpty ? "未知时间" : String(raw.prefix(10)) }
        return df.string(from: d)
    }

    enum DateStyleKind {
        case short, monthDayTime, full
    }
}

func formattedDate(_ raw: String, style: FormattingHelpers.DateStyleKind) -> String {
    FormattingHelpers.formattedDate(raw, style: style)
}

func isoNowString() -> String { FormattingHelpers.nowISO() }

struct GroupInfo: Identifiable, Hashable {
    let id: String
    var name: String
    var memberIds: [String]
    var speakingMode: String // roundRobin / manual / mention / auto
    var currentSpeakerId: String
    var combinedWorldBook: Bool
    var enableAllMembers: Bool
    /// B9：自动模式——一轮玩家发言后依次自动续写 N 位成员回复
    var autoChain: Bool = false
    var autoChainReplies: Int = 2
    /// 自定义回复顺序（为空则按 memberIds）
    var replyOrder: [String] = []
    /// 各成员发言权重（0 表示不参与随机，缺省 100）
    var memberWeights: [String: Int] = [:]
    /// 多角色设定：按成员 id 覆盖额外人设说明
    var memberPersonas: [String: String] = [:]
    /// P1-18：静音成员（不参与自动/手动点名，直到取消静音）
    var mutedMemberIds: [String] = []
    /// P1-18：成员健谈度 0...100（natural 策略独立激活概率，缺省 50）
    var memberTalkativeness: [String: Int] = [:]
    /// P1-18：允许成员在群聊中连续自回复（缺省关闭，避免自言自语)
    var allowSelfResponses: Bool = false
    /// P1-18：群聊场景覆盖（非空时替代发言者场景）
    var scenarioOverride: String = ""
}

// 从 JSON 字典安全提取字段的工具，兼容不同来源的角色卡字段形态
enum JSONField {
    static func dict(_ obj: Any?) -> [String: Any] {
        obj as? [String: Any] ?? [:]
    }

    static func list(_ obj: Any?) -> [Any] {
        obj as? [Any] ?? []
    }

    static func string(_ obj: Any?, default defaultValue: String = "") -> String {
        if let s = obj as? String { return s }
        if let n = obj as? NSNumber { return n.stringValue }
        return defaultValue
    }

    static func bool(_ obj: Any?, default defaultValue: Bool = false) -> Bool {
        if let b = obj as? Bool { return b }
        if let n = obj as? NSNumber { return n.boolValue }
        return defaultValue
    }

    static func double(_ obj: Any?, default defaultValue: Double = 0) -> Double {
        if let d = obj as? Double { return d }
        if let n = obj as? NSNumber { return n.doubleValue }
        if let s = obj as? String, let v = Double(s) { return v }
        return defaultValue
    }

    static func int(_ obj: Any?, default defaultValue: Int = 0) -> Int {
        if let i = obj as? Int { return i }
        if let n = obj as? NSNumber { return n.intValue }
        if let s = obj as? String, let v = Int(s) { return v }
        return defaultValue
    }
}

extension NSImage {
    static func loadResized(from url: URL?, maxPixel: CGFloat = 512) -> NSImage? {
        guard let url = url else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        guard let img = NSImage(contentsOf: url) else { return nil }
        if max(img.size.width, img.size.height) <= maxPixel { return img }
        let ratio = maxPixel / max(img.size.width, img.size.height)
        let target = NSSize(width: max(1, img.size.width * ratio), height: max(1, img.size.height * ratio))
        let scaled = NSImage(size: target)
        scaled.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(origin: .zero, size: target), from: NSRect(origin: .zero, size: img.size), operation: .copy, fraction: 1.0)
        scaled.unlockFocus()
        return scaled
    }
}
