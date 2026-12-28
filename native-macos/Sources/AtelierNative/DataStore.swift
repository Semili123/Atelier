import AppKit
import Foundation
import Security
import SwiftUI

enum SidebarMode: String, CaseIterable {
    case play = "游玩"
    case cards = "卡片"
}

enum MainContentTab: String, CaseIterable {
    case chat = "对话"
    case gallery = "画廊"
}

enum InspectorTab: String {
    case status = "酒馆状态"
    case session = "本局设置"
}

/// 原生样品专属钥匙串条目（service 与 Tauri 正式版隔离，绝不修改正式版写入的 com.atelier.mac 条目）。
enum NativeKeychain {
    static let service = "com.atelier.native-sample"

    static func read(account: String, service: String = service) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(account: String, secret: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let data = Data(secret.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "Atelier Native 样品 API Key"
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    @discardableResult
    static func delete(account: String, service: String = service) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    /// 只读正式版 `com.atelier.mac` 中已保存的 Key，并复制到原生版自己的条目；不修改正式版条目。
    static func importLegacyKey(providerId: String) -> Bool {
        let legacyService = "com.atelier.mac"
        let accounts = ["provider:\(providerId)", "api_key"]
        for account in accounts {
            if let secret = read(account: account, service: legacyService), !secret.isEmpty {
                return save(account: "provider:\(providerId)", secret: secret)
            }
        }
        return false
    }
}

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
    @Published var sidebarMode: SidebarMode = .play
    @Published var mainTab: MainContentTab = .chat
    @Published var inspectorTab: InspectorTab = .status
    @Published var sidebarSelection: String? = nil
    @Published var selectedSessionKey: String? = nil
    @Published var selectedCharacterId: String? = nil
    @Published var cardDetailId: String? = nil
    @Published var showInspector: Bool = true
    @Published var showCommandPalette: Bool = false
    @Published var showDiceSheet: Bool = false
    @Published var settingsTab: String = "model"
    @Published var focusMode: Bool = false
    @Published var sidebarQuery: String = ""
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
        case regenerate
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
                for m in pModels where !modelSet.contains(m) { modelSet.append(m) }
                parsedProviders.append(ProviderConfig(
                    id: pid,
                    name: JSONField.string(p["name"], default: "接口"),
                    protocolName: JSONField.string(p["protocol"], default: "openai"),
                    baseURL: JSONField.string(p["baseUrl"]),
                    models: pModels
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
                guard let p = raw as? [String: Any] else { return nil }
                let id = JSONField.string(p["id"])
                guard !id.isEmpty else { return nil }
                return QuickPhrase(id: id, name: JSONField.string(p["name"], default: "短语"), text: JSONField.string(p["text"]))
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
            for (_, val) in md {
                if let str = val as? String, str.hasPrefix("media://"), let u = resolveMediaURL(str), !imgs.contains(u) {
                    imgs.append(u)
                }
            }
            let alts = JSONField.list(md["alternatives"]).map { JSONField.string($0) }
            let idx = JSONField.int(md["alternativeIndex"], default: 0)
            msgs.append(ChatMessage(
                id: JSONField.string(md["id"], default: UUID().uuidString),
                role: JSONField.string(md["role"], default: "assistant"),
                content: JSONField.string(md["content"]),
                createdAt: JSONField.string(md["createdAt"], default: created),
                imageURLs: imgs,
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
        guard let url = url else { return nil }
        let key = "\(url.path)#\(Int(maxPixel))"
        if let cached = imageCache[key] { return cached }
        let img = NSImage.loadResized(from: url, maxPixel: maxPixel)
        if let img = img { imageCache[key] = img }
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
            guard setActiveProvider(providerId) else { return false }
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
        statusBanner = "当前会话模型已切换为 \(target)"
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
        currentSession?.messages.last(where: { $0.role == "assistant" })
    }

    var isLastMessageAssistant: Bool {
        currentSession?.messages.last?.role == "assistant"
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
        let own = sessions.filter { $0.characterId == card.id }
        if currentSession?.characterId != card.id, let firstSess = own.first(where: { !$0.isArchived }) ?? own.first {
            selectedSessionKey = firstSess.key
            sidebarSelection = "sess:\(firstSess.key)"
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

    func hasStoredAPIKey() -> Bool {
        guard let pid = currentProvider?.id else { return false }
        return hasStoredAPIKey(for: pid)
    }

    @discardableResult
    func saveAPIKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pid = currentProvider?.id, !trimmed.isEmpty else { return false }
        return NativeSecretFile.save(nativeSecretURL, account: "provider:\(pid)", secret: trimmed)
    }

    /// 仅在用户主动点击「读取旧版 Key」时访问一次系统钥匙串，把找到的 Key 复制进本地文件。
    @discardableResult
    func importLegacyAPIKey() -> Bool {
        guard let pid = currentProvider?.id else { return false }
        return importLegacyAPIKey(providerId: pid)
    }

    @discardableResult
    func importLegacyAPIKey(providerId: String) -> Bool {
        let accounts = ["provider:\(providerId)", "api_key"]
        let services = ["com.atelier.mac", NativeKeychain.service]
        for service in services {
            for account in accounts {
                if let secret = NativeKeychain.read(account: account, service: service), !secret.isEmpty {
                    return NativeSecretFile.save(nativeSecretURL, account: "provider:\(providerId)", secret: secret)
                }
            }
        }
        return false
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
        let models = provider.models.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !provider.id.isEmpty, !name.isEmpty, !base.isEmpty, !proto.isEmpty, !models.isEmpty else {
            statusBanner = "请填写通道名称、Base URL、协议，以及至少一个模型。"
            return false
        }
        let cleaned = ProviderConfig(id: provider.id, name: name, protocolName: proto, baseURL: base, models: models)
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
            newActiveModel = activeProvider.models.first ?? newActiveModel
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
    func setActiveProvider(_ providerId: String) -> Bool {
        guard let p = providers.first(where: { $0.id == providerId }) else { return false }
        guard p.id != activeProviderId else { return true }
        let newModel = p.models.first ?? activeModel
        guard persistProviders(providers, activeProviderId: p.id, activeModel: newModel) else { return false }
        activeProviderId = p.id
        activeModel = newModel
        providerName = p.name
        rebuildModels()
        applyActiveProviderModelToCurrentSession(p)
        statusBanner = "当前 API 通道已切换为 \(p.name)"
        return true
    }

    private func applyActiveProviderModelToCurrentSession(_ provider: ProviderConfig) {
        guard let session = currentSession, !session.isArchived, !isGenerating, let first = provider.models.first else { return }
        if !provider.models.contains(session.modelId), session.modelId != first {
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
            newActiveModel = activeProvider.models.first ?? newActiveModel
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
        if command.rewrite, isLastMessageAssistant {
            regenerateLast(extraInstruction: command.prompt)
            return
        }
        let text = command.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !command.name.isEmpty else { return }
        sendMessage(text.isEmpty ? "（\(command.name)）" : text, extraInstruction: command.prompt)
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
        guard session.messages.last?.role == "assistant" else {
            statusBanner = "最后一条不是角色回复，无法重新生成。"
            return
        }
        guard let character = currentCharacter else { return }
        guard let (provider, model, key) = validateProviderAndKey() else { return }

        let history = Array(session.messages.dropLast())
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
            target: .regenerate,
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
        mutateSession(key: sessionKey) { s in
            guard !s.isArchived else { return }
            switch target {
            case .append:
                s.messages.append(ChatMessage(
                    id: "msg-\(UUID().uuidString.lowercased())",
                    role: "assistant",
                    content: cleaned,
                    createdAt: now
                ))
                didApply = true
            case .regenerate:
                guard let idx = s.messages.indices.last, s.messages[idx].role == "assistant" else { return }
                var targetMsg = s.messages[idx]
                var alts = targetMsg.alternatives.isEmpty ? [targetMsg.content] : targetMsg.alternatives
                alts.append(cleaned)
                targetMsg.alternatives = alts
                targetMsg.alternativeIndex = alts.count - 1
                targetMsg.content = cleaned
                s.messages[idx] = targetMsg
                didApply = true
            }
            s.updatedAt = now
        }
        guard didApply else { return }
        _ = persistSession(key: sessionKey)
        if stopped {
            statusBanner = "已停止生成，已保留已生成内容。"
        }
            }

    func switchAlternative(step: Int) {
        guard !isGenerating, let s = currentSession, !s.isArchived, let idx = s.messages.indices.last else { return }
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
        guard let msg = lastAssistantMessage, !msg.content.isEmpty else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(msg.content, forType: .string)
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

    // MARK: - 原生系统集成（外观 / 数据目录 / 导出副本）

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
        check(!store.quickPhrases.isEmpty && !store.runnableQuickCommands.isEmpty, "快捷短语与快捷指令已从 library.json 读取（\(store.quickPhrases.count)/\(store.runnableQuickCommands.count)）")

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
