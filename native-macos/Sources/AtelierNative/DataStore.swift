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
    var statusToastDismissTask: Task<Void, Never>?
    /// 保留“最近一次写入的提示文案”，让同步读取 `statusBanner` 的调用方拿到最新操作结果，
    /// 不受队列中前一条 Toast 尚未消失的影响。
    var latestStatusBannerText: String? = nil
    /// 回复完成后的短暂操作栏轻提示（淡出由界面层处理）。
    @Published private(set) var completionPulse: CompletionPulse? = nil
    var completionPulseTask: Task<Void, Never>?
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
    /// P1-04：世界书递归扫描开关（SillyTavern recursive，默认关）
    @Published var loreRecursive: Bool = false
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
    /// P1-24：本轮待发送的玩家图片附件（复制到 media 目录并随消息分片持久化）。
    @Published var pendingUserImages: [PendingUserImage] = []

    @discardableResult
    func attachUserImages(from urls: [URL]) -> Int {
        let fm = FileManager.default
        let mediaDir = dataDirectory.appendingPathComponent("media", isDirectory: true)
        try? fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        var added = 0
        for url in urls {
            guard url.isFileURL else { continue }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            if let size = values?.fileSize, size > 12 * 1024 * 1024 {
                statusBanner = "图片「\(url.lastPathComponent)」超过 12MB，已跳过。"
                continue
            }
            guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else {
                statusBanner = "无法读取图片「\(url.lastPathComponent)」，已跳过。"
                continue
            }
            let ext = url.pathExtension.lowercased().isEmpty ? "png" : url.pathExtension.lowercased()
            let filename = "user-\(UUID().uuidString.lowercased().prefix(12)).\(ext)"
            let target = mediaDir.appendingPathComponent(filename)
            do {
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.copyItem(at: url, to: target)
            } catch {
                statusBanner = "复制图片失败：\(error.localizedDescription)"
                continue
            }
            pendingUserImages.append(PendingUserImage(id: "img-\(UUID().uuidString.lowercased())", ref: "media://\(filename)", url: target))
            added += 1
        }
        return added
    }

    func removePendingUserImage(id: String) {
        pendingUserImages.removeAll { $0.id == id }
    }

    func clearPendingUserImages() {
        if !pendingUserImages.isEmpty { pendingUserImages.removeAll() }
    }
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
    var candidateTask: Task<Void, Never>?
    /// 「增强提示词」：把输入框草稿改写得更生动且贴合原意
    @Published var isEnhancingPrompt: Bool = false
    var enhanceTask: Task<Void, Never>?
    @Published var isGenerating: Bool = false
    @Published var streamingText: String = ""
    /// P1-01：当前正在流式输出的思考正文（与正文分开显示/持久化）。
    @Published var streamingReasoning: String = ""
    var streamReasoningBuffer: String = ""
    /// P2-01：最近一次上游返回的真实 token 用量（未返回时为 nil，由界面按字符估算）。
    @Published var lastUsageTokens: (input: Int, output: Int)? = nil
    @Published var promptSummary: PromptSummary? = nil
    /// 对话框内的思考等级（关闭 / 低 / 中 / 高），默认可从 meta.json 的 deepThinking/thinkingEffort 初始化。
    @Published var thinkingLevel: ThinkingLevel = .off
    /// 对话框内的传输方式：true 为流式 SSE，false 为等待完整响应。
    @Published var streamEnabled: Bool = true
    var thinkingMode: String = "effort"
    let thinkingLevelDefaultsKey = "atelier.native.thinkingLevel"
    let streamEnabledDefaultsKey = "atelier.native.streamEnabled"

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
    /// P1-18：Natural Order 被激活成员的待发言队列（按群聊 id 隔离，跨自动续写保留）。
    var groupNaturalPendingSpeakerIds: [String: [String]] = [:]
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
    var generationTask: Task<Void, Never>?
    var streamBuffer: String = ""
    var lastStreamPublish: Date = .distantPast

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
    func announceLocalSecretStorageIfNeeded() {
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

    func applyStatusBanner(_ value: String?) {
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

    func publishCurrentStatusToast() {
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
        // 重新读盘前等待后台写盘队列排空，避免读到旧文件或半写状态。
        ShardIO.flushPendingWrites()
        loadError = nil
        do {
            let metaURL = shardsDirectory.appendingPathComponent("meta.json")
            let metaData = try Data(contentsOf: metaURL)
            guard let meta = try JSONSerialization.jsonObject(with: metaData) as? [String: Any] else {
                throw NSError(domain: "AtelierNative", code: 1, userInfo: [NSLocalizedDescriptionKey: "meta.json 格式异常"])
            }
            rawMetaDict = meta
            let settings = JSONField.dict(meta["settings"])
            // P2-03：保留空字符串值，变量设为 "" 后重启仍是已定义的空值，而不是被当作未定义丢弃。
            globalMacroVariables = (meta["globalMacroVariables"] as? [String: Any])?.reduce(into: [:]) { out, pair in
                out[pair.key] = JSONField.string(pair.value)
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
                    combinedWorldBook: JSONField.bool(g["combinedWorldBook"], default: false),
                    enableAllMembers: JSONField.bool(g["enableAllMembers"], default: false),
                    autoChain: JSONField.bool(g["autoChain"]),
                    autoChainReplies: max(1, min(8, JSONField.int(g["autoChainReplies"], default: 2))),
                    replyOrder: JSONField.list(g["replyOrder"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
                    memberWeights: (g["memberWeights"] as? [String: Any])?.reduce(into: [String: Int]()) { out, pair in out[pair.key] = JSONField.int(pair.value, default: 100) } ?? [:],
                    memberPersonas: (g["memberPersonas"] as? [String: Any])?.reduce(into: [String: String]()) { out, pair in out[pair.key] = JSONField.string(pair.value) } ?? [:],
                    mutedMemberIds: JSONField.list(g["mutedMemberIds"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
                    memberTalkativeness: (g["memberTalkativeness"] as? [String: Any])?.reduce(into: [String: Int]()) { out, pair in out[pair.key] = max(0, min(100, JSONField.int(pair.value, default: 50))) } ?? [:],
                    allowSelfResponses: JSONField.bool(g["allowSelfResponses"], default: false),
                    scenarioOverride: JSONField.string(g["scenarioOverride"])
                )
            }
            contextBudgetRatio = JSONField.double(settings["contextBudgetRatio"], default: 0.35)
            loreScanDepth = max(1, min(40, JSONField.int(settings["loreScanDepth"], default: 12)))
            loreBudgetRatio = max(0.05, min(0.5, JSONField.double(settings["loreBudgetRatio"], default: 0.25)))
            loreMaxEntries = max(1, min(64, JSONField.int(settings["loreMaxEntries"], default: 24)))
            loreRecursive = JSONField.bool(settings["loreRecursive"], default: false)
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
            let authorNoteDict: ([String: Any]) -> [String: Any] = { p in
                (p["authorNote"] as? [String: Any]) ?? (p["author_note"] as? [String: Any]) ?? [:]
            }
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
                    maxTokens: max(0, JSONField.int(p["maxTokens"] ?? p["max_tokens"] ?? p["openai_max_tokens"], default: 0)),
                    authorNoteDepth: max(0, JSONField.int((authorNoteDict(p))["depth"], default: 4)),
                    authorNoteRole: {
                        let raw = (authorNoteDict(p))["role"]
                        if let s = raw as? String, !s.isEmpty { return s }
                        switch JSONField.int(raw, default: 0) {
                        case 1: return "user"
                        case 2: return "assistant"
                        default: return "system"
                        }
                    }()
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
                    externalCreator: JSONField.string(dict["externalCreator"]),
                    externalExtensionsJSON: {
                        let stored = JSONField.string(dict["externalExtensionsJSON"])
                        if !stored.isEmpty { return stored }
                        return CardTools.dshTavernJSONString(ext)
                    }()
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
            ShardIO.seedMtimes(newMtimes)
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
}
