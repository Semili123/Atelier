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
    /// P1-11：最近一次 ST 扩展斜杠命令注册提示（不占 UI，仅调试/自检用）。
    var stExtensionSlashNotice: String = ""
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
        if text.hasPrefix("/") {
            // P1-11：优先执行酒馆扩展 registerSlashCommand 注册的命令。
            let first = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).first.map(String.init) ?? ""
            let name = String(first.drop(while: { $0 == "/" }))
            if !name.isEmpty, STExtensionRuntime.shared.registeredSlashNames.contains(name) {
                draftText = ""
                executeSTExtensionSlash(text, name: name, store: self)
                return
            }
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
