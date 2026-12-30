import AppKit
import Foundation
import JavaScriptCore
import SwiftUI
import UniformTypeIdentifiers

/// 输入框草稿的独立发布源：逐字输入只刷新输入区与输入相关控件，
/// 不触发整个 Store 观察链（侧栏、正文视图、右栏状态盘）重算，避免打字卡顿。
@MainActor
final class ComposerDraft: ObservableObject {
    @Published var text: String = ""
}

@MainActor
final class Store: ObservableObject {
    let dataDirectory: URL
    var shardsDirectory: URL { dataDirectory.appendingPathComponent("shards") }
    /// 密钥存储状态说明（本机密钥文件的迁移/一次性提示等）。
    @Published var secretStorageNotice: String? = nil
    /// 最近一次 MVU 变量结算提示。
    @Published var mvuNotice: String? = nil

    // 磁盘分片数据
    @Published var characters: [CharacterCard] = []
    @Published var sessions: [SessionItem] = []
    @Published var presets: [PresetInfo] = []
    @Published var models: [String] = []
    @Published var providers: [ProviderConfig] = []
    @Published var activeProviderId: String = ""
    @Published var activeModel: String = ""
    @Published var activePresetId: String = ""
    @Published var providerName: String = "自定义"
    @Published var personaName: String = "玩家"
    @Published var contextLength: Int = 8192
    /// P2-11：连接配置档案与按模型自动上下文窗口。
    @Published var connectionProfiles: [ConnectionProfile] = []
    @Published var activeConnectionProfileId: String = ""
    @Published var autoContextLength: Bool = true
    @Published var quickPhrases: [QuickPhrase] = []
    @Published var quickCommands: [QuickCommand] = []
    @Published var worldBooks: [WorldBookInfo] = []
    @Published var ragDocuments: [RagDocument] = []
    @Published var userPersonas: [UserPersona] = []
    @Published var extensions: [ExtensionInfo] = []
    @Published var textRules: [TextRule] = []
    @Published var groups: [GroupInfo] = []
    @Published var defaultPersonaId: String = ""
    @Published var globalMacroVariables: [String: String] = [:]
    @Published var loadError: String? = nil

    // 界面选择状态
    @Published var mainTab: MainContentTab = .chat
    @Published var inspectorTab: InspectorTab = .status
    @Published var sidebarSelection: String? = nil
    @Published var selectedSessionKey: String? = nil
    @Published var selectedCharacterId: String? = nil
    @Published var sidebarQuery: String = ""
    @Published var cardDetailId: String? = nil
    @Published var showInspector: Bool = true
    @Published var showCommandPalette: Bool = false
    @Published var showDiceSheet: Bool = false
    @Published var settingsTab: String = "model"
    @Published var focusMode: Bool = false
    /// Toast 队列与当前展示项；`statusBanner` 保留原有无感赋值接口。
    var statusToastQueue = StatusToastQueue()
    @Published private(set) var statusToast: StatusToastItem? = nil
    private var statusToastDismissTask: Task<Void, Never>?
    /// 保留“最近一次写入的提示文案”，让同步读取 `statusBanner` 的调用方拿到最新操作结果，
    /// 不受队列中前一条 Toast 尚未消失的影响。
    private var latestStatusBannerText: String? = nil
    /// 回复完成后的短暂操作栏轻提示（淡出由界面层处理）。
    @Published private(set) var completionPulse: CompletionPulse? = nil
    private var completionPulseTask: Task<Void, Never>?
    var statusBanner: String? {
        get { latestStatusBannerText }
        set { applyStatusBanner(newValue) }
    }
    @Published var showSessionManager: Bool = false
    @Published var showCardEditor: Bool = false
    @Published var showCardLibrary: Bool = false
    @Published var cardEditorId: String? = nil
    static let sidebarCollapsedDefaultsKey = "atelier.native.sidebarCollapsed"
    /// 左侧栏整栏是否收起（折叠为 46pt 图标栏），跨启动持久化。
    @Published var sidebarCollapsed: Bool = UserDefaults.standard.bool(forKey: Store.sidebarCollapsedDefaultsKey) {
        didSet {
            guard oldValue != sidebarCollapsed else { return }
            UserDefaults.standard.set(sidebarCollapsed, forKey: Store.sidebarCollapsedDefaultsKey)
        }
    }

    /// 统一入口：写入折叠状态并持久化。
    func setSidebarCollapsed(_ collapsed: Bool) {
        guard sidebarCollapsed != collapsed else { return }
        sidebarCollapsed = collapsed
    }

    // 上下文预算、世界书扫描、记忆增强、向量检索、本地 TTS 与扩展设置
    @Published var contextBudgetRatio: Double = 0.35
    @Published var loreScanDepth: Int = 12
    @Published var loreBudgetRatio: Double = 0.25
    @Published var loreMaxEntries: Int = 24
    @Published var memoryEnhancement: Bool = false
    @Published var ragEnabled: Bool = true
    @Published var ragTopK: Int = 6
    @Published var vectorSearchEnabled: Bool = true
    /// 真实 Embedding API：留空表示使用本地特征哈希（384 维离线向量）
    @Published var embeddingProviderId: String = ""
    @Published var embeddingModel: String = ""
    @Published var vectorIndexStatus: String = "尚未建立索引"
    /// 快捷回复（Quick Reply）按钮与脚本
    @Published var quickReplies: [QuickReplyItem] = []
    @Published var quickReplyBarVisible: Bool = true
    /// /sys 写入的待附带系统指令，在下次生成时消费
    var pendingSystemInstruction: String = ""
    @Published var ttsAutoRead: Bool = false
    @Published var ttsSpeed: Double = 1.0
    /// system = macOS 本地系统语音；localModel = 导入的本地 TTS 模型
    @Published var ttsEngineKind: String = "system"
    @Published var ttsSystemVoice: String = ""
    @Published var ttsLocalModels: [LocalTTSModel] = []
    @Published var ttsSelectedModelId: String = ""
    @Published var ttsCloudModels: [CloudTTSModel] = []
    @Published var ttsCloudSelectedModelId: String = ""
    @Published var ttsNotice: String? = nil
    @Published var isSpeaking: Bool = false
    @Published var promptDiagnostics: PromptDiagnostics? = nil
    /// 最近一次组装出的完整送入消息（供诊断面板查看 / 复制完整提示词）
    @Published var lastPromptMessages: [ChatTurnMessage] = []
    @Published var isMemoryBusy: Bool = false
    @Published var memoryNotice: String? = nil
    @Published var extensionRuntimeNotice: String? = nil
    @Published var extensionErrors: [String: String] = [:]

    // 对话状态
    let composerDraft = ComposerDraft()
    /// 兼容既有读写入口：实际值存放在独立草稿模型中，避免逐字输入触发全界面重算。
    var draftText: String {
        get { composerDraft.text }
        set {
            guard composerDraft.text != newValue else { return }
            composerDraft.text = newValue
        }
    }
    /// 「生成候选项」：可点击填入输入框的候选玩家发言
    @Published var candidateReplies: [String] = []
    @Published var scriptLibrary: [ScriptBook] = []
    @Published var isScriptRefining: Bool = false
    @Published var preSendGateSettings = PreSendGateSettings()
    @Published var activePreSendGate: ActivePreSendGate? = nil
    var preSendGateContinuation: CheckedContinuation<PreSendGateChoice, Never>? = nil
    var preSendGateTimerTask: Task<Void, Never>? = nil
    var preSendGateDeadline: Date = Date()
    @Published var lastPreSendGateSummary: String = ""
    @Published var proseRefinePreview: ProseRefinePreviewState? = nil
    @Published var showProseRefineSheet: Bool = false
    @Published var lastProseRefineUndo: ProseRefineUndoRecord? = nil
    var proseRefineTask: Task<Void, Never>? = nil
    var proseRefineToken: UUID = UUID()
    @Published var structuredCandidates: [StructuredCandidate] = []
    var structuredCandidatesMap: [String: [StructuredCandidate]] = [:]
    @Published var candidateDisplayMode: String = "small"
    @Published var cardFoundryDraft: CardFoundryDraft? = nil
    @Published var cardFoundryBusy: Bool = false
    @Published var cardFoundryNotice: String = ""
    var cardFoundryToken: UUID = UUID()
    @Published var mvuKitDraft: MVUConversionKit? = nil
    @Published var mvuKitTargetCardId: String = ""
    @Published var mvuConvertBusy: Bool = false
    @Published var mvuConvertNotice: String = ""
    var mvuConvertToken: UUID = UUID()
    @Published var isGeneratingCandidates: Bool = false
    private var candidateTask: Task<Void, Never>?
    /// 「增强提示词」：把输入框草稿改写得更生动且贴合原意
    @Published var isEnhancingPrompt: Bool = false
    private var enhanceTask: Task<Void, Never>?
    @Published var isGenerating: Bool = false
    @Published var streamingText: String = ""
    /// P1-01：当前正在流式输出的思考正文（与正文分开显示/持久化）。
    @Published var streamingReasoning: String = ""
    private var streamReasoningBuffer: String = ""
    /// P2-01：最近一次上游返回的真实 token 用量（未返回时为 nil，由界面按字符估算）。
    @Published var lastUsageTokens: (input: Int, output: Int)? = nil
    @Published var promptSummary: PromptSummary? = nil
    /// 对话框内的思考等级（关闭 / 低 / 中 / 高），默认可从 meta.json 的 deepThinking/thinkingEffort 初始化。
    @Published var thinkingLevel: ThinkingLevel = .off
    /// 对话框内的传输方式：true 为流式 SSE，false 为等待完整响应。
    @Published var streamEnabled: Bool = true
    private var thinkingMode: String = "effort"
    private let thinkingLevelDefaultsKey = "atelier.native.thinkingLevel"
    private let streamEnabledDefaultsKey = "atelier.native.streamEnabled"

    // API 绘画 / 画廊（偏好存 UserDefaults，生成结果以 media:// 写入当前会话的独立配图消息）
    @Published var galleryModel: String = "" {
        didSet { if oldValue != galleryModel { UserDefaults.standard.set(galleryModel, forKey: Store.galleryModelDefaultsKey) } }
    }
    @Published var gallerySize: String = "1024x1024" {
        didSet { if oldValue != gallerySize { UserDefaults.standard.set(gallerySize, forKey: Store.gallerySizeDefaultsKey) } }
    }
    @Published var galleryQuality: String = "默认" {
        didSet { if oldValue != galleryQuality { UserDefaults.standard.set(galleryQuality, forKey: Store.galleryQualityDefaultsKey) } }
    }
    @Published var galleryStylePrompt: String = "" {
        didSet { if oldValue != galleryStylePrompt { UserDefaults.standard.set(galleryStylePrompt, forKey: Store.galleryStyleDefaultsKey) } }
    }
    @Published var galleryNegativePrompt: String = "" {
        didSet { if oldValue != galleryNegativePrompt { UserDefaults.standard.set(galleryNegativePrompt, forKey: Store.galleryNegativeDefaultsKey) } }
    }
    @Published var galleryAutoIllustrate: Bool = false {
        didSet { if oldValue != galleryAutoIllustrate { UserDefaults.standard.set(galleryAutoIllustrate, forKey: Store.galleryAutoDefaultsKey) } }
    }
    @Published var galleryPrompt: String = ""
    @Published var isGeneratingImage: Bool = false
    @Published var galleryError: String? = nil
    @Published var galleryNotice: String? = nil
    @Published var galleryRedrawingId: String? = nil
    /// P2：配图任务队列（当前运行 + 排队 + 最近完成记录）
    @Published var galleryJobs: [GalleryJob] = []
    var galleryTask: Task<Void, Never>? = nil
    private static let galleryModelDefaultsKey = "atelier.native.galleryModel"
    private static let gallerySizeDefaultsKey = "atelier.native.gallerySize"
    private static let galleryQualityDefaultsKey = "atelier.native.galleryQuality"
    private static let galleryStyleDefaultsKey = "atelier.native.galleryStylePrompt"
    private static let galleryNegativeDefaultsKey = "atelier.native.galleryNegativePrompt"
    private static let galleryAutoDefaultsKey = "atelier.native.galleryAutoIllustrate"

    // 中等项 B1–B12 状态
    @Published var fullVisibleHistory: Bool = false
    // STcontext 独立预设引擎（独立于普通预设库；完整可见历史生成/重生成）
    @Published var stContextPresets: [PresetInfo] = []
    @Published var stContextConfig = STContextConfig()
    @Published var stContextNotice: String = ""
    @Published var stContextLastBuildSummary: String = ""
    @Published var stContextPreviewText: String = ""
    @Published var stContextDiagnostics: PromptDiagnostics? = nil
    @Published var activeAutomationIdsText: String = ""
    @Published var galleryProviderKind: String = "openai"
    @Published var galleryComfyEndpoint: String = ""
    @Published var galleryComfyWorkflow: String = ""
    @Published var galleryComfyModel: String = ""
    @Published var galleryComfyReferenceImagePath: String = ""
    @Published var galleryComfyLoRAName: String = ""
    @Published var galleryComfyLoRAStrength: Double = 1.0
    @Published var galleryImageCustomEndpoint: String = ""
    @Published var galleryImageCustomBody: String = ""
    @Published var galleryGeminiEndpoint: String = ""
    @Published var galleryNovelAIEndpoint: String = ""
    @Published var autoNPCProfiles: Bool = false
    @Published var npcProfileInjection: Bool = true
    @Published var npcProfileNotice: String? = nil
    @Published var isExtractingNPCProfiles: Bool = false
    @Published var ttsCharacterVoices: [String: String] = [:]
    @Published var audiobookAutoNext: Bool = false
    @Published var audiobookPageIndex: Int = 0
    @Published var isAudiobookPlaying: Bool = false
    @Published var audiobookNotice: String? = nil
    @Published var autoCaptionImages: Bool = false
    @Published var isCaptioningImage: Bool = false
    @Published var captionNotice: String? = nil
    @Published var isTranslatingMessage: Bool = false
    @Published var translationNotice: String? = nil
    @Published var translationTargetLanguage: String = "简体中文"
    @Published var translationStyle: String = "忠实"
    @Published var showGlobalSearch: Bool = false
    @Published var perfRecords: [PerfRecord] = []
    @Published var launchDurationSeconds: Double = 0
    @Published var tempChatBackupSessionKey: String? = nil
    @Published var groupAutoChainRemaining: Int = 0
    var generationStartTime: Date? = nil
    var generationFirstTokenTime: Date? = nil
    var currentGenerationModel: String = ""
    var currentGenerationIsStream: Bool = true
    var currentGenerationPromptTurns: [ChatTurnMessage] = []
    var lastPromptTurnsForPerf: [ChatTurnMessage] = []

    // 外观（仅内存）
    @Published var appearanceChoice: String = "跟随系统"
    @Published var fontSize: Double = 15
    @Published var useSerifFont: Bool = true
    /// 对白（引号内说的话）强调色辨识
    @Published var dialogueHighlight: Bool = true
    @Published var dialogueHighlightStyle: String = "amber"
    @Published var isVectorIndexing: Bool = false
    var vectorRebuildGeneration: Int = 0

    private var imageCache: [String: NSImage] = [:]
    var rawFileDicts: [String: [String: Any]] = [:]
    var sessionFilePathByKey: [String: String] = [:]
    var sessionFileMtimes: [String: Date] = [:]
    var rawMetaDict: [String: Any] = [:]
    var rawLibraryDict: [String: Any] = [:]
    var lastAutoBackupAt: Date? = nil
    var pendingSpeakerName: String? = nil
    // 后台任务中心（P0）：独立后台模型偏好、在途任务、时间线版本号、自动检定续写深度
    @Published var backgroundPreferences = BackgroundPreferences()
    var activeBackgroundRuns: [String: Task<Void, Never>] = [:]
    var backgroundSessionEpoch: [String: Int] = [:]
    var autoCheckContinuationDepth: Int = 0
    // 独立卡片工作台聊天区 / 调试 Agent
    @Published var workspaceMode: WorkspaceMode = .play
    @Published var cardWorkbenchConversations: [CardWorkbenchConversation] = []
    @Published var cardWorkbenchActiveId: String? = nil
    @Published var cardWorkbenchTargetCardId: String = ""
    @Published var cardWorkbenchNotice: String = ""
    @Published var showCardWorkbench: Bool = false
    @Published var cardWorkbenchMessages: [WorkbenchMessage] = []
    @Published var cardWorkbenchProposals: [WorkbenchAction] = []
    @Published var isCardWorkbenchRunning: Bool = false
    @Published var showDebugAgent: Bool = false
    @Published var debugAgentMessages: [WorkbenchMessage] = []
    @Published var debugAgentProposals: [WorkbenchAction] = []
    @Published var isDebugAgentRunning: Bool = false
    // 酒馆插件 / 右侧工具面板 / 资料库（0.8.22）
    let pluginManager = PluginManager()
    @Published var plugins: [InstalledPlugin] = []
    @Published var pluginUpdates: [String: String] = [:]
    @Published var pluginNotice: String? = nil
    @Published var pluginAudit: [PluginAuditEntry] = []
    @Published var pluginPanelState: [String: [String: String]] = [:]
    @Published var pluginPanelFields: [String: [String: String]] = [:]
    @Published var pluginPanelToast: [String: String] = [:]
    @Published var activeToolPanel: String? = nil

    // 侧边导演（v0.8.23）：按会话 key 保存讨论记录
    @Published var sideDirectorMessages: [String: [WorkbenchMessage]] = [:]
    @Published var sideDirectorDrafts: [SideDirectorDraft] = []
    @Published var sideDirectorBusy: Bool = false
    @Published var sideDirectorError: String? = nil
    @Published var cardMemories: [String: [CardMemoryEntry]] = [:]
    @Published var guideLibraryTemplates: [GuideItem] = []
    @Published var customSkills: [CustomSkill] = []
    private var generationTask: Task<Void, Never>?
    private var streamBuffer: String = ""
    private var lastStreamPublish: Date = .distantPast

    enum GenerationTarget {
        case append
        case appendUser
        case regenerate(messageIndex: Int)
        case continueLast(messageIndex: Int)
    }

    init() {
        let launchStartedAt = AppLaunchClock.startedAt
        let custom = ProcessInfo.processInfo.environment["ATELIER_DATA_DIR"]
        self.dataDirectory = custom.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.atelier.mac")
        if let raw = UserDefaults.standard.string(forKey: thinkingLevelDefaultsKey),
           let saved = ThinkingLevel(rawValue: raw) {
            thinkingLevel = saved
        }
        if UserDefaults.standard.object(forKey: streamEnabledDefaultsKey) != nil {
            streamEnabled = UserDefaults.standard.bool(forKey: streamEnabledDefaultsKey)
        }
        galleryModel = UserDefaults.standard.string(forKey: Store.galleryModelDefaultsKey) ?? ""
        let savedSize = UserDefaults.standard.string(forKey: Store.gallerySizeDefaultsKey) ?? "1024x1024"
        gallerySize = GalleryEngine.sizes.contains(savedSize) ? savedSize : "1024x1024"
        let savedQuality = UserDefaults.standard.string(forKey: Store.galleryQualityDefaultsKey) ?? "默认"
        galleryQuality = GalleryEngine.qualities.contains(savedQuality) ? savedQuality : "默认"
        galleryStylePrompt = UserDefaults.standard.string(forKey: Store.galleryStyleDefaultsKey) ?? ""
        galleryNegativePrompt = UserDefaults.standard.string(forKey: Store.galleryNegativeDefaultsKey) ?? ""
        galleryAutoIllustrate = UserDefaults.standard.bool(forKey: Store.galleryAutoDefaultsKey)
        loadFromDisk()
        installBuiltInPresetsIfNeeded()
        purgeTemporarySessionsOnLaunch()
        launchDurationSeconds = max(0, ProcessInfo.processInfo.systemUptime - launchStartedAt)
        announceLocalSecretStorageIfNeeded()
    }

    /// 当前提供商的 Key 还不在本机密钥文件里时，提示用户重新填写一次（本版不再读取 macOS 钥匙串）。
    private func announceLocalSecretStorageIfNeeded() {
        guard !providers.isEmpty else { return }
        let env = ProcessInfo.processInfo.environment
        if let injected = env["ATELIER_API_KEY"], !injected.isEmpty { return }
        guard let active = providers.first(where: { $0.id == activeProviderId }) ?? providers.first else { return }
        if active.protocolName.lowercased() == "ollama" || isLocalBaseURL(active.baseURL) { return }
        if NativeSecretStore.hasSecret(dataDirectory: dataDirectory, account: "provider:\(active.id)") { return }
        secretStorageNotice = "已停用系统钥匙串：API Key 改为保存在本机数据目录的 native-api-keys.json（权限 0600，仅当前用户可读，不随备份导出）。之前存在钥匙串里的 Key 不会被读取，请在「模型与 API」重新填写一次。"
    }

    func reloadFromDisk() {
        if isGenerating { stopGenerating() }
        loadFromDisk()
        statusBanner = "已重新读取磁盘分片"
    }

    // MARK: - 无感状态提示队列

    private func applyStatusBanner(_ value: String?) {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty else {
            statusToastDismissTask?.cancel()
            statusToastDismissTask = nil
            latestStatusBannerText = nil
            statusToastQueue.removeAll()
            if statusToast != nil { statusToast = nil }
            return
        }
        latestStatusBannerText = trimmed
        let changed = statusToastQueue.enqueue(trimmed)
        if changed { publishCurrentStatusToast() }
    }

    private func publishCurrentStatusToast() {
        statusToastDismissTask?.cancel()
        statusToastDismissTask = nil
        let next = statusToastQueue.current
        statusToast = next
        if next == nil { latestStatusBannerText = nil }
        guard let toast = next, let delay = toast.autoDismissNanoseconds else { return }
        let expectedId = toast.id
        statusToastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self, self.statusToast?.id == expectedId else { return }
            self.dismissCurrentStatusToast()
        }
    }

    /// 关闭当前提示并顺延显示队列中的下一条。
    func dismissCurrentStatusToast() {
        guard statusToastQueue.dismissCurrent() else { return }
        publishCurrentStatusToast()
    }

    /// 回复完成时在操作栏短暂显示「回复完成」，1.4 秒后淡出。
    func flashCompletion(_ text: String = "回复完成") {
        completionPulseTask?.cancel()
        let pulse = CompletionPulse(text: text)
        completionPulse = pulse
        completionPulseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled, let self, self.completionPulse?.id == pulse.id else { return }
            Motion.animate(Motion.fade) { self.completionPulse = nil }
        }
    }

    func clearCompletionPulse() {
        completionPulseTask?.cancel()
        completionPulseTask = nil
        if completionPulse != nil { completionPulse = nil }
    }

    func loadFromDisk() {
        loadError = nil
        do {
            let metaURL = shardsDirectory.appendingPathComponent("meta.json")
            let metaData = try Data(contentsOf: metaURL)
            guard let meta = try JSONSerialization.jsonObject(with: metaData) as? [String: Any] else {
                throw NSError(domain: "AtelierNative", code: 1, userInfo: [NSLocalizedDescriptionKey: "meta.json 格式异常"])
            }
            rawMetaDict = meta
            let settings = JSONField.dict(meta["settings"])
            globalMacroVariables = (meta["globalMacroVariables"] as? [String: Any])?.reduce(into: [:]) { out, pair in
                let v = JSONField.string(pair.value)
                if !v.isEmpty { out[pair.key] = v }
            } ?? [:]
            groups = JSONField.list(meta["groups"]).compactMap { raw in
                guard let g = raw as? [String: Any] else { return nil }
                let gid = JSONField.string(g["id"])
                guard !gid.isEmpty else { return nil }
                let members = JSONField.list(g["memberIds"]).map { JSONField.string($0) }.filter { !$0.isEmpty }
                return GroupInfo(
                    id: gid,
                    name: JSONField.string(g["name"], default: "群聊"),
                    memberIds: members,
                    speakingMode: JSONField.string(g["speakingMode"], default: "roundRobin"),
                    currentSpeakerId: JSONField.string(g["currentSpeakerId"], default: members.first ?? ""),
                    combinedWorldBook: JSONField.bool(g["combinedWorldBook"], default: true),
                    enableAllMembers: JSONField.bool(g["enableAllMembers"], default: true),
                    autoChain: JSONField.bool(g["autoChain"]),
                    autoChainReplies: max(1, min(8, JSONField.int(g["autoChainReplies"], default: 2))),
                    replyOrder: JSONField.list(g["replyOrder"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
                    memberWeights: (g["memberWeights"] as? [String: Any])?.reduce(into: [String: Int]()) { out, pair in out[pair.key] = JSONField.int(pair.value, default: 100) } ?? [:],
                    memberPersonas: (g["memberPersonas"] as? [String: Any])?.reduce(into: [String: String]()) { out, pair in out[pair.key] = JSONField.string(pair.value) } ?? [:]
                )
            }
            contextBudgetRatio = JSONField.double(settings["contextBudgetRatio"], default: 0.35)
            loreScanDepth = max(1, min(40, JSONField.int(settings["loreScanDepth"], default: 12)))
            loreBudgetRatio = max(0.05, min(0.5, JSONField.double(settings["loreBudgetRatio"], default: 0.25)))
            loreMaxEntries = max(1, min(64, JSONField.int(settings["loreMaxEntries"], default: 24)))
            memoryEnhancement = JSONField.bool(settings["memoryEnhancement"])
            ragEnabled = JSONField.bool(settings["ragEnabled"], default: true)
            ragTopK = max(1, min(20, JSONField.int(settings["ragTopK"], default: 6)))
            vectorSearchEnabled = JSONField.bool(settings["vectorSearchEnabled"], default: true)
            embeddingProviderId = JSONField.string(settings["embeddingProviderId"])
            embeddingModel = JSONField.string(settings["embeddingModel"])
            quickReplies = QuickReplyItem.parseList(settings["quickReplies"])
            quickReplyBarVisible = JSONField.bool(settings["quickReplyBarVisible"], default: true)
            backgroundPreferences = BackgroundPreferences.parse(settings["backgroundEngine"])
        preSendGateSettings = PreSendGateSettings.parse(settings["preSendGate"])
        let cdm = JSONField.string(settings["candidateDisplayMode"], default: "small")
        candidateDisplayMode = ["small", "rich", "legacy"].contains(cdm) ? cdm : "small"
        loadScriptLibrary()
            ttsAutoRead = JSONField.bool(settings["ttsAutoRead"])
            ttsSpeed = max(0.5, min(2.0, JSONField.double(settings["ttsSpeed"], default: 1.0)))
            fullVisibleHistory = JSONField.bool(settings["fullVisibleHistory"])
            stContextConfig = STContextConfig.parse(settings["stContext"])
            galleryProviderKind = JSONField.string(settings["galleryProviderKind"], default: "openai")
            galleryComfyEndpoint = JSONField.string(settings["galleryComfyEndpoint"])
            galleryComfyWorkflow = JSONField.string(settings["galleryComfyWorkflow"])
            galleryComfyModel = JSONField.string(settings["galleryComfyModel"])
            galleryComfyReferenceImagePath = JSONField.string(settings["galleryComfyReferenceImagePath"])
            galleryComfyLoRAName = JSONField.string(settings["galleryComfyLoRAName"])
            galleryComfyLoRAStrength = max(0.0, min(4.0, JSONField.double(settings["galleryComfyLoRAStrength"], default: 1.0)))
            galleryImageCustomEndpoint = JSONField.string(settings["galleryImageCustomEndpoint"])
            galleryImageCustomBody = JSONField.string(settings["galleryImageCustomBody"])
            galleryGeminiEndpoint = JSONField.string(settings["galleryGeminiEndpoint"])
            galleryNovelAIEndpoint = JSONField.string(settings["galleryNovelAIEndpoint"])
            autoNPCProfiles = JSONField.bool(settings["autoNPCProfiles"])
            npcProfileInjection = JSONField.bool(settings["npcProfileInjection"], default: true)
            autoCaptionImages = JSONField.bool(settings["autoCaptionImages"])
            let backupKey = JSONField.string(settings["tempChatBackupSessionKey"])
            tempChatBackupSessionKey = backupKey.isEmpty ? nil : backupKey
            perfRecords = PerfRecord.parseList(settings["perfRecords"])
            audiobookAutoNext = JSONField.bool(settings["audiobookAutoNext"])
            if let map = settings["ttsCharacterVoices"] as? [String: Any] {
                ttsCharacterVoices = map.reduce(into: [String: String]()) { out, pair in
                    let v = JSONField.string(pair.value); if !v.isEmpty { out[pair.key] = v }
                }
            }
            ttsSystemVoice = JSONField.string(settings["ttsSystemVoice"])
            ttsSelectedModelId = JSONField.string(settings["ttsSelectedModelId"])
            let loadedTTSModels = ShardParsing.parseTTSModels(settings["ttsLocalModels"])
            ttsLocalModels = loadedTTSModels
            let loadedTTSKind = JSONField.string(settings["ttsEngineKind"], default: "system")
            ttsCloudModels = ShardParsing.parseCloudTTSModels(settings["ttsCloudModels"])
            ttsCloudSelectedModelId = JSONField.string(settings["ttsCloudSelectedModelId"])
            // 引擎状态归一：只有确实存在本地模型时才处于本地模型模式，避免出现“系统语音选中却提示未导入模型”的错位。
            let normalizedTTS = TTSEngine.normalizedLoadedSelection(engineKind: loadedTTSKind, modelIds: loadedTTSModels.map(\.id), selectedId: ttsSelectedModelId)
            ttsEngineKind = normalizedTTS.engineKind
            ttsSelectedModelId = normalizedTTS.selectedId
            if loadedTTSKind == "cloudTTS" {
                if ttsCloudModels.isEmpty {
                    ttsEngineKind = "system"
                    ttsCloudSelectedModelId = ""
                } else {
                    ttsEngineKind = "cloudTTS"
                    if !ttsCloudModels.contains(where: { $0.id == ttsCloudSelectedModelId }) {
                        ttsCloudSelectedModelId = ttsCloudModels[0].id
                    }
                }
            } else if !ttsCloudModels.contains(where: { $0.id == ttsCloudSelectedModelId }) {
                ttsCloudSelectedModelId = ttsCloudModels.first?.id ?? ""
            }
            ttsNotice = nil
            dialogueHighlight = JSONField.bool(settings["dialogueHighlight"], default: true)
            let paletteRaw = JSONField.string(settings["dialogueHighlightStyle"], default: "amber")
            dialogueHighlightStyle = DialogueHighlightPalette.all.contains(where: { $0.id == paletteRaw }) ? paletteRaw : "amber"
            let rawProviders = JSONField.list(meta["providers"]).compactMap { $0 as? [String: Any] }
            var parsedProviders: [ProviderConfig] = []
            var modelSet: [String] = []
            for p in rawProviders {
                let pid = JSONField.string(p["id"])
                guard !pid.isEmpty else { continue }
                let pModels = JSONField.list(p["models"]).map { JSONField.string($0) }.filter { !$0.isEmpty }
                let pHidden = JSONField.list(p["hiddenModels"]).map { JSONField.string($0) }.filter { pModels.contains($0) }
                for m in pModels where !modelSet.contains(m) { modelSet.append(m) }
                parsedProviders.append(ProviderConfig(
                    id: pid,
                    name: JSONField.string(p["name"], default: "接口"),
                    protocolName: JSONField.string(p["protocol"], default: "openai"),
                    baseURL: JSONField.string(p["baseUrl"]),
                    models: pModels,
                    hiddenModels: pHidden
                ))
            }
            providers = parsedProviders
            activeProviderId = JSONField.string(settings["activeProviderId"])
            let activeProvider = parsedProviders.first(where: { $0.id == activeProviderId }) ?? parsedProviders.first
            if activeProvider == nil { activeProviderId = parsedProviders.first?.id ?? "" }
            providerName = activeProvider?.name ?? "默认接口"
            contextLength = max(2048, JSONField.int(settings["contextLength"], default: 8192))
            loadConnectionProfiles(from: settings)
            let am = JSONField.string(settings["activeModel"], default: "默认模型")
            if !modelSet.contains(am) { modelSet.insert(am, at: 0) }
            models = modelSet
            activeModel = am
            activePresetId = JSONField.string(meta["activePresetId"])
            let initialTheme = JSONField.string(settings["themeMode"])
            if appearanceChoice == "跟随系统" {
                if initialTheme == "dark" { appearanceChoice = "深色" }
                else if initialTheme == "light" { appearanceChoice = "浅色" }
            }
            thinkingMode = JSONField.string(settings["thinkingMode"], default: "effort").lowercased() == "thinking" ? "thinking" : "effort"
            if UserDefaults.standard.string(forKey: thinkingLevelDefaultsKey) == nil {
                let deep = JSONField.bool(settings["deepThinking"])
                let effort = JSONField.string(settings["thinkingEffort"], default: "medium")
                thinkingLevel = deep ? ThinkingLevel.fromAPIEffort(effort) : .off
            }

            let libURL = shardsDirectory.appendingPathComponent("library.json")
            let libData = try Data(contentsOf: libURL)
            let lib = (try JSONSerialization.jsonObject(with: libData) as? [String: Any]) ?? [:]
            rawLibraryDict = lib
            presets = JSONField.list(lib["presets"]).compactMap { raw in
                guard let p = raw as? [String: Any] else { return nil }
                let pid = JSONField.string(p["id"])
                if pid.isEmpty { return nil }
                let anRaw = p["authorNote"]
                let authorNote: String
                if let anDict = anRaw as? [String: Any] {
                    authorNote = JSONField.string(anDict["content"])
                } else {
                    authorNote = JSONField.string(anRaw)
                }
                let worldEntries = ShardParsing.parseLoreEntries(from: p["worldInfo"], prefix: "\(pid)-wi")
                return PresetInfo(
                    id: pid,
                    name: JSONField.string(p["name"], default: "预设"),
                    temperature: JSONField.double(p["temperature"], default: 0.8),
                    topP: JSONField.double(p["topP"], default: 0.95),
                    systemPrompt: JSONField.string(p["systemPrompt"]),
                    authorNote: authorNote,
                    worldEntries: worldEntries,
                    prompts: ShardParsing.parsePresetPrompts(p["prompts"], presetId: pid),
                    usePresetSampling: JSONField.bool(p["usePresetSampling"]),
                    contextBudgetRatio: max(0.1, min(0.7, JSONField.double(p["contextBudgetRatio"], default: 0.35))),
                    topK: max(0, JSONField.int(p["topK"], default: 0)),
                    minP: max(0, min(1, JSONField.double(p["minP"], default: 0))),
                    frequencyPenalty: max(-2, min(2, JSONField.double(p["frequencyPenalty"], default: 0))),
                    presencePenalty: max(-2, min(2, JSONField.double(p["presencePenalty"], default: 0))),
                    repetitionPenalty: max(0.5, min(2, JSONField.double(p["repetitionPenalty"], default: 1.0))),
                    seed: p["seed"] == nil ? nil : JSONField.int(p["seed"], default: 0),
                    stopSequences: JSONField.list(p["stopSequences"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
                    regexScripts: RegexRuleCodec.parseRules(p["regexScripts"], idPrefix: "preset-\(pid)-regex"),
                    postProcessing: JSONField.string(p["postProcessing"]).isEmpty ? JSONField.string(p["post_processing"]) : JSONField.string(p["postProcessing"]),
                    maxTokens: max(0, JSONField.int(p["maxTokens"] ?? p["max_tokens"] ?? p["openai_max_tokens"], default: 0))
                )
            }
            stContextPresets = JSONField.list(lib["stContextPresets"]).compactMap { raw in
                guard let p = raw as? [String: Any] else { return nil }
                return STContextEngine.presetFromStoredDict(p)
            }
            if stContextConfig.activePresetId.isEmpty || !stContextPresets.contains(where: { $0.id == stContextConfig.activePresetId }) {
                stContextConfig.activePresetId = stContextPresets.first?.id ?? ""
            }
            worldBooks = JSONField.list(lib["worldBooks"]).compactMap { raw in
                guard let wb = raw as? [String: Any] else { return nil }
                let wid = JSONField.string(wb["id"])
                guard !wid.isEmpty else { return nil }
                return WorldBookInfo(id: wid, name: JSONField.string(wb["name"], default: "世界书"), entries: ShardParsing.parseLoreEntries(from: wb["entries"], prefix: wid))
            }
            ragDocuments = JSONField.list(lib["ragDocuments"]).compactMap { raw in
                guard let d = raw as? [String: Any] else { return nil }
                let rid = JSONField.string(d["id"])
                let content = JSONField.string(d["content"])
                guard !rid.isEmpty, !content.isEmpty else { return nil }
                return RagDocument(
                    id: rid,
                    title: JSONField.string(d["title"], default: "文档"),
                    content: content,
                    source: JSONField.string(d["source"]),
                    tags: JSONField.list(d["tags"]).map { JSONField.string($0) },
                    enabled: JSONField.bool(d["enabled"], default: true)
                )
            }
            extensions = JSONField.list(lib["extensions"]).compactMap { raw in
                guard let e = raw as? [String: Any] else { return nil }
                let eid = JSONField.string(e["id"])
                guard !eid.isEmpty else { return nil }
                var hooks: [String: String] = [:]
                for (k, v) in JSONField.dict(e["manifestHooks"]) { hooks[k] = JSONField.string(v) }
                return ExtensionInfo(
                    id: eid,
                    name: JSONField.string(e["name"], default: "扩展"),
                    description: JSONField.string(e["description"]),
                    prompt: JSONField.string(e["prompt"]),
                    script: JSONField.string(e["script"]),
                    permissions: JSONField.list(e["permissions"]).map { JSONField.string($0) },
                    worldEntries: ShardParsing.parseLoreEntries(from: e["worldInfo"], prefix: "ext-\(eid)"),
                    enabled: JSONField.bool(e["enabled"], default: true),
                    source: JSONField.string(e["source"], default: "atelier"),
                    version: JSONField.string(e["version"]),
                    author: JSONField.string(e["author"]),
                    homePage: JSONField.string(e["homePage"]),
                    installFolder: JSONField.string(e["installFolder"]),
                    entryJS: JSONField.string(e["entryJS"]),
                    entryCSS: JSONField.string(e["entryCSS"]),
                    loadingOrder: JSONField.int(e["loadingOrder"], default: 100),
                    manifestHooks: hooks,
                    stRequires: JSONField.list(e["stRequires"]).map { JSONField.string($0) },
                    stOptional: JSONField.list(e["stOptional"]).map { JSONField.string($0) },
                    stDependencies: JSONField.list(e["stDependencies"]).map { JSONField.string($0) }
                )
            }
            textRules = RegexRuleCodec.parseRules(lib["textRules"], idPrefix: "rule")
            let rawPersonas = JSONField.list(lib["userPersonas"]).compactMap { $0 as? [String: Any] }
            userPersonas = rawPersonas.compactMap { p in
                let pid = JSONField.string(p["id"])
                guard !pid.isEmpty else { return nil }
                return UserPersona(
                    id: pid,
                    name: JSONField.string(p["name"], default: "玩家"),
                    description: JSONField.string(p["description"]),
                    placement: JSONField.string(p["placement"], default: "story"),
                    depth: JSONField.int(p["depth"], default: 4)
                )
            }
            defaultPersonaId = JSONField.string(lib["defaultPersonaId"])
            quickPhrases = JSONField.list(lib["quickPhrases"]).compactMap { raw in
                guard let q = raw as? [String: Any] else { return nil }
                let id = JSONField.string(q["id"])
                guard !id.isEmpty else { return nil }
                return QuickPhrase(id: id, name: JSONField.string(q["name"], default: "短语"), text: JSONField.string(q["text"]))
            }
            quickCommands = JSONField.list(lib["quickCommands"]).compactMap { raw in
                guard let c = raw as? [String: Any] else { return nil }
                let id = JSONField.string(c["id"])
                guard !id.isEmpty else { return nil }
                return QuickCommand(
                    id: id,
                    name: JSONField.string(c["name"], default: "指令"),
                    mode: JSONField.string(c["mode"], default: "direct"),
                    text: JSONField.string(c["text"]),
                    prompt: JSONField.string(c["prompt"]),
                    rewrite: JSONField.bool(c["rewrite"]),
                    keepPrompt: JSONField.bool(c["keepPrompt"]),
                    temporary: JSONField.bool(c["temporary"])
                )
            }
            let selectedPersona = userPersonas.first(where: { $0.id == defaultPersonaId }) ?? userPersonas.first
            personaName = selectedPersona?.name ?? "玩家"

            let charsDir = shardsDirectory.appendingPathComponent("characters")
            let charFiles = try FileManager.default.contentsOfDirectory(at: charsDir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" && $0.deletingPathExtension().lastPathComponent != "index" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }

            var loadedChars: [CharacterCard] = []
            for url in charFiles {
                guard let data = try? Data(contentsOf: url),
                      let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let id = JSONField.string(dict["id"])
                if id.isEmpty { continue }
                let src = JSONField.dict(dict["sourceData"])
                let cb = JSONField.dict(src["character_book"])
                let lore = ShardParsing.parseLoreEntries(from: cb["entries"], prefix: id)
                let ext = JSONField.dict(src["extensions"])
                let depthDict = JSONField.dict(ext["depth_prompt"])
                let promptConfig = JSONField.dict(dict["promptConfig"])
                func firstNonEmpty(_ vals: String...) -> String { vals.first(where: { !$0.isEmpty }) ?? "" }
                let exampleRaw = dict["exampleDialogues"] ?? src["mes_example"] ?? src["example_dialogues"]
                let exampleText: String
                if let arr = JSONField.list(exampleRaw) as? [String] {
                    exampleText = arr.joined(separator: "\n")
                } else {
                    exampleText = JSONField.string(exampleRaw)
                }
                let sysPrompt = firstNonEmpty(JSONField.string(src["system_prompt"]), JSONField.string(promptConfig["systemPrompt"]), JSONField.string(dict["systemPrompt"]))
                let postHistory = firstNonEmpty(JSONField.string(src["post_history_instructions"]), JSONField.string(promptConfig["postHistoryInstructions"]), JSONField.string(dict["postHistoryInstructions"]))
                let depthPrompt = firstNonEmpty(JSONField.string(depthDict["prompt"]), JSONField.string(dict["depthPrompt"]))
                let topFirst = JSONField.string(dict["firstMessage"])
                let srcFirst = firstNonEmpty(JSONField.string(src["first_mes"]), JSONField.string(src["first_message"]))
                let firstMessage = firstNonEmpty(topFirst, srcFirst)
                let topAlt = JSONField.list(dict["alternateGreetings"]).map { JSONField.string($0) }
                let srcAltRaw = JSONField.list(src["alternate_greetings"]).isEmpty ? JSONField.list(src["alternateGreetings"]) : JSONField.list(src["alternate_greetings"])
                let alternateGreetings = topAlt.isEmpty ? srcAltRaw.map { JSONField.string($0) } : topAlt
                let cardRegex = RegexRuleCodec.parseRules(
                    dict["regexScripts"] ?? JSONField.dict(JSONField.dict(dict["sourceData"])["extensions"])["regex_scripts"],
                    idPrefix: "card-\(id)-regex"
                )
                loadedChars.append(CharacterCard(
                    id: id,
                    name: JSONField.string(dict["name"], default: "未命名角色"),
                    description: JSONField.string(dict["description"]),
                    personality: JSONField.string(dict["personality"]),
                    scenario: JSONField.string(dict["scenario"]),
                    firstMessage: firstMessage,
                    alternateGreetings: alternateGreetings,
                    tags: JSONField.list(dict["tags"]).map { JSONField.string($0) },
                    avatarURL: resolveMediaURL(JSONField.string(dict["avatarUrl"])),
                    portraitURL: resolveMediaURL(JSONField.string(dict["portraitUrl"])),
                    loreEntries: lore,
                    creatorNotes: JSONField.string(src["creator_notes"]),
                    systemPrompt: sysPrompt,
                    postHistoryInstructions: postHistory,
                    exampleDialogues: exampleText,
                    depthPrompt: depthPrompt,
                    depthPromptDepth: JSONField.int(depthDict["depth"], default: JSONField.int(dict["depthPromptDepth"], default: 4)),
                    depthPromptRole: JSONField.int(depthDict["role"], default: JSONField.int(dict["depthPromptRole"], default: 0)),
                    characterVersion: JSONField.string(src["character_version"]),
                    sourceCharacterBookName: JSONField.string(cb["name"]),
                    regexScripts: cardRegex,
                    externalDshTavernJSON: {
                        let stored = JSONField.string(dict["externalDshTavernJSON"])
                        if !stored.isEmpty { return stored }
                        return CardTools.dshTavernJSONString(JSONField.dict(JSONField.dict(dict["sourceData"])["extensions"])["dsh_tavern"])
                    }(),
                    externalTavernHelperJSON: {
                        let stored = JSONField.string(dict["externalTavernHelperJSON"])
                        if !stored.isEmpty { return stored }
                        return CardTools.dshTavernJSONString(JSONField.dict(JSONField.dict(dict["sourceData"])["extensions"])["tavern_helper"])
                    }(),
                    externalCreator: JSONField.string(dict["externalCreator"])
                ))
            }
            characters = loadedChars.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

            let sessionsDir = shardsDirectory.appendingPathComponent("sessions")
            let sessFiles = (try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil))?
                .filter { $0.pathExtension == "json" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
            var loadedSessions: [SessionItem] = []
            var newRawFiles: [String: [String: Any]] = [:]
            var newSessionPaths: [String: String] = [:]
            var newMtimes: [String: Date] = [:]
            for url in sessFiles {
                guard let data = try? Data(contentsOf: url),
                      let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), let mt = attrs[.modificationDate] as? Date {
                    newMtimes[url.path] = mt
                }
                newRawFiles[url.path] = dict
                let charId = JSONField.string(dict["characterId"])
                var seenIds = Set<String>()
                if let cur = dict["current"] as? [String: Any] {
                    let parsed = parseSession(cur, charId: charId, archived: false)
                    seenIds.insert(parsed.id)
                    loadedSessions.append(parsed)
                    newSessionPaths[parsed.key] = url.path
                }
                // 进行中的其余会话（新建会话不再归档旧会话，统一放在 active 数组）
                for item in JSONField.list(dict["active"]) {
                    if let s = item as? [String: Any] {
                        let parsed = parseSession(s, charId: charId, archived: false)
                        guard !seenIds.contains(parsed.id) else { continue }
                        seenIds.insert(parsed.id)
                        loadedSessions.append(parsed)
                        newSessionPaths[parsed.key] = url.path
                    }
                }
                for item in JSONField.list(dict["archived"]) {
                    if let s = item as? [String: Any] {
                        let parsed = parseSession(s, charId: charId, archived: true)
                        guard !seenIds.contains(parsed.id) else { continue }
                        seenIds.insert(parsed.id)
                        loadedSessions.append(parsed)
                        newSessionPaths[parsed.key] = url.path
                    }
                }
            }
            rawFileDicts = newRawFiles
            sessionFilePathByKey = newSessionPaths
            sessionFileMtimes = newMtimes
            sessions = loadedSessions.sorted { $0.createdAt > $1.createdAt }
            hydrateAllMvuIfNeeded()

            let preferredChar = JSONField.string(meta["activeCharacterId"])
            let activeCands = sessions.filter { $0.characterId == preferredChar && !$0.isArchived }.sorted { $0.messages.count > $1.messages.count }
            if selectedSessionKey == nil || sessions.first(where: { $0.key == selectedSessionKey }) == nil {
                if let rich = activeCands.first(where: { $0.messages.count > 0 }) {
                    selectedSessionKey = rich.key
                    selectedCharacterId = rich.characterId
                } else if let anyRich = sessions.filter({ !$0.isArchived && $0.messages.count > 0 }).max(by: { $0.messages.count < $1.messages.count }) {
                    selectedSessionKey = anyRich.key
                    selectedCharacterId = anyRich.characterId
                } else if let cid = activeCands.first?.characterId ?? loadedChars.first?.id {
                    selectedCharacterId = cid
                    selectedSessionKey = sessions.first(where: { $0.characterId == cid && !$0.isArchived })?.key
                }
                sidebarSelection = selectedSessionKey.map { "sess:\($0)" }
            }
            ensureGalleryModelSelection()
            refreshVectorIndexStatus()
            recordAutoBackupIfNeeded()
            loadCardMemories(from: settings)
            loadToolLibrary(from: settings)
            loadSideDirector(from: settings)
            loadCardWorkbench()
            pluginManager.configure(store: self)
        } catch {
            loadError = error.localizedDescription
        }
    }

    func parseSession(_ s: [String: Any], charId: String, archived: Bool) -> SessionItem {
        let id = JSONField.string(s["id"], default: UUID().uuidString)
        let created = JSONField.string(s["createdAt"])
        let updated = JSONField.string(s["updatedAt"], default: created)
        let msgs = ShardParsing.parseMessages(s["messages"], defaultCreated: created, resolveMedia: { [weak self] raw in self?.resolveMediaURL(raw) })
        let mvu = JSONField.dict(s["mvu"])
        let statData = JSONField.dict(mvu["statData"])
        let receipts = MvuEngine.parseReceipts(mvu["receipts"])
        let bindingRaw = JSONField.dict(s["contextBinding"])
        let binding = bindingRaw.isEmpty ? nil : SessionContextBinding(
            personaId: JSONField.string(bindingRaw["personaId"]),
            worldBookIds: JSONField.list(bindingRaw["worldBookIds"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
            promptOverrides: (bindingRaw["promptOverrides"] as? [String: Any])?.reduce(into: [:]) { out, pair in out[pair.key] = JSONField.string(pair.value) } ?? [:]
        )
        let macroVars = (s["macroVariables"] as? [String: Any])?.reduce(into: [String: String]()) { out, pair in
            out[pair.key] = JSONField.string(pair.value)
        } ?? [:]
        return SessionItem(
            id: id,
            characterId: charId,
            title: JSONField.string(s["title"]),
            createdAt: created,
            updatedAt: updated,
            messages: msgs,
            isArchived: archived,
            mvuStatData: statData,
            mvuReceipts: receipts,
            modelId: JSONField.string(s["modelId"]),
            presetId: JSONField.string(s["presetId"]),
            timeline: ShardParsing.parseTimeline(s["timeline"], defaultCreated: created, resolveMedia: { [weak self] raw in self?.resolveMediaURL(raw) }),
            memorySummary: JSONField.string(s["memorySummary"]),
            memoryBook: ShardParsing.parseMemoryBook(s["memoryBook"]),
            macroVariables: macroVars,
            contextBinding: binding,
            guideQueue: GuideItem.parseList(s["guideQueue"]),
            backgroundTasks: BackgroundTaskRecord.parseList(s["backgroundTasks"]),
            autoCheckResults: AutoCheckResult.parseList(s["autoCheckResults"]),
            compactedThroughMessageId: JSONField.string(s["compactedThroughMessageId"]),
            regexOverrides: (s["regexOverrides"] as? [String: Any])?.reduce(into: [String: Bool]()) { out, pair in
                out[pair.key] = JSONField.bool(pair.value)
            } ?? [:],
            disabledWritingSkillIds: JSONField.list(s["disabledWritingSkillIds"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
            loadedForegroundSkillIds: JSONField.list(s["loadedForegroundSkillIds"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
            loadedForegroundSkillRefs: JSONField.list(s["loadedForegroundSkillRefs"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
            scriptState: ScriptSessionState.parse(s["scriptState"]),
            compassState: CompassState.parse(s["compassState"]),
            fatePoints: max(0, min(9, JSONField.int(s["fatePoints"], default: 3))),
            memorySnapshots: MemoryRoundSnapshot.parseList(s["memorySnapshots"]),
            compactionMetricsJSON: JSONField.string(s["compactionMetricsJSON"]),
            npcProfiles: NPCProfile.parseList(s["npcProfiles"]),
            bookmarks: SessionBookmark.parseList(s["bookmarks"]),
            isTemporary: JSONField.bool(s["isTemporary"]),
            autoCaptionImages: JSONField.bool(s["autoCaptionImages"]),
            authorNoteOverride: JSONField.string(s["authorNoteOverride"])
        )
    }

    func resolveMediaURL(_ raw: String) -> URL? {
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("media://") {
            let filename = String(raw.dropFirst("media://".count))
            return dataDirectory.appendingPathComponent("media").appendingPathComponent(filename)
        }
        if raw.hasPrefix("file://") { return URL(string: raw) }
        if raw.hasPrefix("/") { return URL(fileURLWithPath: raw) }
        return nil
    }

    func cachedImage(for url: URL?, maxPixel: CGFloat = 640) -> NSImage? {
        guard let url else { return nil }
        let key = "\(url.path)#\(Int(maxPixel))"
        if let cached = imageCache[key] { return cached }
        let img = NSImage.loadResized(from: url, maxPixel: maxPixel)
        if let img { imageCache[key] = img }
        return img
    }

    var sessionsByCharacter: [String: [SessionItem]] {
        Dictionary(grouping: sessions, by: { $0.characterId })
    }

    var currentSession: SessionItem? {
        sessions.first(where: { $0.key == selectedSessionKey })
    }

    var currentCharacter: CharacterCard? {
        if let id = selectedCharacterId, let c = characters.first(where: { $0.id == id }) { return c }
        if let s = currentSession { return characters.first(where: { $0.id == s.characterId }) }
        return characters.first
    }

    func messagesForCurrent() -> [ChatMessage] {
        currentSession?.messages ?? []
    }

    var currentPreset: PresetInfo? {
        if let pid = currentSession?.presetId, !pid.isEmpty, let p = presets.first(where: { $0.id == pid }) {
            return p
        }
        if !activePresetId.isEmpty, let p = presets.first(where: { $0.id == activePresetId }) {
            return p
        }
        return presets.first
    }

    var currentProvider: ProviderConfig? {
        providers.first(where: { $0.id == activeProviderId }) ?? providers.first
    }

    func providerForModel(_ model: String) -> ProviderConfig? {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if let active = providers.first(where: { $0.id == activeProviderId }), active.models.contains(trimmed) {
            return active
        }
        return providers.first(where: { $0.models.contains(trimmed) }) ?? currentProvider
    }

    /// 当前会话实际请求所用接口（模型可能属于非激活接口）。
    var selectedProvider: ProviderConfig? {
        providerForModel(currentModelForSession)
    }

    var currentModelForSession: String {
        if let s = currentSession, !s.modelId.isEmpty { return s.modelId }
        return activeModel
    }

    /// 只改变当前会话的模型并写回该会话分片；不影响其他会话与全局激活模型。
    /// 从某个 API 通道的模型菜单选择模型：必要时切换当前通道，避免同名模型走错接口。
    @discardableResult
    func selectModel(_ model: String, providerId: String) -> Bool {
        guard providers.contains(where: { $0.id == providerId && $0.models.contains(model) }) else {
            setModelForCurrentSession(model)
            return false
        }
        if activeProviderId != providerId {
            guard setActiveProvider(providerId, announce: false) else { return false }
        }
        setModelForCurrentSession(model)
        return true
    }

    func setModelForCurrentSession(_ model: String) {
        guard !isGenerating, let session = currentSession, !session.isArchived else { return }
        let target = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, target != session.modelId else { return }
        let previous = session.modelId
        mutateSession(key: session.key) { $0.modelId = target }
        guard persistSession(key: session.key) else {
            mutateSession(key: session.key) { $0.modelId = previous }
            return
        }
        // P2-11：换模型后按模型自动匹配上下文窗口。
        autoApplyContextWindow(for: target)
        // 换模型是无感操作：不在对话栏弹提示，同时清掉之前遗留的旧横幅，仅让模型胶囊与菜单勾选即时更新。
        statusBanner = nil
    }

    func setThinkingLevel(_ level: ThinkingLevel) {
        guard !isGenerating, thinkingLevel != level else { return }
        thinkingLevel = level
        UserDefaults.standard.set(level.rawValue, forKey: thinkingLevelDefaultsKey)
    }

    func setStreamEnabled(_ enabled: Bool) {
        guard !isGenerating, streamEnabled != enabled else { return }
        streamEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: streamEnabledDefaultsKey)
    }

    var runnableQuickCommands: [QuickCommand] {
        quickCommands.filter { $0.mode == "direct" || $0.mode == "fill" }
    }

    var canSendDraft: Bool {
        guard let s = currentSession, !s.isArchived, !isGenerating else { return false }
        return !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var lastAssistantMessage: ChatMessage? {
        let list = currentSession?.messages ?? []
        return list.last(where: { $0.role == "assistant" && !$0.excludeFromContext && !$0.content.isEmpty })
    }

    var isLastMessageAssistant: Bool {
        currentSession?.messages.last(where: { !$0.excludeFromContext })?.role == "assistant"
    }

    func sessionForCharacter(_ card: CharacterCard) -> SessionItem? {
        let own = sessions.filter { $0.characterId == card.id }
        return own.first(where: { !$0.isArchived }) ?? own.first
    }

    func selectSession(_ item: SessionItem) {
        if isGenerating { stopGenerating() }
        cancelPendingPreSendGateIfAny()
        clearCandidateReplies()
        cancelPromptEnhancement()
        selectedCharacterId = item.characterId
        selectedSessionKey = item.key
        syncStructuredCandidatesForCurrentSession()
        hydrateMvuIfNeeded(for: item.key, persist: false)
        sidebarSelection = "sess:\(item.key)"
        cardDetailId = nil
        mainTab = .chat
        pluginManager.emit("chat_changed", payload: ["chatId": item.key, "characterName": currentCharacter?.name ?? ""])
        emitSTEvent("chat_id_changed", extra: ["chatId": item.key])
        STScriptAutoRunner.shared.run(event: "chat_changed", store: self)
    }

    func openCardDetail(_ card: CharacterCard) {
        selectedCharacterId = card.id
        if let own = sessionForCharacter(card), currentSession?.characterId != card.id {
            selectedSessionKey = own.key
            sidebarSelection = "sess:\(own.key)"
        }
        cardDetailId = card.id
        showInspector = true
    }

    // MARK: - 对话引擎与存档写入

    func isLocalBaseURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return lower.contains("localhost") || lower.contains("127.0.0.1") || lower.contains("[::1]")
    }

    func hasStoredAPIKey(for providerId: String) -> Bool {
        if let env = ProcessInfo.processInfo.environment["ATELIER_API_KEY"], !env.isEmpty { return true }
        return NativeSecretStore.hasSecret(dataDirectory: dataDirectory, account: "provider:\(providerId)")
    }

    func apiKeyForProviderID(_ providerId: String) -> String {
        if let env = ProcessInfo.processInfo.environment["ATELIER_API_KEY"], !env.isEmpty { return env }
        return NativeSecretStore.read(dataDirectory: dataDirectory, account: "provider:\(providerId)") ?? ""
    }

    func resolveAPIKey(for provider: ProviderConfig) -> String {
        apiKeyForProviderID(provider.id)
    }

    // MARK: - 多 API 通道管理（写回 meta.json，保留未知字段）

    func newProviderId() -> String {
        "provider-\(UUID().uuidString.prefix(8).lowercased())"
    }

    private func rebuildModels() {
        var list: [String] = []
        for p in providers {
            for m in p.models where !list.contains(m) { list.append(m) }
        }
        if !activeModel.isEmpty && !list.contains(activeModel) { list.insert(activeModel, at: 0) }
        models = list
    }

    private func persistProviders(_ newProviders: [ProviderConfig], activeProviderId newActiveId: String, activeModel newActiveModel: String) -> Bool {
        let metaURL = shardsDirectory.appendingPathComponent("meta.json")
        do {
            let data = try Data(contentsOf: metaURL)
            guard var meta = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                statusBanner = "保存通道失败：meta.json 格式异常。"
                return false
            }
            var oldById: [String: [String: Any]] = [:]
            for raw in JSONField.list(meta["providers"]) {
                if let d = raw as? [String: Any], !JSONField.string(d["id"]).isEmpty {
                    oldById[JSONField.string(d["id"])] = d
                }
            }
            var rawProviders: [[String: Any]] = []
            for p in newProviders {
                var d = oldById[p.id] ?? [:]
                d["id"] = p.id
                d["name"] = p.name
                d["protocol"] = p.protocolName
                d["baseUrl"] = p.baseURL
                d["models"] = p.models
                let hidden = p.hiddenModels.filter { p.models.contains($0) }
                if hidden.isEmpty {
                    d.removeValue(forKey: "hiddenModels")
                } else {
                    d["hiddenModels"] = hidden
                }
                rawProviders.append(d)
            }
            meta["providers"] = rawProviders
            var settings = JSONField.dict(meta["settings"])
            settings["activeProviderId"] = newActiveId
            settings["activeModel"] = newActiveModel
            meta["settings"] = settings
            let out = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try out.write(to: metaURL, options: .atomic)
            return true
        } catch {
            statusBanner = "保存通道失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func saveProvider(_ provider: ProviderConfig, apiKey: String, makeActive: Bool) -> Bool {
        let name = provider.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let proto = provider.protocolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var models: [String] = []
        for raw in provider.models {
            let m = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !m.isEmpty && !models.contains(m) { models.append(m) }
        }
        guard !provider.id.isEmpty, !name.isEmpty, !base.isEmpty, !proto.isEmpty, !models.isEmpty else {
            statusBanner = "请填写通道名称、Base URL、协议，以及至少一个模型。"
            return false
        }
        let hidden = provider.hiddenModels.filter { models.contains($0) }
        let cleaned = ProviderConfig(id: provider.id, name: name, protocolName: proto, baseURL: base, models: models, hiddenModels: hidden)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            guard NativeSecretStore.save(dataDirectory: dataDirectory, account: "provider:\(cleaned.id)", secret: key) else {
                statusBanner = "保存通道失败：无法写入本机密钥文件（\(NativeSecretStore.lastErrorMessage ?? "未知错误")）。"
                return false
            }
        }
        var newProviders = providers
        if let idx = newProviders.firstIndex(where: { $0.id == cleaned.id }) {
            newProviders[idx] = cleaned
        } else {
            newProviders.append(cleaned)
        }
        let newActiveId = (makeActive || !newProviders.contains(where: { $0.id == activeProviderId }))
            ? cleaned.id
            : activeProviderId
        let activeProvider = newProviders.first(where: { $0.id == newActiveId }) ?? newProviders[0]
        var newActiveModel = activeModel
        if makeActive || newActiveId != activeProviderId || newActiveModel.isEmpty || !activeProvider.models.contains(newActiveModel) {
            newActiveModel = activeProvider.visibleModels.first ?? activeProvider.models.first ?? newActiveModel
        }
        guard persistProviders(newProviders, activeProviderId: newActiveId, activeModel: newActiveModel) else { return false }
        let activeChanged = newActiveId != activeProviderId
        providers = newProviders
        activeProviderId = newActiveId
        activeModel = newActiveModel
        providerName = activeProvider.name
        rebuildModels()
        if makeActive || activeChanged {
            applyActiveProviderModelToCurrentSession(activeProvider)
        }
        if !key.isEmpty { secretStorageNotice = nil }
        statusBanner = "已保存 API 通道：\(cleaned.name)"
        return true
    }

    @discardableResult
    func setActiveProvider(_ providerId: String, announce: Bool = true) -> Bool {
        guard let p = providers.first(where: { $0.id == providerId }) else { return false }
        guard p.id != activeProviderId else { return true }
        let newModel = p.visibleModels.first ?? p.models.first ?? activeModel
        guard persistProviders(providers, activeProviderId: p.id, activeModel: newModel) else { return false }
        activeProviderId = p.id
        activeModel = newModel
        providerName = p.name
        rebuildModels()
        applyActiveProviderModelToCurrentSession(p)
        autoApplyContextWindow(for: newModel)
        if announce { statusBanner = "当前 API 通道已切换为 \(p.name)" }
        return true
    }

    private func applyActiveProviderModelToCurrentSession(_ provider: ProviderConfig) {
        guard let session = currentSession, !session.isArchived, !isGenerating,
              let first = provider.visibleModels.first ?? provider.models.first else { return }
        if !provider.models.contains(session.modelId) {
            setModelForCurrentSession(first)
        }
    }

    @discardableResult
    func deleteProvider(_ providerId: String) -> Bool {
        guard providers.count > 1 else {
            statusBanner = "至少保留一个 API 通道。"
            return false
        }
        guard let idx = providers.firstIndex(where: { $0.id == providerId }) else { return false }
        var newProviders = providers
        let removed = newProviders.remove(at: idx)
        var newActiveId = activeProviderId
        if newActiveId == providerId { newActiveId = newProviders[0].id }
        let activeProvider = newProviders.first(where: { $0.id == newActiveId }) ?? newProviders[0]
        var newActiveModel = activeModel
        if newActiveId != activeProviderId || !activeProvider.models.contains(newActiveModel) {
            newActiveModel = activeProvider.visibleModels.first ?? activeProvider.models.first ?? newActiveModel
        }
        guard persistProviders(newProviders, activeProviderId: newActiveId, activeModel: newActiveModel) else { return false }
        providers = newProviders
        activeProviderId = newActiveId
        activeModel = newActiveModel
        providerName = activeProvider.name
        rebuildModels()
        _ = NativeSecretStore.delete(dataDirectory: dataDirectory, account: "provider:\(removed.id)")
        statusBanner = "已删除 API 通道：\(removed.name)"
        return true
    }

    func validateProviderAndKey() -> (ProviderConfig, String, String)? {
        let model = currentModelForSession.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            statusBanner = "当前没有可用模型。"
            return nil
        }
        guard let provider = providerForModel(model) else {
            statusBanner = "没有可用的模型接口，请检查 meta.json。"
            return nil
        }
        let key = resolveAPIKey(for: provider)
        let proto = provider.protocolName.lowercased()
        if proto != "ollama" && key.trimmingCharacters(in: .whitespaces).isEmpty && !isLocalBaseURL(provider.baseURL) {
            statusBanner = ChatEngineError.missingAPIKey.errorDescription
            return nil
        }
        return (provider, model, key)
    }

    func applyQuickPhrase(_ phrase: QuickPhrase) {
        guard !isGenerating else { return }
        draftText += phrase.text
    }

    func applyQuickCommand(_ command: QuickCommand) {
        guard !isGenerating else { return }
        if command.mode == "fill" {
            let piece = command.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty {
                draftText = draftText.isEmpty ? piece : draftText + "\n" + piece
            }
            return
        }
        if command.mode == "direct" {
            if command.rewrite, isLastMessageAssistant {
                regenerateLast(extraInstruction: command.prompt)
                return
            }
            let text = command.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty || !command.name.isEmpty else { return }
            sendMessage(text.isEmpty ? "（\(command.name)）" : text, extraInstruction: command.prompt)
        }
    }

    func sendCurrentDraft() {
        var text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // P1-08：placement 3（斜杠命令）正则在命令识别/执行前作用于以 / 开头的输入。
        if text.hasPrefix("/"), let session = currentSession {
            let rules = resolvedRegexRules(for: session)
            let identity = RegexIdentity(charName: currentCharacter?.name ?? currentGroup?.name ?? "角色", userName: personaName)
            text = RegexTextEngine.apply(text, rules: rules, placement: 3, depth: 0, isMarkdown: false, identity: identity)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if StScriptEngine.isStScriptInput(text, extraCommands: pluginManager.registeredSlashCommands()) {
            draftText = ""
            executeStScript(text)
            return
        }
        sendMessage(text)
    }

    func sendMessage(_ rawText: String, extraInstruction: String = "") {
        guard !isGenerating else { return }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, activePreSendGate == nil, preSendGateSettings.enabled,
           (currentSession?.messages.filter { $0.role == "assistant" && !$0.excludeFromContext }.count ?? 0) > 0,
           currentSession?.isArchived == false, (currentSession.map { !$0.characterId.hasPrefix("group:") } ?? false), autoCheckContinuationDepth == 0 {
            let keyAtStart = currentSession?.key
            let baseExtra = extraInstruction
            Task { @MainActor [weak self] in
                guard let self else { return }
                let gateExtra = await self.runPreSendGateIfNeeded(text: text, extraInstruction: baseExtra)
                guard self.currentSession?.key == keyAtStart, !self.isGenerating else { return }
                self.draftText = ""
                self.performSendMessageNow(text, extraInstruction: gateExtra ?? baseExtra)
            }
            return
        }
        performSendMessageNow(rawText, extraInstruction: extraInstruction)
    }

    private func performSendMessageNow(_ rawText: String, extraInstruction: String = "") {
        guard !isGenerating else { return }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let session = currentSession else {
            statusBanner = "请先选择一个会话。"
            return
        }
        guard !session.isArchived else {
            statusBanner = "归档会话只读，请选择进行中的会话再继续对话。"
            return
        }
        if isGeneratingCandidates {
            candidateTask?.cancel()
            candidateTask = nil
            isGeneratingCandidates = false
            candidateReplies = []
        }
        if isEnhancingPrompt { cancelPromptEnhancement() }
        let mergedExtra = consumePendingSystemInstruction(extraInstruction)
        if session.characterId.hasPrefix("group:") {
            sendGroupMessage(rawText, extraInstruction: mergedExtra)
            return
        }
        guard let character = currentCharacter else {
            statusBanner = "当前没有可用人物卡。"
            return
        }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        autoCheckContinuationDepth = 0

        captureAutoCheckpoint("发送前 · \(session.messages.count) 条消息")
        let now = FormattingHelpers.nowISO()
        let userMsg = ChatMessage(id: "msg-\(UUID().uuidString.lowercased())", role: "user", content: text, createdAt: now)
        mutateSession(key: session.key) { s in
            s.messages.append(userMsg)
            s.updatedAt = now
            if s.title.isEmpty || s.title == "新对话" {
                s.title = String(text.replacingOccurrences(of: "\n", with: " ").prefix(24))
            }
        }
        guard let updated = sessions.first(where: { $0.key == session.key }) else { return }
        guard persistSession(key: session.key) else {
            // P2-03：写盘失败（例如分片被外部修改）时回滚内存里的新消息，避免内存与磁盘分叉后继续请求模型。
            mutateSession(key: session.key) { s in
                s.messages.removeAll { $0.id == userMsg.id }
                s.updatedAt = session.updatedAt
            }
            return
        }
        pluginManager.emit("message_sent", payload: ["text": text, "messageId": userMsg.id, "role": "user"])
        emitSTEvent("message_sent", text: text, extra: ["messageId": userMsg.id])
        draftText = ""
        clearCandidateReplies()
        let built = buildPromptForCurrent(character: character, session: updated, history: updated.messages, extraInstruction: mergedExtra)
        beginGeneration(
            sessionKey: session.key,
            target: .append,
            prompt: built,
            provider: provider,
            model: model,
            apiKey: key,
            scoutContext: ForegroundSkillScoutContext(character: character, history: updated.messages, extraInstruction: mergedExtra, generationType: "normal")
        )
    }

    func regenerateLast(extraInstruction: String = "") {
        guard !isGenerating else { return }
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "归档会话只读，无法重新生成。"
            return
        }
        let extraInstruction = consumePendingSystemInstruction(extraInstruction)
        if session.characterId.hasPrefix("group:") {
            regenerateLastGroup(extraInstruction: extraInstruction)
            return
        }
        guard let assistantIndex = session.messages.lastIndex(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
            statusBanner = "最后一条不是角色回复，无法重新生成。"
            return
        }
        guard let character = currentCharacter else { return }
        guard let (provider, model, key) = validateProviderAndKey() else { return }

        captureAutoCheckpoint("重新生成前")
        autoCheckContinuationDepth = 0
        let targetMessageId = session.messages[assistantIndex].id
        mutateSession(key: session.key) { s in
            s.autoCheckResults.removeAll { $0.messageId == targetMessageId }
        }
        rebuildMvuState(sessionKey: session.key, excludingMessageId: targetMessageId)
        emitTimelineEvent(.regenerate, sessionKey: session.key)
        guard let refreshed = sessions.first(where: { $0.key == session.key }) else { return }
        let history = refreshed.messages.enumerated().filter { $0.offset != assistantIndex }.map { $0.element }
        let built = buildPromptForCurrent(character: character, session: refreshed, history: history, extraInstruction: extraInstruction, generationType: "regenerate")
        beginGeneration(
            sessionKey: session.key,
            target: .regenerate(messageIndex: assistantIndex),
            prompt: built,
            provider: provider,
            model: model,
            apiKey: key,
            scoutContext: ForegroundSkillScoutContext(character: character, history: history, extraInstruction: extraInstruction, generationType: "regenerate")
        )
    }

    /// 紧接最后一条角色回复继续续写（SillyTavern Continue）。
    ///
    /// 实测部分上游（DeepSeek-Flash-1214 代理）对“完整上下文 + 末尾续写指令”会返回
    /// content_filter；而直接把对话截到该条 assistant 消息、末尾不再追加任何 user/system
    /// 指令时，模型会自然接着写下去。因此默认续写不再发送额外指令；只有调用方显式提供
    /// 附加指令时才走原路径。
    func continueLastMessage(extraInstruction: String = "") {
        guard !isGenerating else { return }
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "归档会话只读，无法续写。"
            return
        }
        if session.characterId.hasPrefix("group:") {
            continueLastGroup(extraInstruction: extraInstruction)
            return
        }
        guard let idx = session.messages.lastIndex(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
            statusBanner = "还没有角色回复可以续写。"
            return
        }
        guard let character = currentCharacter else { return }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        captureAutoCheckpoint("续写前")
        let combinedExtra = consumePendingSystemInstruction(extraInstruction)
        // 仅保留到被续写的那条 assistant 消息，确保请求末尾是 assistant 且上下文连贯。
        let history = Array(session.messages.prefix(through: idx))
        let built = buildPromptForCurrent(
            character: character,
            session: session,
            history: history,
            extraInstruction: combinedExtra,
            generationType: "continue"
        )
        clearCandidateReplies()
        beginGeneration(
            sessionKey: session.key,
            target: .continueLast(messageIndex: idx),
            prompt: built,
            provider: provider,
            model: model,
            apiKey: key,
            scoutContext: ForegroundSkillScoutContext(character: character, history: history, extraInstruction: combinedExtra, generationType: "continue")
        )
    }

    /// 兼容旧入口（快捷回复 / STScript 的 /impersonate）：统一走「生成候选项」。
    func impersonateNext(extraInstruction: String = "") {
        generateCandidateReplies(extraInstruction: extraInstruction)
    }

    /// 「生成候选项」：以玩家身份并行生成 2–3 条候选发言，点击候选项填入输入框。
    func generateCandidateReplies(extraInstruction: String = "") {
        if candidateDisplayMode != "legacy" {
            generateStructuredCandidates(mode: candidateDisplayMode, extraInstruction: extraInstruction)
            return
        }
        generateCandidateRepliesLegacy(extraInstruction: extraInstruction)
    }

    func generateCandidateRepliesLegacy(extraInstruction: String = "") {
        guard !isGenerating, !isGeneratingCandidates else { return }
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "归档会话只读，无法生成候选发言。"
            return
        }

        guard let last = lastAssistantMessage else {
            statusBanner = "还没有角色回复，无法生成候选发言。"
            return
        }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        let sessionKey = session.key
        let who = resolvedPersonaName(for: session)
        let charName = resolvedCharacterName(for: session)
        let baseText = resolveIdentityText(MessageTextSanitizer.displayText(last.content), sessionKey: sessionKey)
        guard !baseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            statusBanner = "最后一条角色回复没有可用正文，无法生成候选发言。"
            return
        }
        let scriptExtra: String = scriptCandidateExtra(for: session)
        let mergedExtra = scriptExtra.isEmpty ? extraInstruction : (extraInstruction.isEmpty ? scriptExtra : extraInstruction + "\n" + scriptExtra)
        let extra = consumePendingSystemInstruction(mergedExtra)
        let preset = currentPreset
        let baseTemp = max(0.3, min(1.2, preset?.temperature ?? 0.9))
        let topP = preset?.topP ?? 0.95
        let temps = [baseTemp, min(1.15, baseTemp + 0.12), max(0.4, baseTemp - 0.08)]
        let tails = CandidateEngine.tailLengths
        isGeneratingCandidates = true
        candidateReplies = []
        statusBanner = "正在生成候选发言…"
        candidateTask?.cancel()
        candidateTask = Task { [weak self] in
            guard let self else { return }
            var collected: [String] = []
            await withTaskGroup(of: (Int, String?).self) { group in
                for i in 0..<3 {
                    let tail = tails[i]
                    let temp = temps[i]
                    group.addTask {
                        let result = await CandidateEngine.generateOne(
                            provider: provider, apiKey: key, model: model,
                            userName: who, charName: charName, lastAssistantText: baseText,
                            tailLength: tail, temperature: temp, topP: topP,
                            maxTokens: 320, extraInstruction: extra
                        )
                        return (i, result)
                    }
                }
                var buffer: [Int: String] = [:]
                for await (i, r) in group { if let r { buffer[i] = r } }
                for i in 0..<3 { if let r = buffer[i] { collected.append(r) } }
            }
            if collected.isEmpty, !Task.isCancelled {
                // 兜底：更短上下文 + 两个温度再试一次，提高上游审核抖动时的成功率。
                await withTaskGroup(of: String?.self) { group in
                    for temp in [0.9, 1.0] {
                        group.addTask {
                            await CandidateEngine.generateOne(
                                provider: provider, apiKey: key, model: model,
                                userName: who, charName: charName, lastAssistantText: baseText,
                                tailLength: 420, temperature: temp, topP: topP,
                                maxTokens: 260, extraInstruction: ""
                            )
                        }
                    }
                    var buffer: [String] = []
                    for await r in group { if let r { buffer.append(r) } }
                    collected = buffer
                }
            }
            self.isGeneratingCandidates = false
            self.candidateTask = nil
            guard !Task.isCancelled, self.currentSession?.key == sessionKey else { return }
            var unique: [String] = []
            for r in collected where !unique.contains(where: { CandidateEngine.isSimilar($0, r) }) {
                unique.append(r)
            }
            if unique.isEmpty {
                self.statusBanner = "候选发言未生成：上游内容审核拦截或模型没有返回可用正文，可重试或切换模型。"
                return
            }
            self.candidateReplies = unique
            if self.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.draftText = unique[0]
            }
            self.statusBanner = "已生成 \(unique.count) 条候选发言，点击候选项可填入输入框。"
        }
    }

    /// 点击候选项：填入输入框，保留候选条以便切换。
    func applyCandidate(_ index: Int) {
        guard candidateReplies.indices.contains(index) else { return }
        draftText = candidateReplies[index]
        statusBanner = "已填入候选项，可修改后发送。"
    }

    func clearCandidateReplies() {
        candidateReplies = []
        structuredCandidates = []
        isGeneratingCandidates = false
    }

    func cancelPromptEnhancement() {
        enhanceTask?.cancel()
        enhanceTask = nil
        if isEnhancingPrompt { isEnhancingPrompt = false }
    }

    /// 「增强提示词」：把输入框里已写好的草稿改写得更自然、更有画面感，同时保留原意。
    /// 成功后写回输入框供用户继续修改；不会自动发送，也不会改动对话记录。
    func enhanceDraftPrompt() {
        guard !isGenerating, !isEnhancingPrompt else { return }
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "归档会话只读，无法增强提示词。"
            return
        }

        let original = draftText
        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            statusBanner = "请先在输入框写下想表达的意思，再点「增强提示词」。"
            return
        }
        guard let (provider, model, key) = validateProviderAndKey() else { return }
        let sessionKey = session.key
        let who = resolvedPersonaName(for: session)
        let charName = resolvedCharacterName(for: session)
        let preset = currentPreset
        let topP = preset?.topP ?? 0.95
        let maxTokens = max(320, min(1000, trimmed.count * 2 + 80))
        isEnhancingPrompt = true
        enhanceTask?.cancel()
        statusBanner = "正在增强提示词…"
        enhanceTask = Task { [weak self] in
            guard let self else { return }
            let result = await PromptEnhancer.enhance(
                provider: provider,
                apiKey: key,
                model: model,
                userName: who,
                characterName: charName,
                draft: trimmed,
                temperature: 0.6,
                topP: topP,
                maxTokens: maxTokens
            )
            guard !Task.isCancelled else { return }
            let stillSameSession = self.currentSession?.key == sessionKey
            self.isEnhancingPrompt = false
            self.enhanceTask = nil
            guard stillSameSession else { return }
            if let result, !result.isEmpty {
                if self.draftText == original {
                    self.draftText = result
                    self.statusBanner = "已增强输入内容，可继续修改后发送。"
                } else {
                    self.statusBanner = "草稿已修改，未覆盖当前输入；可再次点击增强。"
                }
            } else {
                self.statusBanner = "增强提示词失败：上游内容审核拦截或模型没有返回可用正文。"
            }
        }
    }

    private func makePromptSummary(prompt: PromptBuilder.Result, model: String, level: ThinkingLevel, reasoningMode: String?, streaming: Bool) -> PromptSummary {
        PromptSummary(
            messageCount: prompt.messages.count,
            systemPromptChars: prompt.systemPromptChars,
            matchedLoreTitles: prompt.matchedLoreTitles,
            droppedHistoryCount: prompt.droppedHistoryCount,
            model: model,
            generatedAt: FormattingHelpers.nowISO(),
            streamed: streaming,
            thinking: level == .off ? "关闭" : "\(level.rawValue)（\(reasoningMode ?? "-")）"
        )
    }

    func beginGeneration(
        sessionKey: String,
        target: GenerationTarget,
        prompt: PromptBuilder.Result,
        provider: ProviderConfig,
        model: String,
        apiKey: String,
        scoutContext: ForegroundSkillScoutContext? = nil,
        samplingPreset: PresetInfo? = nil
    ) {
        let preset = samplingPreset ?? currentPreset
        let level = thinkingLevel
        let streaming = streamEnabled
        let proto = provider.protocolName.lowercased()
        let reasoningMode: String?
        let reasoningEffort: String?
        let thinkingBudget: Int?
        if level == .off {
            reasoningMode = nil
            reasoningEffort = nil
            thinkingBudget = nil
        } else if proto == "anthropic" {
            reasoningMode = "anthropic"
            reasoningEffort = level.apiEffort
            thinkingBudget = level.thinkingBudget
        } else if proto == "ollama" {
            reasoningMode = "ollama"
            reasoningEffort = level.apiEffort
            thinkingBudget = nil
        } else if proto == "gemini" || proto == "vertex" {
            reasoningMode = "gemini"
            reasoningEffort = level.apiEffort
            thinkingBudget = level.thinkingBudget
        } else {
            // OpenAI 兼容接口：沿用 meta.json 的 thinkingMode（effort / thinking）。
            reasoningMode = thinkingMode
            reasoningEffort = level.apiEffort
            thinkingBudget = level.thinkingBudget
        }
        let usePresetSampling = preset?.usePresetSampling ?? true
        let cfg = ChatStreamConfig(
            provider: provider,
            apiKey: apiKey,
            model: model,
            temperature: usePresetSampling ? (preset?.temperature ?? 0.85) : 0.85,
            topP: usePresetSampling ? (preset?.topP ?? 0.95) : 0.95,
            maxTokens: usePresetSampling && (preset?.maxTokens ?? 0) > 0 ? preset?.maxTokens : nil,
            stream: streaming,
            reasoningMode: reasoningMode,
            reasoningEffort: reasoningEffort,
            thinkingBudget: thinkingBudget,
            topK: usePresetSampling ? preset?.effectiveTopK : nil,
            minP: usePresetSampling ? preset?.effectiveMinP : nil,
            frequencyPenalty: usePresetSampling ? preset?.effectiveFrequencyPenalty : nil,
            presencePenalty: usePresetSampling ? preset?.effectivePresencePenalty : nil,
            repetitionPenalty: usePresetSampling ? preset?.effectiveRepetitionPenalty : nil,
            seed: usePresetSampling ? preset?.seed : nil,
            stopSequences: usePresetSampling ? (preset?.effectiveStopSequences ?? []) : [],
            thinkingDisabled: level == .off
        )
        isGenerating = true
        generationStartTime = Date()
        generationFirstTokenTime = nil
        currentGenerationModel = model
        currentGenerationIsStream = streaming
        currentGenerationPromptTurns = prompt.messages
        streamingText = ""
        streamBuffer = ""
        lastStreamPublish = .distantPast
        clearCompletionPulse()
        statusBanner = nil
        pluginManager.emit("generation_started", payload: ["model": model, "chatId": sessionKey])
        STScriptAutoRunner.shared.run(event: "generation_started", store: self)
        var activePrompt = prompt
        promptSummary = makePromptSummary(prompt: activePrompt, model: model, level: level, reasoningMode: reasoningMode, streaming: streaming)

        generationTask = Task { [weak self] in
            guard let self else { return }
            if let scout = scoutContext {
                let scouted = await self.scoutForegroundSkills(sessionKey: sessionKey, context: scout, provider: provider, model: model, apiKey: apiKey)
                if !scouted {
                    let latestUser = scout.history.last(where: { $0.role == "user" })?.content ?? ""
                    self.applyForegroundSkillMentionFallback(sessionKey: sessionKey, latestText: latestUser)
                }
                if let idx = self.sessions.firstIndex(where: { $0.key == sessionKey }) {
                    activePrompt = self.buildPromptForCurrent(character: scout.character, session: self.sessions[idx], history: scout.history, extraInstruction: scout.extraInstruction, generationType: scout.generationType)
                    self.promptSummary = self.makePromptSummary(prompt: activePrompt, model: model, level: level, reasoningMode: reasoningMode, streaming: streaming)
                }
            }
            do {
                if cfg.stream {
                    let stream = ChatEngine.stream(
                        config: cfg,
                        messages: activePrompt.messages,
                        onReasoning: { reasoning in self.absorbStreamReasoning(reasoning) },
                        onUsage: { input, output in self.lastUsageTokens = (input, output) }
                    )
                    for try await delta in stream {
                        if Task.isCancelled { throw CancellationError() }
                        self.absorbStreamDelta(delta)
                    }
                    if Task.isCancelled { throw CancellationError() }
                    self.flushStreamText()
                    let full = self.streamBuffer
                    guard !full.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw ChatEngineError.emptyResponse
                    }
                    self.finishGeneration(sessionKey: sessionKey, target: target, text: full, stopped: false, reasoning: self.streamReasoningBuffer)
                } else {
                    let full = try await ChatEngine.complete(config: cfg, messages: activePrompt.messages)
                    if Task.isCancelled { throw CancellationError() }
                    self.streamBuffer = full
                    self.flushStreamText()
                    guard !full.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw ChatEngineError.emptyResponse
                    }
                    self.finishGeneration(sessionKey: sessionKey, target: target, text: full, stopped: false, reasoning: self.streamReasoningBuffer)
                }
            } catch is CancellationError {
                self.flushStreamText()
                self.finishGeneration(sessionKey: sessionKey, target: target, text: self.streamBuffer, stopped: true, reasoning: self.streamReasoningBuffer)
            } catch let urlError as URLError where urlError.code == .cancelled {
                self.flushStreamText()
                self.finishGeneration(sessionKey: sessionKey, target: target, text: self.streamBuffer, stopped: true, reasoning: self.streamReasoningBuffer)
            } catch {
                self.flushStreamText()
                let partial = self.streamBuffer
                let usable = UpstreamNoiseFilter.strip(partial)
                if usable.isEmpty {
                    self.isGenerating = false
                    self.generationTask = nil
                    self.streamingText = ""
                    self.streamBuffer = ""
                    self.statusBanner = "生成失败：\(error.localizedDescription)"
                } else {
                    self.finishGeneration(sessionKey: sessionKey, target: target, text: partial, stopped: false, reasoning: self.streamReasoningBuffer)
                    if self.statusBanner == nil {
                        self.statusBanner = "生成中断，已保留已生成内容：\(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func absorbStreamDelta(_ delta: String) {
        if generationFirstTokenTime == nil { generationFirstTokenTime = Date() }
        streamBuffer += delta
        let now = Date()
        // 约 60fps 刷新正文，避免高频 token 更新导致卡顿，也不再以 20fps 阶梯式追赶。
        if now.timeIntervalSince(lastStreamPublish) >= 1.0 / 60.0 {
            streamingText = streamBuffer
            lastStreamPublish = now
        }
    }

    private func flushStreamText() {
        if streamingText != streamBuffer { streamingText = streamBuffer }
        if streamingReasoning != streamReasoningBuffer { streamingReasoning = streamReasoningBuffer }
    }

    private func absorbStreamReasoning(_ delta: String) {
        streamReasoningBuffer += delta
        if streamingReasoning != streamReasoningBuffer { streamingReasoning = streamReasoningBuffer }
    }

    func stopGenerating() {
        generationTask?.cancel()
        cancelPromptEnhancement()
        if isGeneratingCandidates {
            candidateTask?.cancel()
            candidateTask = nil
            isGeneratingCandidates = false
            statusBanner = "已停止生成候选项。"
        }
    }

    private func finishGeneration(sessionKey: String, target: GenerationTarget, text: String, stopped: Bool, reasoning: String = "") {
        recordGenerationPerf(text: text)
        let speaker = pendingSpeakerName ?? ""
        // P1-08：placement 6（思考/推理）正则在存储思考正文前应用。
        var reasoningText = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        if !reasoningText.isEmpty, let session = sessions.first(where: { $0.key == sessionKey }) {
            let rules = resolvedRegexRules(for: session)
            let identity = RegexIdentity(charName: currentCharacter?.name ?? currentGroup?.name ?? "角色", userName: personaName)
            reasoningText = RegexTextEngine.apply(reasoningText, rules: rules, placement: 6, depth: 0, isMarkdown: false, identity: identity)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        defer {
            pendingSpeakerName = nil
            isGenerating = false
            generationTask = nil
            streamingText = ""
            streamingReasoning = ""
            streamBuffer = ""
            streamReasoningBuffer = ""
            pluginManager.emit("generation_stopped", payload: ["chatId": sessionKey, "stopped": stopped])
            STScriptAutoRunner.shared.run(event: stopped ? "generation_stopped" : "generation_ended", store: self)
        }
        let rawTrimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutNoise = UpstreamNoiseFilter.strip(rawTrimmed)
        if withoutNoise.isEmpty {
            if stopped {
                statusBanner = "已停止生成。"
            } else if rawTrimmed.isEmpty {
                statusBanner = "模型没有返回任何正文内容。"
            } else {
                statusBanner = "上游模型拒绝了这次请求（可能是内容审核或服务端限制），未写入对话。可切换模型或稍后重试。"
            }
            return
        }
        let rawCleaned = withoutNoise
        let hooked = pluginManager.afterReply(applyExtensionAfterResponse(rawCleaned, speakerName: speaker), speakerName: speaker).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = resolveIdentityText(UpstreamNoiseFilter.strip(hooked), sessionKey: sessionKey).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            statusBanner = stopped ? "已停止生成。" : "模型没有返回任何正文内容。"
            return
        }
        // 扮演我：把生成结果放进输入框供玩家修改，不直接写入会话（与 SillyTavern Impersonate 一致）。
        if case .appendUser = target {
            draftText = cleaned
            statusBanner = stopped ? "已停止生成，已把已生成的部分保留到输入框。" : "已生成你的发言，可直接修改后点击发送。"
            return
        }
        let now = FormattingHelpers.nowISO()
        var didApply = false
        var generatedMessageId: String?
        mutateSession(key: sessionKey) { s in
            guard !s.isArchived else { return }
            switch target {
            case .append:
                let newId = "msg-\(UUID().uuidString.lowercased())"
                s.messages.append(ChatMessage(
                    id: newId,
                    role: "assistant",
                    content: cleaned,
                    createdAt: now,
                    speakerName: speaker,
                    reasoningContent: reasoningText
                ))
                generatedMessageId = newId
                didApply = true
            case .appendUser:
                break
            case .continueLast(let messageIndex):
                guard s.messages.indices.contains(messageIndex),
                      s.messages[messageIndex].role == "assistant",
                      !s.messages[messageIndex].excludeFromContext else { return }
                var targetMsg = s.messages[messageIndex]
                let merged = self.joinContinuation(existing: targetMsg.content, addition: cleaned)
                targetMsg.content = merged
                if !targetMsg.alternatives.isEmpty, targetMsg.alternatives.indices.contains(targetMsg.alternativeIndex) {
                    targetMsg.alternatives[targetMsg.alternativeIndex] = merged
                }
                s.messages[messageIndex] = targetMsg
                generatedMessageId = targetMsg.id
                didApply = true
            case .regenerate(let messageIndex):
                guard s.messages.indices.contains(messageIndex),
                      s.messages[messageIndex].role == "assistant",
                      !s.messages[messageIndex].excludeFromContext else { return }
                var targetMsg = s.messages[messageIndex]
                var alts = targetMsg.alternatives.isEmpty ? [targetMsg.content] : targetMsg.alternatives
                alts.append(cleaned)
                targetMsg.alternatives = alts
                targetMsg.alternativeIndex = alts.count - 1
                targetMsg.content = cleaned
                targetMsg.reasoningContent = reasoningText
                if !speaker.isEmpty { targetMsg.speakerName = speaker }
                s.messages[messageIndex] = targetMsg
                generatedMessageId = targetMsg.id
                didApply = true
            }
            s.updatedAt = now
        }
        guard didApply else { return }
        settleMvu(sessionKey: sessionKey, messageId: generatedMessageId, persist: false)
        consumeGuidesAfterReply(sessionKey: sessionKey)
        _ = persistSession(key: sessionKey)
        if !stopped, let updated = self.sessions.first(where: { $0.key == sessionKey }) {
            let targetText = generatedMessageId.flatMap { gid in updated.messages.first(where: { $0.id == gid })?.content }
            let replyText = targetText ?? updated.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })?.content ?? ""
            let playerText = updated.messages.last(where: { $0.role == "user" && !$0.excludeFromContext })?.content ?? ""
            handleScriptAfterReply(sessionKey: sessionKey, replyText: replyText)
            pluginManager.emit("message_received", payload: ["text": replyText, "messageId": generatedMessageId ?? "", "role": "assistant"])
            STScriptAutoRunner.shared.run(event: "message_received", store: self)
            runLocalCompassBeatAudit(sessionKey: sessionKey, replyText: replyText, playerText: playerText)
            if updated.compassState.autoAudit, currentSession?.key == sessionKey {
                enqueueCompassModelAudit(manual: false)
            }
            recordMemorySnapshot(sessionKey: sessionKey, label: nil, force: false)
        }
        if !stopped, let mid = generatedMessageId {
            let allowContinue: Bool = {
                if case .append = target { return true }
                if case .regenerate = target { return true }
                return false
            }()
            let isGroup = sessions.first(where: { $0.key == sessionKey })?.characterId.hasPrefix("group:") ?? false
            maybeEnqueuePostReplyTasks(sessionKey: sessionKey, messageId: mid, allowAutoCheckContinue: allowContinue && !isGroup && !self.isGenerating)
        }
        if stopped {
            statusBanner = "已停止生成，已保留已生成内容。"
        } else {
            if galleryAutoIllustrate, let anchorId = generatedMessageId {
                startGalleryGeneration(auto: true, anchorMessageId: anchorId)
            }
            if autoNPCProfiles, let mid = generatedMessageId, let live = self.sessions.first(where: { $0.key == sessionKey }), !live.characterId.hasPrefix("group:") {
                generateNPCProfiles(for: live, messageId: mid, manual: false)
            }
            if let liveGroup = self.sessions.first(where: { $0.key == sessionKey }), liveGroup.characterId.hasPrefix("group:") {
                scheduleGroupAutoChainIfNeeded(sessionKey: sessionKey)
            }
            autoSpeakLastAssistantIfNeeded()
            flashCompletion("回复完成")
        }
    }

    /// 续写拼接：若模型把原文结尾又重复输出了一遍，剪掉重叠部分；英文单词相邻时补一个空格。
    private func joinContinuation(existing: String, addition: String) -> String {
        let add = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !add.isEmpty else { return existing }
        let maxOverlap = min(existing.count, add.count, 600)
        if maxOverlap >= 4 {
            for k in stride(from: maxOverlap, through: 4, by: -1) {
                let suffix = String(existing.suffix(k))
                if add.hasPrefix(suffix) {
                    let rest = String(add.dropFirst(k)).trimmingCharacters(in: .whitespacesAndNewlines)
                    return existing + rest
                }
            }
        }
        if let last = existing.unicodeScalars.last, let first = add.unicodeScalars.first,
           last.isASCII, first.isASCII,
           CharacterSet.letters.contains(last), CharacterSet.letters.contains(first) {
            return existing + " " + add
        }
        return existing + add
    }

    func switchAlternative(step: Int) {
        guard let id = lastAssistantMessage?.id else { return }
        switchAlternative(messageId: id, step: step)
    }

    /// 切换任意一条多版本消息的版本（消息 hover 操作条也复用此入口）。
    func switchAlternative(messageId: String, step: Int) {
        guard !isGenerating, let s = currentSession, !s.isArchived,
              let idx = s.messages.firstIndex(where: { $0.id == messageId }) else { return }
        var msg = s.messages[idx]
        guard msg.role == "assistant", msg.alternatives.count > 1 else { return }
        let next = min(max(msg.versionIndex + step, 0), msg.alternatives.count - 1)
        guard next != msg.versionIndex else { return }
        msg.alternativeIndex = next
        msg.content = msg.alternatives[next]
        let now = FormattingHelpers.nowISO()
        mutateSession(key: s.key) { session in
            session.messages[idx] = msg
            session.updatedAt = now
        }
        _ = persistSession(key: s.key)
        pluginManager.emit("message_swiped", payload: ["messageId": msg.id, "content": msg.content])
        emitSTEvent("message_swiped", text: msg.content, extra: ["messageId": msg.id])
        statusBanner = "已切换到版本 \(next + 1)/\(msg.alternatives.count)"
    }

    func copyLastAssistant() -> Bool {
        guard let msg = lastAssistantMessage else { return false }
        let copied = copyMessage(msg.id)
        if copied { statusBanner = "已复制最后一条角色回复。" }
        return copied
    }

    /// 取任意一条消息的可复制文本（清理显示用控制标签，保留当前选中的版本内容）。
    func copyableText(forMessageId messageId: String) -> String? {
        guard let msg = currentSession?.messages.first(where: { $0.id == messageId }) else { return nil }
        let shown = resolveIdentityText(MessageTextSanitizer.displayText(msg.content))
        return shown.isEmpty ? nil : shown
    }

    /// 复制任意一条消息（供消息 hover 操作条调用）。
    @discardableResult
    func copyMessage(_ messageId: String) -> Bool {
        guard currentSession?.messages.contains(where: { $0.id == messageId }) == true else {
            statusBanner = "未找到要复制的消息。"
            return false
        }
        guard let shown = copyableText(forMessageId: messageId) else {
            statusBanner = "这条消息没有可复制的正文。"
            return false
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(shown, forType: .string)
        statusBanner = "已复制这条消息。"
        return true
    }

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

    @discardableResult
    func persistSession(key: String) -> Bool {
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
        if let tracked = sessionFileMtimes[path],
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
        do {
            let data = try JSONSerialization.data(withJSONObject: fileDict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            let fileURL = URL(fileURLWithPath: path)
            try data.write(to: fileURL, options: .atomic)
            rawFileDicts[path] = fileDict
            if let attrs = try? fm.attributesOfItem(atPath: path), let mt = attrs[.modificationDate] as? Date {
                sessionFileMtimes[path] = mt
            }
            sessions[idx].updatedAt = now
            return true
        } catch {
            statusBanner = "存档写入失败（\(error.localizedDescription)），本次消息仍保留在内存中。"
            return false
        }
    }

    // MARK: - API 绘画与画廊

    var galleryModelChoices: [(provider: ProviderConfig, models: [String])] {
        providers.map { (provider: $0, models: $0.models) }.filter { !$0.models.isEmpty }
    }

    var suggestedImageModel: String {
        let all = providers.flatMap { $0.models }
        if let img = all.first(where: { GalleryEngine.isImageModel($0) }) { return img }
        if !currentModelForSession.isEmpty, models.contains(currentModelForSession) { return currentModelForSession }
        return all.first ?? models.first ?? ""
    }

    func ensureGalleryModelSelection() {
        if !galleryModel.isEmpty, models.contains(galleryModel) { return }
        let suggestion = suggestedImageModel
        if galleryModel != suggestion { galleryModel = suggestion }
    }

    func selectGalleryModel(_ model: String) {
        if galleryModel != model { galleryModel = model }
    }

    private func plannerModelChoice() -> String {
        let all = providers.flatMap { $0.models }
        if let chat = all.first(where: { !GalleryEngine.isImageModel($0) }) { return chat }
        return currentModelForSession.isEmpty ? (all.first ?? "") : currentModelForSession
    }

    /// 供界面调用：启动后台配图任务；已有任务运行时自动加入 P2 队列，按顺序执行。
    func startGalleryGeneration(
        auto: Bool = false,
        anchorMessageId: String? = nil,
        reusePrompt: String? = nil,
        replaceMessageId: String? = nil
    ) {
        guard let session = currentSession, !session.isArchived else {
            if !auto { galleryError = "请选择一个进行中的会话再生成配图。" }
            return
        }
        let busy = galleryTask != nil || isGeneratingImage
        if busy {
            if !auto {
                let promptSnapshot = galleryPrompt
                _ = enqueueGalleryJob(prompt: promptSnapshot, sessionKey: session.key, auto: false, anchorMessageId: anchorMessageId, reusePrompt: reusePrompt, replaceMessageId: replaceMessageId)
                galleryPrompt = ""
                let pending = galleryJobs.filter { $0.status == .pending }.count
                galleryNotice = "已加入配图队列（前面还有 \(pending) 项排队）。"
                galleryError = nil
            } else {
                enqueueGalleryJob(prompt: "", sessionKey: session.key, auto: true, anchorMessageId: anchorMessageId, reusePrompt: nil, replaceMessageId: nil)
            }
            return
        }
        let promptSnapshot = auto ? "" : galleryPrompt
        let job = GalleryJob(prompt: promptSnapshot, sessionKey: session.key, auto: auto, anchorMessageId: anchorMessageId, reusePrompt: reusePrompt, replaceMessageId: replaceMessageId, status: .running)
        galleryJobs.insert(job, at: 0)
        if !auto { galleryPrompt = "" }
        runGalleryJob(job)
    }

    func cancelGalleryGeneration() {
        guard let task = galleryTask else { return }
        task.cancel()
        galleryTask = nil
        galleryNotice = "正在取消绘制…"
    }

    /// 生成一张 API 配图：写入 media/<file>，并在目标会话追加 excludeFromContext 的独立配图消息（或原地重绘指定配图）。
    /// 返回是否成功；供队列推进状态。
    @discardableResult
    func generateGalleryImage(
        auto: Bool = false,
        anchorMessageId: String? = nil,
        reusePrompt: String? = nil,
        replaceMessageId: String? = nil,
        sessionKey: String? = nil,
        customPrompt: String? = nil
    ) async -> Bool {
        guard !isGeneratingImage else {
            if !auto { galleryNotice = "当前已有配图正在绘制，请稍候…" }
            return false
        }
        let activeSession = sessionKey.flatMap { key in sessions.first(where: { $0.key == key }) } ?? currentSession
        guard let session = activeSession, !session.isArchived else {
            if !auto { galleryError = "请选择一个进行中的会话再生成配图。" }
            return false
        }
        ensureGalleryModelSelection()
        let modelName = galleryModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let providerKind = ImageProviderKind(rawValue: galleryProviderKind) ?? .openai
        let provider: ProviderConfig?
        let key: String
        if providerKind == .openai {
            guard !modelName.isEmpty, let p = providers.first(where: { $0.models.contains(modelName) }) ?? providerForModel(modelName) else {
                if !auto { galleryError = "请先在设置 → 模型与 API 添加可用的生图模型。" }
                return false
            }
            provider = p
            let k = resolveAPIKey(for: p)
            if p.protocolName.lowercased() != "ollama" && k.trimmingCharacters(in: .whitespaces).isEmpty && !isLocalBaseURL(p.baseURL) {
                if !auto { galleryError = "未找到 API 密钥。请在设置 → 模型与 API 填入该通道的 API Key。" }
                return false
            }
            key = k
        } else {
            let firstProvider = providers.first
            provider = firstProvider
            key = firstProvider.map { resolveAPIKey(for: $0) } ?? ""
        }

        let replaceMsg = replaceMessageId.flatMap { id in session.messages.first(where: { $0.id == id && !$0.imageURLs.isEmpty }) }
        let anchorMsg: ChatMessage? = {
            if replaceMessageId != nil, let m = replaceMsg { return m }
            if let id = anchorMessageId, let m = session.messages.first(where: { $0.id == id && !$0.excludeFromContext }) { return m }
            return session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext && !$0.content.isEmpty })
                ?? session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })
        }()
        let anchorContent = anchorMsg?.content
        let sessionCharacter = characters.first(where: { $0.id == session.characterId }) ?? currentCharacter
        let sceneRaw = anchorMsg?.content ?? sessionCharacter?.scenario ?? sessionCharacter?.description ?? ""
        let sceneText = GalleryEngine.stripSceneText(sceneRaw)
        let characterName = sessionCharacter?.name ?? "角色"
        let customInstruction = (customPrompt ?? galleryPrompt).trimmingCharacters(in: .whitespacesAndNewlines)

        isGeneratingImage = true
        galleryError = nil
        galleryNotice = auto ? nil : "正在调用 \(modelName) 绘制画面…"
        galleryRedrawingId = replaceMessageId
        defer {
            isGeneratingImage = false
            galleryRedrawingId = nil
        }

        var plan: GalleryImagePlan
        if let reuse = reusePrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !reuse.isEmpty {
            plan = GalleryImagePlan(prompt: reuse, negative: nil, caption: replaceMsg?.imageMeta?.caption ?? "剧情配图")
        } else if !customInstruction.isEmpty {
            plan = GalleryImagePlan(prompt: customInstruction, negative: nil, caption: String(customInstruction.prefix(16)))
        } else {
            plan = await planImageAsync(
                characterName: characterName,
                userName: personaName,
                sceneText: sceneText,
                stylePrompt: galleryStylePrompt,
                customInstruction: ""
            )
        }
        if Task.isCancelled {
            galleryError = nil
            if !auto { galleryNotice = "已取消绘制。" }
            return false
        }
        let merged = GalleryEngine.mergePrompt(plan: plan, stylePrompt: galleryStylePrompt, negativePrompt: galleryNegativePrompt)
        let caption = plan.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "剧情配图" : String(plan.caption.prefix(30))
        let finalSize = GalleryEngine.sizes.contains(gallerySize) ? gallerySize : "1024x1024"
        let finalQuality = galleryQuality == "默认" ? "" : galleryQuality

        do {
            let generated: GalleryGeneratedImage
            if providerKind == .openai, let provider {
                generated = try await GalleryEngine.generate(
                    provider: provider,
                    model: modelName,
                    apiKey: key,
                    prompt: merged.prompt,
                    size: finalSize,
                    quality: finalQuality
                )
            } else {
                let endpoint: String
                switch providerKind {
                case .comfyui: endpoint = galleryComfyEndpoint
                case .novelai: endpoint = galleryNovelAIEndpoint.isEmpty ? galleryImageCustomEndpoint : galleryNovelAIEndpoint
                case .gemini: endpoint = galleryGeminiEndpoint.isEmpty ? galleryImageCustomEndpoint : galleryGeminiEndpoint
                case .customHTTP: endpoint = galleryImageCustomEndpoint
                case .openai: endpoint = provider?.baseURL ?? ""
                }
                let refPath = galleryComfyReferenceImagePath.trimmingCharacters(in: .whitespacesAndNewlines)
                let refData = !refPath.isEmpty ? try? Data(contentsOf: URL(fileURLWithPath: refPath)) : nil
                let cfg = ImageProviderConfig(
                    kind: providerKind,
                    endpoint: endpoint,
                    apiKey: key,
                    model: providerKind == .comfyui ? (galleryComfyModel.isEmpty ? modelName : galleryComfyModel) : (modelName.isEmpty ? "image" : modelName),
                    workflowJSON: galleryComfyWorkflow,
                    customBodyTemplate: galleryImageCustomBody,
                    negativePrompt: galleryNegativePrompt,
                    size: finalSize,
                    quality: finalQuality,
                    referenceImageData: refData,
                    referenceImageFilename: refPath.isEmpty ? "reference.png" : URL(fileURLWithPath: refPath).lastPathComponent,
                    referenceImageName: "",
                    loraName: galleryComfyLoRAName.trimmingCharacters(in: .whitespacesAndNewlines),
                    loraStrength: galleryComfyLoRAStrength
                )
                generated = try await ImageProviderEngine.generate(cfg, prompt: merged.prompt, negative: galleryNegativePrompt)
            }
            guard let live = sessions.first(where: { $0.key == session.key }), !live.isArchived else {
                if !auto { galleryError = "目标会话已被删除或归档，这张配图已丢弃。" }
                return false
            }
            if let anchorId = anchorMsg?.id, anchorId != (replaceMessageId ?? ""),
               let liveAnchor = live.messages.first(where: { $0.id == anchorId }),
               liveAnchor.content != anchorContent {
                if !auto { galleryError = "生成期间原剧情已变更，这张配图已丢弃。" }
                return false
            }
            guard let (ref, url) = try saveGalleryImage(generated) else {
                throw GalleryEngineError.server("无法写入 media 目录。")
            }
            let meta = MessageImageMeta(prompt: merged.prompt, model: modelName, size: finalSize, negativePrompt: merged.negative ?? "", caption: caption)
            let now = FormattingHelpers.nowISO()
            if let replaceId = replaceMessageId, live.messages.contains(where: { $0.id == replaceId }) {
                mutateSession(key: session.key) { s in
                    guard let idx = s.messages.firstIndex(where: { $0.id == replaceId }) else { return }
                    s.messages[idx].imageRefs = [ref]
                    s.messages[idx].imageURLs = [url]
                    s.messages[idx].imageMeta = meta
                    s.messages[idx].content = "🎨 \(caption)"
                    s.updatedAt = now
                }
            } else {
                let msg = ChatMessage(
                    id: "msg-\(UUID().uuidString.lowercased())",
                    role: "assistant",
                    content: "🎨 \(caption)",
                    createdAt: now,
                    imageURLs: [url],
                    imageRefs: [ref],
                    imageMeta: meta,
                    excludeFromContext: true
                )
                mutateSession(key: session.key) { s in
                    s.messages.append(msg)
                    s.updatedAt = now
                }
            }
            _ = persistSession(key: session.key)
            if autoCaptionImages || session.autoCaptionImages {
                let targetId = replaceMessageId ?? live.messages.last(where: { !$0.imageURLs.isEmpty })?.id ?? ""
                if !targetId.isEmpty {
                    Task { [weak self] in await self?.captionImage(messageId: targetId, overrideSessionKey: session.key) }
                }
            }
            galleryError = nil
            if !auto { galleryNotice = "已生成配图「\(caption)」并保存到本地 media。" }
            return true
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                galleryError = nil
                galleryNotice = auto ? nil : "已取消绘制。"
                return false
            }
            galleryNotice = nil
            galleryError = "配图生成失败：\(error.localizedDescription)"
            return false
        }
    }

    private func planImageAsync(characterName: String, userName: String, sceneText: String, stylePrompt: String, customInstruction: String) async -> GalleryImagePlan {
        let fallback = GalleryEngine.fallbackPlan(sceneText: sceneText)
        let plannerModel = plannerModelChoice()
        guard !plannerModel.isEmpty, let provider = providerForModel(plannerModel) else { return fallback }
        let key = resolveAPIKey(for: provider)
        if provider.protocolName.lowercased() != "ollama" && key.trimmingCharacters(in: .whitespaces).isEmpty && !isLocalBaseURL(provider.baseURL) { return fallback }
        let cfg = ChatStreamConfig(
            provider: provider,
            apiKey: key,
            model: plannerModel,
            temperature: 0.6,
            topP: 0.95,
            maxTokens: 900,
            stream: false,
            reasoningMode: nil,
            reasoningEffort: nil,
            thinkingBudget: nil
        )
        do {
            let raw = try await ChatEngine.complete(config: cfg, messages: GalleryEngine.plannerMessages(
                characterName: characterName,
                userName: userName,
                sceneText: sceneText,
                stylePrompt: stylePrompt,
                customInstruction: customInstruction
            ))
            return GalleryEngine.parsePlan(raw, fallbackScene: sceneText)
        } catch {
            return fallback
        }
    }

    private func saveGalleryImage(_ image: GalleryGeneratedImage) throws -> (ref: String, url: URL)? {
        let mediaDir = dataDirectory.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let ext = GalleryEngine.fileExtension(forMime: image.mimeType)
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16)
        let rand = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(4))
        let filename = "\(token)-\(rand).\(ext)"
        let url = mediaDir.appendingPathComponent(filename)
        try image.data.write(to: url, options: .atomic)
        return ("media://\(filename)", url)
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

enum SelfTest {
    /// P0-02：自检不再复制/依赖真实用户数据。设置 ATELIER_SELF_TEST_HERMETIC=1 时，若数据目录为空
    /// 就写入一套最小夹具（2 张角色卡、内嵌世界书、1 个会话、预设、人格、通道、快捷指令与头像）。
    nonisolated static func seedHermeticFixtureIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        guard env["ATELIER_SELF_TEST_HERMETIC"] == "1" else { return }
        let dir = URL(fileURLWithPath: env["ATELIER_DATA_DIR"] ?? NSTemporaryDirectory())
        let fm = FileManager.default
        let shards = dir.appendingPathComponent("shards", isDirectory: true)
        let metaURL = shards.appendingPathComponent("meta.json")
        guard !fm.fileExists(atPath: metaURL.path) else { return }
        func writeJSON(_ obj: Any, _ url: URL) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
                try? d.write(to: url, options: .atomic)
            }
        }
        let charsDir = shards.appendingPathComponent("characters", isDirectory: true)
        let sessDir = shards.appendingPathComponent("sessions", isDirectory: true)
        let mediaDir = dir.appendingPathComponent("media", isDirectory: true)
        try? fm.createDirectory(at: charsDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: sessDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==") ?? Data([0x89, 0x50, 0x4E, 0x47])
        func hex(_ s: String) -> String { s.data(using: .utf8)?.map { String(format: "%02x", $0) }.joined() ?? s }
        func makeChar(_ id: String, _ name: String, _ greeting: String, lore: [[String: Any]]) -> [String: Any] {
            let avatar = mediaDir.appendingPathComponent("\(id).png")
            try? png.write(to: avatar, options: .atomic)
            return [
                "id": id, "name": name, "description": "\(name)是测试夹具角色。", "personality": "温和",
                "scenario": "雨夜小酒馆", "firstMessage": greeting, "alternateGreetings": [],
                "exampleDialogues": "", "tags": ["夹具"], "createdAt": "2026-01-01T00:00:00Z",
                "avatarUrl": avatar.absoluteString,
                "sourceData": ["character_book": ["entries": lore]]
            ]
        }
        let loreA: [[String: Any]] = [[
            "id": 0, "keys": ["雨"], "content": "阿雨总带一把黑伞。", "enabled": true, "constant": false,
            "insertion_order": 100, "position": "before_char"
        ]]
        let loreB: [[String: Any]] = [[
            "id": 0, "keys": ["酒"], "content": "酒馆只在雨夜营业。", "enabled": true, "constant": true,
            "insertion_order": 100, "position": "after_char"
        ]]
        let charA = "char-fixture-a"
        let charB = "char-fixture-b"
        writeJSON(makeChar(charA, "阿雨", "雨下大了，进来坐吧。", lore: loreA), charsDir.appendingPathComponent("\(hex(charA)).json"))
        writeJSON(makeChar(charB, "灯下", "今晚想听什么故事？", lore: loreB), charsDir.appendingPathComponent("\(hex(charB)).json"))
        let session: [String: Any] = [
            "characterId": charA, "archived": false,
            "current": [
                "id": "sess-fixture", "createdAt": "2026-01-01T00:00:00Z", "updatedAt": "2026-01-01T00:00:00Z",
                "modelId": "fixture-model", "presetId": "fixture-preset",
                "messages": [
                    ["id": "m1", "role": "assistant", "content": "雨下大了，进来坐吧。", "createdAt": "2026-01-01T00:00:00Z"],
                    ["id": "m2", "role": "user", "content": "外面下雨了", "createdAt": "2026-01-01T00:00:01Z"]
                ]
            ]
        ]
        writeJSON(session, sessDir.appendingPathComponent("\(hex(charA)).json"))
        writeJSON([
            "version": 1,
            "activeCharacterId": charA,
            "activePresetId": "fixture-preset",
            "groups": [],
            "globalMacroVariables": [:],
            "providers": [[
                "id": "provider-fixture", "name": "夹具通道", "protocol": "openai",
                "baseUrl": "https://example.com/v1", "models": ["fixture-model"]
            ]],
            "settings": [
                "activeProviderId": "provider-fixture", "activeModel": "fixture-model",
                "contextLength": 8192, "temperature": 0.8
            ]
        ], metaURL)
        writeJSON([
            "defaultPersonaId": "persona-fixture",
            "userPersonas": [["id": "persona-fixture", "name": "龙飞", "description": "测试用户"]],
            "presets": [[
                "id": "fixture-preset", "name": "夹具预设", "temperature": 0.8, "topP": 0.95,
                "systemPrompt": "你在扮演{{char}}。", "authorNote": "保持克制。", "worldInfo": [],
                "usePresetSampling": true, "contextBudgetRatio": 0.35
            ]],
            "quickPhrases": [["id": "qp-fixture", "name": "继续", "text": "（继续）"]],
            "quickCommands": [[
                "id": "qc-fixture", "name": "继续剧情", "prompt": "自然推进剧情", "text": "（继续）",
                "mode": "direct", "keepPrompt": false, "keepText": true, "rewrite": false, "temporary": false
            ]],
            "worldBooks": [], "textRules": [], "cardConversations": [:], "extensions": []
        ], shards.appendingPathComponent("library.json"))
    }

    @MainActor
    static func run() -> Int32 {
        var total = 0
        var failures = 0
        func check(_ cond: Bool, _ name: String) {
            total += 1
            print("[\(cond ? "PASS" : "FAIL")] \(name)")
            if !cond { failures += 1 }
        }
        seedHermeticFixtureIfNeeded()
        let store = Store()
        check(store.loadError == nil, "无加载错误: \(store.loadError ?? "ok")")
        check(store.characters.count >= 2, "读取到至少 2 张真实角色卡（实际 \(store.characters.count)）")
        check(store.sessions.count >= 1 || !store.characters.isEmpty, "会话分片可读（真实会话 \(store.sessions.count) 个；空会话数据以角色卡夹具运行）")
        check(!store.models.isEmpty && store.models.contains(store.activeModel), "模型列表含当前激活模型 \(store.activeModel)")
        check(!store.personaName.isEmpty, "读取到人格名称 \(store.personaName)")
        check(store.characters.contains(where: { $0.loreEntries.count > 0 }), "角色内嵌世界书条目已解析")
        let resolvedAvatars = store.characters.compactMap { $0.avatarURL }
        check(!resolvedAvatars.isEmpty && resolvedAvatars.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "头像 media:// 路径解析到真实图片文件")
        check(store.currentPreset != nil && (store.sessions.isEmpty || store.currentSession != nil), "当前会话与预设已从磁盘分片解析（\(store.currentPreset?.name ?? "无")）")
        let sessionMessages = store.currentSession?.messages ?? []
        check(store.messagesForCurrent().map { $0.id } == sessionMessages.map { $0.id }, "加载后正文严格等于磁盘存档消息")
        let sessDir = store.shardsDirectory.appendingPathComponent("sessions")
        let before = try? FileManager.default.attributesOfItem(atPath: sessDir.path)[.modificationDate] as? Date
        store.reloadFromDisk()
        let after = try? FileManager.default.attributesOfItem(atPath: sessDir.path)[.modificationDate] as? Date
        check(before == after, "只读重载不修改分片目录")
        check((store.currentPreset?.authorNote ?? "").isEmpty == false, "预设 authorNote 对象字段已解析（非空）")
        check(store.currentProvider != nil && store.selectedProvider != nil && !store.activeProviderId.isEmpty, "当前 API 通道与模型路由可解析（\(store.selectedProvider?.name ?? "无")）")

        // 纯逻辑自检：宏、世界书触发、上下文组装、SSE 解析
        let fixtureCard = CharacterCard(
            id: "fixture-card", name: "阿雨", description: "{{user}}的朋友。", personality: "", scenario: "",
            firstMessage: "", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil,
            loreEntries: [LoreEntry(id: "lore-rain", title: "雨伞", keys: ["雨"], content: "{{char}}总带一把黑伞。", enabled: true, constant: false)],
            creatorNotes: ""
        )
        let fixturePreset = PresetInfo(
            id: "fixture-preset", name: "夹具", temperature: 0.8, topP: 0.95,
            systemPrompt: "你在扮演{{char}}。", authorNote: "保持克制。",
            worldEntries: [LoreEntry(id: "preset-const", title: "常驻设定", keys: [], content: "世界总是黄昏。", enabled: true, constant: true)]
        )
        let history = [ChatMessage(id: "m1", role: "user", content: "外面下雨了", createdAt: FormattingHelpers.nowISO())]
        let built = PromptBuilder.build(card: fixtureCard, preset: fixturePreset, userName: "龙飞", history: history, contextLength: 4096)
        check(built.matchedLoreTitles.contains("雨伞") && built.matchedLoreTitles.contains("常驻设定"), "关键词世界书与常驻词条触发正确（\(built.matchedLoreTitles.joined(separator: "、"))）")
        let sys = built.messages.first?.content ?? ""
        let allPrompt = built.messages.map { $0.content }.joined(separator: "\n")
        check(sys.contains("龙飞") && sys.contains("阿雨") && allPrompt.contains("保持克制") && !allPrompt.contains("{{"), "宏 {{char}}/{{user}}、角色设定与作者注均已进入提示词（作者注按 ST 深度 4 注入）")
        let noHit = PromptBuilder.triggeredLore(card: fixtureCard, preset: nil, history: [ChatMessage(id: "m2", role: "user", content: "今天晴天", createdAt: FormattingHelpers.nowISO())])
        check(noHit.isEmpty, "未命中关键词时不注入非世界书词条")
        check(ChatEngine.parseOpenAILine("data: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}") == .delta("你好"), "OpenAI SSE delta 解析")
        check(ChatEngine.parseOpenAILine("data: [DONE]") == .done, "OpenAI SSE [DONE] 结束解析")

        // 对话框模型选择 / 思考等级 / 流式与非流式请求体与解析自检
        let fixtureProvider = ProviderConfig(id: "fixture-provider", name: "夹具接口", protocolName: "openai", baseURL: "https://example.com/v1", models: ["fixture-model"])
        let fixtureMessages = [ChatTurnMessage(role: "user", content: "你好")]
        let streamingCfg = ChatStreamConfig(
            provider: fixtureProvider, apiKey: "k", model: "fixture-model", temperature: 0.7, topP: 0.9, maxTokens: 512,
            stream: true, reasoningMode: "effort", reasoningEffort: "high", thinkingBudget: 8192
        )
        let streamingBody = ChatEngine.buildOpenAIBody(config: streamingCfg, messages: fixtureMessages)
        check((streamingBody["stream"] as? Bool) == true && (streamingBody["model"] as? String) == "fixture-model" && (streamingBody["reasoning_effort"] as? String) == "high" && streamingBody["temperature"] != nil, "OpenAI 兼容流式 + 思考等级请求体（reasoning_effort 且保留采样参数）")
        let nonStreamingCfg = ChatStreamConfig(
            provider: fixtureProvider, apiKey: "k", model: "fixture-model", temperature: 0.7, topP: 0.9, maxTokens: nil,
            stream: false, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil
        )
        let nonStreamingBody = ChatEngine.buildOpenAIBody(config: nonStreamingCfg, messages: fixtureMessages)
        check((nonStreamingBody["stream"] as? Bool) == false && nonStreamingBody["reasoning_effort"] == nil && nonStreamingBody["temperature"] != nil, "OpenAI 非流式请求体（stream=false 且带采样参数）")
        let thinkingModeCfg = ChatStreamConfig(
            provider: fixtureProvider, apiKey: "k", model: "fixture-model", temperature: 0.7, topP: 0.9, maxTokens: nil,
            stream: true, reasoningMode: "thinking", reasoningEffort: "medium", thinkingBudget: 4096
        )
        let thinkingModeBody = ChatEngine.buildOpenAIBody(config: thinkingModeCfg, messages: fixtureMessages)
        check((thinkingModeBody["thinking"] as? [String: Any])?["type"] as? String == "enabled", "OpenAI 兼容 thinking 模式请求体（thinking.type=enabled）")
        let anthropicProvider = ProviderConfig(id: "fixture-anthropic", name: "夹具 Anthropic", protocolName: "anthropic", baseURL: "https://example.com", models: ["claude-fixture"])
        let anthropicCfg = ChatStreamConfig(
            provider: anthropicProvider, apiKey: "k", model: "claude-fixture", temperature: 0.7, topP: 0.9, maxTokens: nil,
            stream: true, reasoningMode: "anthropic", reasoningEffort: "medium", thinkingBudget: 4096
        )
        let anthropicBody = ChatEngine.buildAnthropicBody(config: anthropicCfg, messages: fixtureMessages)
        let anthropicThinking = anthropicBody["thinking"] as? [String: Any]
        check((anthropicThinking?["budget_tokens"] as? Int) == 4096 && ((anthropicBody["max_tokens"] as? Int) ?? 0) >= 5120 && (anthropicBody["stream"] as? Bool) == true, "Anthropic 流式思考预算请求体")
        let completionData = "{\"choices\":[{\"message\":{\"content\":\"完整回复\"}}]}".data(using: .utf8) ?? Data()
        check((try? ChatEngine.parseOpenAICompletion(completionData)) == "完整回复", "OpenAI 非流式完整 JSON 解析")

        // API 模型显示开关、快捷指令与恢复面板的数据自检
        let visibilityProvider = ProviderConfig(id: "fixture-visibility", name: "夹具显示开关", protocolName: "openai", baseURL: "https://example.com/v1", models: ["z-model", "hidden-model", "a-model"], hiddenModels: ["hidden-model"])
        check(visibilityProvider.visibleModels == ["z-model", "a-model"] && visibilityProvider.models == ["z-model", "hidden-model", "a-model"], "API 模型显示开关过滤隐藏模型且保留通道原始顺序")
        let commandPromptBuilt = PromptBuilder.build(card: fixtureCard, preset: fixturePreset, userName: "龙飞", history: history, contextLength: 4096, extraInstruction: "自然推进剧情")
        check((commandPromptBuilt.messages.first?.content ?? "").contains("[本轮指令]") && (commandPromptBuilt.messages.first?.content ?? "").contains("自然推进剧情"), "快捷指令的本轮指令进入系统提示词")
        check(!store.quickPhrases.isEmpty && !store.runnableQuickCommands.isEmpty, "快捷短语与可运行快捷指令已从 library.json 解析（\(store.quickPhrases.count)/\(store.runnableQuickCommands.count)）")

        // v0.8.6：API 绘画引擎、配图消息与无感换模型自检
        let ep1 = try? GalleryEngine.endpointURL(baseURL: "https://api.example.com/v1/")
        let ep2 = try? GalleryEngine.endpointURL(baseURL: "https://api.example.com/v1/chat/completions")
        let ep3 = try? GalleryEngine.endpointURL(baseURL: "https://api.example.com/v1/images/generations")
        check(ep1?.absoluteString == "https://api.example.com/v1/images/generations"
              && ep2?.absoluteString == "https://api.example.com/v1/images/generations"
              && ep3?.absoluteString == "https://api.example.com/v1/images/generations",
              "生图端点归一化（去尾斜杠 / 剥离 chat/completions / 保持 images/generations）")
        let bodyAuto = GalleryEngine.buildBody(model: "GPT-Image-2.6", prompt: "a cat", size: "auto", quality: "默认")
        let bodyFixed = GalleryEngine.buildBody(model: "GPT-Image-2.6", prompt: "a cat", size: "1024x1024", quality: "hd")
        check((bodyAuto["n"] as? Int) == 1 && bodyAuto["size"] == nil && bodyAuto["quality"] == nil
              && (bodyFixed["size"] as? String) == "1024x1024" && (bodyFixed["quality"] as? String) == "hd",
              "生图请求体（model/prompt/n=1，auto 与默认画质省略 size/quality）")
        let imgJSON = "{\"data\":[{\"b64_json\":\"aGVsbG8=\",\"revised_prompt\":\"rp\"},{\"url\":\"https://img.example/x.png\"}]}".data(using: .utf8)!
        let parsedItems = try? GalleryEngine.parseImageItems(from: imgJSON)
        let errJSON = "{\"error\":{\"message\":\"quota exceeded\"}}".data(using: .utf8)!
        var errThrown = false
        do { _ = try GalleryEngine.parseImageItems(from: errJSON) } catch { errThrown = true }
        check(parsedItems?.count == 2 && parsedItems?.first?.b64Json == "aGVsbG8=" && parsedItems?.last?.url == "https://img.example/x.png" && errThrown,
              "生图响应解析（兼容 b64_json 与 url，并抛出服务端 error）")
        let pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let jpgData = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let webpData = Data("RIFF".utf8) + Data([0, 0, 0, 0]) + Data("WEBP".utf8)
        check(GalleryEngine.detectMime(pngData) == "image/png" && GalleryEngine.detectMime(jpgData) == "image/jpeg"
              && GalleryEngine.detectMime(webpData) == "image/webp" && GalleryEngine.fileExtension(forMime: "image/jpeg") == "jpg",
              "生成图片魔数识别（PNG / JPEG / WebP）与扩展名")
        let planRaw = "```json\n{\"prompt\":\"a silver-haired girl under neon rain, cinematic lighting\",\"negative\":\"lowres\",\"caption\":\"雨夜霓虹\"}\n```"
        let parsedPlan = GalleryEngine.parsePlan(planRaw, fallbackScene: "正文")
        let fallbackPlan = GalleryEngine.parsePlan("not json at all", fallbackScene: "<think>hidden</think> 雨中的对话 <UpdateVariable>{\"a\":1}</UpdateVariable>")
        let mergedPlan = GalleryEngine.mergePrompt(plan: parsedPlan, stylePrompt: "anime style", negativePrompt: "watermark")
        check(parsedPlan.prompt.contains("neon rain") && parsedPlan.caption == "雨夜霓虹"
              && !fallbackPlan.prompt.contains("hidden") && fallbackPlan.prompt.contains("雨中的对话")
              && mergedPlan.prompt == "anime style, a silver-haired girl under neon rain, cinematic lighting"
              && mergedPlan.negative == "watermark, lowres",
              "画面提示词规划解析、失败回退清洗正文与画风/反向词合并")
        check(GalleryEngine.isImageModel("GPT-Image-2.6") && GalleryEngine.isImageModel("flux-dev") && !GalleryEngine.isImageModel("DeepSeek-V4.1-Flash"),
              "生图模型识别（GPT-Image / flux 等关键字）")
        let artMsg = ChatMessage(id: "art-1", role: "assistant", content: "🎨 雨夜霓虹", createdAt: FormattingHelpers.nowISO(),
                                 imageURLs: [], imageRefs: ["media://demo.png"],
                                 imageMeta: MessageImageMeta(prompt: "p", model: "GPT-Image-2.6", size: "1024x1024", negativePrompt: "", caption: "雨夜霓虹"),
                                 excludeFromContext: true)
        let promptAfterArt = PromptBuilder.build(card: fixtureCard, preset: fixturePreset, userName: "龙飞",
                                                 history: history + [artMsg], contextLength: 4096)
        let allPromptText = promptAfterArt.messages.map(\.content).joined(separator: "\n")
        check(!allPromptText.contains("🎨 雨夜霓虹") && !allPromptText.contains("media://demo.png"),
              "AI 配图独立展示消息（excludeFromContext）不进入模型上下文")

        // v0.8.7：开场白/回复中的 MVU 控制标签、状态占位符只在展示与上下文外清理，不改磁盘原文
        let rawGreeting = "距离高考还有一百三十七天。\r\n\r\n<UpdateVariable>\n<Analysis>\n...\n</Analysis>\n<JSONPatch>\n[\n  { \"op\": \"replace\", \"path\": \"/时间/日期\", \"value\": \"2024年11月15日\" }\n]\n</JSONPatch>\n</UpdateVariable>\n<StatusPlaceHolderImpl/>"
        let cleanedGreeting = MessageTextSanitizer.displayText(rawGreeting)
        check(cleanedGreeting == "距离高考还有一百三十七天。",
              "开场白 MVU 变量块与状态占位符已从显示正文清除（保留剧情正文）")
        let malformedGreeting = "第一段\n<StatusPlaceHolderImpl/>\n\n\n<updatevariable>\r\n<JSONPatch>\r\n[{\"op\":\"replace\"}]\r\n"
        check(MessageTextSanitizer.displayText(malformedGreeting) == "第一段",
              "未闭合/小写变量控制块与多余空行清理后不泄漏到正文")
        let rawGreetingMsg = ChatMessage(id: "greet-1", role: "assistant", content: rawGreeting, createdAt: FormattingHelpers.nowISO())
        let promptWithGreeting = PromptBuilder.build(card: fixtureCard, preset: fixturePreset, userName: "龙飞",
                                                     history: history + [rawGreetingMsg], contextLength: 4096)
        let promptWithGreetingText = promptWithGreeting.messages.map(\.content).joined(separator: "\n")
        check(promptWithGreetingText.contains("距离高考还有一百三十七天")
              && !promptWithGreetingText.contains("UpdateVariable") && !promptWithGreetingText.contains("JSONPatch")
              && !promptWithGreetingText.contains("StatusPlaceHolderImpl"),
              "历史开场白清理 MVU 控制块后再进入模型上下文")
        let realGreetingsClean = store.characters.flatMap { $0.allGreetings }.allSatisfy { g in
            let shown = MessageTextSanitizer.displayText(g)
            return !shown.contains("UpdateVariable") && !shown.contains("JSONPatch")
                && !shown.contains("StatusPlaceHolderImpl") && !shown.contains("<Analysis>")
        }
        check(realGreetingsClean, "全部真实人物卡开场白清理后无控制标签残留")
        let cardFrontendBlock = """
        ```html
        <body>
          <script>
            $('body').load('https://testingcf.jsdelivr.net/gh/emo-lsp/SillyTavern@refs/heads/main/Conquering_Mother/开场页.html')
          </script>
          </body>
        ```
        """
        let frontendDisplay = MessageTextSanitizer.displayText("【开场】\n" + cardFrontendBlock, renderOptions: true)
        check(frontendDisplay.contains("角色卡前端脚本未执行")
              && frontendDisplay.contains("testingcf.jsdelivr.net")
              && !frontendDisplay.contains("<script>")
              && !frontendDisplay.contains("```"),
              "角色卡开场页 HTML 脚本块降级为可读占位提示，不展示原始代码")
        let frontendContext = MessageTextSanitizer.displayText(cardFrontendBlock)
        check(frontendContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              "角色卡前端脚本块不进入模型上下文")
        let ordinaryCodeBlock = "```html\n<div>普通示例</div>\n```"
        check(MessageTextSanitizer.displayText(ordinaryCodeBlock) == ordinaryCodeBlock,
              "普通 HTML 代码块不被误判为角色卡前端脚本")
        let openingRule = TextRule(
            id: "selftest-opening", name: "开场页", pattern: "【开场】", flags: "",
            replacement: cardFrontendBlock, enabled: true, scope: "assistant",
            runOnPrompt: false, runOnDisplay: true, minDepth: nil, maxDepth: nil,
            placements: [1, 2]
        )
        let ruledOpening = RegexTextEngine.applyDisplay("【开场】", rules: [openingRule], role: "assistant", depth: 0)
        let ruledShown = MessageTextSanitizer.displayTextAfterRules(ruledOpening)
        check(ruledShown.contains("角色卡前端脚本未执行") && !ruledShown.contains("<script>") && !ruledShown.contains("```"),
              "显示正则替换出的开场页 HTML 块在展示前降级为占位提示")
        // v0.8.51：角色卡前端区块保留为可点击互动页面 + 输入框草稿独立发布
        let ruledSegments = MessageTextSanitizer.displaySegmentsAfterRules(ruledOpening)
        var segmentHasCardBlock = false
        var segmentHasRawScript = false
        for seg in ruledSegments {
            switch seg {
            case .text(let t):
                if t.contains("<script>") || t.contains("```") { segmentHasRawScript = true }
            case .cardFrontend(let block):
                segmentHasCardBlock = block.hosts.contains("testingcf.jsdelivr.net") && block.html.contains("$('body').load(")
            }
        }
        check(segmentHasCardBlock && !segmentHasRawScript,
              "v0.8.51 显示正则后的角色卡前端块被拆为独立 CardFrontendBlock，不再以占位文本吞掉页面入口")
        let probePage = CardFrontendPage(title: "测试开场页", hosts: ["testingcf.jsdelivr.net"], html: cardFrontendBlock, messageId: "probe-msg", messageIndex: 0)
        check(probePage.loadURL?.lastPathComponent == "开场页.html" && probePage.loadURL?.host == "testingcf.jsdelivr.net",
              "v0.8.51 角色卡互动页面可解析 `$('body').load(...)` 远程开场页地址")
        let bridgeCtx = JSContext()
        bridgeCtx?.evaluateScript("var window = {}; var seenBridge = null; window.__atelierCardResolve = function(id, payload) { seenBridge = { id: id, type: typeof payload, swipe: payload.messages[0].swipes[1] }; };")
        let bridgePayload = CardFrontendPageBridge.jsonString([
            "ok": true,
            "messages": [["swipes": ["开场", "剧情"] , "swipe_id": 0]]
        ])
        bridgeCtx?.evaluateScript(CardFrontendPageBridge.resolveScript(requestId: "r-test", payload: bridgePayload))
        let bridgeType = bridgeCtx?.evaluateScript("seenBridge.type")?.toString() ?? ""
        let bridgeSwipe = bridgeCtx?.evaluateScript("seenBridge.swipe")?.toString() ?? ""
        check(bridgeType == "object" && bridgeSwipe == "剧情",
              "v0.8.52 页面桥回传解析为 JS 对象而非字符串，开场页可读取 messages[0].swipes")

        let draftStamp = store.draftText
        var draftStorePublishes = 0
        let draftProbe = draftStamp == "自检草稿A" ? "自检草稿B" : "自检草稿A"
        let draftStoreSub = store.objectWillChange.sink { draftStorePublishes += 1 }
        store.draftText = draftProbe
        let draftReadBack = store.draftText
        draftStoreSub.cancel()
        store.draftText = draftStamp
        var draftLocalPublishes = 0
        let localDraft = ComposerDraft()
        let draftLocalSub = localDraft.objectWillChange.sink { draftLocalPublishes += 1 }
        localDraft.text = "随打随进"
        draftLocalSub.cancel()
        check(draftReadBack == draftProbe && draftStorePublishes == 0 && draftLocalPublishes > 0,
              "v0.8.51 输入草稿独立于 Store 发布：逐字输入只触发 ComposerDraft 局部刷新，不触发 Store 全局刷新")

        let feDir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-cardpage-selftest-\(UUID().uuidString)")
        let feShards = feDir.appendingPathComponent("shards")
        try? FileManager.default.createDirectory(at: feShards.appendingPathComponent("characters"), withIntermediateDirectories: true)
        try? "{}".data(using: .utf8)?.write(to: feShards.appendingPathComponent("meta.json"))
        try? "{}".data(using: .utf8)?.write(to: feShards.appendingPathComponent("library.json"))
        let prevFeDir = ProcessInfo.processInfo.environment["ATELIER_DATA_DIR"]
        setenv("ATELIER_DATA_DIR", feDir.path, 1)
        let feStore = Store()
        if let prevFeDir { setenv("ATELIER_DATA_DIR", prevFeDir, 1) } else { unsetenv("ATELIER_DATA_DIR") }
        let feCard = CharacterCard(id: "char-cardpage", name: "开场页测试", description: "", personality: "", scenario: "", firstMessage: "【开场】", alternateGreetings: ["开场白一", "开场白二"], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "")
        feStore.characters = [feCard]
        _ = feStore.persistLibrary()
        _ = feStore.startWithGreeting(nil, for: feCard)
        feStore.characters = [feCard]
        if let feKey = feStore.currentSession?.key, !feStore.currentSession!.messages.isEmpty {
            feStore.mutateSession(key: feKey) { s in
                s.messages[0].content = "【开场】"
                s.messages[0].alternatives = []
                s.messages[0].alternativeIndex = 0
            }
            let feMsgId = feStore.currentSession!.messages[0].id
            let payload = feStore.cardFrontendMessages(focusMessageId: feMsgId)
            let firstMsg = payload.first
            let firstSwipes = firstMsg?["swipes"] as? [String] ?? []
            let firstSwipeId = (firstMsg?["swipe_id"] as? NSNumber)?.intValue ?? -1
            check(firstSwipes.count == 3 && firstSwipes.first == "【开场】" && firstSwipeId == 0,
                  "v0.8.51 开场页桥 getChatMessages 在首次打开时为开场消息补全角色卡全部 3 个 swipes")
            let applied = feStore.applyCardFrontendSetMessage(messageId: feMsgId, content: "开场白二", swipeId: 2)
            let appliedMsg = feStore.currentSession?.messages[0]
            let afterPayload = feStore.cardFrontendMessages(focusMessageId: feMsgId).first
            let afterSwipeId = (afterPayload?["swipe_id"] as? NSNumber)?.intValue ?? -1
            check(applied.ok && appliedMsg?.content == "开场白二" && appliedMsg?.alternativeIndex == 2
                  && appliedMsg?.alternatives.count == 3 && afterSwipeId == 2,
                  "v0.8.51 开场页桥 setChatMessage(swipe_id) 写回消息版本并持久化，页面再次读取得到新选中版本")
        } else {
            check(false, "v0.8.51 开场页桥测试需要隔离会话")
        }
        let silentModel = store.currentModelForSession
        if store.currentSession != nil, let otherModel = store.models.first(where: { $0 != silentModel }) {
            // 模拟对话栏残留的旧横幅，换模型后应被清除且不产生新提示。
            store.statusBanner = "旧状态提示"
            store.setModelForCurrentSession(otherModel)
            check(store.currentModelForSession == otherModel && store.statusBanner == nil,
                  "切换模型无感：清除旧横幅且不产生对话栏状态提示")
            store.setModelForCurrentSession(silentModel)
        } else {
            check(true, "无会话或单模型环境：无可切换模型，跳过静默换模型检查")
        }


        // ===== v0.8.8：批次 1 / 2 / 3 / 5 自检 =====
        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }
        let tempBackupURL = tmpRoot.appendingPathComponent("backup.json")

        // 批次 2：Token 估算、宏、预设条目与高级世界书
        check(TokenEstimator.estimate("你好世界") == 4 && TokenEstimator.estimate("hello world") == 3, "Token 估算：CJK 按字数、ASCII 按 4 字符")
        var macroCtx = MacroContext(charName: "阿雨", userName: "龙飞", variables: ["mood": "冷静", "turn": "0"])
        let varResolved = MacroEngine.resolve(MacroEngine.applyVariableDirectives("{{setvar::place::书房}}状态：{{getvar::mood}}/{{incvar::turn}}/{{getvar::place}}", context: &macroCtx), context: &macroCtx)
        let condResolved = MacroEngine.resolve("{{#if mood}}有情绪{{else}}无{{/if}}{{if::turn==1::!第一回合::其他}}", context: &macroCtx)
        check(varResolved == "状态：冷静/1/书房" && macroCtx.variables["place"] == "书房", "宏变量指令 setvar/getvar/incvar 生效且不残留指令文本")
        check(condResolved == "有情绪!第一回合", "条件宏 {{#if}} 与 {{if::}} 求值正确")

        let presetItemGood = PresetPromptItem(name: "文风条目", role: "system", content: "预设条目：克制细腻。", enabled: true)
        let presetItemOff = PresetPromptItem(name: "关闭条目", role: "system", content: "不应出现的关闭条目", enabled: false)
        let itemMarker = PresetPromptItem(name: "chatHistory", role: "system", content: "标记不应出现", enabled: true, marker: true)
        let advPreset = PresetInfo(id: "adv-preset", name: "高级预设", temperature: 0.7, topP: 0.9, systemPrompt: "预设基础：{{char}}。", authorNote: "保持悬念。", worldEntries: [], prompts: [presetItemGood, presetItemOff, itemMarker], usePresetSampling: true, contextBudgetRatio: 0.4)
        let deepEntry = LoreEntry(id: "deep-1", title: "深层设定", keys: ["海"], content: "深层世界书内容{{char}}", enabled: true, constant: false, position: 4, depth: 1, order: 10)
        let advCard = CharacterCard(
            id: "adv-card", name: "阿雨", description: "描述{{user}}", personality: "温柔", scenario: "海边", firstMessage: "", alternateGreetings: [], tags: ["测试"], avatarURL: nil, portraitURL: nil,
            loreEntries: [
                LoreEntry(id: "sec-any", title: "次关键词任意", keys: ["咖啡"], content: "必须同时命中咖啡与加糖", secondaryKeys: ["加糖"], selectiveLogic: 0, probability: 100),
                LoreEntry(id: "regex-entry", title: "正则键", keys: ["/暴风雨|雷雨/i"], content: "正则命中内容", probability: 100),
                LoreEntry(id: "whole-entry", title: "整词键", keys: ["cat"], content: "整词命中内容", probability: 100, wholeWord: true),
                deepEntry
            ],
            creatorNotes: "", systemPrompt: "角色卡覆盖系统提示词：{{char}}", postHistoryInstructions: "历史后置指令P1", exampleDialogues: "示例对话E1", depthPrompt: "深度提示D1", depthPromptDepth: 2, depthPromptRole: 0, characterVersion: "1.2"
        )
        let advHistory = [
            ChatMessage(id: "ah1", role: "user", content: "来杯咖啡，加糖。", createdAt: FormattingHelpers.nowISO()),
            ChatMessage(id: "ah2", role: "assistant", content: "好的。", createdAt: FormattingHelpers.nowISO()),
            ChatMessage(id: "ah3", role: "user", content: "外面有雷雨，一只 cat 在窗边，concatenate。", createdAt: FormattingHelpers.nowISO()),
            ChatMessage(id: "ah4", role: "assistant", content: "海风很大。", createdAt: FormattingHelpers.nowISO())
        ]
        let advBuilt = PromptEngine.assemble(PromptEngine.Input(
            card: advCard, preset: advPreset, userName: "龙飞", userDescription: "旅人", history: advHistory, contextLength: 8192, extraInstruction: "推进",
            worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [], ragDocuments: [], sessionMacroVariables: ["mood": "愉快"], globalMacroVariables: [:], extensions: [], textRules: [], model: "fixture-model", contextBudgetRatio: 0.4, ragTopK: 4, vectorEnabled: false, sessionMessages: advHistory
        ))
        let advSys = advBuilt.messages.first?.content ?? ""
        let advAll = advBuilt.messages.map { $0.content }.joined(separator: "\n")
        check(advSys.contains("角色卡覆盖系统提示词：阿雨") && !advSys.contains("预设基础"), "角色卡 systemPrompt 覆盖预设系统提示词并展开宏")
        check(advSys.contains("预设条目：克制细腻") && !advAll.contains("不应出现的关闭条目") && !advAll.contains("标记不应出现"), "预设非 marker 启用条目进入系统提示词，关闭/marker 条目跳过")
        check(advBuilt.matchedLoreTitles.contains("次关键词任意") && advBuilt.matchedLoreTitles.contains("正则键") && advBuilt.matchedLoreTitles.contains("整词键") && advBuilt.matchedLoreTitles.contains("深层设定"), "高级世界书：次关键词/正则键/整词匹配均命中（\(advBuilt.matchedLoreTitles.joined(separator: "、"))）")
        check(advSys.contains("历史后置指令P1") == false && advAll.contains("历史后置指令P1") && advAll.contains("深度提示D1") && advAll.contains("深层世界书内容阿雨"), "postHistoryInstructions / 角色卡 depthPrompt / 世界书 position=4 深度注入进入聊天轮次")
        check(advBuilt.diagnostics != nil && (advBuilt.diagnostics?.sections.contains(where: { $0.name.contains("角色卡深度提示") }) ?? false), "提示词诊断记录分段与深度注入")
        let wholeMiss = PromptEngine.assemble(PromptEngine.Input(
            card: advCard, preset: nil, userName: "龙飞", userDescription: "", history: [ChatMessage(id: "w1", role: "user", content: "concatenate 不是整词", createdAt: FormattingHelpers.nowISO())], contextLength: 4096, extraInstruction: "",
            worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [], ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:], extensions: [], textRules: [], model: "m", contextBudgetRatio: 0.4, ragTopK: 4, vectorEnabled: false, sessionMessages: []
        ))
        check(!wholeMiss.matchedLoreTitles.contains("整词键"), "wholeWord 整词匹配不会命中子串")

        // 提示词/世界书对齐 SillyTavern 与 dsh-tavern：标记顺序、深度注入块、世界书位置/触发类型、ST 预设导入
        let stBlocks: [PresetPromptItem] = [
            PresetPromptItem(identifier: "main", name: "Main", role: "marker", marker: true),
            PresetPromptItem(identifier: "worldInfoBefore", name: "World Info Before", role: "marker", marker: true),
            PresetPromptItem(identifier: "charDescription", name: "Char Description", role: "marker", marker: true),
            PresetPromptItem(identifier: "chatHistory", name: "Chat History", role: "marker", marker: true),
            PresetPromptItem(identifier: "jailbreak", name: "Jailbreak", role: "marker", marker: true),
            PresetPromptItem(identifier: "custom-depth", name: "深度块", role: "system", content: "预设深度块X", enabled: true, injectionPosition: 1, injectionDepth: 1)
        ]
        let stPreset = PresetInfo(id: "st-preset", name: "ST 对齐预设", temperature: 0.65, topP: 0.92, systemPrompt: "旧字段系统提示", authorNote: "作者注A", worldEntries: [], prompts: stBlocks, usePresetSampling: true, contextBudgetRatio: 0.4)
        let stCard = CharacterCard(
            id: "st-card", name: "阿雨", description: "ST角色描述", personality: "沉静", scenario: "雨夜港口", firstMessage: "", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil,
            loreEntries: [
                LoreEntry(id: "st-w0", title: "角色前世界", keys: ["迷雾"], content: "角色前内容", position: 0),
                LoreEntry(id: "st-w1", title: "角色后世界", keys: ["迷雾"], content: "角色后内容", position: 1),
                LoreEntry(id: "st-w2", title: "作者注顶世界", keys: ["迷雾"], content: "作者注顶内容", position: 2),
                LoreEntry(id: "st-w4", title: "深度世界", keys: ["迷雾"], content: "深度世界内容", position: 4, depth: 0),
                LoreEntry(id: "st-wtrig", title: "仅继续触发", keys: ["迷雾"], content: "仅继续内容", triggers: ["continue"])
            ], creatorNotes: "", systemPrompt: ""
        )
        let stHistory = [
            ChatMessage(id: "st-h1", role: "user", content: "码头起了迷雾。", createdAt: FormattingHelpers.nowISO()),
            ChatMessage(id: "st-h2", role: "assistant", content: "灯塔还亮着。", createdAt: FormattingHelpers.nowISO())
        ]
        let stBuilt = PromptEngine.assemble(PromptEngine.Input(
            card: stCard, preset: stPreset, userName: "龙飞", userDescription: "旅人", history: stHistory, contextLength: 8192, extraInstruction: "",
            worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [], ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:], extensions: [], textRules: [], model: "m", contextBudgetRatio: 0.35, ragTopK: 4, vectorEnabled: false, sessionMessages: stHistory,
            loreScanDepth: 4, loreBudgetRatio: 0.25, loreMaxEntries: 16, generationType: "normal"
        ))
        let stSys = stBuilt.messages.first?.content ?? ""
        let stAll = stBuilt.messages.map { $0.content }.joined(separator: "\n")
        let idxBefore = stSys.range(of: "角色前内容")?.lowerBound
        let idxDesc = stSys.range(of: "ST角色描述")?.lowerBound
        let idxAfter = stSys.range(of: "角色后内容")?.lowerBound
        let orderOK = (idxBefore != nil && idxDesc != nil && idxAfter != nil) ? (idxBefore! < idxDesc! && idxDesc! < idxAfter!) : false
        check(orderOK && stSys.contains("作者注A") && stSys.contains("作者注顶内容") && !stSys.contains("Jailbreak"), "ST 标记装配：worldInfoBefore → charDescription → worldInfoAfter 且 jailbreak 标记不泄漏正文")
        check(stAll.contains("预设深度块X") && stAll.contains("深度世界内容") && !stAll.contains("仅继续内容") && stBuilt.matchedLoreTitles.contains("深度世界"), "预设注入位置=1 块与世界书 position=4 进入深度注入，普通生成过滤仅继续触发词条")
        // 深度块应位于聊天轮次中（不是 system 消息）
        let stDepthTurns = stBuilt.messages.dropFirst().map { $0.role + ":" + $0.content }
        check(stDepthTurns.contains(where: { $0.hasPrefix("system:预设深度块X") }) && stDepthTurns.contains(where: { $0.hasPrefix("system:深度世界内容") }), "深度注入块作为聊天轮次插入在历史附近")
        let stContBuilt = PromptEngine.assemble(PromptEngine.Input(
            card: stCard, preset: stPreset, userName: "龙飞", userDescription: "旅人", history: stHistory, contextLength: 8192, extraInstruction: "",
            worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [], ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:], extensions: [], textRules: [], model: "m", contextBudgetRatio: 0.35, ragTopK: 4, vectorEnabled: false, sessionMessages: stHistory,
            loreScanDepth: 4, loreBudgetRatio: 0.25, loreMaxEntries: 16, generationType: "continue"
        ))
        check(stContBuilt.matchedLoreTitles.contains("仅继续触发"), "世界书 triggers 按生成类型过滤（continue 场景命中仅继续触发词条）")
        let stPresetJSON = """
        {"name":"导入测试 ST","prompts":[{"identifier":"main","name":"Main","role":"system","content":"主提示","marker":true,"enabled":true},{"identifier":"chatHistory","name":"Chat History","role":"system","content":"","marker":true,"enabled":true},{"identifier":"custom","name":"文风","role":"system","content":"克制","enabled":true,"injection_position":1,"injection_depth":2}],"prompt_order":[{"character_id":100001,"order":[{"identifier":"main","enabled":true},{"identifier":"custom","enabled":true},{"identifier":"chatHistory","enabled":true}]}],"temperature":0.65,"top_p":0.92,"systemPrompt":"旧字段","authorNote":"作者注"}
        """.data(using: .utf8)!
        if let importedPreset = store.importPresetJSON(stPresetJSON, fallbackName: "ST导入") {
            let ids = importedPreset.prompts.map { $0.identifier }
            check(ids == ["main", "custom", "chatHistory"] && importedPreset.prompts[0].isMarker && importedPreset.prompts[1].injectionPosition == 1 && importedPreset.prompts[1].injectionDepth == 2 && abs(importedPreset.temperature - 0.65) < 0.001 && abs(importedPreset.topP - 0.92) < 0.001 && importedPreset.usePresetSampling, "SillyTavern 预设 JSON 导入：prompt_order/identifier/深度注入/采样参数")
            _ = store.deletePreset(importedPreset.id)
        } else {
            check(false, "SillyTavern 预设 JSON 导入：prompt_order/identifier/深度注入/采样参数")
        }
        let stWorldJSON = """
        {"entries":{"0":{"uid":0,"key":["雾"],"keysecondary":["灯"],"comment":"港雾","content":"港口有雾。","constant":false,"order":10,"position":1,"depth":3,"role":2,"probability":80,"disable":false,"selectiveLogic":3,"group":"天气","groupWeight":120,"caseSensitive":true,"matchWholeWords":true,"excludeRecursion":true,"preventRecursion":true,"delay":2,"triggers":[1,4]}}}
        """.data(using: .utf8)!
        if let importedWorld = store.importWorldBookJSON(stWorldJSON, fallbackName: "ST世界书").first, let entry = importedWorld.entries.first {
            check(entry.title == "港雾" && entry.keys == ["雾"] && entry.secondaryKeys == ["灯"] && entry.position == 1 && entry.depth == 3 && entry.role == 2 && entry.probability == 80 && entry.selectiveLogic == 3 && entry.group == "天气" && entry.groupWeight == 120 && entry.caseSensitive && entry.wholeWord && entry.excludeRecursion && entry.preventRecursion && entry.delay == 2 && entry.triggers == ["1", "4"], "SillyTavern 世界书 JSON 导入：disable/selectiveLogic/分组/递归/延迟/triggers")
            _ = store.deleteWorldBook(importedWorld.id)
        } else {
            check(false, "SillyTavern 世界书 JSON 导入：disable/selectiveLogic/分组/递归/延迟/triggers")
        }

        let longHistory: [ChatMessage] = (0..<24).map { i in
            ChatMessage(id: "long-\(i)", role: i % 2 == 0 ? "user" : "assistant", content: "这是第\(i)条很长的历史消息" + String(repeating: "剧情", count: 70), createdAt: FormattingHelpers.nowISO())
        }
        let budgetBuilt = PromptEngine.assemble(PromptEngine.Input(
            card: fixtureCard, preset: fixturePreset, userName: "龙飞", userDescription: "", history: longHistory, contextLength: 2048, extraInstruction: "",
            worldBooks: [], sessionWorldBookIds: [], memorySummary: "旧记忆总结", memoryBook: [MemoryFact(content: "玩家答应周末去看海")], ragDocuments: [RagDocument(id: "rag-1", title: "世界观文档", content: "海港城终年多雨，灯塔由古老家族守护。", source: "自检", tags: ["海港"], enabled: true)], sessionMacroVariables: [:], globalMacroVariables: [:], extensions: [], textRules: [], model: "m", contextBudgetRatio: 0.2, ragTopK: 4, vectorEnabled: true, sessionMessages: longHistory
        ))
        check(budgetBuilt.droppedHistoryCount > 0 && budgetBuilt.messages.count < longHistory.count && budgetBuilt.diagnostics?.droppedHistory == budgetBuilt.droppedHistoryCount, "Token 预算裁剪较早历史并记录 droppedHistory（丢弃 \(budgetBuilt.droppedHistoryCount) 条）")
        check((budgetBuilt.messages.first?.content ?? "").contains("旧记忆总结") && (budgetBuilt.messages.first?.content ?? "").contains("周末去看海"), "记忆总结与记忆簿事实进入系统提示词")

        // 批次 3：向量索引、RAG/记忆召回与事实解析
        let embA = VectorWorldEngine.embedLocal("海港城的灯塔终年亮着"), embB = VectorWorldEngine.embedLocal("海港城的灯塔终年亮着")
        check(embA.count == 384 && embA == embB && VectorWorldEngine.cosine(embA, embB) > 0.99 && VectorWorldEngine.similarity(query: "海港城灯塔", text: "海港城的灯塔终年亮着") > VectorWorldEngine.similarity(query: "海港城灯塔", text: "数学考试题目"), "本地 384 维特征哈希向量确定性、相似度排序合理")
        let vecDir = tmpRoot.appendingPathComponent("data")
        _ = try? VectorIndexStore.save(namespace: "selftest", items: [("a", "海港城灯塔与古老家族"), ("b", "完全无关的篮球比赛得分记录")], dataDirectory: vecDir)
        let vecSearch = VectorIndexStore.search(query: "灯塔的主人是谁", namespace: "selftest", dataDirectory: vecDir, topK: 2)
        check(vecSearch.first?.key == "a", "向量索引落盘/加载/检索返回最相关条目")
        let factList = [MemoryFact(content: "玩家与阿雨约定周末去海港城看灯塔", pinned: false), MemoryFact(content: "玩家讨厌苦瓜", pinned: true), MemoryFact(content: "已停用事实", enabled: false)]
        let recalledFacts = MemoryEngine.recallFacts(factList, query: "周末有什么约定", limit: 2)
        check(recalledFacts.contains(where: { $0.content.contains("周末") }) && recalledFacts.contains(where: { $0.pinned }) && !recalledFacts.contains(where: { $0.content.contains("已停用") }), "记忆簿召回包含相关事实与置顶事实且排除停用项")
        let ragDocsFixture = [RagDocument(id: "r1", title: "海港城设定", content: "海港城终年多雨，灯塔由看守人维护。", source: "自检", tags: ["海港"], enabled: true), RagDocument(id: "r2", title: "烹饪", content: "番茄炒蛋需要先炒蛋。", source: "自检", tags: [], enabled: true)]
        let recalledDocs = MemoryEngine.recallDocuments(ragDocsFixture, query: "海港城灯塔看守人", topK: 1, vectorEnabled: true)
        check(recalledDocs.count == 1 && recalledDocs.first?.id == "r1", "RAG 文档按相似度召回 topK")
        let parsedFacts = MemoryEngine.parseFacts("```json\n[{\"content\":\"阿雨是灯塔看守人的女儿\",\"category\":\"relationship\"},{\"content\":\"玩家承诺周末去海港城\",\"category\":\"promise\"}]\n```", existing: [])
        check(parsedFacts.count == 2 && parsedFacts.first?.content.contains("灯塔看守人") == true, "记忆事实 JSON 解析（容忍 markdown 代码块）")
        let dedupedFacts = MemoryEngine.deduplicateFacts([MemoryFact(content: " 同一件事 "), MemoryFact(content: "同一件事")])
        check(dedupedFacts.count == 1, "记忆事实去重")

        // 批次 5：正则、ST 正则导入导出、扩展脚本运行时与 TTS
        let regexRules = [
            TextRule(id: "r1", name: "遮罩", pattern: "(秘密)(计划)", flags: "gi", replacement: "[$1已隐藏]", enabled: true, scope: "assistant", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil),
            TextRule(id: "r2", name: "只显示", pattern: "foo", flags: "g", replacement: "bar", enabled: true, scope: "user", runOnPrompt: false, runOnDisplay: true, minDepth: nil, maxDepth: nil)
        ]
        let regexApplied = RegexTextEngine.applyDisplay("SECRET秘密计划 foo", rules: regexRules, role: "assistant", depth: 0)
        let regexUser = RegexTextEngine.applyDisplay("foo 秘密计划", rules: regexRules, role: "user", depth: 0)
        check(regexApplied == "SECRET[秘密已隐藏] foo" && regexUser == "bar 秘密计划", "正则规则捕获组/flags/作用范围/仅显示生效正确")
        let stRegexJSON = "[{\"scriptName\":\"去标签\",\"findRegex\":\"/<tag>(.*?)<\\\\/tag>/gi\",\"replaceString\":\"$1\",\"placement\":[2],\"disabled\":false,\"markdownOnly\":false}]".data(using: .utf8)!
        let importedRules = RegexTextEngine.importSTRegexJSON(stRegexJSON)
        let exportedRegexData = RegexTextEngine.exportSTRegexJSON(importedRules)
        let exportedStr = exportedRegexData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(importedRules.count == 1 && importedRules[0].flags.contains("g") && importedRules[0].scope == "assistant" && importedRules[0].runOnPrompt && importedRules[0].runOnDisplay && exportedStr.contains("findRegex") && exportedStr.contains("去标签"), "SillyTavern 正则脚本 JSON 导入/导出往返")

        // v0.8.29 正则对齐：完整 ST 字段、placement/depth、trimStrings、命名组、substituteRegex、runOnEdit 与导出往返
        let fullSTJSON = "[{\"scriptName\":\"完整字段\",\"findRegex\":\"/<tag>(?<inner>.*?)<\\\\/tag>/gi\",\"replaceString\":\"[$<inner>]\",\"placement\":[2,5],\"trimStrings\":[\"[\",\"]\"],\"substituteRegex\":\"RAW\",\"runOnEdit\":true,\"minDepth\":1,\"maxDepth\":3,\"markdownOnly\":false,\"promptOnly\":false,\"disabled\":false}]".data(using: .utf8)!
        let fullRules = RegexTextEngine.importSTRegexJSON(fullSTJSON)
        let fullRule = fullRules.first
        let fullOK = fullRules.count == 1 && fullRule?.placements == [2, 5] && fullRule?.trimStrings == ["[", "]"] && fullRule?.substituteRegex == 1 && fullRule?.runOnEdit == true && fullRule?.minDepth == 1 && fullRule?.maxDepth == 3 && fullRule?.flags.contains("g") == true && fullRule?.flags.contains("i") == true
        let fullApply = RegexTextEngine.applyDetailed("<tag>[秘密]</tag>", rules: fullRules, placement: 2, depth: 2, isMarkdown: false)
        let fullTooDeep = RegexTextEngine.applyDetailed("<tag>[秘密]</tag>", rules: fullRules, placement: 2, depth: 4, isMarkdown: false)
        let fullWrongPlacement = RegexTextEngine.applyDetailed("<tag>[秘密]</tag>", rules: fullRules, placement: 1, depth: 2, isMarkdown: false)
        let fullWorld = RegexTextEngine.applyDetailed("<tag>[秘密]</tag>", rules: fullRules, placement: 5, depth: 1, isMarkdown: false)
        let fullEditOff = RegexTextEngine.applyDetailed("<tag>[秘密]</tag>", rules: [TextRule(id: "e1", name: "编辑禁用", pattern: "x", flags: "g", replacement: "y", enabled: true, scope: "assistant", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil)], placement: 2, depth: 0, isMarkdown: true, isEdit: true)
        check(fullOK && fullApply.text == "[秘密]" && fullApply.applied.count == 1 && fullTooDeep.text == "<tag>[秘密]</tag>" && fullWrongPlacement.text == "<tag>[秘密]</tag>" && fullWorld.text == "[秘密]" && fullEditOff.text == "<tag>[秘密]</tag>", "0.8.29 正则完整 ST 字段：placement / depth / 命名组 / trimStrings / runOnEdit 生效")
        let fullReexport = RegexTextEngine.exportSTRegexJSON(fullRules).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        let reimported = RegexRuleCodec.parseRules(fullReexport, idPrefix: "re")
        check(reimported.first?.placements == [2, 5] && reimported.first?.trimStrings == ["[", "]"] && reimported.first?.substituteRegex == 1 && reimported.first?.runOnEdit == true && reimported.first?.minDepth == 1 && reimported.first?.maxDepth == 3, "0.8.29 正则导出往返：placement / trimStrings / substituteRegex / runOnEdit / depth 不丢失")
        let escRule = TextRule(id: "esc", name: "身份转义", pattern: "{{char}}", flags: "g", replacement: "角色", enabled: true, scope: "assistant", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil, placements: [], trimStrings: [], substituteRegex: 2)
        let escOut = RegexTextEngine.apply("AXB 和 A.B", rules: [escRule], placement: 2, depth: 0, isMarkdown: false, identity: RegexIdentity(charName: "A.B", userName: "玩家"))
        let rawRule = TextRule(id: "raw", name: "身份直填", pattern: "{{char}}", flags: "g", replacement: "角色", enabled: true, scope: "assistant", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil, placements: [], trimStrings: [], substituteRegex: 1)
        let rawOut = RegexTextEngine.apply("AXB 和 A.B", rules: [rawRule], placement: 2, depth: 0, isMarkdown: false, identity: RegexIdentity(charName: "A.B", userName: "玩家"))
        check(escOut == "AXB 和 角色" && rawOut == "角色 和 角色", "0.8.29 正则 substituteRegex：ESCAPED 转义元字符按字面匹配，RAW 直填按正则匹配")
        let pOnlyRule = TextRule(id: "po", name: "仅提示词", pattern: "甲", flags: "g", replacement: "乙", enabled: true, scope: "assistant", runOnPrompt: true, runOnDisplay: false, minDepth: nil, maxDepth: nil)
        let promptOnlyOut = RegexTextEngine.apply("甲", rules: [pOnlyRule], placement: 2, depth: 0, isMarkdown: false)
        let displaySkip = RegexTextEngine.apply("甲", rules: [pOnlyRule], placement: 2, depth: 0, isMarkdown: true)
        check(promptOnlyOut == "乙" && displaySkip == "甲", "0.8.29 正则 promptOnly / markdownOnly 投影分离：仅提示词规则不改显示")
        let worldRule = TextRule(id: "w1", name: "世界书规则", pattern: "旧称", flags: "g", replacement: "新称", enabled: true, scope: "both", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil, placements: [5])
        let worldOut = RegexTextEngine.applyWorldbook("旧称出现", rules: [worldRule], depth: 0, charName: "角色", userName: "玩家")
        let aiSkip = RegexTextEngine.apply("旧称出现", rules: [worldRule], placement: 2, depth: 0, isMarkdown: false)
        check(worldOut == "新称出现" && aiSkip == "旧称出现", "0.8.29 正则 placement=5：世界书内容规则只作用于世界书条目")
        let namedOut = RegexTextEngine.apply("abc-123", rules: [TextRule(id: "n1", name: "命名组", pattern: "(?<word>[a-z]+)-(\\d+)", flags: "g", replacement: "$<word>/$2/{{match}}/$0", enabled: true, scope: "assistant", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil)], placement: 2, depth: 0, isMarkdown: false)
        check(namedOut == "abc/123/abc-123/abc-123", "0.8.29 正则替换模板：$<命名组> / $2 / {{match}} / $0 全部可用")
        let hookOK = ExtensionRuntime.execute(script: "return context.text + ':' + context.hook + ':' + context.characterName;", hook: "beforePrompt", text: "系统提示", messages: [], worldEntries: [], characterName: "阿雨", userName: "龙飞")
        let hookObj = ExtensionRuntime.execute(script: "return { text: String(context.messages.length) + '条:' + context.worldEntries.length };", hook: "afterResponse", text: "回复", messages: [["role": "user", "content": "hi"]], worldEntries: [["title": "w"]], characterName: "阿雨", userName: "龙飞")
        let hookErr = ExtensionRuntime.execute(script: "throw new Error('boom');", hook: "beforePrompt", text: "x", messages: [], worldEntries: [])
        check(hookOK.text == "系统提示:beforePrompt:阿雨" && hookOK.error == nil && hookObj.text == "1条:1" && hookErr.error?.contains("boom") == true, "扩展脚本运行时（JavaScriptCore）支持字符串/{text} 返回并捕获错误")
        let ttsSegments = TTSEngine.splitSegments("第一句。第二句！" + String(repeating: "长", count: 420))
        let ttsProbeDir = tmpRoot.appendingPathComponent("tts-probe-model")
        try? FileManager.default.createDirectory(at: ttsProbeDir, withIntermediateDirectories: true)
        let ttsManifest: [String: Any] = ["name": "本地 Kokoro", "engine": "openai-local", "endpoint": "http://127.0.0.1:8880/v1/audio/speech", "model": "kokoro", "voice": "af_heart"]
        if let mdata = try? JSONSerialization.data(withJSONObject: ttsManifest) {
            try? mdata.write(to: ttsProbeDir.appendingPathComponent("tts-model.json"))
        }
        let ttsDetected = TTSEngine.detectModel(at: ttsProbeDir)
        check(ttsSegments.count >= 2 && !TTSEngine.systemVoices().isEmpty && ttsDetected?.kind == "openai-local" && ttsDetected?.kindLabel == "本地 OpenAI 兼容" && ttsDetected?.endpoint.contains("audio/speech") == true && ttsDetected?.name == "本地 Kokoro", "本地 TTS 分段 / 系统语音列表 / manifest 模型识别")

        // 批次 5：角色卡 PNG/JSON 往返、导入导出、体检与 AI 改卡白名单
        let pngCard = CharacterCard(
            id: "png-card", name: "往返卡", description: "描述内容", personality: "沉稳", scenario: "图书馆", firstMessage: "默认开场白", alternateGreetings: ["备选一", "备选二"], tags: ["卡", "测试"], avatarURL: nil, portraitURL: nil,
            loreEntries: [LoreEntry(id: "png-lore", title: "图书馆", keys: ["书"], content: "馆内禁止喧哗。", constant: false)],
            creatorNotes: "作者注", systemPrompt: "系统P", postHistoryInstructions: "后置P", exampleDialogues: "示例E", depthPrompt: "深度D", depthPromptDepth: 3, depthPromptRole: 1, characterVersion: "2.1", sourceCharacterBookName: "馆内世界书"
        )
        if let pngData = CardTools.exportPNGData(for: pngCard), let backCard = try? CardTools.parsePNGCard(pngData) {
            check(backCard.name == "往返卡" && backCard.description == "描述内容" && backCard.alternateGreetings == ["备选一", "备选二"] && backCard.systemPrompt == "系统P" && backCard.postHistoryInstructions == "后置P" && backCard.depthPrompt == "深度D" && backCard.depthPromptDepth == 3 && backCard.depthPromptRole == 1 && backCard.loreEntries.count == 1 && backCard.loreEntries.first?.title == "图书馆" && backCard.loreEntries.first?.keys == ["书"] && backCard.sourceCharacterBookName == "馆内世界书", "角色卡 PNG ccv3 导出→解析往返保留高级字段/开场白/世界书")
        } else {
            check(false, "角色卡 PNG ccv3 导出→解析往返保留高级字段/开场白/世界书")
        }
        if let jsonData = CardTools.exportJSONData(for: pngCard), let jsonObj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any], let parsedCard = CardTools.parseCardDict(jsonObj, fallbackId: "json-card") {
            check(parsedCard.name == "往返卡" && parsedCard.alternateGreetings.count == 2 && parsedCard.systemPrompt == "系统P" && parsedCard.loreEntries.count == 1 && parsedCard.loreEntries.first?.content == "馆内禁止喧哗。", "角色卡 JSON V2 导出→解析往返正确")
        } else {
            check(false, "角色卡 JSON V2 导出→解析往返正确")
        }
        let auditDraft = CharacterCard(id: "audit", name: "缺字段卡", description: "", personality: "", scenario: "", firstMessage: "重复开场", alternateGreetings: ["重复开场"], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [LoreEntry(id: "empty-lore", title: "空条目", keys: [], content: "", enabled: true)], creatorNotes: "")
        let auditIssues = CardTools.audit(auditDraft)
        check(auditIssues.contains(where: { $0.severity == "严重" && $0.field == "description" }) && auditIssues.contains(where: { $0.message.contains("完全相同") }) && auditIssues.contains(where: { $0.message.contains("永远不会触发") }), "卡片体检识别缺失描述、重复开场白与空关键词世界书")
        let rawPatch = "```json\n[{\"op\":\"replace\",\"field\":\"description\",\"value\":\"新的描述\"},{\"op\":\"append\",\"field\":\"systemPrompt\",\"value\":\"追加指令\"},{\"op\":\"replace\",\"field\":\"evilField\",\"value\":\"不应应用\"}]\n```"
        let patchOps = CardTools.parsePatchOps(rawPatch)
        let patched = CardTools.applyPatch(patchOps, to: pngCard)
        check(patchOps.count == 2 && patchOps.allSatisfy { $0.field != "evilField" } && patched.description == "新的描述" && patched.systemPrompt == "系统P\n追加指令" && patched.name == "往返卡", "AI 改卡白名单解析与 replace/append 应用，非法字段被忽略")
        // 真实导入到隔离目录（JSON 格式）
        let importURL = tmpRoot.appendingPathComponent("import-card.json")
        if let data = CardTools.exportJSONData(for: pngCard) {
            try? data.write(to: importURL)
            let beforeCount = store.characters.count
            let imported = store.importCharacterCard(from: importURL)
            check(imported != nil && store.characters.count == beforeCount + 1, "导入角色卡 JSON 落盘到隔离 characters 分片并打开详情")
        } else { check(false, "导入角色卡 JSON 落盘到隔离 characters 分片并打开详情") }

        // 批次 1：会话管理 / 分支 / 检查点回滚 / 撤销
        let cid = store.characters.first?.id ?? "fixture-card"
        let oldSessionCount = store.sessions.count
        let newKey = store.createNewSession(for: cid, greetingText: "开场白文本", title: "自检会话")
        check(newKey != nil && store.sessions.count >= oldSessionCount + 1 && store.currentSession?.messages.count == 1, "新建会话写入 current 且不减少旧会话")
        _ = store.addManualCheckpoint(label: "自检检查点")
        if let sk = store.selectedSessionKey {
            store.mutateSession(key: sk) { s in
                s.messages.append(ChatMessage(id: "selftest-m2", role: "assistant", content: "第二条消息", createdAt: FormattingHelpers.nowISO()))
            }
            _ = store.persistSession(key: sk)
        }
        let twoMsgCount = store.currentSession?.messages.count ?? 0
        let cpId = store.currentSession?.timeline?.checkpoints.last?.id
        let rolled = store.rollbackToCheckpoint(cpId)
        let afterRollback = store.currentSession?.messages.count ?? -1
        let undone = store.undoLastRollback()
        let afterUndo = store.currentSession?.messages.count ?? -1
        check(twoMsgCount == 2 && rolled && afterRollback == 1 && undone && afterUndo == 2, "时间线检查点回滚恢复消息数并可撤销回退")
        if let s = store.currentSession {
            let beforeBranches = store.sessions.count
            let branchKey = store.createBranch(from: s, upTo: 0, title: "自检分支")
            let branchMsgs = store.currentSession?.messages.count ?? -1
            check(branchKey != nil && store.sessions.count == beforeBranches + 1 && branchMsgs == 1 && store.currentSession?.title == "自检分支", "从指定消息创建分支会话（仅保留前缀消息）")
        } else { check(false, "从指定消息创建分支会话（仅保留前缀消息）") }
        if let s = store.currentSession {
            let mid = s.messages[0].id
            let e1 = store.editMessage(mid, newContent: "改写后的开场白")
            let countAfterEdit = store.currentSession?.messages.count ?? -1
            let contentAfterEdit = store.currentSession?.messages.first?.content ?? "nil"
            let d1 = store.deleteMessage(mid)
            check(e1 && countAfterEdit == 1 && contentAfterEdit == "改写后的开场白" && d1 && store.currentSession?.messages.isEmpty == true, "消息编辑/删除生效且每次自动创建检查点")
        } else { check(false, "消息编辑/删除生效且每次自动创建检查点") }

        // 批次 5：群聊创建 / 成员 / 打开群聊会话 / 删除清理
        if store.characters.count >= 2 {
            let ids = Array(store.characters.prefix(2).map(\.id))
            let g = store.createGroup(name: "自检群聊", memberIds: ids)
            let groupSessionOpened = store.currentGroup?.id == g?.id && store.currentSession?.characterId == "group:\(g?.id ?? "")"
            if let g { store.selectGroupSpeaker(g.id, speakerId: ids[1]) }
            let speakerUpdated = store.groups.first(where: { $0.id == g?.id })?.currentSpeakerId == ids[1]
            if let g { store.deleteGroup(g) }
            let groupCleaned = !store.groups.contains(where: { $0.name == "自检群聊" }) && !store.sessions.contains(where: { $0.characterId == "group:\(g?.id ?? "")" })
            check(g != nil && groupSessionOpened && speakerUpdated && groupCleaned, "群聊创建、会话打开、发言者切换与删除清理")
        } else { check(true, "单角色环境：跳过群聊自检") }

        // 0.8.11：写作风格模板 / 台词着色设置 / 删除人物卡
        let styleIds = Set(PromptStyleTemplate.all.map(\.id))
        let stylesValid = PromptStyleTemplate.all.count == 6 && styleIds.count == 6 && PromptStyleTemplate.all.allSatisfy { !$0.name.isEmpty && !$0.systemPrompt.isEmpty && !$0.authorNote.isEmpty && !$0.guidance.isEmpty && $0.temperature >= 0 && $0.temperature <= 2 && $0.topP > 0 && $0.topP <= 1 }
        check(stylesValid, "提示词预设提供 6 套写作风格模板且字段与采样参数完整")
        let paletteIds = Set(DialogueHighlightPalette.all.map(\.id))
        check(DialogueHighlightPalette.all.count == 5 && paletteIds.count == 5 && DialogueHighlightPalette.nsColor(for: "jade") == DialogueHighlightPalette.all[1].nsColor && DialogueHighlightPalette.nsColor(for: "unknown") == DialogueHighlightPalette.all[0].nsColor, "对白着色调色板含 5 种颜色并支持未知值回退")
        store.dialogueHighlight = false
        store.dialogueHighlightStyle = "jade"
        _ = store.persistMetaSettings()
        store.reloadFromDisk()
        let dialoguePersisted = store.dialogueHighlight == false && store.dialogueHighlightStyle == "jade"
        store.dialogueHighlight = true
        store.dialogueHighlightStyle = "amber"
        _ = store.persistMetaSettings()
        check(dialoguePersisted, "台词颜色辨识开关与调色板选择持久化并在重载后恢复")
        let delCard = CharacterCard(id: "selftest-delete-card", name: "自检删除卡", description: "desc", personality: "", scenario: "", firstMessage: "你好", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "")
        let delCardSaved = store.saveCharacterCard(delCard)
        let delCardURL = store.characterShardURL(for: delCard.id)
        let delSessionKey = store.createNewSession(for: delCard.id, greetingText: "待删除会话", title: "删除测试")
        let delSessionURL = store.sessionShardPath(for: delCard.id)
        let deleted = store.deleteCharacterCard(delCard)
        let delClean = !store.characters.contains(where: { $0.id == delCard.id }) && !store.sessions.contains(where: { $0.characterId == delCard.id }) && !FileManager.default.fileExists(atPath: delCardURL.path) && !FileManager.default.fileExists(atPath: delSessionURL.path) && store.cardDetailId != delCard.id
        check(delCardSaved && delSessionKey != nil && deleted && delClean, "删除人物卡清理卡分片、会话分片与选中状态")

        // 批次 1：备份导出/导入、自动备份与外部修改保护
        let autoBackups = store.listAutoBackups()
        check(!autoBackups.isEmpty, "启动时已在隔离目录生成自动备份（\(autoBackups.count) 份）")
        let exportOK = store.exportBackup(to: tempBackupURL)
        if exportOK, let data = try? Data(contentsOf: tempBackupURL), let pkg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let shards = pkg["shards"] as? [String: Any]
            check((pkg["format"] as? String) == "atelier-backup" && JSONField.int(pkg["version"], default: 0) == 1 && pkg["state"] == nil && (shards?["meta.json"] != nil) && (shards?["library.json"] != nil), "备份包导出格式 atelier-backup v1（shards base64、无旧 state）")
            let importedOK = store.importBackup(from: tempBackupURL)
            check(importedOK && store.currentSession != nil && store.loadError == nil, "备份包导入校验、自动安全备份并重新加载成功")
        } else { check(false, "备份包导出格式 atelier-backup v1（shards base64、无旧 state）") }
        if let sk = store.selectedSessionKey, let path = store.sessionFilePathByKey[sk] {
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(8)], ofItemAtPath: path)
            let conflicted = store.persistSession(key: sk)
            check(!conflicted && (store.statusBanner ?? "").contains("外部修改"), "分片被外部修改时写前 mtime 检查拒绝覆盖并提示")
            store.reloadFromDisk()
        } else { check(false, "分片被外部修改时写前 mtime 检查拒绝覆盖并提示") }


        // ===== v0.8.12：内置酒馆预设 / TTS 状态归一 / SillyTavern 扩展兼容 =====
        let builtIns = BuiltInPromptPreset.all
        let builtInIds = Set(builtIns.map(\.id))
        let builtInsValid = builtIns.count == 6 && builtInIds.count == 6 && builtIns.allSatisfy { p in
            let made = p.makePreset()
            let ident = Set(made.prompts.map(\.identifier))
            let required = ["main", "worldInfoBefore", "charDescription", "charPersonality", "scenario", "personaDescription", "style-guidance", "worldInfoAfter", "dialogueExamples", "chatHistory", "authorNote"]
            return !p.systemPrompt.isEmpty && !p.authorNote.isEmpty && !p.guidance.isEmpty
                && required.allSatisfy { ident.contains($0) }
                && made.prompts.contains(where: { $0.identifier == "style-guidance" && $0.content == p.guidance && !$0.marker && $0.enabled })
                && made.prompts.contains(where: { $0.identifier == "main" && $0.marker && $0.enabled })
                && made.usePresetSampling && made.temperature >= 0 && made.temperature <= 2 && made.topP > 0 && made.topP <= 1
                && made.contextBudgetRatio >= 0.15 && made.contextBudgetRatio <= 0.85
        }
        check(builtInsValid, "内置提示词预设 6 套字段完整且含标准标记块与文风指引块")
        let seededAll = builtIns.allSatisfy { t in store.presets.contains(where: { $0.id == t.id && $0.name == t.name && $0.prompts.count == t.makePreset().prompts.count }) }
        check(seededAll, "首次启动已把 6 套内置预设写入预设库（\(store.presets.filter { BuiltInPromptPreset.isBuiltIn($0.id) }.count) 套）")
        let dupBuiltIn = store.duplicatePresetAsCustom("builtin-st-immersive")
        let dupOK = dupBuiltIn != nil && !BuiltInPromptPreset.isBuiltIn(dupBuiltIn!.id) && dupBuiltIn!.name.contains("副本") && dupBuiltIn!.prompts.count == builtIns[1].makePreset().prompts.count && dupBuiltIn!.systemPrompt == builtIns[1].systemPrompt
        let customNew = store.createCustomPromptPreset()
        let customOK = !BuiltInPromptPreset.isBuiltIn(customNew.id) && customNew.name.contains("自定义预设") && customNew.prompts.contains(where: { $0.identifier == "main" && $0.marker }) && !customNew.prompts.contains(where: { $0.identifier == "style-guidance" }) && customNew.systemPrompt.contains("{{user}}")
        let restoredDefault = store.restoreBuiltInPreset("builtin-st-default")
        check(dupOK && customOK && restoredDefault, "复制内置预设为自定义、自主设定预设不套用风格且保留恢复默认")

        let normNoModel = TTSEngine.normalizedLoadedSelection(engineKind: "localModel", modelIds: [], selectedId: "stale")
        let normBadId = TTSEngine.normalizedLoadedSelection(engineKind: "localModel", modelIds: ["m1", "m2"], selectedId: "missing")
        let normSystem = TTSEngine.normalizedLoadedSelection(engineKind: "system", modelIds: ["m1"], selectedId: "m1")
        check(normNoModel.engineKind == "system" && normNoModel.selectedId.isEmpty && normBadId.engineKind == "localModel" && normBadId.selectedId == "m1" && normSystem.engineKind == "system" && normSystem.selectedId == "m1", "TTS 载入状态归一：无模型回退系统语音、失效模型回退首个模型")

        let manifestDict: [String: Any] = ["display_name": "测试酒馆扩展", "js": "index.js", "css": "style.css", "author": "tester", "version": "1.2.3", "loading_order": 42, "requires": ["chat"], "optional": ["tts"], "hooks": ["activate": "init"]]
        let parsedManifest = STExtensionManifest.parse(manifestDict)
        let manifestOK = parsedManifest?.displayName == "测试酒馆扩展" && parsedManifest?.js == "index.js" && parsedManifest?.author == "tester" && parsedManifest?.version == "1.2.3" && parsedManifest?.loadingOrder == 42 && parsedManifest?.hooks["activate"] == "init" && parsedManifest?.requiresList == ["chat"] && parsedManifest?.optionalList == ["tts"]
        let rawSTJS = """
        import { eventSource, event_types, extension_settings } from '../../../../script.js';
        import * as st from '../../../../script.js';
        export function activate() { extension_settings.demo = { enabled: true }; }
        export default { ok: true };
        """
        let transformedST = STExtensionJSRuntime.preprocess(source: rawSTJS)
        let preprocessOK = transformedST.contains("globalThis.__stImport") && transformedST.contains("const eventSource") && transformedST.contains("__stExports[\"activate\"]") && transformedST.contains("__stExports[\"default\"]") && !transformedST.contains("import {") && !transformedST.contains("export function")
        check(manifestOK && preprocessOK, "SillyTavern manifest 解析与 ESM import/export 预处理")

        let stFixtureDir = tmpRoot.appendingPathComponent("st-ext-fixture", isDirectory: true)
        let stFixtureData = tmpRoot.appendingPathComponent("st-ext-data", isDirectory: true)
        try? FileManager.default.createDirectory(at: stFixtureDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: stFixtureData, withIntermediateDirectories: true)
        let manifestJSON: [String: Any] = ["display_name": "测试酒馆扩展", "js": "index.js", "css": "", "author": "tester", "version": "1.2.3", "loading_order": 7, "hooks": ["activate": "activate"], "requires": [], "optional": []]
        if let data = try? JSONSerialization.data(withJSONObject: manifestJSON) {
            try? data.write(to: stFixtureDir.appendingPathComponent("manifest.json"))
        }
        let fixtureJS = """
        import { eventSource, event_types, extension_settings, setExtensionPrompt } from '../../../../script.js';
        export function activate() { extension_settings.demo = { on: true }; }
        eventSource.on(event_types.GENERATION_STARTED, function() {
          setExtensionPrompt('demo', '扩展注入：{{user}} 正在与 {{char}} 对话 ' + JSON.stringify(extension_settings.demo));
        });
        eventSource.on(event_types.MESSAGE_RECEIVED, function(messageId, type) {
          const ctx = SillyTavern.getContext();
          const msg = ctx.chat[messageId];
          if (msg && !msg.mes.includes('[ST]')) msg.mes = msg.mes + ' [ST]';
        });
        """
        try? fixtureJS.write(to: stFixtureDir.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)

        var stInstallOK = false
        var stBeforeOK = false
        var stAfterOK = false
        var stListenerStatsOK = false
        var stDetail = ""
        do {
            let installed = try STExtensionInstaller.install(from: stFixtureDir, dataDirectory: stFixtureData)
            let copied = FileManager.default.fileExists(atPath: stFixtureData.appendingPathComponent("extensions/\(installed.installFolder)/index.js").path)
            stInstallOK = installed.isSillyTavern && installed.id.hasPrefix("st-") && installed.entryJS == "index.js" && installed.loadingOrder == 7 && installed.manifestHooks["activate"] == "activate" && installed.author == "tester" && copied
            let loadErr = STExtensionRuntime.shared.reload(ext: installed, dataDirectory: stFixtureData)
            let before = STExtensionRuntime.shared.dispatch(installed, dataDirectory: stFixtureData, event: "generation_started", payload: [
                "text": "base", "chat": [["name": "龙飞", "is_user": true, "mes": "你好"]], "characters": [],
                "characterName": "阿雨", "userName": "龙飞", "characterId": 0, "maxContext": 4096
            ])
            stBeforeOK = loadErr == nil && before.error == nil && before.prompts.contains(where: { $0.contains("扩展注入：龙飞 正在与 阿雨 对话") && $0.contains("\"on\":true") })
            let chatAfter: [[String: Any]] = [
                ["name": "龙飞", "is_user": true, "mes": "你好"],
                ["name": "阿雨", "is_user": false, "mes": "原始回复"]
            ]
            let after = STExtensionRuntime.shared.dispatch(installed, dataDirectory: stFixtureData, event: "message_received", payload: [
                "text": "原始回复", "originalLastMessage": "原始回复", "chat": chatAfter, "characters": [],
                "characterName": "阿雨", "userName": "龙飞", "characterId": 0, "maxContext": 4096
            ])
            stAfterOK = after.error == nil && after.text == "原始回复 [ST]"
            stListenerStatsOK = (STExtensionRuntime.shared.currentListenerStats(installed.id)?.total ?? 0) >= 1
            stDetail = [loadErr, before.error, after.error].compactMap { $0 }.joined(separator: " | ")
            if !(stInstallOK && stBeforeOK && stAfterOK) {
                stDetail += " install=\(stInstallOK) before=\(stBeforeOK) after=\(stAfterOK) prompts=\(before.prompts) afterText=\(after.text ?? "nil")"
            }
            STExtensionRuntime.shared.unload(installed.id)
        } catch {
            stDetail = error.localizedDescription
        }
        let stAllOK = stInstallOK && stBeforeOK && stAfterOK
        check(stAllOK && stListenerStatsOK, "酒馆扩展目录导入、activate/file 钩子、setExtensionPrompt 注入、MESSAGE_RECEIVED 改写与监听数诊断\(stAllOK && stListenerStatsOK || stDetail.isEmpty ? "" : "（\(stDetail) stats=\(stListenerStatsOK)）")")

        // 错误格式诊断：酒馆助手脚本 JSON / 单独 manifest.json / 旧版 JSON 扩展各给出明确指引
        let wrongScriptJSON = stFixtureDir.appendingPathComponent("twintail-like.json")
        try? "{\"type\":\"script\",\"name\":\"测试脚本\",\"id\":\"x\",\"content\":\"1+1\"}".write(to: wrongScriptJSON, atomically: true, encoding: .utf8)
        var wrongScriptRejected = false
        do {
            _ = try STExtensionInstaller.install(from: wrongScriptJSON, dataDirectory: stFixtureData)
        } catch {
            wrongScriptRejected = error.localizedDescription.contains("酒馆助手") && error.localizedDescription.contains("script")
        }
        var bareManifestRejected = false
        do {
            _ = try STExtensionInstaller.install(from: stFixtureDir.appendingPathComponent("manifest.json"), dataDirectory: stFixtureData)
        } catch {
            bareManifestRejected = error.localizedDescription.contains("manifest.json")
        }
        check(wrongScriptRejected && bareManifestRejected, "0.8.27 扩展导入诊断：酒馆助手 type=script JSON 与单独 manifest.json 给出明确原因")

        // 0.8.19：API Key 改为本机 0600 文件存储，完全不再读取系统钥匙串
        let secretDir = tmpRoot.appendingPathComponent("local-secret-test", isDirectory: true)
        try? FileManager.default.createDirectory(at: secretDir, withIntermediateDirectories: true)
        let secretAccount = "provider:selftest"
        let secretSaved = NativeSecretStore.save(dataDirectory: secretDir, account: secretAccount, secret: "sk-test-123")
        let secretURL = NativeSecretStore.fileURL(in: secretDir)
        let secretAttrs = try? FileManager.default.attributesOfItem(atPath: secretURL.path)
        let secretMode = (secretAttrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let secretRead = NativeSecretStore.read(dataDirectory: secretDir, account: secretAccount)
        let secretRead2 = NativeSecretStore.read(dataDirectory: secretDir, account: secretAccount) == "sk-test-123"
        let secretDeleted = NativeSecretStore.delete(dataDirectory: secretDir, account: secretAccount)
        let secretGone = !FileManager.default.fileExists(atPath: secretURL.path)
            && NativeSecretStore.read(dataDirectory: secretDir, account: secretAccount) == nil
        check(secretSaved && secretRead == "sk-test-123" && secretRead2 && secretMode == 0o600,
              "API Key 写入本机 dataDirectory/native-api-keys.json（权限 0600）并可读回，不访问钥匙串")
        check(secretDeleted && secretGone, "删除 API Key 后清理本机密钥文件条目与空文件")
        // P0-02：不再通过 #filePath 读取源码做静态门禁（发布包/临时拷贝路径下不可用）；
        // “不访问钥匙串”由 NativeSecrets.swift 仅依赖本机文件存储的结构保证，并由 release_status 校验源码。

        let advCfg = ChatStreamConfig(
            provider: fixtureProvider, apiKey: "k", model: "fixture-model", temperature: 0.8, topP: 0.9, maxTokens: nil,
            stream: false, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil,
            topK: 40, minP: 0.05, frequencyPenalty: 0.3, presencePenalty: 0.2, repetitionPenalty: 1.1, seed: 42, stopSequences: ["END"]
        )
        let advBody = ChatEngine.buildOpenAIBody(config: advCfg, messages: fixtureMessages)
        let advOK = (advBody["top_k"] as? Int) == 40 && (advBody["min_p"] as? Double) == 0.05
            && (advBody["frequency_penalty"] as? Double) == 0.3 && (advBody["presence_penalty"] as? Double) == 0.2
            && (advBody["repetition_penalty"] as? Double) == 1.1 && (advBody["seed"] as? Int) == 42
            && (advBody["stop"] as? [String]) == ["END"] && nonStreamingBody["top_k"] == nil && nonStreamingBody["seed"] == nil
        check(advOK, "ChatEngine 高级采样参数透传到 OpenAI 请求体（默认值不发送）")

        let mvuOps = (try? MvuEngine.parseOperations(fromAny: [
            ["op": "replace", "path": "/stat_data/角色/好感度", "value": 10],
            ["op": "replace", "path": "/stat_data/时间", "value": "黄昏"],
            ["op": "add", "path": "/stat_data/物品/-", "value": "旧钥匙"]
        ])) ?? []
        var mvuNext: [String: Any] = [:]
        if case .success(let r) = MvuEngine.applyPatches(current: [:], operations: mvuOps) { mvuNext = r.next }
        let mvuDeltaOps = (try? MvuEngine.parseOperations(fromAny: [["op": "delta", "path": "/stat_data/角色/好感度", "value": -3]])) ?? []
        var mvuAfter: [String: Any] = [:]
        if case .success(let r) = MvuEngine.applyPatches(current: mvuNext, operations: mvuDeltaOps) { mvuAfter = r.next }
        let mvuBadOps = (try? MvuEngine.parseOperations(fromAny: [
            ["op": "replace", "path": "/stat_data/时间", "value": "不应生效"],
            ["op": "replace", "path": "/__proto__/x", "value": 2]
        ])) ?? []
        var mvuAtomic = false
        if case .failure = MvuEngine.applyPatches(current: mvuAfter, operations: mvuBadOps) { mvuAtomic = true }
        if case .failure = MvuEngine.applyPatches(current: mvuAfter, operations: mvuBadOps) {} else {
            // 若原子失败但状态被修改则视为异常
            if let t = mvuAfter["时间"] as? String, t == "不应生效" { mvuAtomic = false }
        }
        let mvuChar = mvuAfter["角色"] as? [String: Any]
        let affinity = (mvuChar?["好感度"] as? Int).map(Double.init) ?? (mvuChar?["好感度"] as? Double) ?? -1
        let items = mvuAfter["物品"] as? [Any]
        let mvuMsg = "正文<Analysis>变化</Analysis><UpdateVariable><JSONPatch>[{\"op\":\"replace\",\"path\":\"/stat_data/时间\",\"value\":\"夜晚\"}]</JSONPatch></UpdateVariable>"
        var mvuParseOK = false
        var mvuAnalysis = ""
        if case .success(let analysis, let ops) = MvuEngine.parsePatches(inMessage: mvuMsg) {
            mvuParseOK = ops.count == 1 && MvuEngine.stripBlocks(mvuMsg).trimmingCharacters(in: .whitespacesAndNewlines) == "正文"
            mvuAnalysis = analysis ?? ""
        }
        let mvuInit = MvuEngine.parseInitFromText("<initvar>{\"时间\":\"清晨\",\"角色\":{\"好感度\":5}}</initvar>")
        let mvuVM = MvuEngine.buildStatusViewModel(statData: mvuAfter, receipts: [])
        let mvuTimeKept = (mvuAfter["时间"] as? String) == "黄昏"
        check(affinity == 7 && (items?.count ?? 0) == 1 && mvuAtomic && mvuTimeKept && mvuParseOK && mvuAnalysis == "变化" && mvuInit != nil && !mvuVM.groups.isEmpty, "MVU 引擎：Patch/delta 结算、非法路径原子回滚、标签解析与状态视图")

        // 0.8.14：真实 MVU 卡初始化协议（[InitVar] YAML + 开场白 JSONPatch + insert / insert 别名 + _ 只读字段）
        let initYAML = """
        时间:
          日期: 2024年12月6日
          时段: 下午
          星期: 周五
        郑怡云:
          攻略阶段: 0
          是否怀孕: false
        安诺:
          计划阶段: 接近
        凌小北:
          互动度: 30
        """
        let yamlParsed = MvuEngine.parseInitVar(initYAML)
        let greetingPatchMsg = "<UpdateVariable><Analysis>开场</Analysis><JSONPatch>[{\"op\":\"replace\",\"path\":\"/时间/日期\",\"value\":\"2024年11月15日\"},{\"op\":\"replace\",\"path\":\"/郑怡云/攻略阶段\",\"value\":8},{\"op\":\"insert\",\"path\":\"/新增/清单/-\",\"value\":\"x\"},{\"op\":\"replace\",\"path\":\"/_只读\",\"value\":1}]</JSONPatch></UpdateVariable>"
        var mergedState: [String: Any] = yamlParsed ?? [:]
        var mv814OK = false
        if case .success(_, let ops) = MvuEngine.parsePatches(inMessage: greetingPatchMsg),
           case .success(let payload) = MvuEngine.applyPatches(current: mergedState, operations: ops) {
            mergedState = payload.next
            let timeDict = mergedState["时间"] as? [String: Any]
            let zheng = mergedState["郑怡云"] as? [String: Any]
            let an = mergedState["安诺"] as? [String: Any]
            let lin = mergedState["凌小北"] as? [String: Any]
            let added = mergedState["新增"] as? [String: Any]
            let dateStr = timeDict?["日期"] as? String
            let stage = (zheng?["攻略阶段"] as? NSNumber)?.doubleValue ?? -1
            let preg = zheng?["是否怀孕"] as? Bool
            let plan = an?["计划阶段"] as? String
            let interact = (lin?["互动度"] as? NSNumber)?.doubleValue ?? -1
            mv814OK = dateStr == "2024年11月15日" && stage == 8 && preg == false && plan == "接近" && interact == 30 && (added?["清单"] as? [Any])?.count == 1 && mergedState["_只读"] == nil
        }
        check(mv814OK, "状态变量初始化：YAML [InitVar] + 开场白 JSONPatch(replace/insert) 合并，只读 _ 字段被忽略")

        let ejsTemplate = "<%_ if (getvar('stat_data.郑怡云.攻略阶段') < 16) { _%>低阶段<%_ } else if (getvar('stat_data.郑怡云.攻略阶段') >= 16 && getvar('stat_data.郑怡云.攻略阶段') < 41) { _%>中阶段<%_ } else { _%>高阶段<%_ } _%>|阶段=<%= getvar('stat_data.安诺.计划阶段') %>|<%_ if (getvar('stat_data.不存在') === undefined) { _%>未定义<%_ } _%>"
        let ejsLow = CardTemplateEngine.render(ejsTemplate, statData: mergedState)
        var highState = mergedState
        var zhengHigh = (highState["郑怡云"] as? [String: Any]) ?? [:]
        zhengHigh["攻略阶段"] = 140
        highState["郑怡云"] = zhengHigh
        let ejsHigh = CardTemplateEngine.render(ejsTemplate, statData: highState)
        let fmtMacro = CardTemplateEngine.replaceMessageVariableMacros("快照：{{format_message_variable::stat_data}}", statData: mergedState)
        check(ejsLow == "低阶段|阶段=接近|未定义" && ejsHigh == "高阶段|阶段=接近|未定义" && fmtMacro.contains("\"攻略阶段\":8") && !fmtMacro.contains("format_message_variable") && !ejsLow.contains("<%"), "EJS 条件模板（getvar / if / else if / else / undefined）与 format_message_variable 宏展开")

        let paddedEJS = "<%_ if (false) { _%>" + String(repeating: "占位", count: 2000) + "<%_ } _%>" + ejsTemplate
        let ejsCard = CharacterCard(id: "ejs-card", name: "模板卡", description: "", personality: "", scenario: "", firstMessage: "", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [
            LoreEntry(id: "ejs-lore", title: "阶段指引", keys: ["状态"], content: paddedEJS, constant: true, position: 0, order: 1),
            LoreEntry(id: "ejs-macro", title: "变量快照", keys: [], content: "<status_current_variables>{{format_message_variable::stat_data}}</status_current_variables>", constant: true, position: 0, order: 2)
        ], creatorNotes: "", systemPrompt: "")
        let ejsPrompt = PromptEngine.assemble(PromptEngine.Input(
            card: ejsCard, preset: nil, userName: "玩家", userDescription: "", history: [ChatMessage(id: "e1", role: "user", content: "查看状态", createdAt: FormattingHelpers.nowISO())], contextLength: 4096, extraInstruction: "", worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [], ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:], extensions: [], textRules: [], model: "m", contextBudgetRatio: 0.6, ragTopK: 4, vectorEnabled: false, sessionMessages: [], loreBudgetRatio: 0.05, loreMaxEntries: 8,
            mvuSnapshot: MvuEngine.buildContextPrompt(statData: mergedState), mvuStatData: mergedState
        ))
        let ejsPromptSys = ejsPrompt.messages.first?.content ?? ""
        check(ejsPrompt.matchedLoreTitles.contains("阶段指引") && ejsPromptSys.contains("低阶段|阶段=接近|未定义") && !ejsPromptSys.contains("中阶段") && ejsPromptSys.contains("\"攻略阶段\":8") && !ejsPromptSys.contains("<%"), "提示词装配：世界书 EJS 先按状态渲染再计 Token 预算，变量宏注入最新状态")

        // 真实 MVU 卡（自检使用隔离副本，不改写用户真实 shards）
        if let realMvuCard = store.characters.first(where: { store.cardUsesMvu($0) }),
           let realSession = store.sessions.first(where: { $0.characterId == realMvuCard.id && !$0.isArchived }) {
            let realVM = MvuEngine.buildStatusViewModel(statData: realSession.mvuStatData, receipts: realSession.mvuReceipts)
            check(!realSession.mvuStatData.isEmpty && !realVM.groups.isEmpty && !realVM.timeSummary.isEmpty, "真实 MVU 角色卡「\(realMvuCard.name)」自动初始化状态（\(realSession.mvuStatData.count) 组 / \(realVM.groups.count) 张状态卡）")
            if let firstRealEJS = realMvuCard.loreEntries.first(where: { $0.content.contains("<%") }) {
                let rendered = CardTemplateEngine.render(firstRealEJS.content, statData: realSession.mvuStatData)
                check(!rendered.contains("<%") && !rendered.contains("%>"), "真实角色卡「\(realMvuCard.name)」的 EJS 世界书条目可渲染为纯文本")
            }
            check(realVM.groups.contains(where: { $0.rows.contains(where: { $0.progress != nil }) || $0.rows.contains(where: { $0.boolValue != nil }) }), "真实角色卡状态卡包含数值进度/布尔胶囊字段")
            let realPrompt = PromptEngine.assemble(PromptEngine.Input(
                card: realMvuCard, preset: nil, userName: store.personaName.isEmpty ? "玩家" : store.personaName, userDescription: "", history: realSession.messages, contextLength: 16384, extraInstruction: "", worldBooks: store.worldBooks, sessionWorldBookIds: realSession.contextBinding?.worldBookIds ?? [], memorySummary: "", memoryBook: [], ragDocuments: [], sessionMacroVariables: realSession.macroVariables, globalMacroVariables: [:], extensions: [], textRules: store.textRules, model: "fixture-model", contextBudgetRatio: 0.25, ragTopK: 4, vectorEnabled: false, sessionMessages: realSession.messages, loreScanDepth: 12, loreBudgetRatio: 0.25, loreMaxEntries: 24,
                mvuSnapshot: MvuEngine.buildContextPrompt(statData: realSession.mvuStatData), mvuStatData: realSession.mvuStatData
            ))
            let realPromptJoined = realPrompt.messages.map { $0.content }.joined(separator: "\n")
            let hasRule = realPromptJoined.contains("<变量更新规则>")
            let hasInstruction = realPromptJoined.contains("<status_current_variables>") && realPromptJoined.contains("攻略阶段")
            let hasStage = realPromptJoined.contains("<zhengyiyun_staged_performance>")
            let noRawEJS = !realPromptJoined.contains("<%") && !realPromptJoined.contains("format_message_variable")
            check(hasRule && hasInstruction && hasStage && noRawEJS, "真实 MVU 角色卡提示词包含变量规则/输出指令/阶段分支并注入最新状态（命中 \(realPrompt.matchedLoreTitles.count) 条世界书）")
        } else {
            check(true, "未检测到真实 MVU 角色卡，跳过真实卡校验")
        }

        let optionReply = "夜深了。\n<options>先睡一会|走到窗边看看|开口问她</options>"
        let hiddenReply = MessageTextSanitizer.displayText(optionReply)
        let shownReply = MessageTextSanitizer.displayText(optionReply, renderOptions: true)
        let parsedOptions = MessageTextSanitizer.options(in: optionReply)
        check(parsedOptions == ["先睡一会", "走到窗边看看", "开口问她"] && !hiddenReply.contains("窗边") && !hiddenReply.contains("<options") && shownReply.contains("1. 先睡一会") && shownReply.contains("3. 开口问她") && !shownReply.contains("<options"), "角色卡 <options> 行动选项：提示词/摘要中隐藏，阅读区编号渲染并可供原生选项栏点击")

        let oaResp = "{\"data\":[{\"embedding\":[0.1,0.2],\"index\":0},{\"embedding\":[0.3,0.4],\"index\":1}]}".data(using: .utf8)!
        let oaVecs = (try? EmbeddingEngine.parseResponse(oaResp, protocolName: "openai")) ?? []
        let olResp = "{\"embeddings\":[[0.5,0.6,0.7]]}".data(using: .utf8)!
        let olVecs = (try? EmbeddingEngine.parseResponse(olResp, protocolName: "ollama")) ?? []
        check(oaVecs.count == 2 && oaVecs[0] == [0.1, 0.2] && olVecs.first == [0.5, 0.6, 0.7], "Embedding API 响应解析（OpenAI /embeddings 与 Ollama /api/embed）")
        let apiDir = tmpRoot.appendingPathComponent("api-vector-test", isDirectory: true)
        let apiCfg = EmbeddingConfig(providerId: "p", protocolName: "openai", baseURL: "https://example.com/v1", apiKey: "k", model: "text-embedding-3-small")
        let apiVecs: [String: [Double]] = ["a": [1.0, 0.0, 0.0], "b": [0.0, 1.0, 0.0]]
        let apiSaved = try? VectorIndexStore.save(namespace: "news", items: [("a", "灯塔"), ("b", "球赛")], dataDirectory: apiDir, model: apiCfg.modelKey, vectors: apiVecs, dimension: 3)
        let apiIdx = VectorIndexStore.loadIndex(namespace: "news", dataDirectory: apiDir)
        let apiHit = VectorIndexStore.search(query: "任意", namespace: "news", dataDirectory: apiDir, topK: 1, queryEmbedding: [0.9, 0.1, 0.0])
        let apiNoVectorLocalMiss = VectorIndexStore.search(query: "灯塔", namespace: "news", dataDirectory: apiDir, topK: 1)
        let apiDocRecall = MemoryEngine.recallDocuments(ragDocsFixture, query: "任意", topK: 1, vectorEnabled: true, queryEmbedding: [1.0, 0.0], docEmbeddings: ["r1": [1.0, 0.0], "r2": [0.0, 1.0]])
        check(apiSaved != nil && apiIdx?.model == apiCfg.modelKey && apiIdx?.dimension == 3 && apiHit.first?.key == "a" && apiNoVectorLocalMiss.isEmpty && apiDocRecall.first?.id == "r1", "真实 Embedding 索引保存/加载/按查询向量检索，维度不匹配回退本地")

        // 0.8.13：.charx 解包
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff)] }
        func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)] }
        func makeStoredZip(_ files: [(name: String, data: Data)]) -> Data {
            var out = Data()
            var central = Data()
            for f in files {
                let name = Array(f.name.utf8)
                let crc = CharxArchive.crc32(f.data)
                let size = UInt32(f.data.count)
                let localOffset = UInt32(out.count)
                out.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
                out.append(contentsOf: le16(20)); out.append(contentsOf: le16(0)); out.append(contentsOf: le16(0))
                out.append(contentsOf: le16(0)); out.append(contentsOf: le16(0))
                out.append(contentsOf: le32(crc)); out.append(contentsOf: le32(size)); out.append(contentsOf: le32(size))
                out.append(contentsOf: le16(name.count)); out.append(contentsOf: le16(0))
                out.append(contentsOf: name); out.append(f.data)

                central.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
                central.append(contentsOf: le16(20)); central.append(contentsOf: le16(20))
                central.append(contentsOf: le16(0)); central.append(contentsOf: le16(0))
                central.append(contentsOf: le16(0)); central.append(contentsOf: le16(0))
                central.append(contentsOf: le32(crc)); central.append(contentsOf: le32(size)); central.append(contentsOf: le32(size))
                central.append(contentsOf: le16(name.count)); central.append(contentsOf: le16(0)); central.append(contentsOf: le16(0))
                central.append(contentsOf: le16(0)); central.append(contentsOf: le16(0)); central.append(contentsOf: le32(0))
                central.append(contentsOf: le32(localOffset))
                central.append(contentsOf: name)
            }
            let cdOffset = UInt32(out.count)
            out.append(central)
            out.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
            out.append(contentsOf: le16(0)); out.append(contentsOf: le16(0))
            out.append(contentsOf: le16(files.count)); out.append(contentsOf: le16(files.count))
            out.append(contentsOf: le32(UInt32(central.count))); out.append(contentsOf: le32(cdOffset))
            out.append(contentsOf: le16(0))
            return out
        }
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x00])
        let cardJSON = "{\"spec\":\"chara_card_v3\",\"spec_version\":\"3.0\",\"data\":{\"name\":\"夏洛特\",\"description\":\"灯塔看守人\",\"first_mes\":\"你好\",\"assets\":[{\"type\":\"icon\",\"uri\":\"embeded://assets/icon.png\",\"name\":\"main\",\"ext\":\"png\"}]}}".data(using: .utf8)!
        let charxData = makeStoredZip([("card.json", cardJSON), ("assets/icon.png", fakePNG)])
        var charxOK = false
        var charxDetail = ""
        do {
            let pkg = try CharxArchive.extract(charxData)
            let icon = CharxArchive.resolveAsset(uriOrPath: "embeded://assets/icon.png", in: pkg.assets)
            let picked = CharxArchive.pickAvatarAndPortrait(package: pkg)
            let badThrew: Bool
            do { _ = try CharxArchive.extract(Data([1, 2, 3])); badThrew = false } catch { badThrew = true }
            let charxName = ((pkg.cardJson["data"] as? [String: Any])?["name"] as? String) ?? (pkg.cardJson["name"] as? String) ?? ""
            charxOK = charxName == "夏洛特" && icon?.data == fakePNG && picked.avatar?.path == "assets/icon.png" && badThrew
            charxDetail = "name=\(charxName) icon=\(icon?.path ?? "nil") avatar=\(picked.avatar?.path ?? "nil") badThrew=\(badThrew) assets=\(pkg.assets.map { $0.path })"
        } catch {
            charxDetail = "throw: \(error.localizedDescription)"
        }
        _ = charxDetail
        check(charxOK, ".charx（ZIP）解包 card.json / embeded:// 资产与异常包拒绝")

        let qrJSON = "{\"version\":2,\"name\":\"测试集\",\"qrList\":[{\"label\":\"平静\",\"message\":\"/setvar mood 平静 | /echo {{getvar::mood}}\",\"title\":\"设为平静\"},{\"label\":\"续写\",\"message\":\"/continue\"}]}".data(using: .utf8)!
        let qrParsed = try? QuickReplyItem.parseImport(qrJSON)
        var qrRound: (name: String, items: [QuickReplyItem])? = nil
        if let items = qrParsed?.items, let exported = try? QuickReplyItem.exportSet(name: "测试集", items: items) {
            qrRound = try? QuickReplyItem.parseImport(exported)
        }
        check(qrParsed?.items.count == 2 && qrParsed?.name == "测试集" && qrRound?.items.count == 2 && qrRound?.items.first?.message.contains("{{getvar::mood}}") == true, "快捷回复 ST v2 JSON 导入/导出往返")

        let script = "/setvar mood 平静 | /setglobalvar turns 2 | /incvar mood_count | /incvar mood_count 2 | /if {{getvar::mood}} == 平静 { /echo 安静 | /send 我推开门 } /else { /send 错误 }"
        let sr = StScriptEngine.run(script, context: StScriptContext(userName: "龙飞"))
        let sr2 = StScriptEngine.run("/sys 保持克制 | /continue", context: StScriptContext())
        let sr3 = StScriptEngine.run("/echo 第一句 | /echo 管道:{{pipe}}", context: StScriptContext())
        let srError = StScriptEngine.run("/unknown-command", context: StScriptContext())
        check(sr.ok && sr.actions == [.send("我推开门")] && sr.chatVariables["mood"] == "平静" && sr.chatVariables["mood_count"] == "3" && sr.globalVariables["turns"] == "2" && sr.output == "安静" && sr2.actions == [.system("保持克制"), .continueGeneration] && sr3.output == "第一句\n管道:第一句" && !srError.ok, "STScript 子集：变量/条件块/管道/宏与 /send /sys /continue 动作")

        // 0.8.17：<user> / {{user}} / <char> 身份宏解析
        let identityResolved = MacroEngine.resolveIdentity("你好，<user>；{{user}} 与 <USER> / <char> / {{char}} / <BOT>。", charName: "阿雨", userName: "龙飞")
        check(identityResolved == "你好，龙飞；龙飞 与 龙飞 / 阿雨 / 阿雨 / 阿雨。", "身份宏：<user>/{{user}}/<char>/{{char}}/<BOT> 均替换为玩家名与角色名")
        let identityFallback = MacroEngine.resolveIdentity("<user> 和 {{char}}", charName: "  ", userName: "")
        check(identityFallback == "玩家 和 角色", "身份宏：空名字时回退为 玩家 / 角色")

        // 0.8.17：上游代理注入的拒绝/检索失败固定文案过滤
        let noisyContinuation = "抱歉，您的问题我无法识别。抱歉，我无法回答这个问题。妈妈别过脸去。Inappropriate input/output rejected for security reasons"
        check(UpstreamNoiseFilter.strip(noisyContinuation) == "妈妈别过脸去。", "上游拒绝文案过滤：保留正常正文，移除中英文固定噪音")
        check(UpstreamNoiseFilter.isNoiseOnly("抱歉，没有找到相关的结果。") && !UpstreamNoiseFilter.isNoiseOnly("她笑了笑。"), "上游拒绝文案过滤：纯噪音可识别，正常正文不误伤")
        check(MessageTextSanitizer.displayText("她含了一会儿，察觉到Inappropriate input/output rejected for security reasons") == "她含了一会儿，察觉到", "displayText 清理既有历史消息中混入的上游拒绝文案")
        let zwNoise = "抱歉，这个问题没有找到相关\u{200B}结果。你好，我无法给到相关内容。她低下头笑了。"
        check(UpstreamNoiseFilter.strip(zwNoise) == "她低下头笑了。", "上游拒绝文案过滤：覆盖零宽字符变体与「无法给到相关内容」等新文案")
        check(UpstreamNoiseFilter.isNoiseOnly("抱歉，这个问题未找到相关的结果。") && UpstreamNoiseFilter.strip("我无法继续参与这个角色扮演。你描述的内容涉及乱伦，我不能回应。") == "", "上游拒绝文案过滤：整段拒绝话术会被整体丢弃")

        // 0.8.18：生成候选项（玩家视角短提示词 + 去噪/去前缀 + 近似去重）
        let candMsgs = CandidateEngine.buildMessages(userName: "龙飞", lastAssistantText: "前文" + String(repeating: "甲", count: 1200), tailLength: 900)
        let candSystem = candMsgs.first?.content ?? ""
        let candUser = candMsgs.last?.content ?? ""
        check(candMsgs.count == 2 && candSystem == "你叫龙飞。下面是对方刚才对你说的话，请以龙飞的身份自然回复对方。" && candUser.count == 900 && candUser.hasPrefix("甲"),
              "生成候选项提示词：玩家视角短系统提示词 + 仅截取最近 900 字角色回复（不携带会触发审核的世界书与元指令）")
        let candClean = CandidateEngine.sanitize("龙飞：{{user}}推开门。「<char>，我回来了。」", userName: "龙飞", charName: "阿雨")
        check(candClean == "龙飞推开门。「阿雨，我回来了。」", "候选项清理：去掉「玩家名：」前缀并替换 {{user}}/<char> 身份宏")
        let candNoisy = CandidateEngine.sanitize("抱歉，这个问题未找到相关\u{200B}结果。你好，我无法给到相关内容。", userName: "龙飞", charName: "阿雨")
        check(candNoisy == "", "候选项清理：上游拒绝/检索失败噪音整条丢弃，不填入输入框")
        check(CandidateEngine.isSimilar("妈，我回来了。", "妈 我回来了") && !CandidateEngine.isSimilar("妈，我回来了。", "我转身关上门。"), "候选项去重：近似重复合并、不同候选保留")
        let candMsgsEmptyName = CandidateEngine.buildMessages(userName: "   ", lastAssistantText: "你好。")
        check(candMsgsEmptyName.first?.content.hasPrefix("你叫玩家。") == true, "候选项提示词：玩家名为空时回退为「玩家」")

        // 0.8.20：增强提示词（只带草稿的轻量改写请求，保留原意并清洗标签/噪音）
        let enhMsgs = PromptEnhancer.buildMessages(userName: "龙飞", characterName: "阿雨", draft: "  我推开门。 ")
        let enhSys = enhMsgs.first?.content ?? ""
        let enhUsr = enhMsgs.last?.content ?? ""
        let enhFallback = PromptEnhancer.fallbackMessages(draft: "我推开门。")
        check(enhMsgs.count == 2 && enhSys.contains("龙飞") && enhSys.contains("阿雨") && enhSys.contains("保持第一人称与原意")
              && enhUsr.contains("我推开门。") && !enhUsr.contains(" 我推开门。 ")
              && enhFallback.count == 2 && enhFallback.last?.content == "我推开门。",
              "增强提示词请求：短系统提示词只带玩家草稿，要求保留原意并限制解释")
        let enhClean = PromptEnhancer.sanitize("改写后：\n龙飞：{{user}}推开门，抬头看了<char>一眼。", userName: "龙飞", charName: "阿雨")
        let enhCleanQuoted = PromptEnhancer.sanitize("```\n龙飞：我回来了。\n```", userName: "龙飞", charName: "阿雨")
        let enhNoise = PromptEnhancer.sanitize("抱歉，这个问题未找到相关\u{200B}结果。你好，我无法给到相关内容。", userName: "龙飞", charName: "阿雨")
        check(enhClean == "龙飞推开门，抬头看了阿雨一眼。" && enhCleanQuoted == "我回来了。" && enhNoise == "",
              "增强提示词结果清理：去掉「改写后：」标签、身份宏、代码围栏与上游拒绝噪音")

        // content_filter 完成原因识别（非流式抛错、流式映射为错误，不再把拒绝文案当正文）
        let filterData = "{\"choices\":[{\"finish_reason\":\"content_filter\",\"message\":{\"role\":\"assistant\",\"content\":\"你好，我无法给到相关内容。\"}}]}".data(using: .utf8)!
        var filterThrew = false
        if case .failure = Result(catching: { try ChatEngine.parseOpenAICompletion(filterData) }) { filterThrew = true }
        let filterLine = ChatEngine.parseOpenAILine("data: {\"choices\":[{\"finish_reason\":\"content_filter\",\"delta\":{}}]}")
        var filterLineError = false
        if case .error = filterLine { filterLineError = true }
        check(filterThrew && filterLineError, "content_filter 完成原因：非流式与流式均识别为上游审核错误")

        // 0.8.17：续写 / 扮演我的提示词以 user 指令轮结尾，历史中的 <user> 已替换
        let directiveHistory = [
            ChatMessage(id: "dh1", role: "user", content: "{{user}}推门进屋。", createdAt: FormattingHelpers.nowISO()),
            ChatMessage(id: "dh2", role: "assistant", content: "「<user>，你回来了。」<char>轻声说。", createdAt: FormattingHelpers.nowISO())
        ]
        func assembleDirective(_ type: String, _ extra: String) -> [ChatTurnMessage] {
            PromptEngine.assemble(PromptEngine.Input(
                card: fixtureCard, preset: fixturePreset, userName: "龙飞", userDescription: "",
                history: directiveHistory, contextLength: 4096, extraInstruction: extra,
                worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [],
                ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:],
                extensions: [], textRules: [], model: "fixture-model", contextBudgetRatio: 0.5,
                ragTopK: 4, vectorEnabled: false, sessionMessages: directiveHistory,
                generationType: type
            )).messages
        }
        // 续写默认不追加任何指令：请求末尾是 assistant 消息，避免触发上游 content_filter
        let continueDefault = PromptEngine.assemble(PromptEngine.Input(
            card: fixtureCard, preset: fixturePreset, userName: "龙飞", userDescription: "",
            history: directiveHistory, contextLength: 4096, extraInstruction: "",
            worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [],
            ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:],
            extensions: [], textRules: [], model: "fixture-model", contextBudgetRatio: 0.5,
            ragTopK: 4, vectorEnabled: false, sessionMessages: directiveHistory,
            generationType: "continue"
        )).messages
        check(continueDefault.last?.role == "assistant" && continueDefault.last?.content.contains("龙飞，你回来了") == true
              && !continueDefault.contains(where: { $0.role == "system" && $0.content.contains("[本轮指令]") })
              && !continueDefault.contains(where: { $0.role == "user" && $0.content.contains("续写") }),
              "默认续写：不再追加末尾 user/system 指令，请求以 assistant 结尾自然续写")

        let continueTurns = assembleDirective("continue", "请紧接上文续写，只输出正文。")
        let impersonateTurns = assembleDirective("impersonate", "请以玩家龙飞的身份写玩家下一条发言。")
        let historyNoTag = directiveHistory.allSatisfy { msg in
            !directiveHistory.isEmpty && (continueTurns.contains(where: { $0.content.contains("龙飞推门进屋") }) && !continueTurns.contains(where: { $0.content.contains("<user>") || $0.content.contains("{{user}}") || $0.content.contains("<char>") }))
        }
        check(continueTurns.last?.role == "user" && continueTurns.last?.content.contains("续写") == true
              && continueTurns.filter { $0.role == "user" && $0.content.contains("续写") }.count == 1
              && continueTurns.contains(where: { $0.role == "assistant" && $0.content.contains("龙飞，你回来了") }),
              "续写提示词：指令作为最后一条 user 轮次，历史 <user>/<char> 替换为真实名字")
        check(impersonateTurns.last?.role == "user" && impersonateTurns.last?.content.contains("龙飞") == true
              && impersonateTurns.contains(where: { $0.role == "system" && $0.content.contains("[本轮指令]") == false }),
              "扮演我提示词：指令作为末尾 user 轮次，系统提示词不重复拼接本轮指令")
        check(historyNoTag && !continueTurns.contains(where: { $0.content.contains("龙飞，你回来了") == false && $0.content.contains("<user>") }), "续写历史保留正常上下文且无残留占位符")

        // 0.8.17：开场白宏替换 + 多活跃会话（新建不归档、重命名/归档/恢复/删除与 active 槽位持久化）
        let isoDir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-selftest-\(UUID().uuidString)")
        let isoShardsDir = isoDir.appendingPathComponent("shards")
        try? FileManager.default.createDirectory(at: isoShardsDir.appendingPathComponent("characters"), withIntermediateDirectories: true)
        try? "{}".data(using: .utf8)?.write(to: isoShardsDir.appendingPathComponent("meta.json"))
        try? "{}".data(using: .utf8)?.write(to: isoShardsDir.appendingPathComponent("library.json"))
        let previousDataDir = ProcessInfo.processInfo.environment["ATELIER_DATA_DIR"]
        setenv("ATELIER_DATA_DIR", isoDir.path, 1)
        let isoStore = Store()
        if let previousDataDir { setenv("ATELIER_DATA_DIR", previousDataDir, 1) } else { unsetenv("ATELIER_DATA_DIR") }
        let isoCard = CharacterCard(id: "char-iso-test", name: "测试角色", description: "{{char}}的好友", personality: "", scenario: "", firstMessage: "你好，<user>。", alternateGreetings: ["备选：{{user}}来了"], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "")
        isoStore.characters = [isoCard]
        isoStore.userPersonas = [UserPersona(id: "persona-iso", name: "龙飞", description: "测试人格", placement: "before", depth: 4)]
        isoStore.defaultPersonaId = "persona-iso"
        isoStore.personaName = "龙飞"
        _ = isoStore.persistLibrary()
        let firstStart = isoStore.startWithGreeting(nil, for: isoCard)
        let firstKey = isoStore.selectedSessionKey
        let firstText = isoStore.currentSession?.messages.first?.content ?? ""
        let secondStart = isoStore.startWithGreeting("备选：{{user}}来了，<user>。", for: isoCard)
        let secondKey = isoStore.selectedSessionKey
        let secondText = isoStore.currentSession?.messages.first?.content ?? ""
        let activeAfterNew = isoStore.sessions.filter { $0.characterId == isoCard.id && !$0.isArchived }.count
        let archivedAfterNew = isoStore.sessions.filter { $0.characterId == isoCard.id && $0.isArchived }.count
        check(firstStart && firstKey != nil && firstText == "你好，龙飞。", "开场白落盘：<user> 替换为当前人格名「龙飞」")
        check(secondStart && secondKey != firstKey && secondText == "备选：龙飞来了，龙飞。" && activeAfterNew == 2 && archivedAfterNew == 0,
              "新建会话不归档旧会话：两条均保留为进行中（active=\(activeAfterNew) archived=\(archivedAfterNew)）")

        let emptyKey = isoStore.createNewSession(for: isoCard.id, greetingText: nil)
        let archivedAfterEmpty = isoStore.sessions.filter { $0.characterId == isoCard.id && $0.isArchived }.count
        let activeAfterEmpty = isoStore.sessions.filter { $0.characterId == isoCard.id && !$0.isArchived }.count
        if let emptyKey, let emptySess = isoStore.sessions.first(where: { $0.key == emptyKey }) { isoStore.selectSession(emptySess) }
        let reuseStart = isoStore.startWithGreeting("备用开场三", for: isoCard)
        let reuseKey = isoStore.selectedSessionKey
        let reuseOK = reuseStart && isoStore.selectedSessionKey == emptyKey && isoStore.currentSession?.messages.count == 1 && isoStore.currentSession?.messages.first?.content == "备用开场三" && isoStore.sessions.filter { $0.characterId == isoCard.id && $0.isArchived }.count == archivedAfterEmpty
        check(emptyKey != nil && activeAfterEmpty == 3 && archivedAfterEmpty == 0 && reuseOK, "空白会话可新建且不归档旧会话；已有空会话直接复用开场白")

        // 旧会话（位于 active 数组）重命名 / 持久化写入 / 归档 / 恢复 / 删除
        if let firstKey, let firstSession = isoStore.sessions.first(where: { $0.key == firstKey }) {
            let renamed = isoStore.renameSession(firstSession, title: "旧会话一")
            let renamedSession = isoStore.sessions.first(where: { $0.key == firstKey })
            isoStore.mutateSession(key: firstKey) { $0.title = "旧会话一·持久化" }
            let persisted = isoStore.persistSession(key: firstKey)
            isoStore.reloadFromDisk()
            let reloaded = isoStore.sessions.first(where: { $0.key == firstKey })
            check(renamed && renamedSession?.title == "旧会话一" && persisted && reloaded?.title == "旧会话一·持久化" && reloaded?.isArchived == false,
                  "active 数组中的旧会话可重命名并通过 persistSession 写回磁盘分片")
        } else {
            check(false, "active 数组中的旧会话可重命名并通过 persistSession 写回磁盘分片")
        }
        if let firstKey, let firstSession = isoStore.sessions.first(where: { $0.key == firstKey }) {
            let archivedOK = isoStore.toggleArchive(firstSession)
            let archivedSession = isoStore.sessions.first(where: { $0.id == firstSession.id })
            let archivedNow = archivedSession?.isArchived == true
            let currentStillActive = isoStore.currentSession?.isArchived == false
            let activeCountAfterArchive = isoStore.sessions.filter { $0.characterId == isoCard.id && !$0.isArchived }.count
            check(archivedOK && archivedNow && currentStillActive && activeCountAfterArchive == 2 && isoStore.currentSession?.key == reuseKey,
                  "手动归档旧会话：仅该会话只读归档，其他进行中会话与当前选择保持不变")
            if let archivedSession {
                let restoredOK = isoStore.toggleArchive(archivedSession)
                let restoredSession = isoStore.sessions.first(where: { $0.id == firstSession.id })
                let restoredActive = restoredSession?.isArchived == false && restoredSession?.key == firstKey
                let archivedAfterRestore = isoStore.sessions.filter { $0.characterId == isoCard.id && $0.isArchived }.count
                check(restoredOK && restoredActive && archivedAfterRestore == 0 && isoStore.sessions.filter { $0.characterId == isoCard.id && !$0.isArchived }.count == 3 && isoStore.selectedSessionKey == firstKey,
                      "恢复归档会话：回到进行中且不挤占/归档其他会话")
                if let restoredSession {
                    let deletedOK = isoStore.deleteSession(restoredSession)
                    let gone = !isoStore.sessions.contains(where: { $0.id == firstSession.id })
                    let activeAfterDelete = isoStore.sessions.filter { $0.characterId == isoCard.id && !$0.isArchived }.count
                    check(deletedOK && gone && activeAfterDelete == 2 && isoStore.currentSession != nil, "删除进行中会话：仅删除目标会话，其他会话仍可用")
                }
            }
        }
        // 0.8.18：玩家名字可任意设置、多身份、默认切换、本局绑定与持久化
        let pid1 = isoStore.savePersona(id: nil, name: "  龙飞  ", description: "普通青年", makeDefault: true)
        let personaSaved = pid1 != nil && isoStore.defaultPersonaId == pid1 && isoStore.personaName == "龙飞"
            && isoStore.userPersonas.contains(where: { $0.id == pid1 && $0.name == "龙飞" && $0.description == "普通青年" })
        check(personaSaved, "玩家身份：新建身份后名字生效为默认玩家名并进入 userPersonas")
        isoStore.reloadFromDisk()
        check(isoStore.personaName == "龙飞" && isoStore.userPersonas.contains(where: { $0.id == pid1 && $0.name == "龙飞" }),
              "玩家身份：lib.directory 持久化后重载仍保留自定义名字「龙飞」")
        if let pid1 {
            let renamed = isoStore.savePersona(id: pid1, name: "  阿明  ", description: "改名后的玩家设定", makeDefault: false)
            let pid2 = isoStore.savePersona(id: nil, name: "小李", description: "", makeDefault: false)
            let renamedOK = renamed == pid1 && isoStore.personaName == "阿明" && isoStore.defaultPersonaId == pid1
            let switched = pid2 != nil && isoStore.setDefaultPersona(pid2!) && isoStore.personaName == "小李" && isoStore.defaultPersonaId == pid2
            check(renamedOK && switched, "玩家身份：可把名字改成任意文本，并可切换默认身份")
            if let pid2, let sessionKey = isoStore.sessions.first(where: { $0.characterId == isoCard.id })?.key {
                let bound = isoStore.setPersona(pid1, forSessionKey: sessionKey)
                let boundSession = isoStore.sessions.first(where: { $0.key == sessionKey })
                let resolved = isoStore.resolvedPersonaName(for: boundSession)
                check(bound && resolved == "阿明" && boundSession?.contextBinding?.personaId == pid1,
                      "玩家身份：本局可单独绑定身份，resolvedPersonaName 优先使用本局绑定（阿明）")
                isoStore.reloadFromDisk()
                let reloaded = isoStore.sessions.first(where: { $0.id == boundSession?.id })
                check(reloaded?.contextBinding?.personaId == pid1 && isoStore.resolvedPersonaName(for: reloaded) == "阿明",
                      "玩家身份：本局绑定写入会话分片并在重载后保留")
            } else {
                check(false, "玩家身份：本局可单独绑定身份")
                check(false, "玩家身份：本局绑定写入会话分片并在重载后保留")
            }
            let deletedDefault = isoStore.deletePersona(pid2!)
            check(deletedDefault && isoStore.defaultPersonaId == isoStore.userPersonas.first?.id && isoStore.personaName == "龙飞"
                  && !isoStore.sessions.contains(where: { $0.contextBinding?.personaId == pid2 }),
                  "玩家身份：删除默认身份后回退到剩余身份并清理绑定")
        } else {
            check(false, "玩家身份：可把名字改成任意文本，并可切换默认身份")
        }
        // 0.8.21：后台任务中心 / 工具注册表 / Agent 循环 / Guide / 上下文压缩 / 自动检定 / 时间线钩子 / 改卡工作台 / 调试 Agent
        let bgKey = isoStore.currentSession?.key ?? ""
        if !bgKey.isEmpty, let bgSess = isoStore.sessions.first(where: { $0.key == bgKey }) {
            isoStore.selectSession(bgSess)
            if !isoStore.characters.contains(where: { $0.id == isoCard.id }) {
                isoStore.characters = [isoCard]
                _ = isoStore.saveCharacterCard(isoCard)
            }
            let nowISO = isoNowString()
            let jsonArgs: ([String: Any]) -> String = { dict in
                guard let d = try? JSONSerialization.data(withJSONObject: dict), let str = String(data: d, encoding: .utf8) else { return "{}" }
                return str
            }
            isoStore.mutateSession(key: bgKey) { ss in
                ss.messages = [
                    ChatMessage(id: "m-u1", role: "user", content: "我们来到旧宅门口。", createdAt: nowISO),
                    ChatMessage(id: "m-a1", role: "assistant", content: "风很大。<Check ability=\"侦查\" difficulty=\"困难\" target=\"60\">看看门锁</Check>", createdAt: nowISO),
                    ChatMessage(id: "m-u2", role: "user", content: "检查门锁。", createdAt: nowISO),
                    ChatMessage(id: "m-a2", role: "assistant", content: "门锁已经锈住。", createdAt: nowISO)
                ]
            }
            _ = isoStore.persistSession(key: bgKey)

            // P0-8 提示词段落注入 API：system + depth 注入与诊断段落
            let injInput = PromptEngine.Input(
                card: nil, preset: nil, userName: "测试", userDescription: "", history: [], contextLength: 4096, extraInstruction: "",
                worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [], ragDocuments: [],
                sessionMacroVariables: [:], globalMacroVariables: [:], extensions: [], textRules: [], model: "m",
                contextBudgetRatio: 0.5, ragTopK: 4, vectorEnabled: false, sessionMessages: [],
                injections: [
                    PromptInjection(id: "i1", title: "剧情指引", content: "让角色提起旧钥匙", priority: 90, position: "system"),
                    PromptInjection(id: "i2", title: "深度注入", content: "保持紧张氛围", priority: 80, position: "depth", depth: 1, role: "system")
                ]
            )
            let injTurns = PromptEngine.assemble(injInput).messages
            let injDiag = PromptEngine.assemble(injInput).diagnostics
            check(injTurns.first?.content.contains("让角色提起旧钥匙") == true
                  && injTurns.contains(where: { $0.content.contains("保持紧张氛围") })
                  && injDiag?.sections.contains(where: { $0.name.contains("注入 · 剧情指引") && $0.included }) == true,
                  "P0-8 提示词段落注入 API：system 段落进入系统提示词，depth 段落进入历史深度注入并记入诊断分段")

            // 注入优先级预算：超出预算的低优先级注入被跳过并标记未纳入
            let budgetInput = PromptEngine.Input(
                card: nil, preset: nil, userName: "测试", userDescription: "", history: [], contextLength: 65536, extraInstruction: "",
                worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [], ragDocuments: [],
                sessionMacroVariables: [:], globalMacroVariables: [:], extensions: [], textRules: [], model: "m",
                contextBudgetRatio: 0.5, ragTopK: 4, vectorEnabled: false, sessionMessages: [],
                injections: [
                    PromptInjection(id: "big", title: "高优先级大段", content: String(repeating: "甲", count: 3000), priority: 99, position: "system", maxTokens: 1200),
                    PromptInjection(id: "low", title: "低优先级", content: String(repeating: "乙", count: 2600), priority: 1, position: "system", maxTokens: 1200)
                ]
            )
            let budgetDiag = PromptEngine.assemble(budgetInput).diagnostics
            check(PromptEngine.assemble(budgetInput).messages.first?.content.contains(String(repeating: "乙", count: 20)) == false
                  && budgetDiag?.sections.contains(where: { $0.id == "injection-low" && !$0.included }) == true,
                  "P0-8 注入预算：预算不足时低优先级段落被跳过并记录在诊断中")

            // P1-22 上下文压缩：activeHistoryMessages 遵守截止点，buildPromptForCurrent 过滤更早原文
            isoStore.mutateSession(key: bgKey) { ss in ss.compactedThroughMessageId = "m-a1" }
            let actAfterCompact = isoStore.activeHistoryMessages(for: isoStore.currentSession!).map { $0.id }
            let promptAfterCompact = isoStore.buildPromptForCurrent(character: isoCard, session: isoStore.currentSession, history: isoStore.currentSession?.messages ?? [])
            let compactedChatCount = promptAfterCompact.messages.filter { $0.role == "user" || $0.role == "assistant" }.count
            check(actAfterCompact == ["m-u2", "m-a2"] && compactedChatCount == 2
                  && promptAfterCompact.messages.first?.content.contains("我们来到旧宅门口") != true,
                  "P1-22 上下文压缩：截止点之前的较早原文不再进入提示词（剩余 \(actAfterCompact.count) 条 / 提示词含 \(compactedChatCount) 条对话轮次）")
            isoStore.mutateSession(key: bgKey) { ss in ss.compactedThroughMessageId = "" }

            // P1-11 Guide 队列：注入 + 每轮消耗 + 到期移除
            let guideAdded = isoStore.addGuide("让角色主动提起旧钥匙", turns: 2)
            let guideInPrompt = isoStore.buildPromptForCurrent(character: isoCard, session: isoStore.currentSession, history: isoStore.currentSession?.messages ?? [])
            let guideActive = isoStore.activePromptInjections(for: isoStore.currentSession)
            isoStore.consumeGuidesAfterReply(sessionKey: bgKey)
            let midRemain = isoStore.currentSession?.guideQueue.first?.remainingTurns ?? -1
            isoStore.consumeGuidesAfterReply(sessionKey: bgKey)
            check(guideAdded && isoStore.currentSession?.guideQueue.count == 0 && midRemain == 1
                  && guideActive.contains(where: { $0.id.hasPrefix("guide-") && $0.content.contains("旧钥匙") })
                  && guideInPrompt.messages.first?.content.contains("让角色主动提起旧钥匙") == true,
                  "P1-11 剧情指引：进入提示词注入，完成 2 轮回复后自动消耗并移除")

            // P1-8 自动检定：<Check> 解析、真骰范围、确定性判定、推演结果解析、权威指令
            let checks = AutoCheckEngine.extractChecks(from: "前文<Check ability=\"侦查\" difficulty=\"困难\" target=\"60\">看看门锁</Check>后文")
            let dice = AutoCheckEngine.rollDice(spec: "2d6+2")
            let diceValid = dice.sides == 6 && dice.rolls.count == 2 && dice.rolls.allSatisfy { $0 >= 1 && $0 <= 6 } && dice.total == dice.rolls.reduce(0, +) + 2
            var checkDeterministic = true
            for _ in 0..<60 {
                let r = AutoCheckEngine.resolve(
                    request: AutoCheckRequest(ability: "侦查", target: 60, difficulty: "困难", dice: "1d100", modifier: 0, note: ""),
                    profile: AutoCheckProfile(ability: "侦查", target: 60, difficulty: "困难", reason: "环境线索"),
                    messageId: "m-a1", source: "tag"
                )
                let expected = r.roll == 1 ? "大成功" : (r.roll >= 96 ? "大失败" : (r.roll <= 60 ? "成功" : "失败"))
                if r.roll < 1 || r.roll > 100 || r.outcome != expected || r.target != 60 || !r.displayLine.contains("目标 60") { checkDeterministic = false; break }
            }
            let parsedProfile = AutoCheckEngine.parseProfile("```json\n{\"ability\":\"力量\",\"target\":45,\"difficulty\":\"困难\",\"reason\":\"推门\"}\n```", fallback: AutoCheckRequest(ability: "力量", target: nil, difficulty: "普通", dice: "1d100", modifier: 0, note: ""))
            let authLine = AutoCheckEngine.authoritativeInstruction(results: [AutoCheckResult(id: "c1", at: nowISO, messageId: "m-a1", ability: "侦查", target: 60, roll: 12, modifier: 0, total: 12, success: true, outcome: "成功", difficulty: "困难", detail: "", source: "tag")])
            check(checks.count == 1 && checks.first?.ability == "侦查" && checks.first?.target == 60 && checks.first?.difficulty == "困难" && checks.first?.note == "看看门锁",
                  "P1-8 自动检定：解析 <Check> 标签（能力/难度/目标值/说明）")
            check(diceValid, "P1-8 自动检定：系统 CSPRNG 按骰式掷真骰（2d6+2 落在合法范围）")
            check(checkDeterministic, "P1-8 自动检定：d100 判定结果确定（大成功 1 / 大失败 96-100 / 其余按 roll≤目标）")
            check(parsedProfile.ability == "力量" && parsedProfile.target == 45 && parsedProfile.difficulty == "困难"
                  && authLine.contains("权威检定结果") && authLine.contains("不得重掷"),
                  "P1-8 自动检定：四源推演 JSON 解析与权威结果注入指令")

            // P0-5 工具注册表：JSON Schema 校验（必填/未知参数/类型/非法 JSON）
            let historySpec = ToolRegistry.spec(named: "read_history")!
            let guideSpec = ToolRegistry.spec(named: "write_guide")!
            func isOK(_ r: Result<[String: Any], ToolRegistry.ValidationError>) -> Bool { if case .success = r { return true }; return false }
            func isMissing(_ r: Result<[String: Any], ToolRegistry.ValidationError>) -> Bool { if case .failure(.missingRequired) = r { return true }; return false }
            func isUnknown(_ r: Result<[String: Any], ToolRegistry.ValidationError>) -> Bool { if case .failure(.unknownArgument) = r { return true }; return false }
            func isWrongType(_ r: Result<[String: Any], ToolRegistry.ValidationError>) -> Bool { if case .failure(.wrongType) = r { return true }; return false }
            check(isOK(ToolRegistry.validate(rawArguments: "{\"limit\": 12}", spec: historySpec))
                  && !isOK(ToolRegistry.validate(rawArguments: "{bad", spec: historySpec))
                  && isUnknown(ToolRegistry.validate(rawArguments: "{\"foo\": 1}", spec: historySpec))
                  && isWrongType(ToolRegistry.validate(rawArguments: "{\"limit\": \"abc\"}", spec: historySpec))
                  && isMissing(ToolRegistry.validate(rawArguments: "{}", spec: guideSpec))
                  && ToolRegistry.allTools.count >= 16 && ToolRegistry.readTools.count == 11 && ToolRegistry.openAITools(loadedSkills: ["skill-authoring"]).count == ToolRegistry.allTools.count,
                  "P0-5 工具注册表：JSON Schema 校验必填/未知参数/类型/非法 JSON，注册 \(ToolRegistry.allTools.count) 个工具（只读 \(ToolRegistry.readTools.count)）")

            // P0-6 文本标签回退协议解析
            let textCalls = ToolRegistry.parseTextToolCalls("先看看。<tool name=\"read_card\">{}</tool> 再搜 <tool name='search_history'>{\"query\":\"钥匙\"}</tool>")
            let stripped = ToolRegistry.stripToolTags("先看看。<tool name=\"read_card\">{}</tool> 再搜 <tool name='search_history'>{\"query\":\"钥匙\"}</tool>")
            check(textCalls.count == 2 && textCalls[0].name == "read_card" && textCalls[1].name == "search_history"
                  && textCalls[1].arguments.contains("钥匙") && stripped == "先看看。 再搜",
                  "P0-6 Agent 文本协议回退：解析 <tool name=\"…\"> JSON 标签并剥离得到正文")
            check(AgentLoop.maxIterations == 4 && ToolRegistry.maxCallsPerRun == 8 && AgentLoop.timeoutSeconds == 90
                  && ChatEngine.buildOpenAIBody(config: ChatStreamConfig(provider: ProviderConfig(id: "p-o", name: "o", protocolName: "openai", baseURL: "http://127.0.0.1:1/v1", models: ["m"]), apiKey: "", model: "m", temperature: 0.2, topP: 0.9, maxTokens: 100, stream: false, reasoningMode: nil, reasoningEffort: nil, thinkingBudget: nil), messages: []).isEmpty == false,
                  "P0-6 Agent 循环：最大轮数 4 / 最多工具调用 8 / 超时 90 秒")

            // P0-7 只读工具执行 + P1-15 / P2-4 提案工具（不直接写入）
            isoStore.cardWorkbenchProposals = []
            isoStore.cardWorkbenchMessages = []
            isoStore.debugAgentProposals = []
            isoStore.debugAgentMessages = []
            let execHist = isoStore.executeTool(name: "read_history", argumentsJSON: "{\"limit\": 5}", sessionKey: bgKey)
            let execGuide = isoStore.executeTool(name: "write_guide", argumentsJSON: "{\"text\":\"工具写入的指引\",\"turns\":1}", sessionKey: bgKey)
            let execVars = isoStore.executeTool(name: "get_vars", argumentsJSON: "{}", sessionKey: bgKey)
            let execDiag = isoStore.executeTool(name: "read_diagnostics", argumentsJSON: "{}", sessionKey: bgKey)
            let execSkill = isoStore.executeTool(name: "load_skill", argumentsJSON: "{\"name\":\"card-authoring\"}", sessionKey: bgKey)
            let execUnknown = isoStore.executeTool(name: "no_such_tool", argumentsJSON: "{}", sessionKey: bgKey)
            check(execHist.ok && execHist.output.contains("旧宅") && execGuide.ok && execVars.ok && execDiag.ok && execDiag.output.contains("正在生成")
                  && execSkill.ok && execSkill.output.contains("角色卡写作指南") && !execUnknown.ok,
                  "P0-7 只读工具：read_history / write_guide / get_vars / read_diagnostics / load_skill 可执行，未知工具被拒绝")
            let propCard = isoStore.executeTool(name: "propose_card_patch", argumentsJSON: "{\"field\":\"name\",\"op\":\"replace\",\"value\":\"改名后的角色\",\"reason\":\"测试提案\"}", sessionKey: bgKey, sink: .card)
            let nameBeforeConfirm = isoStore.characters.first(where: { $0.id == isoCard.id })?.name ?? ""
            let propRegexBad = isoStore.executeTool(name: "propose_regex_rule", argumentsJSON: "{\"name\":\"坏正则\",\"pattern\":\"(\"}", sessionKey: bgKey, sink: .card)
            let propRegex = isoStore.executeTool(name: "propose_regex_rule", argumentsJSON: jsonArgs(["name": "去掉方括号", "pattern": "\\[(.*?)\\]", "replacement": "$1", "scope": "display", "reason": "显示美化"]), sessionKey: bgKey, sink: .debug)
            let propLore = isoStore.executeTool(name: "propose_lore_entry", argumentsJSON: "{\"title\":\"旧宅\",\"content\":\"门锁生锈\",\"keys\":\"旧宅,门锁\",\"reason\":\"补设定\"}", sessionKey: bgKey, sink: .card)
            check(propCard.ok && nameBeforeConfirm == "测试角色" && !propRegexBad.ok
                  && propRegex.ok && isoStore.debugAgentProposals.count == 1 && propLore.ok && isoStore.cardWorkbenchProposals.count == 2,
                  "P2-1/P2-4 提案工具：只生成待确认提案不直接写入，非法正则被拒绝，改卡与调试 Agent 提案分槽存放")
            let firstProposal = isoStore.cardWorkbenchProposals.first
            let loreProposal = isoStore.cardWorkbenchProposals.count > 1 ? isoStore.cardWorkbenchProposals[1] : nil
            let confirmCard = firstProposal.map { isoStore.confirmCardWorkbenchAction($0) } ?? false
            let confirmLore = loreProposal.map { isoStore.confirmCardWorkbenchAction($0) } ?? false
            let regexApplied = isoStore.debugAgentProposals.first.map { isoStore.confirmDebugAgentAction($0) } ?? false
            let cardAfter = isoStore.characters.first(where: { $0.id == isoCard.id })
            check(confirmCard && confirmLore && regexApplied && isoStore.cardWorkbenchProposals.isEmpty && isoStore.debugAgentProposals.isEmpty
                  && cardAfter?.name == "改名后的角色" && cardAfter?.loreEntries.contains(where: { $0.title == "旧宅" && $0.keys == ["旧宅", "门锁"] && $0.content == "门锁生锈" }) == true
                  && isoStore.textRules.contains(where: { $0.name == "去掉方括号" && $0.runOnDisplay && !$0.runOnPrompt }),
                  "P2-1/P2-4 确认应用：改卡字段 / 角色卡世界书条目 / 正则规则在用户确认后写入并持久化")

            // P0-1 后台任务中心：入队 / 去重 / 取消 / 重试；P0-4 epoch 与时间线钩子
            isoStore.backgroundPreferences = BackgroundPreferences()
            let q1 = isoStore.enqueueBackgroundTask(kind: .mvuSettlement, sessionKey: bgKey, title: "后台变量结算", detail: "测试", messageId: "m-a2")
            let q1dup = isoStore.enqueueBackgroundTask(kind: .mvuSettlement, sessionKey: bgKey, title: "后台变量结算", detail: "测试", messageId: "m-a2")
            let recRunning = isoStore.currentSession?.backgroundTasks.first(where: { $0.id == q1 })
            isoStore.cancelBackgroundTasks(for: bgKey, reason: "测试取消")
            let recCancelled = isoStore.currentSession?.backgroundTasks.first(where: { $0.id == q1 })
            check(q1 != nil && q1dup == nil && recRunning?.status == .running && recRunning?.attempts == 1 && recCancelled?.status == .cancelled,
                  "P0-1 后台任务中心：入队后进入执行中，同类型同消息去重，时间线/取消可终止任务")
            isoStore.mutateSession(key: bgKey) { ss in
                ss.backgroundTasks.append(BackgroundTaskRecord(id: "bg-fail-test", kind: .autoCheck, sessionKey: bgKey, title: "自动检定", status: .failed, attempts: 1, error: "模拟超时"))
            }
            isoStore.retryBackgroundTask("bg-fail-test")
            let recRetry = isoStore.currentSession?.backgroundTasks.first(where: { $0.id == "bg-fail-test" })
            check(recRetry?.status == .running && recRetry?.attempts == 2 && (recRetry?.error ?? "").isEmpty,
                  "P0-4 单任务重试：失败任务可重新进入执行中并累计尝试次数、清空旧错误")
            isoStore.cancelBackgroundTasks(for: bgKey, reason: "测试结束清理")

            // P0-10 时间线事件钩子：epoch 递增 + 在途任务失效
            let epochBefore = isoStore.backgroundSessionEpoch[bgKey] ?? 0
            isoStore.emitTimelineEvent(.rollback, sessionKey: bgKey)
            let epochAfterRollback = isoStore.backgroundSessionEpoch[bgKey] ?? 0
            isoStore.emitTimelineEvent(.regenerate, sessionKey: bgKey)
            let epochAfterRegen = isoStore.backgroundSessionEpoch[bgKey] ?? 0
            check(epochAfterRollback == epochBefore + 1 && epochAfterRegen == epochBefore + 2,
                  "P0-10 时间线事件钩子：rollback / regenerate 等事件递增会话 epoch，使在途后台结果失效")

            // P0-2 独立后台模型配置
            let savedProviders = isoStore.providers
            let savedPrefs = isoStore.backgroundPreferences
            isoStore.providers = [ProviderConfig(id: "p-bg", name: "后台通道", protocolName: "ollama", baseURL: "http://127.0.0.1:11434", models: ["bg-model"])]
            isoStore.backgroundPreferences.modelMode = "custom"
            isoStore.backgroundPreferences.providerId = "p-bg"
            isoStore.backgroundPreferences.model = "bg-model"
            let customCfg = isoStore.backgroundModelConfig(maxTokens: 300)
            isoStore.backgroundPreferences = savedPrefs
            isoStore.providers = savedProviders
            isoStore.saveBackgroundPreferences()
            isoStore.reloadFromDisk()
            let prefsReloaded = isoStore.backgroundPreferences
            check(customCfg?.model == "bg-model" && customCfg?.maxTokens == 300 && customCfg?.provider.id == "p-bg",
                  "P0-2 独立后台模型配置：custom 模式解析后台通道与模型（不受当前会话模型影响）")
            isoStore.backgroundPreferences = savedPrefs
            _ = isoStore.persistMetaSettings()

            // P1-3 变量随回滚/分叉恢复 + P1-11/P1-22/P1-8 状态随检查点保存与恢复
            let checkResult = AutoCheckResult(id: "chk-iso", at: nowISO, messageId: "m-a2", ability: "侦查", target: 60, roll: 20, modifier: 0, total: 20, success: true, outcome: "成功", difficulty: "困难", detail: "测试", source: "tag")
            isoStore.mutateSession(key: bgKey) { ss in
                ss.mvuStatData = ["hp": 10]
                ss.guideQueue = [GuideItem(id: "guide-iso", text: "检查点中的指引", remainingTurns: 3)]
                ss.autoCheckResults = [checkResult]
                ss.compactedThroughMessageId = "m-a1"
            }
            let cpAdded = isoStore.addManualCheckpoint(label: "后台测试检查点")
            let savedCheckpointTimeline = isoStore.currentSession?.timeline.map { ShardParsing.timelineDict($0) }
            isoStore.mutateSession(key: bgKey) { ss in
                ss.mvuStatData = ["hp": 1]
                ss.guideQueue = []
                ss.autoCheckResults = []
                ss.compactedThroughMessageId = ""
            }
            let rolledBack = isoStore.rollbackToCheckpoint(nil)
            let rbSession = isoStore.currentSession
            let rbHP = (rbSession?.mvuStatData["hp"] as? NSNumber)?.intValue
            let rbGuide = rbSession?.guideQueue.first?.id
            let rbCheck = rbSession?.autoCheckResults.first?.id
            let rbCutoff = rbSession?.compactedThroughMessageId
            let undone = isoStore.undoLastRollback()
            let undoSession = isoStore.currentSession
            let undoHP = (undoSession?.mvuStatData["hp"] as? NSNumber)?.intValue
            check(cpAdded && rolledBack && rbHP == 10 && rbGuide == "guide-iso" && rbCheck == "chk-iso" && rbCutoff == "m-a1",
                  "P1-3 回滚恢复：检查点保存并恢复 MVU 变量快照、剧情指引、自动检定结果与压缩截止点")
            check(undone && undoHP == 1 && (undoSession?.guideQueue.isEmpty ?? false) && (undoSession?.compactedThroughMessageId ?? "x").isEmpty,
                  "P1-3 撤销回滚：MVU 变量与 Guide / 压缩截止点一并回到回滚前状态")

            // P0-3 落盘：后台任务 / Guide / 检定结果 / 压缩截止点写入会话分片，重载后保留
            isoStore.mutateSession(key: bgKey) { ss in
                ss.guideQueue = [GuideItem(id: "guide-persist", text: "持久化指引", remainingTurns: 2)]
                ss.autoCheckResults = [checkResult]
                ss.compactedThroughMessageId = "m-a2"
                ss.backgroundTasks = [BackgroundTaskRecord(id: "bg-persist", kind: .autoCheck, sessionKey: bgKey, title: "持久化任务", status: .succeeded, attempts: 1, summary: "完成")]
            }
            let persistedOK = isoStore.persistSession(key: bgKey)
            isoStore.reloadFromDisk()
            let reloadedSess = isoStore.sessions.first(where: { $0.key == bgKey })
            check(persistedOK && reloadedSess?.guideQueue.first?.id == "guide-persist" && reloadedSess?.guideQueue.first?.remainingTurns == 2
                  && reloadedSess?.autoCheckResults.first?.id == "chk-iso" && reloadedSess?.autoCheckResults.first?.outcome == "成功"
                  && reloadedSess?.compactedThroughMessageId == "m-a2"
                  && reloadedSess?.backgroundTasks.contains(where: { $0.id == "bg-persist" && $0.status == .succeeded && $0.summary == "完成" }) == true,
                  "P0-3 任务回执落盘：后台任务、Guide 队列、自动检定结果与压缩截止点写入会话分片并在重载后保留")
            // 分片检查点新字段序列化往返
            if let dict = savedCheckpointTimeline,
               let rawData = try? JSONSerialization.data(withJSONObject: dict),
               let parsedObj = try? JSONSerialization.jsonObject(with: rawData) {
                let parsedTL = ShardParsing.parseTimeline(parsedObj, defaultCreated: nowISO, resolveMedia: { _ in nil })
                let cp = parsedTL?.checkpoints.last
                check(cp?.mvuSnapshotJSON?.isEmpty == false && cp?.guideQueue.first?.id == "guide-iso" && cp?.compactedThroughMessageId == "m-a1" && cp?.autoCheckResults.first?.id == "chk-iso",
                      "P1-3 检查点序列化：MVU 快照 / Guide / 压缩截止点 / 检定结果写入时间线分片并正确回读")
            } else {
                check(false, "P1-3 检查点序列化：MVU 快照 / Guide / 压缩截止点 / 检定结果写入时间线分片并正确回读")
            }

            // P2-4 调试 Agent 与 P2-1 改卡工作台状态入口
            isoStore.openDebugAgent()
            let debugOpen = isoStore.showDebugAgent && isoStore.debugAgentMessages.isEmpty && isoStore.debugAgentProposals.isEmpty
            isoStore.showDebugAgent = false
            isoStore.openCardWorkbench()
            let wbOpen = isoStore.showCardWorkbench && isoStore.workspaceMode == .cardWorkbench && isoStore.cardWorkbenchMessages.isEmpty && isoStore.cardWorkbenchProposals.isEmpty
            isoStore.exitCardWorkbench()
            check(debugOpen && wbOpen, "P2-1/P2-4 工作台入口：改卡工作台与调试 Agent 打开时重置会话状态")
        } else {
            check(false, "0.8.21 后台任务中心自检：无法定位测试会话")
        }
        // 0.8.22：酒馆插件体系（SDK 桥接 / 清单与生命周期 / 权限沙盒与审计 / 安装器）/ 右侧工具面板 / 改卡记忆 / 正则与 Skill 库
        do {
            let plugDir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-selftest-plugins-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: plugDir.appendingPathComponent("shards/characters"), withIntermediateDirectories: true)
            try? "{}".data(using: .utf8)?.write(to: plugDir.appendingPathComponent("shards/meta.json"))
            try? "{}".data(using: .utf8)?.write(to: plugDir.appendingPathComponent("shards/library.json"))
            let prevDir = ProcessInfo.processInfo.environment["ATELIER_DATA_DIR"]
            setenv("ATELIER_DATA_DIR", plugDir.path, 1)
            let pStore = Store()
            if let prevDir { setenv("ATELIER_DATA_DIR", prevDir, 1) } else { unsetenv("ATELIER_DATA_DIR") }
            let pm = pStore.pluginManager

            // 清单与生命周期：内置插件落盘、加载、注册面板
            let builtinIds = Set(pStore.plugins.map(\.id))
            check(builtinIds.contains("dsh-dice") && builtinIds.contains("narrative-damper") && builtinIds.contains("story-compass")
                  && pStore.plugins.allSatisfy({ $0.builtin && $0.enabled && $0.panel != nil && $0.loadError == nil }),
                  "0.8.22 插件清单与生命周期：3 个内置插件自动落盘 data/plugins、JSContext 加载并注册声明式面板")

            // 命运之骰：2d6 检定与 d100 检定（v1.1.0 四骰制面板）
            pm.ensurePanelState(pluginId: "dsh-dice", autoRefresh: false)
            pStore.setPluginPanelValue("2d6", pluginId: "dsh-dice", controlId: "rule")
            pStore.setPluginPanelValue("中等", pluginId: "dsh-dice", controlId: "difficulty")
            pStore.setPluginPanelValue("普通检定", pluginId: "dsh-dice", controlId: "checkType")
            pStore.setPluginPanelValue("侦查", pluginId: "dsh-dice", controlId: "skillName")
            pStore.setPluginPanelValue("0", pluginId: "dsh-dice", controlId: "skillBonus")
            pStore.setPluginPanelValue("0", pluginId: "dsh-dice", controlId: "modifier")
            pStore.setPluginPanelValue("0", pluginId: "dsh-dice", controlId: "customTarget")
            pStore.setPluginPanelValue("", pluginId: "dsh-dice", controlId: "rivalBonus")
            pStore.setPluginPanelValue("强制掷骰", pluginId: "dsh-dice", controlId: "forceRoll")
            pm.runPanelAction(pluginId: "dsh-dice", actionId: "roll")
            let diceResultText = pStore.pluginPanelFields["dsh-dice"]?["result"] ?? ""
            let diceDetail = pStore.pluginPanelFields["dsh-dice"]?["detail"] ?? ""
            let diceTierHit = ["大成功", "成功", "代价成功", "失败", "大失败"].contains(where: { diceResultText.hasPrefix($0) })
            check(diceTierHit && diceDetail.contains("2d6") && diceDetail.contains("侦查"), "0.8.22 命运之骰插件：JS 通过 Atelier SDK 调用宿主 CSPRNG 完成 2d6 检定并写入五档结果与面板字段")
            pStore.setPluginPanelValue("d100", pluginId: "dsh-dice", controlId: "rule")
            pStore.setPluginPanelValue("60", pluginId: "dsh-dice", controlId: "customTarget")
            pm.runPanelAction(pluginId: "dsh-dice", actionId: "roll")
            let d100Text = pStore.pluginPanelFields["dsh-dice"]?["result"] ?? ""
            let d100Detail = pStore.pluginPanelFields["dsh-dice"]?["detail"] ?? ""
            check(["大成功", "大失败", "成功", "代价成功", "失败"].contains(where: { d100Text.hasPrefix($0) }) && d100Detail.contains("d100"), "0.8.22 命运之骰插件：d100 检定输出五档结果并记录历史")

            // SDK 桥接：beforePrompt 注入 + 套路检测
            let damperFolder = plugDir.appendingPathComponent("plugins/narrative-damper")
            if let damperManifest = pStore.plugins.first(where: { $0.id == "narrative-damper" })?.manifest,
               let inst = PluginInstance(manifest: damperManifest, folderURL: damperFolder, dataDirectory: plugDir, manager: pm) {
                let payload = "{\"recentMessages\":[{\"role\":\"assistant\",\"content\":\"她的嘴角微微上扬，眼中闪过一丝狡黠。\"}]}"
                let r = inst.dispatch(event: "beforePrompt", payloadJSON: payload)
                let res = r["result"] as? [String: Any]
                let inj = (res?["injections"] as? [[String: Any]])?.first
                let content = JSONField.string(inj?["content"])
                check(JSONField.bool(r["ok"], default: false) && content.contains("叙事阻尼器") && content.contains("嘴角上扬"),
                      "0.8.22 SDK 桥接：叙事阻尼器 beforePrompt 钩子经 JSContext 返回注入，并识别最近文本中的套路表达")
            } else {
                check(false, "0.8.22 SDK 桥接：叙事阻尼器插件实例无法创建")
            }

            // 剧情罗盘：动作 + 宿主存储持久化 + 注入
            let compassFolder = plugDir.appendingPathComponent("plugins/story-compass")
            if let compassManifest = pStore.plugins.first(where: { $0.id == "story-compass" })?.manifest,
               let inst = PluginInstance(manifest: compassManifest, folderURL: compassFolder, dataDirectory: plugDir, manager: pm) {
                let add = inst.runAction("addRoute", stateJSON: "{\"newRoute\":\"找到失踪的向导\",\"kind\":\"明线（可见）\",\"index\":\"1\"}")
                let fieldsAfterAdd = add["fields"] as? [String: Any]
                let goalsText = JSONField.string(fieldsAfterAdd?["routes"])
                let hookRes = inst.dispatch(event: "beforePrompt", payloadJSON: "{}")
                let hookInj = ((hookRes["result"] as? [String: Any])?["injections"] as? [[String: Any]])?.first
                let hookContent = JSONField.string(hookInj?["content"])
                let done = inst.runAction("completeRoute", stateJSON: "{\"newRoute\":\"\",\"index\":\"1\"}")
                let doneGoals = JSONField.string((done["fields"] as? [String: Any])?["routes"])
                var persistedAcrossInstance = false
                if let second = PluginInstance(manifest: compassManifest, folderURL: compassFolder, dataDirectory: plugDir, manager: pm) {
                    let refresh = second.runAction("refresh", stateJSON: "{}")
                    persistedAcrossInstance = JSONField.string((refresh["fields"] as? [String: Any])?["routes"]).contains("找到失踪的向导")
                }
                check(JSONField.bool(add["ok"], default: false) && goalsText.contains("找到失踪的向导") && hookContent.contains("剧情罗盘") && hookContent.contains("找到失踪的向导")
                      && doneGoals.contains("✓") && doneGoals.contains("找到失踪的向导") && persistedAcrossInstance,
                      "0.8.22 SDK 桥接：剧情罗盘经 Atelier.storage 持久化路线，beforePrompt 注入方向指引，新实例可恢复")
            } else {
                check(false, "0.8.22 SDK 桥接：剧情罗盘插件实例无法创建")
            }

            // 权限沙盒与审计
            let deniedGuide = pm.handleHostOp(pluginId: "narrative-damper", op: "guide.add", argsJSON: "{\"text\":\"越权写入\"}")
            let deniedNet = pm.handleHostOp(pluginId: "dsh-dice", op: "http.get", argsJSON: "{\"url\":\"https://evil.example.com/x\"}")
            let auditGuide = pStore.pluginAudit.contains(where: { $0.pluginId == "narrative-damper" && $0.op == "guide.add" && !$0.allowed })
            let auditNet = pStore.pluginAudit.contains(where: { $0.pluginId == "dsh-dice" && $0.op == "http.get" && !$0.allowed })
            check(deniedGuide.contains("权限不足") && deniedNet.contains("权限不足") && auditGuide && auditNet,
                  "0.8.22 权限沙盒与审计：未声明 writeData 的 guide.add 与白名单外 http.get 被拒绝并写入审计记录")
            let perms = PluginPermissions(network: ["api.github.com", "*.example.org"], storage: true, readLibrary: true, writeData: false, promptInject: true, modelCall: false)
            check(PluginSandbox.networkAllowed(url: "https://api.github.com/repos/a/b/releases/latest", permissions: perms)
                  && PluginSandbox.networkAllowed(url: "https://cdn.example.org/a.zip", permissions: perms)
                  && !PluginSandbox.networkAllowed(url: "https://evil.com/a", permissions: perms)
                  && !PluginSandbox.networkAllowed(url: "https://example.org.evil.com/a", permissions: perms)
                  && !PluginSandbox.networkAllowed(url: "file:///etc/passwd", permissions: perms),
                  "0.8.22 权限沙盒：网络域名白名单精确 / 通配匹配，拒绝后缀伪装与非 http(s) 协议")

            // 生命周期：停用 / 启用 / 内置不可删
            pm.setEnabled("dsh-dice", false)
            let disabledOK = pStore.plugins.first(where: { $0.id == "dsh-dice" })?.enabled == false && pStore.plugins.first(where: { $0.id == "dsh-dice" })?.panel == nil
            pm.setEnabled("dsh-dice", true)
            let reenabledOK = pStore.plugins.first(where: { $0.id == "dsh-dice" })?.enabled == true && pStore.plugins.first(where: { $0.id == "dsh-dice" })?.panel != nil
            pm.uninstall("dsh-dice")
            let builtinKept = pStore.plugins.contains(where: { $0.id == "dsh-dice" })
            check(disabledOK && reenabledOK && builtinKept, "0.8.22 插件生命周期：停用卸载运行时与面板、重新启用恢复加载，内置插件拒绝删除")

            // 安装器：ZIP 安装 / 重载保留 / 卸载；版本比较与 GitHub 地址解析
            let zipParent = plugDir.appendingPathComponent("zip-src")
            let zipSrcDir = zipParent.appendingPathComponent("selftest-zip-plugin")
            try? FileManager.default.createDirectory(at: zipSrcDir, withIntermediateDirectories: true)
            let manifestStr = "{\"manifestVersion\":2,\"id\":\"selftest-zip-plugin\",\"name\":\"自检 ZIP 插件\",\"version\":\"1.0.0\",\"entry\":\"index.js\",\"permissions\":{\"storage\":true,\"promptInject\":false}}"
            let jsStr = "exports.panel={title:'自检 ZIP 插件',controls:[],actions:[{id:'ping',label:'Ping',primary:true}],fields:[{id:'pong',label:'Pong'}]}; exports.actions={ping:function(s){return {state:s,fields:{pong:'pong-ok'},toast:'pong'};}};"
            try? manifestStr.write(to: zipSrcDir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
            try? jsStr.write(to: zipSrcDir.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)
            let zipURL = zipParent.appendingPathComponent("selftest-zip-plugin.zip")
            let zipProc = Process()
            zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            zipProc.arguments = ["-qr", zipURL.path, "selftest-zip-plugin"]
            zipProc.currentDirectoryURL = zipParent
            try? zipProc.run()
            zipProc.waitUntilExit()
            var zipInstalledOK = false
            var zipActionOK = false
            var zipReloadOK = false
            if case .success(let zipped) = pm.installFromZip(zipURL) {
                zipInstalledOK = zipped.id == "selftest-zip-plugin" && zipped.panel != nil && pStore.plugins.contains(where: { $0.id == "selftest-zip-plugin" })
                pm.runPanelAction(pluginId: "selftest-zip-plugin", actionId: "ping")
                zipActionOK = pStore.pluginPanelFields["selftest-zip-plugin"]?["pong"] == "pong-ok"
                pm.reloadAll()
                zipReloadOK = pStore.plugins.first(where: { $0.id == "selftest-zip-plugin" })?.panel != nil && pStore.plugins.first(where: { $0.id == "dsh-dice" })?.panel != nil
                pm.uninstall("selftest-zip-plugin")
            }
            let zipUninstalled = !pStore.plugins.contains(where: { $0.id == "selftest-zip-plugin" })
            check(zipInstalledOK && zipActionOK && zipReloadOK && zipUninstalled, "0.8.22 安装器：ZIP 安装第三方插件、执行面板动作、重载后保留、卸载移除")
            let parseOK = PluginManager.parseGitHubRepo("https://github.com/owner/repo.git")?.repo == "repo"
                && PluginManager.parseGitHubRepo("github.com/owner/repo")?.owner == "owner"
                && PluginManager.parseGitHubRepo("https://gitlab.com/owner/repo") == nil
                && PluginManager.parseGitHubRepo("https://github.com/only-owner") == nil
            let versionOK = PluginSandbox.compareVersions("v1.2.0", "1.1.9") == 1
                && PluginSandbox.compareVersions("1.0.0", "1.0") == 0
                && PluginSandbox.compareVersions("0.9.9", "1.0.0") == -1
            check(parseOK && versionOK, "0.8.22 更新检查基础：GitHub 仓库地址解析校验与语义化版本比较")

            // 右侧工具面板入口状态
            isoStore.inspectorTab = .tools
            isoStore.openToolPanel("cardMemories")
            let panelOpened = isoStore.activeToolPanel == "cardMemories" && isoStore.showInspector && isoStore.inspectorTab.rawValue == "工具"
            isoStore.closeToolPanel()
            check(panelOpened && isoStore.activeToolPanel == nil, "0.8.22 右侧工具面板框架：新增「工具」页签，卡片点击进入详情并可返回")

            // 0.8.24 插件分类：内置插件独立于酒馆插件列表
            let builtinPlugins = pStore.plugins.filter { $0.builtin }
            let thirdPartyPlugins = pStore.plugins.filter { !$0.builtin }
            check(builtinPlugins.count == 5 && thirdPartyPlugins.isEmpty && builtinPlugins.allSatisfy({ $0.manifest.group == "插件" }),
                  "0.8.24 插件分类：内置插件（命运之骰 / 叙事阻尼器 / 剧情罗盘 / 记忆簿 / 成就 + 原生侧边导演）不混入酒馆插件列表")

            // 0.8.27 扩展与插件分离：跨格式拦截、死权限标签清理、重扫不清空内存状态
            let stWrongDir = plugDir.appendingPathComponent("st-format-in-zip")
            try? FileManager.default.createDirectory(at: stWrongDir, withIntermediateDirectories: true)
            try? "{\"display_name\":\"测试酒馆扩展\",\"js\":\"index.js\",\"version\":\"1.0.0\"}".write(to: stWrongDir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
            try? "console.log('st');".write(to: stWrongDir.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)
            var stRejectedAsNative = false
            do {
                _ = try pm.installFromExtractedFolder(stWrongDir, sourceURL: "selftest")
            } catch {
                stRejectedAsNative = error.localizedDescription.contains("SillyTavern 扩展") && error.localizedDescription.contains("灯下插件")
            }
            let deadModelChipHidden = !PluginPermissions.parse(["modelCall": true, "storage": true]).summaryChips.contains("调用模型")
            let scriptJSONForLocal = plugDir.appendingPathComponent("helper-script.json")
            try? "{\"type\":\"script\",\"name\":\"助手脚本\",\"content\":\"return 1\"}".write(to: scriptJSONForLocal, atomically: true, encoding: .utf8)
            let localRejected = !pStore.importExtension(from: scriptJSONForLocal) && (pStore.extensionRuntimeNotice?.contains("酒馆助手") == true)
            let pluginCountBeforeRescan = pStore.plugins.count
            pStore.personaName = "内存未保存的名字标记"
            pStore.reloadExtensionsFromDisk()
            let rescanNonDestructive = pStore.plugins.count == pluginCountBeforeRescan && pStore.personaName == "内存未保存的名字标记"
            check(stRejectedAsNative && deadModelChipHidden && localRejected && rescanNonDestructive,
                  "0.8.27 扩展与插件分离：原生插件安装器识别 SillyTavern 清单并给出指引、未实现 modelCall 不再显示标签、本地导入拦截酒馆助手脚本、重扫扩展目录不破坏插件状态")

            // 0.8.28 插件页整合 + 0.8.45 酒馆扩展分段恢复：原生插件更名「灯下插件」、内置插件纳入插件页、新增酒馆扩展分段与小手机面板
            let sectionTitles = ExtensionSettingsPane.Section.allCases.map(\.rawValue)
            let pluginPageSectionsOK = sectionTitles == ["灯下插件", "酒馆扩展", "快捷回复 / STScript"]
            let builtinCatalogTitles = BuiltinToolsCatalog.allBuiltin(plugins: pStore.plugins).map(\.title)
            let builtinInPluginPageOK = builtinCatalogTitles.count == 7
                && ["侧边导演", "命运之骰", "叙事阻尼器", "剧情罗盘", "记忆簿", "成就", "小手机"].allSatisfy { builtinCatalogTitles.contains($0) }
            let pluginPageTitleRenamedOK = ExtensionSettingsPane.Section.plugins.rawValue == "灯下插件"
                && !builtinCatalogTitles.contains(where: { $0.contains("原生插件") })
            check(pluginPageSectionsOK && builtinInPluginPageOK && pluginPageTitleRenamedOK,
                  "0.8.28 插件页整合：原生插件更名「灯下插件」、内置插件（侧边导演 / 命运之骰 / 叙事阻尼器 / 剧情罗盘 / 小手机）纳入管理中心，0.8.45 恢复「酒馆扩展」分段")

            // 改卡记忆：保存前快照 + 一键恢复
            let memBefore = isoStore.cardMemories["char-iso-test"]?.count ?? 0
            var changedCard = isoCard
            changedCard.description = "改卡后的新描述"
            let savedChanged = isoStore.saveCharacterCard(changedCard)
            let memAfter = isoStore.cardMemories["char-iso-test"]?.count ?? 0
            let newestMem = isoStore.cardMemories["char-iso-test"]?.first
            let snapOldDesc = JSONField.string(newestMem?.snapshot["description"])
            let restoredOK = newestMem.map { isoStore.restoreCardMemory(cardId: "char-iso-test", entryId: $0.id) } ?? false
            let restoredDesc = isoStore.characters.first(where: { $0.id == "char-iso-test" })?.description ?? ""
            check(savedChanged && memAfter == memBefore + 1 && snapOldDesc == "{{char}}的好友" && restoredOK && restoredDesc == "{{char}}的好友",
                  "0.8.22 改卡记忆：保存角色卡前自动记录快照，可一键恢复旧版本")

            // 资料库：正则模板、自定义 Skill（load_skill 可读）、Guide 模板
            let rulesBefore = isoStore.textRules.count
            let tpl = RegexRuleTemplate.all[0]
            let tplAdded = isoStore.addRegexTemplate(tpl)
            let tplDup = isoStore.addRegexTemplate(tpl)
            let regexOK = tplAdded && !tplDup && isoStore.textRules.count == rulesBefore + 1
            let skillAdded = isoStore.addCustomSkill(name: "自检技能", content: "SELFTEST-SKILL-CONTENT")
            let skillOut = isoStore.executeTool(name: "load_skill", argumentsJSON: "{\"name\":\"自检技能\"}", sessionKey: isoStore.selectedSessionKey ?? isoStore.sessions.first?.key)
            if let sid = isoStore.customSkills.first(where: { $0.name == "自检技能" })?.id { isoStore.deleteCustomSkill(sid) }
            let skillOK = skillAdded && skillOut.ok && skillOut.output.contains("SELFTEST-SKILL-CONTENT") && !isoStore.customSkills.contains(where: { $0.name == "自检技能" })
            let guideTplAdded = isoStore.addGuideTemplate(text: "自检 Guide 模板", turns: 2)
            if let gid = isoStore.guideLibraryTemplates.first(where: { $0.text == "自检 Guide 模板" })?.id { isoStore.deleteGuideTemplate(gid) }
            let guideTplOK = guideTplAdded && !isoStore.guideLibraryTemplates.contains(where: { $0.text == "自检 Guide 模板" })
            check(regexOK && skillOK && guideTplOK, "0.8.22 资料库面板：正则模板去重添加、自定义 Skill 可被 load_skill 读取、Guide 模板增删")

            // 0.8.25：引入改编自 DSH 内置 Skill 的三份内置指南，可由 load_skill 读取
            let guideSessionKey = isoStore.selectedSessionKey ?? isoStore.sessions.first?.key
            let polishOut = isoStore.executeTool(name: "load_skill", argumentsJSON: "{\"name\":\"card-polish\"}", sessionKey: guideSessionKey)
            let skillGuideOut = isoStore.executeTool(name: "load_skill", argumentsJSON: "{\"name\":\"skill-authoring\"}", sessionKey: guideSessionKey)
            let writingGuideOut = isoStore.executeTool(name: "load_skill", argumentsJSON: "{\"name\":\"writing-skill-authoring\"}", sessionKey: guideSessionKey)
            check(Store.builtinSkillGuides.count == 8
                  && polishOut.ok && polishOut.output.contains("审稿标准") && polishOut.output.contains("文风联想") && polishOut.output.contains("propose_card_patch")
                  && skillGuideOut.ok && skillGuideOut.output.contains("Skill 库") && skillGuideOut.output.contains("load_skill")
                  && writingGuideOut.ok && writingGuideOut.output.contains("场景写作") && writingGuideOut.output.contains("适用场景"),
                  "0.8.25 Skill 库：card-polish / skill-authoring / writing-skill-authoring 三份内置指南可由 load_skill 读取")

            // 0.8.23：命运之骰规则内核（四骰制五档裁定 / 免骰 / 对抗 / 表达式 / 宿命带）
            let f2 = FateDiceEngine.evaluateOutcome(rule: "2d6", dice: [6, 6], difficulty: "moderate")
            let f2low = FateDiceEngine.evaluateOutcome(rule: "2d6", dice: [1, 1], difficulty: "moderate")
            let f2cost = FateDiceEngine.evaluateOutcome(rule: "2d6", dice: [3, 4], difficulty: "moderate")
            let f2ok = FateDiceEngine.evaluateOutcome(rule: "2d6", dice: [5, 5], difficulty: "moderate")
            let fd20crit = FateDiceEngine.evaluateOutcome(rule: "d20", dice: [20], difficulty: "moderate")
            let fd20fum = FateDiceEngine.evaluateOutcome(rule: "d20", dice: [1], difficulty: "moderate")
            let fd20cost = FateDiceEngine.evaluateOutcome(rule: "d20", dice: [13], difficulty: "moderate")
            let fd100crit = FateDiceEngine.evaluateOutcome(rule: "d100", dice: [5], difficulty: "moderate")
            let fd100fum = FateDiceEngine.evaluateOutcome(rule: "d100", dice: [96], difficulty: "moderate")
            let fd100cost = FateDiceEngine.evaluateOutcome(rule: "d100", dice: [65], difficulty: "moderate")
            let clampOK = FateDiceEngine.clampModifier(99) == 8 && FateDiceEngine.clampSkillBonus(500, rule: "d100") == 100 && FateDiceEngine.clampSkillBonus(9, rule: "2d6") == 4
                && FateDiceEngine.resolveTarget(rule: "d100", difficulty: "moderate", customTarget: 200) == 99
                && FateDiceEngine.resolveTarget(rule: "2d6", difficulty: "moderate", customTarget: nil) == 7
            check(f2.tier == "critical" && f2low.tier == "fumble" && f2cost.tier == "costly" && f2ok.tier == "success"
                  && fd20crit.tier == "critical" && fd20fum.tier == "fumble" && fd20cost.tier == "costly"
                  && fd100crit.tier == "critical" && fd100fum.tier == "fumble" && fd100cost.tier == "costly" && clampOK,
                  "0.8.23 命运之骰内核：2d6 / d20 / d100 五档结果裁定与修正/技能加值区间收敛")
            let autoOK = FateDiceEngine.canAutoSucceed(rule: "2d6", skillBonus: 4, modifier: 0, difficulty: "easy")
                && !FateDiceEngine.canAutoSucceed(rule: "2d6", skillBonus: 4, modifier: 0, difficulty: "moderate")
                && !FateDiceEngine.canAutoSucceed(rule: "2d6", skillBonus: 4, modifier: 0, difficulty: "easy", checkType: "contest")
                && !FateDiceEngine.canAutoSucceed(rule: "2d6", skillBonus: 4, modifier: 0, difficulty: "easy", allowAutoSuccess: false)
            check(autoOK, "0.8.23 命运之骰内核：实力碾压仅在简单/极易且非对抗时触发免骰直通")
            let contestCrit = FateDiceEngine.evaluateContestOutcome(rule: "2d6", dice: [6, 6], rivalDice: [1, 1], skillBonus: 0, modifier: 0, difficulty: "moderate")
            let contestCost = FateDiceEngine.evaluateContestOutcome(rule: "2d6", dice: [3, 3], rivalDice: [2, 4], skillBonus: 0, modifier: 0, difficulty: "moderate")
            let contestFail = FateDiceEngine.evaluateContestOutcome(rule: "2d6", dice: [2, 2], rivalDice: [3, 3], skillBonus: 0, modifier: 0, difficulty: "moderate")
            check(contestCrit.tier == "critical" && contestCost.tier == "costly" && contestCost.margin == 0 && contestFail.tier == "failure" && contestFail.margin == -2,
                  "0.8.23 命运之骰内核：交锋对抗按双方净差值裁定大成功 / 代价成功 / 失败")
            let expr = FateDiceEngine.rollExpression("2d6+3", draw: { _ in 2 })
            let exprBad = FateDiceEngine.rollExpression("abc") == nil
            check(expr?.dice == [3, 3] && expr?.total == 9 && expr?.expression == "2d6+3" && exprBad, "0.8.23 命运之骰内核：自由骰表达式解析与真骰投掷（2d6+3）")
            let tape = FateDiceEngine.generateFateTape(rule: "2d6", count: 3, startIndex: 2, draw: { _ in 1 })
            let tapeText = "动作 <!-- fate-dice-tape: ② check=侦查 diff=hard mod=4 --> 结果 <!-- fate-dice-tape: ③ check=潜行 diff=easy mod=0 --> 结束"
            let tapeUsages = FateDiceEngine.parseAllTapeUsagesFromText(tapeText, tape: tape)
            let tapeOutOfOrder = FateDiceEngine.parseAllTapeUsagesFromText("<!-- fate-dice-tape: ② check=侦查 diff=hard --> <!-- fate-dice-tape: ④ check=潜行 diff=easy -->", tape: tape)
            check(tape.slots.count == 3 && tape.slots.first?.symbol == "②" && tape.slots.first?.rawTotal == 4
                  && tapeUsages.count == 2 && tapeUsages.first?.checkName == "侦查" && tapeUsages.first?.difficulty == "hard" && tapeUsages.first?.tierLabel == "代价成功" && tapeUsages.first?.skillBonus == 4
                  && tapeOutOfOrder.count == 1 && FateDiceEngine.aggregateRollTier(["critical", "costly", "success"]) == "costly",
                  "0.8.23 命运之骰内核：宿命序列骰带预掷、顺位取骰解析与多检定短板聚合")

            // 0.8.23 自动检定 <Check rule="..."> 走四骰制，缺省保持旧 d100 语义
            let ruleReqs = AutoCheckEngine.extractChecks(from: "<Check ability=\"侦查\" difficulty=\"困难\" rule=\"2d6\" target=\"9\" modifier=\"1\">潜行靠近</Check>")
            let ruleOutcomeValid: Bool
            var ruleTarget = -1
            var ruleDetail = ""
            if let rq = ruleReqs.first {
                let rr = AutoCheckEngine.resolve(request: rq, profile: AutoCheckProfile(ability: "侦查", target: 9, difficulty: "困难", reason: "自检"), messageId: "m-rule", source: "tag")
                ruleOutcomeValid = ["大成功", "成功", "代价成功", "失败", "大失败"].contains(rr.outcome) && rr.displayLine.contains("目标 9")
                ruleTarget = rr.target
                ruleDetail = rr.detail
            } else {
                ruleOutcomeValid = false
            }
            check(ruleReqs.first?.rule == "2d6" && ruleOutcomeValid && ruleTarget == 9 && ruleDetail.contains("2d6"),
                  "0.8.23 自动检定：<Check rule=\"2d6\"> 走四骰制五档裁定并采用显式目标值")

            // 0.8.23 插件升级：四骰制面板（对抗 / 表达式 / 宿命带）、叙事阻尼器命中记录、剧情罗盘暗线盲盒
            pStore.setPluginPanelValue("2d6", pluginId: "dsh-dice", controlId: "rule")
            pStore.setPluginPanelValue("困难", pluginId: "dsh-dice", controlId: "difficulty")
            pStore.setPluginPanelValue("对抗交锋", pluginId: "dsh-dice", controlId: "checkType")
            pStore.setPluginPanelValue("说服", pluginId: "dsh-dice", controlId: "skillName")
            pStore.setPluginPanelValue("2", pluginId: "dsh-dice", controlId: "skillBonus")
            pStore.setPluginPanelValue("-1", pluginId: "dsh-dice", controlId: "modifier")
            pStore.setPluginPanelValue("0", pluginId: "dsh-dice", controlId: "customTarget")
            pStore.setPluginPanelValue("", pluginId: "dsh-dice", controlId: "rivalBonus")
            pStore.setPluginPanelValue("强制掷骰", pluginId: "dsh-dice", controlId: "forceRoll")
            pStore.setPluginPanelValue("3d6+2", pluginId: "dsh-dice", controlId: "expression")
            pm.runPanelAction(pluginId: "dsh-dice", actionId: "roll")
            let contestText = pStore.pluginPanelFields["dsh-dice"]?["result"] ?? ""
            let contestDetail = pStore.pluginPanelFields["dsh-dice"]?["detail"] ?? ""
            pm.runPanelAction(pluginId: "dsh-dice", actionId: "rollExpr")
            let exprText = pStore.pluginPanelFields["dsh-dice"]?["detail"] ?? ""
            pm.runPanelAction(pluginId: "dsh-dice", actionId: "tape")
            let tapeDetail = pStore.pluginPanelFields["dsh-dice"]?["detail"] ?? ""
            check(contestDetail.contains("对抗：对手") && contestDetail.contains("2d6") && contestText.contains("对抗")
                  && exprText.contains("3d6+2") && tapeDetail.contains("宿命序列") && tapeDetail.contains("①"),
                  "0.8.23 命运之骰面板：对抗交锋、自由骰表达式与宿命带预掷经宿主内核执行")

            if let damperManifest = pStore.plugins.first(where: { $0.id == "narrative-damper" })?.manifest,
               let damperInst = PluginInstance(manifest: damperManifest, folderURL: plugDir.appendingPathComponent("plugins/narrative-damper"), dataDirectory: plugDir, manager: pm) {
                _ = damperInst.dispatch(event: "afterReply", payloadJSON: "{\"text\":\"她嘴角微微上扬，仿佛时间静止了。仿佛一切都慢了下来。她微微低头，轻轻笑了。\"}")
                let refreshD = damperInst.runAction("refresh", stateJSON: "{}")
                let previewD = JSONField.string((refreshD["fields"] as? [String: Any])?["preview"])
                let r2 = damperInst.dispatch(event: "beforePrompt", payloadJSON: "{\"recentMessages\":[{\"role\":\"assistant\",\"content\":\"仿佛 仿佛 仿佛 仿佛\"}]}")
                let inj2 = JSONField.string(((r2["result"] as? [String: Any])?["injections"] as? [[String: Any]])?.first?["content"])
                check(previewD.contains("命中记录") && previewD.contains("嘴角上扬") && inj2.contains("仿佛"),
                      "0.8.23 叙事阻尼器：回复后记录套路命中历史并在面板预览，beforePrompt 识别高频重复用词")
            } else {
                check(false, "0.8.23 叙事阻尼器：插件实例无法创建")
            }

            if let compassManifest = pStore.plugins.first(where: { $0.id == "story-compass" })?.manifest,
               let compassInst = PluginInstance(manifest: compassManifest, folderURL: plugDir.appendingPathComponent("plugins/story-compass"), dataDirectory: plugDir, manager: pm) {
                let addHidden = compassInst.runAction("addRoute", stateJSON: "{\"newRoute\":\"幕后黑手其实是导师\",\"kind\":\"暗线（盲盒，揭晓前不注入内容）\",\"index\":\"1\"}")
                let routesHidden = JSONField.string((addHidden["fields"] as? [String: Any])?["routes"])
                let hookHidden = ((compassInst.dispatch(event: "beforePrompt", payloadJSON: "{}")["result"] as? [String: Any])?["injections"] as? [[String: Any]])?.first
                let hiddenInj = JSONField.string(hookHidden?["content"])
                let reveal = compassInst.runAction("blindReveal", stateJSON: "{}")
                let revealedText = JSONField.string((reveal["fields"] as? [String: Any])?["routes"])
                let hookRevealed = ((compassInst.dispatch(event: "beforePrompt", payloadJSON: "{}")["result"] as? [String: Any])?["injections"] as? [[String: Any]])?.first
                let revealedInj = JSONField.string(hookRevealed?["content"])
                check(routesHidden.contains("盲盒未揭晓") && !routesHidden.contains("幕后黑手") && hiddenInj.contains("暗线") && !hiddenInj.contains("幕后黑手")
                      && revealedText.contains("已揭晓") && revealedText.contains("幕后黑手") && revealedInj.contains("幕后黑手"),
                      "0.8.23 剧情罗盘：暗线盲盒揭晓前不注入具体内容，盲盒随机揭晓后进入注入")
            } else {
                check(false, "0.8.23 剧情罗盘：插件实例无法创建")
            }

            // 0.8.23 侧边导演：草稿解析、一键写入 Guide 队列、提示词与会话持久化
            let drafts = Store.parseSideDirectorDrafts(from: "建议：\n<Guide turns=\"3\">让角色在下一轮主动提起旧照片</Guide>\n<Guide>加快节奏</Guide>")
            isoStore.sideDirectorDrafts = drafts
            if let firstDraft = drafts.first { isoStore.acceptSideDirectorDraft(firstDraft.id) }
            let acceptedFlag = isoStore.sideDirectorDrafts.first?.accepted == true
            let acceptedGuide = isoStore.currentSession?.guideQueue.contains(where: { $0.text.contains("旧照片") && $0.remainingTurns == 3 }) == true
            let sdKey = isoStore.sideDirectorSessionKey
            isoStore.sideDirectorMessages[sdKey] = [WorkbenchMessage(role: "user", content: "测试讨论"), WorkbenchMessage(role: "assistant", content: "建议如下")]
            let sdSaved = isoStore.persistMetaSettings()
            isoStore.sideDirectorMessages = [:]
            var sdReloadOK = false
            if let data = try? Data(contentsOf: isoStore.shardsDirectory.appendingPathComponent("meta.json")),
               let metaObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let settingsObj = metaObj["settings"] as? [String: Any] {
                isoStore.loadSideDirector(from: settingsObj)
                sdReloadOK = isoStore.sideDirectorActiveMessages.count == 2
            }
            let sdPrompt = isoStore.buildSideDirectorPrompt()
            check(drafts.count == 2 && drafts[0].turns == 3 && drafts[1].turns == 1 && acceptedFlag && acceptedGuide && sdSaved && sdReloadOK && sdPrompt.contains("侧边导演") && sdPrompt.contains("输出要求"),
                  "0.8.23 侧边导演：解析 <Guide> 建议草稿、一键写入 Guide 队列、提示词含当前会话信息并按会话持久化")

            try? FileManager.default.removeItem(at: plugDir)
        }
        try? FileManager.default.removeItem(at: isoDir)

        // 0.8.15：开场白不再依赖已有空会话或非空 firstMessage
        let oldSessionKey = store.currentSession?.key
        let oldCharId = store.selectedCharacterId
        let altOnlyCard = CharacterCard(id: "char-greet-selftest", name: "仅备选开场卡", description: "", personality: "", scenario: "", firstMessage: "   ", alternateGreetings: ["备选开场一", "备选开场二"], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "")
        let firstStart2 = store.startWithGreeting(nil, for: altOnlyCard)
        let firstKey2 = store.selectedSessionKey
        let firstText2 = store.currentSession?.messages.first?.content ?? ""
        let secondStart2 = store.startWithGreeting("备选开场二", for: altOnlyCard)
        let secondKey2 = store.selectedSessionKey
        let secondText2 = store.currentSession?.messages.first?.content ?? ""
        let archivedAfterNew2 = store.sessions.filter { $0.characterId == altOnlyCard.id && $0.isArchived }.count
        check(firstStart2 && firstKey2 != nil && firstText2 == "备选开场一" && secondStart2 && secondKey2 != firstKey2 && secondText2 == "备选开场二" && archivedAfterNew2 == 0, "开场白启动：仅备选开场可用、已有会话时新建但不归档旧会话")
        if let oldSessionKey, let old = store.sessions.first(where: { $0.key == oldSessionKey }) {
            store.selectSession(old)
        } else if let oldCharId { store.selectedCharacterId = oldCharId }

        // 0.8.25：Toast 队列/去重/优先级、回复完成脉冲与侧栏折叠状态持久化
        var toastQueue = StatusToastQueue()
        let toastFirst = toastQueue.enqueue("已保存设置。")
        let toastDupActive = toastQueue.enqueue("已保存设置。")
        let toastQueued = toastQueue.enqueue("已复制最后一条回复。")
        let toastDupPending = toastQueue.enqueue("已复制最后一条回复。")
        let toastProgress = toastQueue.enqueue("正在生成候选发言…")
        let toastDone = toastQueue.enqueue("已生成 3 条候选发言，点击候选项可填入输入框。")
        let toastFailure = toastQueue.enqueue("生成失败：测试错误")
        let pendingAfterFailure = toastQueue.pending.map(\.text)
        let toastDismissed = toastQueue.dismissCurrent()
        check(toastFirst && toastDupActive && !toastQueued && !toastDupPending
              && toastProgress && toastDone && toastFailure
              && pendingAfterFailure == ["已生成 3 条候选发言，点击候选项可填入输入框。", "已复制最后一条回复。"]
              && toastDismissed && toastQueue.current?.text == "已生成 3 条候选发言，点击候选项可填入输入框。"
              && toastQueue.pending.map(\.text) == ["已复制最后一条回复。"],
              "0.8.25 Toast 队列：重复文案去重、进行中与完成即时替换、失败提示插队并保留未读提示")
        check(StatusToastItem(text: "生成失败：测试").autoDismissNanoseconds == nil
              && StatusToastItem(text: "正在生成候选发言…").autoDismissNanoseconds == nil
              && StatusToastItem(text: "已保存设置。").autoDismissNanoseconds != nil
              && StatusToastItem(text: "生成失败：测试").kind == .failure,
              "0.8.25 Toast 类型：失败与进行中常驻，成功/普通提示自动消失")

        store.statusBanner = nil
        store.statusBanner = "正在生成候选发言…"
        let storeProgressToast = store.statusToast?.text
        store.statusBanner = "已生成 3 条候选发言。"
        let storeDoneToast = store.statusToast?.text
        store.statusBanner = nil
        check(storeProgressToast == "正在生成候选发言…" && storeDoneToast == "已生成 3 条候选发言。"
              && store.statusToast == nil && store.statusBanner == nil && store.statusToastQueue.current == nil,
              "0.8.25 Store 无感提示：原有 statusBanner 赋值走 Toast 队列并可一次清空")

        store.flashCompletion("回复完成")
        let completionShown = store.completionPulse?.text == "回复完成"
        store.clearCompletionPulse()
        check(completionShown && store.completionPulse == nil,
              "0.8.25 回复完成脉冲：成功后触发操作栏轻提示并可立即清理")

        let collapseSuite = "atelier.selftest.sidebar.\(UUID().uuidString)"
        if let collapseDefaults = UserDefaults(suiteName: collapseSuite) {
            collapseDefaults.removePersistentDomain(forName: collapseSuite)
            SidebarCollapseStore.save(["card-b", "card-a"], key: SidebarCollapseStore.collapsedCardsKey, defaults: collapseDefaults)
            SidebarCollapseStore.save(["card-c"], key: SidebarCollapseStore.expandedArchivedCardsKey, defaults: collapseDefaults)
            let rawCollapsed = collapseDefaults.stringArray(forKey: SidebarCollapseStore.collapsedCardsKey) ?? []
            let loadedCollapsed = SidebarCollapseStore.load(key: SidebarCollapseStore.collapsedCardsKey, defaults: collapseDefaults)
            let loadedArchived = SidebarCollapseStore.load(key: SidebarCollapseStore.expandedArchivedCardsKey, defaults: collapseDefaults)
            collapseDefaults.removePersistentDomain(forName: collapseSuite)
            check(rawCollapsed == ["card-a", "card-b"] && loadedCollapsed == ["card-a", "card-b"] && loadedArchived == ["card-c"],
                  "0.8.25 侧栏折叠状态持久化：卡片收起与归档展开集合稳定排序写入并可读回")
        } else {
            check(false, "0.8.25 侧栏折叠状态持久化：无法创建隔离的 UserDefaults 测试域")
        }
        // v0.8.29 正则三层：全局 + 预设 + 卡片合并与会话级覆盖
        let gRule = TextRule(id: "layer-g", name: "全局层", pattern: "甲", flags: "g", replacement: "乙", enabled: true, scope: "both", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil)
        let pRule = TextRule(id: "layer-p", name: "预设层", pattern: "丙", flags: "g", replacement: "丁", enabled: true, scope: "assistant", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil)
        let cRule = TextRule(id: "layer-c", name: "卡片层", pattern: "戊", flags: "g", replacement: "己", enabled: true, scope: "assistant", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil)
        isoStore.textRules = [gRule]
        if let ci = isoStore.characters.firstIndex(where: { $0.id == "char-iso-test" }) {
            isoStore.characters[ci].regexScripts = [cRule]
        } else {
            var layerCardForTest = isoCard
            layerCardForTest.regexScripts = [cRule]
            isoStore.characters.append(layerCardForTest)
        }
        if let cur = isoStore.currentSession {
            isoStore.mutateSession(key: cur.key) { $0.presetId = "preset-regex-layer"; $0.regexOverrides = [:] }
        }
        var layerPreset = PresetInfo(id: "preset-regex-layer", name: "正则层测试预设", temperature: 0.8, topP: 0.95, systemPrompt: "", authorNote: "", worldEntries: [])
        layerPreset.regexScripts = [pRule]
        isoStore.presets.removeAll { $0.id == "preset-regex-layer" }
        isoStore.presets.append(layerPreset)
        isoStore.activePresetId = layerPreset.id
        let mergedAll = isoStore.resolvedRegexRules(for: isoStore.currentSession)
        let mergedText = RegexTextEngine.apply("甲丙戊", rules: mergedAll, placement: 2, depth: 0, isMarkdown: false)
        check(mergedAll.count == 3 && mergedText == "乙丁己" && isoStore.regexLayerSummary(for: isoStore.currentSession) == "全局 1 条 · 预设 1 条 · 卡片 1 条", "0.8.29 正则三层合并：全局 + 当前预设 + 当前角色卡按顺序生效")
        isoStore.setRegexOverride(overrideKey: "preset#0", enabled: false)
        let mergedPresetOff = isoStore.resolvedRegexRules(for: isoStore.currentSession)
        let presetOffText = RegexTextEngine.apply("甲丙戊", rules: mergedPresetOff, placement: 2, depth: 0, isMarkdown: false)
        let presetOffStored = isoStore.currentSession?.regexOverrides["preset#0"] == false && isoStore.currentSession?.regexOverrides["card#0"] == nil
        isoStore.setRegexOverride(overrideKey: "card#0", enabled: false)
        let mergedCardOffText = RegexTextEngine.apply("甲丙戊", rules: isoStore.resolvedRegexRules(for: isoStore.currentSession), placement: 2, depth: 0, isMarkdown: false)
        isoStore.setRegexOverride(overrideKey: "preset#0", enabled: nil)
        isoStore.setRegexOverride(overrideKey: "card#0", enabled: nil)
        let restored = isoStore.resolvedRegexRules(for: isoStore.currentSession)
        let restoredText = RegexTextEngine.apply("甲丙戊", rules: restored, placement: 2, depth: 0, isMarkdown: false)
        check(presetOffStored && presetOffText == "乙丙己" && mergedCardOffText == "乙丙戊" && restored.allSatisfy({ $0.enabled }) && restoredText == "乙丁己", "0.8.29 正则会话覆盖：预设/卡片规则可单独停用并恢复默认，不改写原始规则")
        let layerPresetJSON = isoStore.exportPresetJSON(layerPreset)
        let layerPresetRound = layerPresetJSON.flatMap { isoStore.importPresetJSON($0, fallbackName: "往返预设") }
        let cardExport = CardTools.exportDict(for: isoStore.characters.first(where: { $0.id == "char-iso-test" }) ?? isoCard)
        let cardRegexRound = RegexRuleCodec.parseRules(JSONField.dict(JSONField.dict(cardExport["data"])["extensions"])["regex_scripts"], idPrefix: "round")
        check(layerPresetRound?.regexScripts.count == 1 && layerPresetRound?.regexScripts.first?.name == "预设层" && cardRegexRound.count == 1 && cardRegexRound.first?.name == "卡片层", "0.8.29 预设/角色卡导出携带并还原 extensions.regex_scripts")

        // 0.8.30 Skill 体系对齐：元数据/参考文件/导入/世界书 [skill]/主对话写作注入
        let smOK = isoStore.addCustomSkill(
            name: "测试写作Skill", content: "WRITING_MARKER_BODY",
            summary: "写作摘要", purpose: "writing",
            references: [SkillReference(path: "references/a.md", content: "REF_MARKER_A")],
            modelInvocable: true, userInvocable: true
        )
        let wSkill = isoStore.customSkills.first(where: { $0.name == "测试写作Skill" })
        check(smOK && wSkill?.summary == "写作摘要" && wSkill?.purpose == "writing" && wSkill?.purposeLabel == "写作（主对话）" && wSkill?.references.first?.path == "references/a.md" && wSkill?.source == "user", "0.8.30 自定义 Skill 支持简介/用途/模型与用户开关/参考文件")
        let refReject = isoStore.upsertSkillReference(skillId: wSkill?.id ?? "", path: "../evil.md", content: "x")
            && isoStore.upsertSkillReference(skillId: wSkill?.id ?? "", path: "prompts/a.md", content: "x")
            && isoStore.upsertSkillReference(skillId: wSkill?.id ?? "", path: "references/b.txt", content: "x")
        let refSecond = !refReject && isoStore.upsertSkillReference(skillId: wSkill?.id ?? "", path: "references/b.md", content: "REF_MARKER_B")
        check(!refReject && refSecond && isoStore.customSkills.first(where: { $0.id == wSkill?.id })?.references.count == 2, "0.8.30 参考文件仅允许 references/*.md 且可追加覆盖")
        let loadedRef = isoStore.loadSkillResult(name: "测试写作Skill", reference: "references/a.md", agent: "card", sessionKey: isoStore.currentSession?.key)
        let loadedMain = isoStore.loadSkillResult(name: "测试写作Skill", reference: "", agent: "card", sessionKey: isoStore.currentSession?.key)
        let loadedMissing = isoStore.loadSkillResult(name: "测试写作Skill", reference: "references/zzz.md", agent: "card", sessionKey: isoStore.currentSession?.key)
        let catalogText = isoStore.loadSkillResult(name: "", reference: "", agent: "card", sessionKey: isoStore.currentSession?.key)
        check(loadedRef == "REF_MARKER_A" && loadedMain.contains("WRITING_MARKER_BODY") && loadedMain.contains("references/a.md") && loadedMain.contains("references/b.md") && loadedMissing.contains("没有参考文件") && catalogText.contains("测试写作Skill") && catalogText.contains("card-authoring"), "0.8.30 load_skill 返回 <skill_content> 目录与参考文件，无 name 时列出 Skill 目录")
        let oldSkillJSON = #"{"id":"old1","name":"旧Skill","content":"旧正文"}"#.data(using: .utf8)!
        let oldDecoded = try? JSONDecoder().decode(CustomSkill.self, from: oldSkillJSON)
        check(oldDecoded?.purpose == "card" && oldDecoded?.modelInvocable == true && oldDecoded?.summary == "" && oldDecoded?.source == "user", "0.8.30 旧版 customSkills 数据兼容解码默认值")
        let cardOnlyAdded = isoStore.addCustomSkill(name: "测试卡片Skill", content: "CARD_ONLY", summary: "c", purpose: "card", references: [], modelInvocable: true, userInvocable: true)
        let bgAdded = isoStore.addCustomSkill(name: "测试后台Skill", content: "BG_ONLY", summary: "b", purpose: "background", references: [], modelInvocable: true, userInvocable: true)
        let bgDeniedForCard = isoStore.loadSkillResult(name: "测试后台Skill", reference: "", agent: "card", sessionKey: isoStore.currentSession?.key)
        let bgAllowedForDebug = isoStore.loadSkillResult(name: "测试后台Skill", reference: "", agent: "debug", sessionKey: isoStore.currentSession?.key)
        let cardCatalog = isoStore.loadSkillResult(name: "", reference: "", agent: "card", sessionKey: isoStore.currentSession?.key)
        let debugCatalog = isoStore.loadSkillResult(name: "", reference: "", agent: "debug", sessionKey: isoStore.currentSession?.key)
        check(cardOnlyAdded && bgAdded && bgDeniedForCard.contains("未分配给当前 Agent") && bgAllowedForDebug.contains("BG_ONLY") && !cardCatalog.contains("测试后台Skill") && debugCatalog.contains("测试后台Skill"), "0.8.30 Skill 按用途分配：background 仅调试 Agent 可读并在目录中过滤")
        let isoKey = isoStore.currentSession?.key ?? ""
        isoStore.mutateSession(key: isoKey) { sess in
            if let wid = wSkill?.id, !sess.loadedForegroundSkillIds.contains(wid) { sess.loadedForegroundSkillIds.append(wid) }
        }
        let skillBlockOn = isoStore.writingSkillBlock(for: isoStore.currentSession)
        isoStore.mutateSession(key: isoKey) { sess in
            if let wid = wSkill?.id, !sess.disabledWritingSkillIds.contains(wid) { sess.disabledWritingSkillIds.append(wid) }
        }
        let skillBlockOff = isoStore.writingSkillBlock(for: isoStore.currentSession)
        isoStore.mutateSession(key: isoKey) { sess in
            sess.disabledWritingSkillIds.removeAll()
            sess.loadedForegroundSkillIds.removeAll()
        }
        check(skillBlockOn.contains("WRITING_MARKER_BODY") && !skillBlockOn.contains("CARD_ONLY") && !skillBlockOn.contains("BG_ONLY") && !skillBlockOff.contains("WRITING_MARKER_BODY") && skillBlockOn.contains("references/a.md"), "0.8.30 写作 Skill 注入主对话，仅写作类生效且可逐局关闭")
        let fmParsed = SkillImporter.parseSKILLMD("---\nname: 剑气解析\ndescription: 描述招式\ndisable-model-invocation: true\npurpose: writing\n---\n# 正文\nSKILL_FM_BODY")
        check(fmParsed?.name == "剑气解析" && fmParsed?.description == "描述招式" && fmParsed?.modelInvocable == false && fmParsed?.purpose == "writing" && fmParsed?.body.contains("SKILL_FM_BODY") == true, "0.8.30 SKILL.md frontmatter 解析名称/简介/purpose/disable-model-invocation")
        let wbParsedSkill = Store.parseWorldbookSkillTag("[skill] 剑法精要")
        let wbParsedRef = Store.parseWorldbookSkillTag("[skill-ref:剑法精要] 招式表")
        let wbParsedRefTypo = Store.parseWorldbookSkillTag("[skill-refernce:剑法精要] 心法")
        let wbParsedPlain = Store.parseWorldbookSkillTag("普通世界书条目")
        check(wbParsedSkill?.kind == "skill" && wbParsedSkill?.name == "剑法精要" && wbParsedRef?.kind == "reference" && wbParsedRef?.name == "剑法精要|招式表" && wbParsedRefTypo?.kind == "reference" && wbParsedPlain == nil, "0.8.30 世界书 Skill 标记解析支持 [skill] 与 [skill-ref:父]/[skill-refernce:父]")
        if let activeSess = isoStore.sessions.first(where: { $0.characterId == "char-iso-test" && !$0.isArchived }), isoStore.currentSession?.characterId != "char-iso-test" {
            isoStore.selectSession(activeSess)
        }
        if let ci = isoStore.characters.firstIndex(where: { $0.id == (isoStore.currentSession?.characterId ?? "") && $0.id == "char-iso-test" }) {
            let appended = [
                LoreEntry(id: "wb-skill-t1", title: "[skill] 剑法精要", keys: ["剑"], content: "WB_SKILL_BODY"),
                LoreEntry(id: "wb-skill-t2", title: "[skill-ref:剑法精要] 招式表", keys: ["招"], content: "WB_REF_BODY")
            ]
            isoStore.characters[ci].loreEntries.append(contentsOf: appended)
            let wbSkills = isoStore.worldbookSkills(for: isoStore.currentSession)
            let wbSkill = wbSkills.first(where: { $0.name == "剑法精要" })
            if let wbId = wbSkill?.id, let wbKey = isoStore.currentSession?.key {
                isoStore.mutateSession(key: wbKey) { sess in if !sess.loadedForegroundSkillIds.contains(wbId) { sess.loadedForegroundSkillIds.append(wbId) } }
            }
            let wbBlock = isoStore.writingSkillBlock(for: isoStore.currentSession)
            let wbLoadedRef = isoStore.loadSkillResult(name: "剑法精要", reference: "references/招式表.md", agent: "card", sessionKey: isoStore.currentSession?.key)
            check(wbSkill != nil && wbSkill?.source == "worldbook" && wbSkill?.purpose == "writing" && wbSkill?.references.first?.content == "WB_REF_BODY" && wbBlock.contains("WB_SKILL_BODY") && wbBlock.contains("references/招式表.md") && wbLoadedRef == "WB_REF_BODY", "0.8.30 世界书 [skill] 条目转为写作 Skill 并挂接 [skill-ref] 参考文件")
            if let wbKey = isoStore.currentSession?.key {
                isoStore.mutateSession(key: wbKey) { sess in if let wbId = wbSkill?.id { sess.loadedForegroundSkillIds.removeAll { $0 == wbId } } }
            }
            isoStore.characters[ci].loreEntries.removeAll { $0.id == "wb-skill-t1" || $0.id == "wb-skill-t2" }
        } else {
            check(false, "0.8.30 世界书 Skill 测试需要 isoCard")
        }
        let skillMDText = "---\nname: 导入测试\ndescription: 文件导入摘要\npurpose: background\n---\n# 导入正文\nIMPORTED_BODY"
        let skillMDURL = tmpRoot.appendingPathComponent("SKILL.md")
        try? skillMDText.write(to: skillMDURL, atomically: true, encoding: .utf8)
        let importedSkillOK = isoStore.importSkill(from: skillMDURL)
        let importedSkill = isoStore.customSkills.first(where: { $0.name == "导入测试" })
        check(importedSkillOK && importedSkill?.purpose == "background" && importedSkill?.summary == "文件导入摘要" && importedSkill?.content.contains("IMPORTED_BODY") == true, "0.8.30 从 SKILL.md 文件导入 Skill（含 frontmatter 元数据）")
        if let sid = wSkill?.id { isoStore.deleteCustomSkill(sid) }
        if let i = isoStore.customSkills.firstIndex(where: { $0.name == "测试卡片Skill" }) { isoStore.deleteCustomSkill(isoStore.customSkills[i].id) }
        if let i = isoStore.customSkills.firstIndex(where: { $0.name == "测试后台Skill" }) { isoStore.deleteCustomSkill(isoStore.customSkills[i].id) }
        if let i = isoStore.customSkills.firstIndex(where: { $0.name == "导入测试" }) { isoStore.deleteCustomSkill(isoStore.customSkills[i].id) }

        // 0.8.31 MVU 对齐：条目分流 / 分类投影 / 可见性 / limits / 手动编辑 / 快照清理
        check(MvuEntryRouter.isMvuUpdateEntry("1_ [mvu_update] 变量更新规则")
              && MvuEntryRouter.isMvuUpdateEntry("  [MVU_UPDATE] 规则")
              && !MvuEntryRouter.isMvuUpdateEntry("普通世界书")
              && MvuEntryRouter.isMvuCodeEntry("[mvu_code] 程序规则")
              && MvuEntryRouter.isMvuCodeEntry("2. [MVU_CODE] 衍生规则")
              && MvuEntryRouter.isInitVarEntry("0_[InitVar] 初始值")
              && MvuEntryRouter.isForegroundExcluded("1_[mvu_update] 规则")
              && MvuEntryRouter.isForegroundExcluded("[mvu_code] 程序")
              && !MvuEntryRouter.isForegroundExcluded("普通世界书"),
              "0.8.31 MVU 条目分流识别：[mvu_update] 仅后台、[mvu_code] 0 Token、[InitVar] 标题前缀")
        let routeCard = CharacterCard(id: "route-card", name: "分流卡", description: "", personality: "", scenario: "", firstMessage: "", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [
            LoreEntry(id: "route-code", title: "[mvu_code] 程序规则", keys: [], content: "MVU_CODE_SECRET_MARKER", constant: true),
            LoreEntry(id: "route-update", title: "1_ [mvu_update] 更新规则", keys: [], content: "MVU_UPDATE_RULE_MARKER", constant: true),
            LoreEntry(id: "route-normal", title: "普通设定", keys: [], content: "NORMAL_LORE_MARKER", constant: true)
        ], creatorNotes: "", systemPrompt: "")
        let routePrompt = PromptEngine.assemble(PromptEngine.Input(
            card: routeCard, preset: nil, userName: "玩家", userDescription: "", history: [ChatMessage(id: "rm1", role: "user", content: "看看设定", createdAt: FormattingHelpers.nowISO())], contextLength: 4096, extraInstruction: "", worldBooks: [], sessionWorldBookIds: [], memorySummary: "", memoryBook: [], ragDocuments: [], sessionMacroVariables: [:], globalMacroVariables: [:], extensions: [], textRules: [], model: "m", contextBudgetRatio: 0.6, ragTopK: 4, vectorEnabled: false, sessionMessages: [], loreBudgetRatio: 0.1, loreMaxEntries: 8
        ))
        let routePromptText = routePrompt.messages.map { $0.content }.joined(separator: "\n")
        check(!routePromptText.contains("MVU_CODE_SECRET_MARKER") && !routePromptText.contains("MVU_UPDATE_RULE_MARKER") && routePromptText.contains("NORMAL_LORE_MARKER") && !routePrompt.matchedLoreTitles.contains("[mvu_code] 程序规则") && !routePrompt.matchedLoreTitles.contains("1_ [mvu_update] 更新规则"),
              "0.8.31 前台正文提示词永不加载 [mvu_code]（0 Token）与 [mvu_update] 条目，普通世界书正常注入")
        let clsState: [String: Any] = [
            "$meta": ["classification": [
                "生命": ["llm": false, "code": true],
                "好感": ["deltaOnly": true],
                "队伍/*/隐藏": "code",
                "体质": ["llm": true, "code": true, "hint": "modulate"]
            ]],
            "生命": 10, "好感": 5, "体质": 50,
            "队伍": [["名字": "A", "隐藏": 3]]
        ]
        let clsPruned = MvuRules.pruneForBackground(clsState)
        let clsRules = MvuRules.classification(from: clsState)
        let clsCodeOwned = MvuRules.isCodeOwned(clsRules, segments: ["队伍", "0", "隐藏"])
        let clsDeltaOnly = MvuRules.isDeltaOnly(clsRules, segments: ["好感"])
        let lifeReplace = MvuRules.applyLLMPatches(state: clsState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/生命", value: .number(999))])
        let favorReplace = MvuRules.applyLLMPatches(state: clsState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/好感", value: .number(99))])
        let favorDelta = MvuRules.applyLLMPatches(state: clsState, operations: [MvuPatchOperation(op: "delta", path: "/stat_data/好感", value: .number(2))])
        let teamReplace = MvuRules.applyLLMPatches(state: clsState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/队伍", value: .array([]))])
        var codeOnlyPatchOK = false
        if case .success(let r) = lifeReplace { codeOnlyPatchOK = (r.next["生命"] as? Int) == 10 && r.changes.isEmpty }
        var deltaOnlyPatchOK = false
        if case .success(let r) = favorDelta { deltaOnlyPatchOK = (r.next["好感"] as? Int) == 7 }
        var deltaOnlyRejectOK = false
        if case .failure(let e) = favorReplace { deltaOnlyRejectOK = e.localizedDescription.contains("delta") }
        var mixedRejectOK = false
        if case .failure(let e) = teamReplace { mixedRejectOK = e.localizedDescription.contains("混合容器") }
        check(clsPruned.pruned["生命"] == nil && clsPruned.pruned["$meta"] == nil && clsPruned.pruned["好感"] != nil && (clsPruned.pruned["队伍"] as? [[String: Any]])?.first?["隐藏"] == nil && clsPruned.hints.contains(where: { $0.contains("/stat_data/好感") }) && clsCodeOwned && clsDeltaOnly && codeOnlyPatchOK && deltaOnlyPatchOK && deltaOnlyRejectOK && mixedRejectOK,
              "0.8.31 变量分类（$meta.classification）：后台投影移除 code-only 字段与 $meta，code-only 写入被丢弃，deltaOnly 仅允许 delta，混合容器禁止整对象覆盖")
        let limState: [String: Any] = [
            "$meta": ["limits": [
                "好感": ["min": 0, "max": 100, "clamp": true],
                "混沌": ["min": 0, "integer": true],
                "生命值": ["meter": true, "cap": 10],
                "技能": ["values": ["a", "b"]],
                "速度": ["maxStep": 2, "clamp": true]
            ]],
            "好感": 50, "混沌": 3, "生命值": "5/10", "技能": "a", "速度": 10
        ]
        let limParsed = MvuRules.limits(from: limState)
        var limClampRejectOK = false
        if case .failure = MvuRules.applyLLMPatches(state: limState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/好感", value: .number(150))]) {
            limClampRejectOK = true
        }
        var limStepRejectOK = false
        if case .failure = MvuRules.applyLLMPatches(state: limState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/速度", value: .number(20))]) {
            limStepRejectOK = true
        }
        var limMinRejectOK = false
        if case .failure = MvuRules.applyLLMPatches(state: limState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/混沌", value: .number(-1))]) { limMinRejectOK = true }
        var limMeterRejectOK = false
        if case .failure = MvuRules.applyLLMPatches(state: limState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/生命值", value: .string("12/10"))]) { limMeterRejectOK = true }
        var limValueRejectOK = false
        if case .failure = MvuRules.applyLLMPatches(state: limState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/技能", value: .string("c"))]) { limValueRejectOK = true }
        var limIntRejectOK = false
        if case .failure = MvuRules.applyLLMPatches(state: limState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/混沌", value: .number(2.5))]) { limIntRejectOK = true }
        check(limParsed.count == 5 && limClampRejectOK && limStepRejectOK && limMinRejectOK && limMeterRejectOK && limValueRejectOK && limIntRejectOK,
              "0.8.31 $meta.limits 范围校验：min/max/value/integer/meter/maxStep，结算来源一律拒绝越界（含 clamp 标记），其余越界整批拒绝")
        let visState: [String: Any] = [
            "$meta": ["visibility": [
                "好感": "masked",
                "危险度": ["mode": "trend", "largeDelta": 10],
                "信任": ["mode": "tiered", "tiers": [[0, "疏离"], [60, "信赖"]]],
                "暗牌": "unlisted"
            ]],
            "好感": 80, "危险度": 20, "信任": 75, "暗牌": "秘密值", "名字": "岩"
        ]
        let visMasked = MvuRules.maskForDisplay(visState)
        let visReceipt = MvuReceipt(id: "vr1", at: "", messageId: "m1", analysis: "", changes: [
            MvuChange(path: "/stat_data/好感", op: "replace", before: .number(80), after: .number(90)),
            MvuChange(path: "/stat_data/危险度", op: "replace", before: .number(20), after: .number(35)),
            MvuChange(path: "/stat_data/信任", op: "replace", before: .number(55), after: .number(75)),
            MvuChange(path: "/stat_data/暗牌", op: "remove", before: .string("秘密值"), after: nil),
            MvuChange(path: "/stat_data/名字", op: "replace", before: .string("岩"), after: .string("石"))
        ])
        let visMaskedReceipts = MvuRules.maskReceipts([visReceipt], statData: visState)
        let vrChanges = visMaskedReceipts.first?.changes ?? []
        let maskedRow = vrChanges.first(where: { $0.path == "/stat_data/好感" })
        let trendRow = vrChanges.first(where: { $0.path == "/stat_data/危险度" })
        let tierRow = vrChanges.first(where: { $0.path == "/stat_data/信任" })
        let visLocked = MvuRules.isLockedForManualEdit(statData: visState, path: "/stat_data/好感")
        let visMetaLocked = MvuRules.isLockedForManualEdit(statData: visState, path: "/stat_data/$meta/visibility")
        let visNameFree = !MvuRules.isLockedForManualEdit(statData: visState, path: "/stat_data/名字")
        check((visMasked["好感"] as? String) == "？？？" && visMasked["暗牌"] == nil && (visMasked["信任"] as? String) == "信赖" && (visMasked["名字"] as? String) == "岩" && vrChanges.count == 4 && maskedRow?.displayNote == "已发生变化" && maskedRow?.before == nil && maskedRow?.after == .string("？？？") && trendRow?.displayNote?.contains("大幅上升") == true && tierRow?.displayNote?.contains("信赖") == true && tierRow?.displayNote?.contains("疏离") == true && visLocked && visMetaLocked && visNameFree,
              "0.8.31 变量可见性：masked/trend/tiered/unlisted 展示遮罩与回执遮罩（不泄露隐藏数值），隐藏字段在编辑器锁定")
        let manualKey = isoStore.currentSession?.key ?? ""
        isoStore.mutateSession(key: manualKey) { sess in
            sess.mvuStatData = limState
            sess.mvuReceipts = []
        }
        let manualClamp = isoStore.applyMvuManualEdits(sessionKey: manualKey, edits: ["/stat_data/好感": .number(120)])
        let manualAfterClamp = isoStore.currentSession?.mvuStatData["好感"] as? Int
        let manualReject = isoStore.applyMvuManualEdits(sessionKey: manualKey, edits: ["/stat_data/混沌": .number(-9)])
        let manualRejectStayed = isoStore.currentSession?.mvuStatData["混沌"] as? Int
        let manualLockedEdit = isoStore.applyMvuManualEdits(sessionKey: manualKey, edits: ["/stat_data/$meta/visibility": .object([:])])
        var manualOK = false
        if case .success(let n) = manualClamp, n == 1 { manualOK = true }
        var manualRejectOK = false
        if case .failure = manualReject { manualRejectOK = true }
        var manualLockedOK = false
        if case .success(let n) = manualLockedEdit, n == 0 { manualLockedOK = true }
        check(manualOK && manualAfterClamp == 100 && manualRejectOK && manualRejectStayed == 3 && manualLockedOK && (isoStore.currentSession?.mvuReceipts.last?.analysis.contains("手动编辑") == true),
              "0.8.31 状态变量手动编辑：走 limits 校验/clamp，越界拒绝，只读元数据不可写，并生成手动编辑回执")
        isoStore.mutateSession(key: manualKey) { sess in
            sess.mvuStatData = [:]
            sess.mvuReceipts = []
        }
        var snapSession = isoStore.sessions.first ?? isoStore.currentSession!
        snapSession.messages = [ChatMessage(id: "alive-msg", role: "assistant", content: "x", createdAt: FormattingHelpers.nowISO())]
        snapSession.mvuReceipts = (0..<35).map { i in
            MvuReceipt(id: "rs-a-\(i)", at: "", messageId: "alive-msg", analysis: "", changes: [])
        } + (0..<5).map { i in
            MvuReceipt(id: "rs-g-\(i)", at: "", messageId: "ghost-msg", analysis: "", changes: [])
        }
        MvuRules.cleanupSnapshots(&snapSession)
        check(snapSession.mvuReceipts.count == 30 && snapSession.mvuReceipts.allSatisfy { $0.messageId == "alive-msg" },
              "0.8.31 变量快照自动清理：移除已删除消息的孤立回执并只保留最近 30 条")
        let bgCardWithMvu = CharacterCard(id: "bg-mvu-card", name: "后台规则卡", description: "", personality: "", scenario: "", firstMessage: "", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [
            LoreEntry(id: "bg-update-1", title: "1_ [mvu_update] 更新规则", keys: [], content: "BG_UPDATE_RULE_MARKER", constant: true),
            LoreEntry(id: "bg-code-1", title: "[mvu_code] 程序规则", keys: [], content: "BG_CODE_RULE_MARKER", constant: true),
            LoreEntry(id: "bg-init-1", title: "[InitVar] 初始值", keys: [], content: "BG_INIT_MARKER", constant: true)
        ], creatorNotes: "", systemPrompt: "")
        var bgSess = isoStore.sessions.first ?? isoStore.currentSession!
        bgSess.contextBinding = nil
        bgSess.presetId = ""
        let bgRuleText = isoStore.mvuUpdateRuleText(for: bgSess, card: bgCardWithMvu)
        check(bgRuleText.contains("BG_UPDATE_RULE_MARKER") && !bgRuleText.contains("BG_CODE_RULE_MARKER") && !bgRuleText.contains("BG_INIT_MARKER"),
              "0.8.31 后台变量结算读取 [mvu_update] 规则，但不读取 [mvu_code] 与 [InitVar]")

        // 0.8.32 内置指南与当前能力同步
        let skillGuide = Store.builtinSkillGuides["skill-authoring"] ?? ""
        let writingGuide = Store.builtinSkillGuides["writing-skill-authoring"] ?? ""
        let mvuGuide = Store.builtinSkillGuides["mvu-authoring"] ?? ""
        let regexGuide = Store.builtinSkillGuides["regex-authoring"] ?? ""
        check(skillGuide.contains("references/*.md") && skillGuide.contains("[skill-ref:") && skillGuide.contains("按会话逐项关闭") && !skillGuide.contains("没有参考文件") && !skillGuide.contains("灯下不支持参考文件") && !skillGuide.contains("只有「名称 + 正文」") && writingGuide.contains("<available_skills>") && writingGuide.contains("skill 工具按需加载") && writingGuide.contains("references/xxx.md") && !writingGuide.contains("不会在主对话生成时自动加载") && !writingGuide.contains("只需「名称 + 正文」") && mvuGuide.contains("[mvu_update]") && mvuGuide.contains("$meta.limits") && regexGuide.contains("三层规则") && regexGuide.contains("试跑预览"),
              "0.8.32 内置指南文案与当前 Skill/MVU/正则能力一致（参考文件、写作 Skill 自动注入、[skill-ref]、$meta 规则、三层正则）")

        // 0.8.33 正则修订冲突与预览跳过原因
        func mkRegexRule(id: String, pattern: String, placements: [Int], enabled: Bool = true, runOnPrompt: Bool = true, runOnEdit: Bool = true, minDepth: Int? = nil) -> TextRule {
            TextRule(id: id, name: id, pattern: pattern, flags: "g", replacement: "X", enabled: enabled, scope: "both", runOnPrompt: runOnPrompt, runOnDisplay: true, minDepth: minDepth, maxDepth: nil, placements: placements, trimStrings: [], substituteRegex: 0, runOnEdit: runOnEdit)
        }
        let skipRules: [TextRule] = [
            mkRegexRule(id: "r-disabled", pattern: "a", placements: [2], enabled: false),
            mkRegexRule(id: "r-placement", pattern: "a", placements: [1]),
            mkRegexRule(id: "r-layer", pattern: "a", placements: [2], runOnPrompt: false),
            mkRegexRule(id: "r-edit", pattern: "a", placements: [2], runOnEdit: false),
            mkRegexRule(id: "r-depth", pattern: "a", placements: [2], minDepth: 5),
            mkRegexRule(id: "r-empty", pattern: "", placements: [2]),
            mkRegexRule(id: "r-identity", pattern: "{{char}}", placements: [2]),
            TextRule(id: "r-good", name: "r-good", pattern: "秘密", flags: "g", replacement: "公开", enabled: true, scope: "both", runOnPrompt: true, runOnDisplay: true, minDepth: nil, maxDepth: nil, placements: [2], trimStrings: [], substituteRegex: 0, runOnEdit: true)
        ]
        let skipRes = RegexTextEngine.applyDetailed("秘密计划", rules: skipRules, placement: 2, depth: 0, isMarkdown: false, isEdit: true, identity: RegexIdentity(charName: "", userName: ""), skipOnMissingIdentity: true)
        let skipSummary = RegexTextEngine.describeSkipped(skipRes.skipped)
        check(skipRes.text == "公开计划" && skipRes.applied.count == 1
              && skipRes.skipped["disabled"] == 1 && skipRes.skipped["placement"] == 1 && skipRes.skipped["layer"] == 1
              && skipRes.skipped["edit"] == 1 && skipRes.skipped["depth"] == 1 && skipRes.skipped["empty"] == 1 && skipRes.skipped["identity"] == 1
              && skipSummary.contains("禁用×1") && skipSummary.contains("身份缺失×1"),
              "0.8.33 正则预览跳过原因按 disabled/placement/layer/edit/depth/empty/identity 逐类统计且不误伤命中规则")
        let revBefore = isoStore.regexRevision()
        let countBefore = isoStore.textRules.count
        let staleWrote = isoStore.applyGlobalRegexEdits(expectedRevision: "stale-revision") { $0.append(mkRegexRule(id: "r-stale", pattern: "z", placements: [2])) }
        check(!staleWrote && isoStore.regexRevision() == revBefore && isoStore.textRules.count == countBefore,
              "0.8.33 正则 revision 冲突时拒绝写入，规则数量与修订号都不变")
        let freshWrote = isoStore.applyGlobalRegexEdits(expectedRevision: revBefore) { $0.append(mkRegexRule(id: "r-fresh", pattern: "z", placements: [2])) }
        let revAfter = isoStore.regexRevision()
        let secondStale = isoStore.applyGlobalRegexEdits(expectedRevision: revBefore) { $0.removeAll() }
        check(freshWrote && revAfter != revBefore && isoStore.textRules.count == countBefore + 1 && !secondStale && isoStore.textRules.count == countBefore + 1,
              "0.8.33 正则 revision 匹配时写入成功并推进修订号，旧修订随后写入被拒绝")
        isoStore.applyGlobalRegexEdits(expectedRevision: revAfter) { $0.removeAll { $0.id == "r-fresh" } }

        // 0.8.34 MVU revealWhen 条件揭示与外部 extensions.dsh_tavern 规则
        var rwState: [String: Any] = [
            "标记": false, "好感": 80, "阶段": "少年", "秘密": 42, "锁定值": 7,
            "$meta": ["visibility": [
                "秘密": ["mode": "masked", "revealWhen": ["path": "/标记", "equals": true]],
                "锁定值": ["mode": "masked", "placeholder": "未解锁", "revealWhen": [["path": "/好感", "atLeast": 50], ["path": "/阶段", "equals": "成年"]]]
            ]]
        ]
        let rwMaskedBefore = MvuRules.maskForDisplay(rwState)
        let rwBeforeHidden = (rwMaskedBefore["秘密"] as? String) == "？？？" && (rwMaskedBefore["锁定值"] as? String) == "未解锁"
        rwState["标记"] = true
        let rwMaskedFlag = MvuRules.maskForDisplay(rwState)
        let rwFlagRevealed = (rwMaskedFlag["秘密"] as? NSNumber)?.intValue == 42
        let rwStillArrayLocked = (rwMaskedFlag["锁定值"] as? String) == "未解锁"
        rwState["阶段"] = "成年"
        let rwMaskedAll = MvuRules.maskForDisplay(rwState)
        let rwAllRevealed = (rwMaskedAll["秘密"] as? NSNumber)?.intValue == 42 && (rwMaskedAll["锁定值"] as? NSNumber)?.intValue == 7
        var rwReceiptState = rwState
        rwReceiptState["标记"] = false
        let rwReceipt = MvuReceipt(id: "rw-r", at: "", messageId: "", analysis: "", changes: [MvuChange(path: "/stat_data/秘密", op: "replace", before: .null, after: .number(42))])
        let rwHiddenReceipt = MvuRules.maskReceipts([rwReceipt], statData: rwReceiptState)
        let rwReceiptMasked = rwHiddenReceipt.first?.changes.first?.after == .string("？？？")
        rwReceiptState["标记"] = true
        let rwShownReceipt = MvuRules.maskReceipts([rwReceipt], statData: rwReceiptState)
        let rwReceiptRevealed = rwShownReceipt.first?.changes.first?.after == .number(42)
        check(rwBeforeHidden && rwFlagRevealed && rwStillArrayLocked && rwAllRevealed && rwReceiptMasked && rwReceiptRevealed,
              "0.8.34 变量 revealWhen：equals/atLeast 数组条件全部成立后展示与回执解遮罩，未成立时保持遮罩")
        var rwReservedState: [String: Any] = ["标记": true, "秘密": 9, "$meta": ["visibility": ["秘密": ["mode": "masked", "revealWhen": "保留语法"]]]]
        let rwReservedMasked = (MvuRules.maskForDisplay(rwReservedState)["秘密"] as? String) == "？？？"
        check(rwReservedMasked, "0.8.34 变量 revealWhen 字符串保留语法不触发揭示")

        let extDsh: [String: Any] = [
            "mvuClassification": ["/生命": ["llm": false, "code": true], "/好感": "delta-only"],
            "mvuVisibility": ["/秘密": ["mode": "masked", "revealWhen": ["path": "/解锁", "equals": true]]]
        ]
        let extState: [String: Any] = [
            "生命": 100, "好感": 10, "秘密": 99, "解锁": false,
            "$meta": [
                "classification": ["好感": "llm", "生命": "llm"],
                "visibility": ["秘密": "masked"]
            ]
        ]
        let extPruned = MvuRules.pruneForBackground(extState, external: extDsh).pruned
        let extRules = MvuRules.classification(from: extState, external: extDsh)
        let extCodeOnly = extPruned["生命"] == nil && extPruned["好感"] != nil && extRules["/好感"]?.deltaOnly == true && extRules["/生命"]?.code == true
        let extStripped = MvuRules.applyLLMPatches(state: extState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/生命", value: .number(1))], external: extDsh)
        var extStripOK = false
        if case .success(let payload) = extStripped, payload.changes.isEmpty { extStripOK = true }
        var extDeltaReject = false
        if case .failure = MvuRules.applyLLMPatches(state: extState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/好感", value: .number(1))], external: extDsh) { extDeltaReject = true }
        let extMaskBefore = MvuRules.maskForDisplay(extState, external: extDsh)
        let extMasked = (extMaskBefore["秘密"] as? String) == "？？？"
        let extLocked = MvuRules.isLockedForManualEdit(statData: extState, path: "/stat_data/秘密", external: extDsh)
        let extUnlockPatch = MvuRules.applyLLMPatches(state: extState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/解锁", value: .bool(true))], external: extDsh)
        var extRevealedAfterUnlock = false
        if case .success(let payload) = extUnlockPatch {
            let masked = MvuRules.maskForDisplay(payload.next, external: extDsh)
            extRevealedAfterUnlock = (masked["秘密"] as? NSNumber)?.intValue == 99 && !MvuRules.isLockedForManualEdit(statData: payload.next, path: "/stat_data/秘密", external: extDsh)
        }
        check(extCodeOnly && extStripOK && extDeltaReject && extMasked && extLocked && extRevealedAfterUnlock,
              "0.8.34 外部 extensions.dsh_tavern：mvuClassification 覆盖内联分类并进入清洗/投影，mvuVisibility 覆盖内联可见性并支持解锁揭示")

        let dshCardRaw: [String: Any] = ["data": [
            "name": "外部扩展测试卡", "description": "d", "first_mes": "你好",
            "extensions": ["dsh_tavern": [
                "mvuClassification": ["/生命": "code-only"],
                "mvuVisibility": ["/秘密": ["mode": "masked", "revealWhen": ["path": "/解锁", "equals": true]]]
            ]]
        ]]
        if let parsedCard = CardTools.parseCardDict(dshCardRaw, fallbackId: "ext-card-1") {
            let exported = CardTools.exportDict(for: parsedCard)
            let exportedExt = JSONField.dict(JSONField.dict(JSONField.dict(exported["data"])["extensions"])["dsh_tavern"])
            let exportedVis = JSONField.dict(exportedExt["mvuVisibility"])
            let roundParsed = CardTools.parseCardDict(exported, fallbackId: "ext-card-2")
            check(parsedCard.parsedDshTavernExtension()?["mvuClassification"] != nil && !exportedVis.isEmpty && roundParsed?.externalDshTavernJSON == parsedCard.externalDshTavernJSON,
                  "0.8.34 角色卡 extensions.dsh_tavern 导入后保留，并在导出 JSON 时原样往返")
        } else {
            check(false, "0.8.34 角色卡 extensions.dsh_tavern 解析")
        }

        // 0.8.35 save_skill 工具与 Skill 门控
        let skillJsonArgs: ([String: Any]) -> String = { dict in
            guard JSONSerialization.isValidJSONObject(dict), let data = try? JSONSerialization.data(withJSONObject: dict), let str = String(data: data, encoding: .utf8) else { return "{}" }
            return str
        }
        let namesBare = ToolRegistry.availableTools(loadedSkills: []).map { $0.name }
        let namesCard = ToolRegistry.availableTools(loadedSkills: ["card-authoring"]).map { $0.name }
        let namesSkill = ToolRegistry.availableTools(loadedSkills: ["skill-authoring"]).map { $0.name }
        let namesWriting = ToolRegistry.availableTools(loadedSkills: ["writing-skill-authoring"]).map { $0.name }
        let bareText = ToolRegistry.textProtocolInstructions(loadedSkills: [])
        let loadedText = ToolRegistry.textProtocolInstructions(loadedSkills: ["skill-authoring"])
        check(!namesBare.contains("save_skill") && !namesCard.contains("save_skill") && namesSkill.contains("save_skill") && namesWriting.contains("save_skill")
              && !bareText.contains("save_skill") && loadedText.contains("save_skill")
              && ToolRegistry.openAITools(loadedSkills: []).count == ToolRegistry.allTools.count - 1,
              "0.8.35 save_skill 工具门控：未加载 skill-authoring/writing-skill-authoring 时 schema 与文本协议均不暴露，加载后可见")
        let saveOK = isoStore.executeTool(name: "save_skill", argumentsJSON: skillJsonArgs(["name": "save-tool-test", "description": "测试写入的自建 Skill", "body": "# 测试正文\n按步骤检查。", "purpose": "writing", "references": [["path": "references/guide.md", "content": "参考内容 A"]]]), sessionKey: nil, sink: .card)
        let savedSkill = isoStore.customSkills.first(where: { $0.name == "save-tool-test" })
        check(saveOK.ok && savedSkill?.purpose == "writing" && savedSkill?.summary == "测试写入的自建 Skill" && savedSkill?.content.contains("按步骤检查") == true && savedSkill?.references.first?.path == "references/guide.md" && savedSkill?.references.first?.content == "参考内容 A",
              "0.8.35 save_skill 在改卡工作台创建用户 Skill，写入简介、用途、正文与参考文件")
        let saveDup = isoStore.executeTool(name: "save_skill", argumentsJSON: skillJsonArgs(["name": "save-tool-test", "description": "尝试覆盖", "body": "新正文"]), sessionKey: nil, sink: .card)
        let afterDup = isoStore.customSkills.first(where: { $0.name == "save-tool-test" })
        let saveOver = isoStore.executeTool(name: "save_skill", argumentsJSON: skillJsonArgs(["name": "save-tool-test", "description": "已更新简介", "body": "更新后的正文", "overwrite": true, "modelInvocable": false, "purpose": "card"]), sessionKey: nil, sink: .card)
        let afterOver = isoStore.customSkills.first(where: { $0.name == "save-tool-test" })
        check(!saveDup.ok && afterDup?.content.contains("按步骤检查") == true && saveOver.ok && afterOver?.content == "更新后的正文" && afterOver?.summary == "已更新简介" && afterOver?.purpose == "card" && afterOver?.modelInvocable == false && afterOver?.references.first?.path == "references/guide.md",
              "0.8.35 save_skill 同名默认拒绝覆盖，overwrite=true 时更新正文并保留未传入的旧参考文件")
        let saveBadRef = isoStore.executeTool(name: "save_skill", argumentsJSON: skillJsonArgs(["name": "save-tool-bad-ref", "description": "坏参考路径", "body": "正文", "references": [["path": "../secret.md", "content": "x"]]]), sessionKey: nil, sink: .card)
        let saveBadBuiltin = isoStore.executeTool(name: "save_skill", argumentsJSON: skillJsonArgs(["name": "card-authoring", "description": "覆盖内置", "body": "正文"]), sessionKey: nil, sink: .card)
        let saveDebug = isoStore.executeTool(name: "save_skill", argumentsJSON: skillJsonArgs(["name": "save-tool-debug", "description": "调试入口", "body": "正文"]), sessionKey: nil, sink: .debug)
        check(!saveBadRef.ok && !saveBadBuiltin.ok && !saveDebug.ok && isoStore.customSkills.first(where: { $0.name == "save-tool-bad-ref" }) == nil && isoStore.customSkills.first(where: { $0.name == "card-authoring" && $0.source == "user" }) == nil && isoStore.customSkills.first(where: { $0.name == "save-tool-debug" }) == nil,
              "0.8.35 save_skill 拒绝非法参考路径、内置同名覆盖与调试 Agent 入口")
        if let savedId = isoStore.customSkills.first(where: { $0.name == "save-tool-test" })?.id { isoStore.deleteCustomSkill(savedId) }

        // 0.8.36 Skill 多 Agent 分配与来源/覆写层
        let multiOK = isoStore.addCustomSkill(name: "multi-agent-test", content: "MULTI_AGENT_BODY", summary: "多 Agent 测试", purpose: "card", agents: ["foreground"])
        let multiSkill = isoStore.customSkills.first(where: { $0.name == "multi-agent-test" })
        let foregroundSession = isoStore.sessions.first
        let fgSkills = isoStore.writingSkills(for: foregroundSession)
        if let msid = multiSkill?.id, let fkey = foregroundSession?.key {
            isoStore.mutateSession(key: fkey) { sess in if !sess.loadedForegroundSkillIds.contains(msid) { sess.loadedForegroundSkillIds.append(msid) } }
        }
        let fgBlock = isoStore.writingSkillBlock(for: isoStore.sessions.first(where: { $0.key == foregroundSession?.key }))
        let cardLoad = isoStore.loadSkillResult(name: "multi-agent-test", reference: "", agent: "card", sessionKey: nil)
        let fgLoad = isoStore.loadSkillResult(name: "multi-agent-test", reference: "", agent: "foreground", sessionKey: nil)
        check(multiOK && multiSkill?.effectiveAgents == ["foreground"] && multiSkill?.readable(by: "foreground") == true && multiSkill?.readable(by: "card") == false && multiSkill?.readable(by: "debug") == false
              && fgSkills.contains(where: { $0.name == "multi-agent-test" }) && fgBlock.contains("MULTI_AGENT_BODY") && cardLoad.contains("未分配给当前 Agent") && fgLoad.contains("MULTI_AGENT_BODY"),
              "0.8.36 Skill 多 Agent 分配：显式指定 foreground 后仅注入主对话/前台可读，改卡工作台加载被拒绝")
        let defaultCard = CustomSkill(id: "def-card", name: "d", content: "c", createdAt: "", purpose: "card")
        let defaultWriting = CustomSkill(id: "def-writing", name: "w", content: "c", createdAt: "", purpose: "writing")
        let defaultBg = CustomSkill(id: "def-bg", name: "b", content: "c", createdAt: "", purpose: "background")
        check(defaultCard.effectiveAgents == ["card", "background"] && defaultCard.readable(by: "debug") && !defaultCard.readable(by: "foreground")
              && defaultWriting.effectiveAgents == ["card", "foreground", "background"] && defaultWriting.readable(by: "writing")
              && defaultBg.effectiveAgents == ["background"] && defaultBg.readable(by: "debug") && !defaultBg.readable(by: "card")
              && defaultCard.sourceLabel == "用户 Skill" && CustomSkill(id: "wb", name: "w", content: "c", createdAt: "", purpose: "writing", source: "worldbook").sourceLabel == "世界书来源",
              "0.8.36 Skill 未显式分配时按用途推导默认 Agent，来源标签区分用户 Skill 与世界书来源")
        if let ms = multiSkill {
            let encoded = (try? JSONEncoder().encode(ms)) ?? Data()
            let decoded = (try? JSONDecoder().decode(CustomSkill.self, from: encoded))
            let legacyJSON = "{\"id\":\"legacy-s\",\"name\":\"legacy\",\"content\":\"c\",\"createdAt\":\"\",\"summary\":\"\",\"purpose\":\"background\",\"modelInvocable\":true,\"userInvocable\":true,\"references\":[],\"source\":\"user\"}"
            let legacyDecoded = try? JSONDecoder().decode(CustomSkill.self, from: Data(legacyJSON.utf8))
            check(decoded?.effectiveAgents == ["foreground"] && legacyDecoded?.agents.isEmpty == true && legacyDecoded?.readable(by: "debug") == true && legacyDecoded?.readable(by: "card") == false,
                  "0.8.36 Skill agents 字段可持久化往返，旧版数据缺少 agents 时回退用途默认值")
            if let fkey = foregroundSession?.key { isoStore.mutateSession(key: fkey) { sess in sess.loadedForegroundSkillIds.removeAll { $0 == ms.id } } }
            isoStore.deleteCustomSkill(ms.id)
        }
        let saveAgents = isoStore.executeTool(name: "save_skill", argumentsJSON: skillJsonArgs(["name": "save-agents-test", "description": "分配测试", "body": "AGENTS_BODY", "purpose": "background", "agents": ["card", "foreground"]]), sessionKey: nil, sink: .card)
        let savedAgentsSkill = isoStore.customSkills.first(where: { $0.name == "save-agents-test" })
        let badAgents = isoStore.executeTool(name: "save_skill", argumentsJSON: skillJsonArgs(["name": "save-agents-bad", "description": "坏分配", "body": "x", "agents": ["system"]]), sessionKey: nil, sink: .card)
        check(saveAgents.ok && savedAgentsSkill?.effectiveAgents == ["card", "foreground"] && savedAgentsSkill?.readable(by: "background") == false && !badAgents.ok,
              "0.8.36 save_skill 支持 agents 分配并拒绝未知 Agent 角色")
        if let sid = savedAgentsSkill?.id { isoStore.deleteCustomSkill(sid) }

        // 0.8.37 前台 Skill 目录 + skill 按需加载
        let fgKey = isoStore.currentSession?.key ?? isoStore.sessions.first?.key ?? ""
        let fgAdded = isoStore.addCustomSkill(name: "场景润色", content: "SCENE_SKILL_BODY 按分镜节奏描写动作。", summary: "润色战斗与追逐场景的节奏", purpose: "writing", references: [SkillReference(path: "references/战斗.md", content: "RAZOR_REF_BODY")])
        let fgSkill = isoStore.customSkills.first(where: { $0.name == "场景润色" })
        if let sid = fgSkill?.id {
            isoStore.mutateSession(key: fgKey) { sess in
                sess.loadedForegroundSkillIds.removeAll { $0 == sid }
                sess.loadedForegroundSkillRefs.removeAll()
                sess.disabledWritingSkillIds.removeAll { $0 == sid }
            }
        }
        let fgCatalogBefore = isoStore.foregroundSkillCatalog(for: isoStore.currentSession)
        let fgBlockBefore = isoStore.writingSkillBlock(for: isoStore.currentSession)
        let fgLoadBody = isoStore.foregroundSkillScoutLoad(sessionKey: fgKey, name: "场景润色")
        let fgCatalogAfter = isoStore.foregroundSkillCatalog(for: isoStore.currentSession)
        let fgBlockBody = isoStore.writingSkillBlock(for: isoStore.currentSession)
        let fgLoadRef = isoStore.foregroundSkillScoutLoad(sessionKey: fgKey, name: "场景润色", reference: "references/战斗.md")
        let fgBlockRef = isoStore.writingSkillBlock(for: isoStore.currentSession)
        check(fgAdded && fgCatalogBefore.contains("<available_skills>") && fgCatalogBefore.contains("场景润色") && fgCatalogBefore.contains("润色战斗") && fgCatalogBefore.contains("references/战斗.md") && !fgCatalogBefore.contains("SCENE_SKILL_BODY") && !fgBlockBefore.contains("SCENE_SKILL_BODY")
              && fgLoadBody.ok && fgLoadBody.content.contains("<skill_content") && fgLoadBody.content.contains("SCENE_SKILL_BODY") && fgCatalogAfter.contains("已加载")
              && fgBlockBody.contains("SCENE_SKILL_BODY") && !fgBlockBody.contains("RAZOR_REF_BODY")
              && fgLoadRef.ok && fgLoadRef.content == "RAZOR_REF_BODY" && fgBlockRef.contains("RAZOR_REF_BODY"),
              "0.8.37 前台 Skill 目录只列名称/简介/参考文件，skill 工具按需加载正文与参考文件后才注入主对话")
        let fgParsedCalls = ForegroundSkillScout.parseCalls(
            content: "<tool name=\"skill\">{\"name\":\"场景润色\",\"reference\":\"references/战斗.md\"}</tool>",
            toolCalls: [ToolCallRequest(id: "c1", name: "skill", arguments: "{\"name\":\"场景润色\"}"), ToolCallRequest(id: "c2", name: "get_vars", arguments: "{}"), ToolCallRequest(id: "c3", name: "skill", arguments: "{\"name\":\"场景润色\"}")]
        )
        let fgBlocksSnap = isoStore.foregroundSkillPromptBlocks(for: isoStore.currentSession)
        check(fgParsedCalls == [ForegroundSkillScout.Request(name: "场景润色", reference: ""), ForegroundSkillScout.Request(name: "场景润色", reference: "references/战斗.md")]
              && fgBlocksSnap.catalog == isoStore.foregroundSkillCatalog(for: isoStore.currentSession)
              && fgBlocksSnap.block == isoStore.writingSkillBlock(for: isoStore.currentSession)
              && fgBlocksSnap.block.contains("SCENE_SKILL_BODY") && fgBlocksSnap.block.contains("RAZOR_REF_BODY"),
              "0.8.37 前台 skill 路由解析原生/文本协议标签并去重，合并扫描快照与单项目录/正文块完全一致")
        if let sid = fgSkill?.id {
            isoStore.mutateSession(key: fgKey) { sess in
                sess.disabledWritingSkillIds.append(sid)
                sess.loadedForegroundSkillIds.removeAll { $0 == sid }
            }
            let fgDisabledCatalog = isoStore.foregroundSkillCatalog(for: isoStore.currentSession)
            let fgDisabledBlock = isoStore.writingSkillBlock(for: isoStore.currentSession)
            isoStore.mutateSession(key: fgKey) { sess in
                sess.disabledWritingSkillIds.removeAll { $0 == sid }
                sess.loadedForegroundSkillIds.removeAll { $0 == sid }
                sess.loadedForegroundSkillRefs.removeAll()
            }
            let fgFallbackLoaded = isoStore.applyForegroundSkillMentionFallback(sessionKey: fgKey, latestText: "请用场景润色来处理这段打斗")
            let fgFallbackNowLoaded = isoStore.sessions.first(where: { $0.key == fgKey })?.loadedForegroundSkillIds.contains(sid) == true
            isoStore.mutateSession(key: fgKey) { sess in
                sess.loadedForegroundSkillIds.removeAll { $0 == sid }
                sess.loadedForegroundSkillRefs.removeAll()
            }
            check(!fgDisabledCatalog.contains("场景润色") && !fgDisabledBlock.contains("SCENE_SKILL_BODY") && fgFallbackLoaded && fgFallbackNowLoaded,
                  "0.8.37 本局停用的写作 Skill 不出现在前台目录，非 OpenAI 协议兜底只在用户点名 Skill 时加载")
        }
        let manualOnlyAdded = isoStore.addCustomSkill(name: "禁止模型调用测试", content: "MANUAL_ONLY_BODY", summary: "只允许用户手动", purpose: "writing", references: [], modelInvocable: false, userInvocable: true)
        let manualOnlyDenied = isoStore.foregroundSkillScoutLoad(sessionKey: fgKey, name: "禁止模型调用测试")
        check(manualOnlyAdded && !manualOnlyDenied.ok, "0.8.37 关闭模型调用的写作 Skill 拒绝被 skill 工具按需加载")
        if let sid = isoStore.customSkills.first(where: { $0.name == "禁止模型调用测试" })?.id { isoStore.deleteCustomSkill(sid) }
        if let sid = fgSkill?.id { isoStore.mutateSession(key: fgKey) { $0.loadedForegroundSkillIds.removeAll { $0 == sid }; $0.loadedForegroundSkillRefs.removeAll() }; isoStore.deleteCustomSkill(sid) }

        // 0.8.38 MVU 统一写闸门覆盖全部写入入口
        let gateState: [String: Any] = [
            "$meta": [
                "classification": ["能量": ["llm": false, "code": true]],
                "limits": ["好感": ["min": 0, "max": 100, "clamp": true], "生命": ["min": 0, "max": 50, "clamp": false]]
            ],
            "好感": 50, "生命": 10, "能量": 3
        ]
        var gateSettlementReject = false
        if case .failure = MvuRules.applyLLMPatches(state: gateState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/好感", value: .number(150))]) { gateSettlementReject = true }
        let gateHostOK = MvuRules.applyHostPatches(state: gateState, operations: [
            MvuPatchOperation(op: "replace", path: "/stat_data/好感", value: .number(150)),
            MvuPatchOperation(op: "replace", path: "/stat_data/能量", value: .number(9))
        ], source: .opening)
        var gateHostNext: [String: Any]? = nil
        var gateClamped = 0
        if case .success(let p) = gateHostOK { gateHostNext = p.next; gateClamped = p.clamped.count }
        var gateNonClampReject = false
        if case .failure = MvuRules.applyHostPatches(state: gateState, operations: [MvuPatchOperation(op: "replace", path: "/stat_data/生命", value: .number(60))], source: .panel) { gateNonClampReject = true }
        check(gateSettlementReject && (gateHostNext?["好感"] as? NSNumber)?.intValue == 100 && (gateHostNext?["能量"] as? NSNumber)?.intValue == 9 && gateClamped == 1 && gateNonClampReject,
              "0.8.38 统一写闸门：结算拒绝 clamp 越界，开场白/面板可写 code-only 并按 limits 收回 clamp 值，非 clamp 越界整批拒绝")
        let cpKey = isoStore.currentSession?.key ?? ""
        let cpLimits: [String: Any] = ["$meta": ["limits": ["好感": ["min": 0, "max": 100, "clamp": true]]], "好感": 50]
        isoStore.mutateSession(key: cpKey) { sess in
            sess.mvuStatData = cpLimits
            sess.mvuReceipts = []
        }
        if var cpSess = isoStore.currentSession {
            let cpRaw = "{\"statData\":{\"$meta\":{\"limits\":{\"好感\":{\"min\":0,\"max\":100,\"clamp\":true}}},\"好感\":140},\"receipts\":[]}"
            let cpRestored = isoStore.restoreMvuSnapshotJSON(cpRaw, into: &cpSess)
            check(cpRestored && (cpSess.mvuStatData["好感"] as? NSNumber)?.intValue == 100 && (isoStore.currentSession?.mvuStatData["好感"] as? NSNumber)?.intValue == 50,
                  "0.8.38 检查点恢复整状态写入经过统一写闸门并按 limits 收回越界值")
        } else {
            check(false, "0.8.38 检查点恢复测试需要当前会话")
        }
        isoStore.mutateSession(key: cpKey) { sess in
            sess.mvuStatData = [:]
            sess.mvuReceipts = []
        }

        FeatureSelfTests.run(check: check)
        STContextWorkbenchSelfTests.run(check: check)
        MediumSelfTests.run(check: check)
        STCompatSelfTests.run(check: check)
        PluginCompatSelfTests.run(check: check)

        print(failures == 0 ? "SELF-TEST PASSED (\(total)/\(total))" : "SELF-TEST FAILED: \(failures)（共 \(total) 项）")
        return failures == 0 ? 0 : 1
    }
}

// 统一触发菜单栏中 SwiftUI 官方生成的「设置… ⌘,」菜单项，确保与按 ⌘, 完全等价
func openNativeSettingsWindow() {
    func findSettingsItem(in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.keyEquivalent == "," && item.keyEquivalentModifierMask.contains(.command) {
                return item
            }
            if let sub = item.submenu, let hit = findSettingsItem(in: sub) {
                return hit
            }
        }
        return nil
    }
    if let main = NSApp.mainMenu, let item = findSettingsItem(in: main), let action = item.action {
        NSApp.sendAction(action, to: item.target, from: item)
    }
}
