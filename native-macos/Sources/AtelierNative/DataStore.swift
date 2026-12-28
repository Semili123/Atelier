import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// API Key 本地存储：保存在数据目录的 native-api-keys.json，权限 0600。
/// 不再在启动/读模型/保存时访问系统钥匙串，避免 ad-hoc 签名更新后每次启动弹出钥匙串密码框。
enum NativeSecretFile {
    static let fileName = "native-api-keys.json"

    static func url(in dataDirectory: URL) -> URL {
        dataDirectory.appendingPathComponent(fileName)
    }

    private static func load(_ url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in obj { if let s = v as? String { out[k] = s } }
        return out
    }

    private static func persist(_ dict: [String: String], to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    static func read(_ url: URL, account: String) -> String? {
        let secret = load(url)[account] ?? ""
        return secret.isEmpty ? nil : secret
    }

    @discardableResult
    static func save(_ url: URL, account: String, secret: String) -> Bool {
        var dict = load(url)
        dict[account] = secret
        return persist(dict, to: url)
    }

    @discardableResult
    static func delete(_ url: URL, account: String) -> Bool {
        var dict = load(url)
        guard dict.removeValue(forKey: account) != nil else { return true }
        return persist(dict, to: url)
    }
}

@MainActor
final class Store: ObservableObject {
    let dataDirectory: URL
    var shardsDirectory: URL { dataDirectory.appendingPathComponent("shards") }
    private var nativeSecretURL: URL { NativeSecretFile.url(in: dataDirectory) }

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
    @Published var quickPhrases: [QuickPhrase] = []
    @Published var quickCommands: [QuickCommand] = []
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
    @Published var statusBanner: String? = nil

    // 对话状态
    @Published var draftText: String = ""
    @Published var isGenerating: Bool = false
    @Published var streamingText: String = ""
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
    private var galleryTask: Task<Void, Never>? = nil
    private static let galleryModelDefaultsKey = "atelier.native.galleryModel"
    private static let gallerySizeDefaultsKey = "atelier.native.gallerySize"
    private static let galleryQualityDefaultsKey = "atelier.native.galleryQuality"
    private static let galleryStyleDefaultsKey = "atelier.native.galleryStylePrompt"
    private static let galleryNegativeDefaultsKey = "atelier.native.galleryNegativePrompt"
    private static let galleryAutoDefaultsKey = "atelier.native.galleryAutoIllustrate"

    // 外观（仅内存）
    @Published var appearanceChoice: String = "跟随系统"
    @Published var fontSize: Double = 15
    @Published var useSerifFont: Bool = true

    private var imageCache: [String: NSImage] = [:]
    private var rawFileDicts: [String: [String: Any]] = [:]
    private var sessionFilePathByKey: [String: String] = [:]
    private var generationTask: Task<Void, Never>?
    private var streamBuffer: String = ""
    private var lastStreamPublish: Date = .distantPast

    private enum GenerationTarget {
        case append
        case regenerate(messageIndex: Int)
    }

    init() {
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
    }

    func reloadFromDisk() {
        if isGenerating { stopGenerating() }
        loadFromDisk()
        statusBanner = "已重新读取磁盘分片"
    }

    private func loadFromDisk() {
        loadError = nil
        do {
            let metaURL = shardsDirectory.appendingPathComponent("meta.json")
            let metaData = try Data(contentsOf: metaURL)
            guard let meta = try JSONSerialization.jsonObject(with: metaData) as? [String: Any] else {
                throw NSError(domain: "AtelierNative", code: 1, userInfo: [NSLocalizedDescriptionKey: "meta.json 格式异常"])
            }
            let settings = JSONField.dict(meta["settings"])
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
                var worldEntries: [LoreEntry] = []
                for (idx, wRaw) in JSONField.list(p["worldInfo"]).enumerated() {
                    guard let w = wRaw as? [String: Any] else { continue }
                    let content = JSONField.string(w["content"])
                    guard !content.isEmpty else { continue }
                    var keys = JSONField.list(w["keys"]).map { JSONField.string($0) }.filter { !$0.isEmpty }
                    if keys.isEmpty {
                        let single = JSONField.string(w["key"])
                        if !single.isEmpty { keys = [single] }
                    }
                    let title = JSONField.string(w["comment"]).isEmpty
                        ? (keys.first.map { "词条：\($0)" } ?? "预设词条 \(idx + 1)")
                        : JSONField.string(w["comment"])
                    worldEntries.append(LoreEntry(
                        id: "\(pid)-wi-\(JSONField.string(w["id"], default: String(idx)))",
                        title: title,
                        keys: keys,
                        content: content,
                        enabled: JSONField.bool(w["enabled"], default: true),
                        constant: JSONField.bool(w["constant"])
                    ))
                }
                return PresetInfo(
                    id: pid,
                    name: JSONField.string(p["name"], default: "预设"),
                    temperature: JSONField.double(p["temperature"], default: 0.8),
                    topP: JSONField.double(p["topP"], default: 0.95),
                    systemPrompt: JSONField.string(p["systemPrompt"]),
                    authorNote: authorNote,
                    worldEntries: worldEntries
                )
            }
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
            let defaultPersonaId = JSONField.string(lib["defaultPersonaId"])
            let personas = JSONField.list(lib["userPersonas"]).compactMap { $0 as? [String: Any] }
            personaName = (personas.first(where: { JSONField.string($0["id"]) == defaultPersonaId }) ?? personas.first)
                .map { JSONField.string($0["name"], default: "玩家") } ?? "玩家"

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
                var lore: [LoreEntry] = []
                if let entries = cb["entries"] as? [[String: Any]] {
                    for (idx, e) in entries.enumerated() {
                        let title = JSONField.string(e["comment"]).isEmpty ? "条目 \(idx + 1)" : JSONField.string(e["comment"])
                        let keys = JSONField.list(e["keys"]).map { JSONField.string($0) }.filter { !$0.isEmpty }
                        lore.append(LoreEntry(
                            id: "\(id)-lore-\(idx)",
                            title: title,
                            keys: keys,
                            content: JSONField.string(e["content"]),
                            enabled: JSONField.bool(e["enabled"], default: true),
                            constant: JSONField.bool(e["constant"])
                        ))
                    }
                } else if let entriesDict = cb["entries"] as? [String: Any] {
                    for (key, val) in entriesDict.sorted(by: { $0.key < $1.key }) {
                        let e = JSONField.dict(val)
                        let title = JSONField.string(e["comment"]).isEmpty ? key : JSONField.string(e["comment"])
                        let keys = JSONField.list(e["keys"]).map { JSONField.string($0) }.filter { !$0.isEmpty }
                        lore.append(LoreEntry(id: "\(id)-lore-\(key)", title: title, keys: keys, content: JSONField.string(e["content"]), enabled: JSONField.bool(e["enabled"], default: true), constant: JSONField.bool(e["constant"])))
                    }
                }
                loadedChars.append(CharacterCard(
                    id: id,
                    name: JSONField.string(dict["name"], default: "未命名角色"),
                    description: JSONField.string(dict["description"]),
                    personality: JSONField.string(dict["personality"]),
                    scenario: JSONField.string(dict["scenario"]),
                    firstMessage: JSONField.string(dict["firstMessage"]),
                    alternateGreetings: JSONField.list(dict["alternateGreetings"]).map { JSONField.string($0) },
                    tags: JSONField.list(dict["tags"]).map { JSONField.string($0) },
                    avatarURL: resolveMediaURL(JSONField.string(dict["avatarUrl"])),
                    portraitURL: resolveMediaURL(JSONField.string(dict["portraitUrl"])),
                    loreEntries: lore,
                    creatorNotes: JSONField.string(src["creator_notes"])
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
            for url in sessFiles {
                guard let data = try? Data(contentsOf: url),
                      let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                newRawFiles[url.path] = dict
                let charId = JSONField.string(dict["characterId"])
                if let cur = dict["current"] as? [String: Any] {
                    let parsed = parseSession(cur, charId: charId, archived: false)
                    loadedSessions.append(parsed)
                    newSessionPaths[parsed.key] = url.path
                }
                for item in JSONField.list(dict["archived"]) {
                    if let s = item as? [String: Any] {
                        let parsed = parseSession(s, charId: charId, archived: true)
                        loadedSessions.append(parsed)
                        newSessionPaths[parsed.key] = url.path
                    }
                }
            }
            rawFileDicts = newRawFiles
            sessionFilePathByKey = newSessionPaths
            sessions = loadedSessions.sorted { $0.createdAt > $1.createdAt }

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
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func parseSession(_ s: [String: Any], charId: String, archived: Bool) -> SessionItem {
        let id = JSONField.string(s["id"], default: UUID().uuidString)
        let created = JSONField.string(s["createdAt"])
        let updated = JSONField.string(s["updatedAt"], default: created)
        var msgs: [ChatMessage] = []
        for m in JSONField.list(s["messages"]) {
            guard let md = m as? [String: Any] else { continue }
            var imgs: [URL] = []
            var refs: [String] = []
            for raw in JSONField.list(md["images"]) {
                let str = JSONField.string(raw)
                guard !str.isEmpty else { continue }
                if str.hasPrefix("media://") || str.hasPrefix("file://") {
                    if !refs.contains(str) { refs.append(str) }
                    if let u = resolveMediaURL(str), !imgs.contains(u) { imgs.append(u) }
                }
            }
            let metaDict = JSONField.dict(md["imageMeta"])
            let meta: MessageImageMeta? = metaDict.isEmpty ? nil : MessageImageMeta(
                prompt: JSONField.string(metaDict["prompt"]),
                model: JSONField.string(metaDict["model"]),
                size: JSONField.string(metaDict["size"]),
                negativePrompt: JSONField.string(metaDict["negativePrompt"]),
                caption: JSONField.string(metaDict["caption"], default: "剧情配图")
            )
            let alts = JSONField.list(md["alternatives"]).map { JSONField.string($0) }
            let idx = JSONField.int(md["alternativeIndex"], default: 0)
            msgs.append(ChatMessage(
                id: JSONField.string(md["id"], default: UUID().uuidString),
                role: JSONField.string(md["role"], default: "assistant"),
                content: JSONField.string(md["content"]),
                createdAt: JSONField.string(md["createdAt"], default: created),
                imageURLs: imgs,
                imageRefs: refs,
                imageMeta: meta,
                excludeFromContext: JSONField.bool(md["excludeFromContext"]),
                alternatives: alts,
                alternativeIndex: idx
            ))
        }
        let mvu = JSONField.dict(s["mvu"])
        let statData = JSONField.dict(mvu["statData"])
        return SessionItem(
            id: id,
            characterId: charId,
            title: JSONField.string(s["title"]),
            createdAt: created,
            updatedAt: updated,
            messages: msgs,
            isArchived: archived,
            mvuStatData: statData,
            modelId: JSONField.string(s["modelId"]),
            presetId: JSONField.string(s["presetId"])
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
        selectedCharacterId = item.characterId
        selectedSessionKey = item.key
        sidebarSelection = "sess:\(item.key)"
        cardDetailId = nil
        mainTab = .chat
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

    private func isLocalBaseURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return lower.contains("localhost") || lower.contains("127.0.0.1") || lower.contains("[::1]")
    }

    func hasStoredAPIKey(for providerId: String) -> Bool {
        if let env = ProcessInfo.processInfo.environment["ATELIER_API_KEY"], !env.isEmpty { return true }
        return !(NativeSecretFile.read(nativeSecretURL, account: "provider:\(providerId)") ?? "").isEmpty
    }

    func apiKeyForProviderID(_ providerId: String) -> String {
        if let env = ProcessInfo.processInfo.environment["ATELIER_API_KEY"], !env.isEmpty { return env }
        return NativeSecretFile.read(nativeSecretURL, account: "provider:\(providerId)") ?? ""
    }

    private func resolveAPIKey(for provider: ProviderConfig) -> String {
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
            guard NativeSecretFile.save(nativeSecretURL, account: "provider:\(cleaned.id)", secret: key) else {
                statusBanner = "保存通道失败：无法写入本地 Key 文件。"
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
        _ = NativeSecretFile.delete(nativeSecretURL, account: "provider:\(removed.id)")
        statusBanner = "已删除 API 通道：\(removed.name)"
        return true
    }

    private func validateProviderAndKey() -> (ProviderConfig, String, String)? {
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
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sendMessage(text)
    }

    func sendMessage(_ rawText: String, extraInstruction: String = "") {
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
        guard let character = currentCharacter else {
            statusBanner = "当前没有可用人物卡。"
            return
        }
        guard let (provider, model, key) = validateProviderAndKey() else { return }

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
        _ = persistSession(key: session.key)
        draftText = ""
        let built = PromptBuilder.build(
            card: character,
            preset: currentPreset,
            userName: personaName,
            history: updated.messages,
            contextLength: contextLength,
            extraInstruction: extraInstruction
        )
        beginGeneration(
            sessionKey: session.key,
            target: .append,
            prompt: built,
            provider: provider,
            model: model,
            apiKey: key
        )
    }

    func regenerateLast(extraInstruction: String = "") {
        guard !isGenerating else { return }
        guard let session = currentSession, !session.isArchived else {
            statusBanner = "归档会话只读，无法重新生成。"
            return
        }
        guard let assistantIndex = session.messages.lastIndex(where: { $0.role == "assistant" && !$0.excludeFromContext }) else {
            statusBanner = "最后一条不是角色回复，无法重新生成。"
            return
        }
        guard let character = currentCharacter else { return }
        guard let (provider, model, key) = validateProviderAndKey() else { return }

        let history = session.messages.enumerated().filter { $0.offset != assistantIndex }.map { $0.element }
        let built = PromptBuilder.build(
            card: character,
            preset: currentPreset,
            userName: personaName,
            history: history,
            contextLength: contextLength,
            extraInstruction: extraInstruction
        )
        beginGeneration(
            sessionKey: session.key,
            target: .regenerate(messageIndex: assistantIndex),
            prompt: built,
            provider: provider,
            model: model,
            apiKey: key
        )
    }

    private func beginGeneration(
        sessionKey: String,
        target: GenerationTarget,
        prompt: PromptBuilder.Result,
        provider: ProviderConfig,
        model: String,
        apiKey: String
    ) {
        let preset = currentPreset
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
        } else {
            // OpenAI 兼容接口：沿用 meta.json 的 thinkingMode（effort / thinking）。
            reasoningMode = thinkingMode
            reasoningEffort = level.apiEffort
            thinkingBudget = level.thinkingBudget
        }
        let cfg = ChatStreamConfig(
            provider: provider,
            apiKey: apiKey,
            model: model,
            temperature: preset?.temperature ?? 0.85,
            topP: preset?.topP ?? 0.95,
            maxTokens: nil,
            stream: streaming,
            reasoningMode: reasoningMode,
            reasoningEffort: reasoningEffort,
            thinkingBudget: thinkingBudget
        )
        isGenerating = true
        streamingText = ""
        streamBuffer = ""
        lastStreamPublish = .distantPast
        statusBanner = nil
        promptSummary = PromptSummary(
            messageCount: prompt.messages.count,
            systemPromptChars: prompt.systemPromptChars,
            matchedLoreTitles: prompt.matchedLoreTitles,
            droppedHistoryCount: prompt.droppedHistoryCount,
            model: model,
            generatedAt: FormattingHelpers.nowISO(),
            streamed: streaming,
            thinking: level == .off ? "关闭" : "\(level.rawValue)（\(reasoningMode ?? "-")）"
        )

        generationTask = Task { [weak self] in
            guard let self else { return }
            do {
                if cfg.stream {
                    let stream = ChatEngine.stream(config: cfg, messages: prompt.messages)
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
                    self.finishGeneration(sessionKey: sessionKey, target: target, text: full, stopped: false)
                } else {
                    let full = try await ChatEngine.complete(config: cfg, messages: prompt.messages)
                    if Task.isCancelled { throw CancellationError() }
                    self.streamBuffer = full
                    self.flushStreamText()
                    guard !full.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw ChatEngineError.emptyResponse
                    }
                    self.finishGeneration(sessionKey: sessionKey, target: target, text: full, stopped: false)
                }
            } catch is CancellationError {
                self.flushStreamText()
                self.finishGeneration(sessionKey: sessionKey, target: target, text: self.streamBuffer, stopped: true)
            } catch let urlError as URLError where urlError.code == .cancelled {
                self.flushStreamText()
                self.finishGeneration(sessionKey: sessionKey, target: target, text: self.streamBuffer, stopped: true)
            } catch {
                                self.flushStreamText()
                let partial = self.streamBuffer
                if partial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.isGenerating = false
                    self.generationTask = nil
                    self.streamingText = ""
                    self.streamBuffer = ""
                    self.statusBanner = "生成失败：\(error.localizedDescription)"
                } else {
                    self.finishGeneration(sessionKey: sessionKey, target: target, text: partial, stopped: false)
                    self.statusBanner = "生成中断，已保留已生成内容：\(error.localizedDescription)"
                }
            }
        }
    }

    private func absorbStreamDelta(_ delta: String) {
        streamBuffer += delta
        let now = Date()
        if now.timeIntervalSince(lastStreamPublish) >= 0.05 {
            streamingText = streamBuffer
            lastStreamPublish = now
        }
    }

    private func flushStreamText() {
        if streamingText != streamBuffer { streamingText = streamBuffer }
    }

    func stopGenerating() {
        generationTask?.cancel()
    }

    private func finishGeneration(sessionKey: String, target: GenerationTarget, text: String, stopped: Bool) {
        defer {
            isGenerating = false
            generationTask = nil
            streamingText = ""
            streamBuffer = ""
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            statusBanner = stopped ? "已停止生成。" : "模型没有返回任何正文内容。"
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
                    createdAt: now
                ))
                generatedMessageId = newId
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
                s.messages[messageIndex] = targetMsg
                generatedMessageId = targetMsg.id
                didApply = true
            }
            s.updatedAt = now
        }
        guard didApply else { return }
        _ = persistSession(key: sessionKey)
        if stopped {
            statusBanner = "已停止生成，已保留已生成内容。"
        } else if galleryAutoIllustrate, let anchorId = generatedMessageId {
            Task { [weak self] in
                await self?.generateGalleryImage(auto: true, anchorMessageId: anchorId)
            }
        }
    }

    func switchAlternative(step: Int) {
        guard !isGenerating, let s = currentSession, !s.isArchived,
              let idx = s.messages.lastIndex(where: { $0.role == "assistant" && !$0.excludeFromContext }) else { return }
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
        statusBanner = "已切换到版本 \(next + 1)/\(msg.alternatives.count)"
    }

    func copyLastAssistant() -> Bool {
        guard let msg = lastAssistantMessage else { return false }
        let shown = MessageTextSanitizer.displayText(msg.content)
        guard !shown.isEmpty else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(shown, forType: .string)
        statusBanner = "已复制最后一条角色回复。"
        return true
    }

    @discardableResult
    func seedGreeting(_ greeting: String? = nil) -> Bool {
        guard !isGenerating, let s = currentSession, !s.isArchived, s.messages.isEmpty else { return false }
        let raw = greeting ?? currentCharacter?.firstMessage ?? ""
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let now = FormattingHelpers.nowISO()
        let msg = ChatMessage(id: "msg-\(UUID().uuidString.lowercased())", role: "assistant", content: text, createdAt: now)
        mutateSession(key: s.key) { session in
            session.messages = [msg]
            session.updatedAt = now
        }
        _ = persistSession(key: s.key)
        statusBanner = "已载入开场白，可以开始对话了。"
        return true
    }

    private func mutateSession(key: String, _ body: (inout SessionItem) -> Void) {
        guard let idx = sessions.firstIndex(where: { $0.key == key }) else { return }
        body(&sessions[idx])
    }

    @discardableResult
    private func persistSession(key: String) -> Bool {
        guard let session = sessions.first(where: { $0.key == key }), !session.isArchived else { return false }
        guard let path = sessionFilePathByKey[key], var fileDict = rawFileDicts[path],
              var current = fileDict["current"] as? [String: Any],
              JSONField.string(current["id"]) == session.id else {
            statusBanner = "存档写入失败：找不到对应的磁盘分片。"
            return false
        }
        var oldById: [String: [String: Any]] = [:]
        for raw in JSONField.list(current["messages"]) {
            if let md = raw as? [String: Any] {
                let mid = JSONField.string(md["id"])
                if !mid.isEmpty { oldById[mid] = md }
            }
        }
        var newMessages: [[String: Any]] = []
        for msg in session.messages {
            var d = oldById[msg.id] ?? ["id": msg.id, "role": msg.role, "createdAt": msg.createdAt]
            d["role"] = msg.role
            d["content"] = msg.content
            if d["createdAt"] == nil { d["createdAt"] = msg.createdAt }
            if !msg.imageRefs.isEmpty { d["images"] = msg.imageRefs }
            if let meta = msg.imageMeta {
                d["imageMeta"] = [
                    "prompt": meta.prompt,
                    "model": meta.model,
                    "size": meta.size,
                    "negativePrompt": meta.negativePrompt,
                    "caption": meta.caption
                ]
            }
            if msg.excludeFromContext { d["excludeFromContext"] = true }
            if msg.role == "assistant" {
                if msg.alternatives.isEmpty {
                    d.removeValue(forKey: "alternatives")
                    d.removeValue(forKey: "alternativeIndex")
                } else {
                    d["alternatives"] = msg.alternatives
                    d["alternativeIndex"] = msg.versionIndex
                }
            }
            newMessages.append(d)
        }
        current["messages"] = newMessages
        current["updatedAt"] = FormattingHelpers.nowISO()
        if !session.title.isEmpty { current["title"] = session.title }
        if !session.modelId.isEmpty { current["modelId"] = session.modelId }
        fileDict["current"] = current
        do {
            let data = try JSONSerialization.data(withJSONObject: fileDict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            rawFileDicts[path] = fileDict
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

    /// 供界面调用：启动后台配图任务，支持在绘制过程中取消。
    func startGalleryGeneration(
        auto: Bool = false,
        anchorMessageId: String? = nil,
        reusePrompt: String? = nil,
        replaceMessageId: String? = nil
    ) {
        guard galleryTask == nil, !isGeneratingImage else {
            if !auto { galleryNotice = "当前已有配图正在绘制，可先点击「停止绘制」。" }
            return
        }
        galleryTask = Task { [weak self] in
            await self?.generateGalleryImage(auto: auto, anchorMessageId: anchorMessageId, reusePrompt: reusePrompt, replaceMessageId: replaceMessageId)
            self?.galleryTask = nil
        }
    }

    func cancelGalleryGeneration() {
        guard let task = galleryTask else { return }
        task.cancel()
        galleryTask = nil
        galleryNotice = "正在取消绘制…"
    }

    /// 生成一张 API 配图：写入 media/<file>，并在当前会话追加 excludeFromContext 的独立配图消息（或原地重绘指定配图）。
    func generateGalleryImage(
        auto: Bool = false,
        anchorMessageId: String? = nil,
        reusePrompt: String? = nil,
        replaceMessageId: String? = nil
    ) async {
        guard !isGeneratingImage else {
            if !auto { galleryNotice = "当前已有配图正在绘制，请稍候…" }
            return
        }
        guard let session = currentSession, !session.isArchived else {
            if !auto { galleryError = "请选择一个进行中的会话再生成配图。" }
            return
        }
        ensureGalleryModelSelection()
        let modelName = galleryModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelName.isEmpty, let provider = providers.first(where: { $0.models.contains(modelName) }) ?? providerForModel(modelName) else {
            if !auto { galleryError = "请先在设置 → 模型与 API 添加可用的生图模型。" }
            return
        }
        let key = resolveAPIKey(for: provider)
        if provider.protocolName.lowercased() != "ollama" && key.trimmingCharacters(in: .whitespaces).isEmpty && !isLocalBaseURL(provider.baseURL) {
            if !auto { galleryError = "未找到 API 密钥。请在设置 → 模型与 API 填入该通道的 API Key。" }
            return
        }

        let replaceMsg = replaceMessageId.flatMap { id in session.messages.first(where: { $0.id == id && !$0.imageURLs.isEmpty }) }
        let anchorMsg: ChatMessage? = {
            if replaceMessageId != nil, let m = replaceMsg { return m }
            if let id = anchorMessageId, let m = session.messages.first(where: { $0.id == id && !$0.excludeFromContext }) { return m }
            return session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext && !$0.content.isEmpty })
                ?? session.messages.last(where: { $0.role == "assistant" && !$0.excludeFromContext })
        }()
        let anchorContent = anchorMsg?.content
        let sceneRaw = anchorMsg?.content ?? currentCharacter?.scenario ?? currentCharacter?.description ?? ""
        let sceneText = GalleryEngine.stripSceneText(sceneRaw)
        let characterName = currentCharacter?.name ?? "角色"
        let customInstruction = galleryPrompt.trimmingCharacters(in: .whitespacesAndNewlines)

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
            return
        }
        let merged = GalleryEngine.mergePrompt(plan: plan, stylePrompt: galleryStylePrompt, negativePrompt: galleryNegativePrompt)
        let caption = plan.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "剧情配图" : String(plan.caption.prefix(30))
        let finalSize = GalleryEngine.sizes.contains(gallerySize) ? gallerySize : "1024x1024"
        let finalQuality = galleryQuality == "默认" ? "" : galleryQuality

        do {
            let generated = try await GalleryEngine.generate(
                provider: provider,
                model: modelName,
                apiKey: key,
                prompt: merged.prompt,
                size: finalSize,
                quality: finalQuality
            )
            guard let live = sessions.first(where: { $0.key == session.key }), !live.isArchived else { return }
            if let anchorId = anchorMsg?.id, anchorId != (replaceMessageId ?? ""),
               let liveAnchor = live.messages.first(where: { $0.id == anchorId }),
               liveAnchor.content != anchorContent {
                if !auto { galleryError = "生成期间原剧情已变更，这张配图已丢弃。" }
                return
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
            if replaceMessageId == nil { galleryPrompt = "" }
            galleryError = nil
            if !auto { galleryNotice = "已生成配图「\(caption)」并保存到本地 media。" }
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                galleryError = nil
                galleryNotice = auto ? nil : "已取消绘制。"
                return
            }
            galleryNotice = nil
            galleryError = "配图生成失败：\(error.localizedDescription)"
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

    func applyAppearance() {
        switch appearanceChoice {
        case "浅色": NSApp.appearance = NSAppearance(named: .aqua)
        case "深色": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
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
    @MainActor
    static func run() -> Int32 {
        var total = 0
        var failures = 0
        func check(_ cond: Bool, _ name: String) {
            total += 1
            print("[\(cond ? "PASS" : "FAIL")] \(name)")
            if !cond { failures += 1 }
        }
        let store = Store()
        check(store.loadError == nil, "无加载错误: \(store.loadError ?? "ok")")
        check(store.characters.count >= 2, "读取到至少 2 张真实角色卡（实际 \(store.characters.count)）")
        check(store.sessions.count >= 2, "读取到真实会话（实际 \(store.sessions.count)）")
        check(!store.models.isEmpty && store.models.contains(store.activeModel), "模型列表含当前激活模型 \(store.activeModel)")
        check(!store.personaName.isEmpty, "读取到人格名称 \(store.personaName)")
        check(store.characters.contains(where: { $0.loreEntries.count > 0 }), "角色内嵌世界书条目已解析")
        let resolvedAvatars = store.characters.compactMap { $0.avatarURL }
        check(!resolvedAvatars.isEmpty && resolvedAvatars.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "头像 media:// 路径解析到真实图片文件")
        check(store.currentSession != nil && store.currentPreset != nil, "当前会话与预设已从磁盘分片解析（\(store.currentPreset?.name ?? "无")）")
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
        check(sys.contains("龙飞") && sys.contains("阿雨") && sys.contains("保持克制") && !sys.contains("{{"), "宏 {{char}}/{{user}}、角色设定与作者注均已进入系统提示词")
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
        check((streamingBody["stream"] as? Bool) == true && (streamingBody["model"] as? String) == "fixture-model" && (streamingBody["reasoning_effort"] as? String) == "high" && streamingBody["temperature"] == nil, "OpenAI 流式 + 思考等级请求体（reasoning_effort 且省略 temperature）")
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
        let silentModel = store.currentModelForSession
        if let otherModel = store.models.first(where: { $0 != silentModel }) {
            // 模拟对话栏残留的旧横幅，换模型后应被清除且不产生新提示。
            store.statusBanner = "旧状态提示"
            store.setModelForCurrentSession(otherModel)
            check(store.currentModelForSession == otherModel && store.statusBanner == nil,
                  "切换模型无感：清除旧横幅且不产生对话栏状态提示")
            store.setModelForCurrentSession(silentModel)
        } else {
            check(true, "单模型环境：无其他模型可切换，跳过静默换模型检查")
        }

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
