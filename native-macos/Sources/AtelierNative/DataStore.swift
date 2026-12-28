import AppKit
import Foundation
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

@MainActor
final class Store: ObservableObject {
    // 外部只读数据源路径
    let dataDirectory: URL
    var shardsDirectory: URL { dataDirectory.appendingPathComponent("shards") }

    @Published var characters: [CharacterCard] = []
    @Published var sessions: [SessionItem] = []
    @Published var presets: [PresetInfo] = []
    @Published var quickCommands: [QuickCommand] = []
    @Published var models: [String] = []
    @Published var activeModel: String = ""
    @Published var providerName: String = "自定义"
    @Published var personaName: String = "玩家"
    @Published var temperatureDefault: Double = 0.8
    @Published var contextLength: Int = 16384
    @Published var deepThinkingDefault: Bool = false
    @Published var activePresetId: String = ""
    @Published var loadError: String? = nil
    @Published var lastLoadedAt: Date = Date()

    // 界面选择状态（全部仅存内存，绝不写回分片）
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
    @Published var draftText: String = ""
    @Published var statusBanner: String? = nil

    // 外观与本局样品设置（仅内存）
    @Published var appearanceChoice: String = "跟随系统"
    @Published var fontSize: Double = 15
    @Published var useSerifFont: Bool = true
    @Published var showDialogueHighlight: Bool = true
    @Published var selectedModel: String = ""
    @Published var sessionCandidateMode: String = "少量候选"
    @Published var sessionPresetId: String = ""
    @Published var stageEnabled: Bool = false
    @Published var bgModelChoice: String = "跟随前台模型"
    @Published var autoMvuSettle: Bool = false
    @Published var quickOptionsEnabled: Bool = false
    @Published var autoCheckDice: Bool = true
    @Published var enableDamping: Bool = true

    // 本地预览消息（键为 sessionKey，只存在于内存，退出即消失）
    @Published var localMessages: [String: [ChatMessage]] = [:]
    @Published var localMvuOverrides: [String: [String: Any]] = [:]

    private var imageCache: [String: NSImage] = [:]
    private(set) var allProviders: [[String: Any]] = []

    init() {
        let custom = ProcessInfo.processInfo.environment["ATELIER_DATA_DIR"]
        self.dataDirectory = custom.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.atelier.mac")
        loadFromDisk()
    }

    func reloadFromDisk() {
        loadFromDisk()
        statusBanner = "已重新读取磁盘分片（只读）"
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
            let providers = JSONField.list(meta["providers"]).compactMap { $0 as? [String: Any] }
            allProviders = providers
            let activeProviderId = JSONField.string(settings["activeProviderId"])
            let activeProvider = providers.first(where: { JSONField.string($0["id"]) == activeProviderId }) ?? providers.first
            providerName = activeProvider.flatMap { JSONField.string($0["name"]) }.flatMap { $0.isEmpty ? nil : $0 } ?? "默认接口"
            var modelSet: [String] = []
            for p in providers {
                for m in JSONField.list(p["models"]) {
                    let name = JSONField.string(m)
                    if !name.isEmpty && !modelSet.contains(name) { modelSet.append(name) }
                }
            }
            let am = JSONField.string(settings["activeModel"], default: "默认模型")
            if !modelSet.contains(am) { modelSet.insert(am, at: 0) }
            models = modelSet
            activeModel = am
            if selectedModel.isEmpty { selectedModel = am }
            temperatureDefault = JSONField.double(settings["temperature"], default: 0.8)
            contextLength = Int(JSONField.double(settings["contextLength"], default: 16384))
            deepThinkingDefault = JSONField.bool(settings["deepThinking"])
            let initialTheme = JSONField.string(settings["themeMode"])
            if appearanceChoice == "跟随系统" {
                if initialTheme == "dark" { appearanceChoice = "深色" }
                else if initialTheme == "light" { appearanceChoice = "浅色" }
            }

            let libURL = shardsDirectory.appendingPathComponent("library.json")
            let libData = try Data(contentsOf: libURL)
            let lib = (try JSONSerialization.jsonObject(with: libData) as? [String: Any]) ?? [:]
            presets = JSONField.list(lib["presets"]).compactMap { raw in
                guard let p = raw as? [String: Any] else { return nil }
                let id = JSONField.string(p["id"])
                if id.isEmpty { return nil }
                return PresetInfo(
                    id: id,
                    name: JSONField.string(p["name"], default: "预设"),
                    temperature: JSONField.double(p["temperature"], default: 0.8),
                    systemPrompt: JSONField.string(p["systemPrompt"]),
                    authorNote: JSONField.string(p["authorNote"])
                )
            }
            quickCommands = JSONField.list(lib["quickCommands"]).compactMap { raw in
                guard let q = raw as? [String: Any] else { return nil }
                return QuickCommand(
                    id: JSONField.string(q["id"], default: UUID().uuidString),
                    name: JSONField.string(q["name"], default: "快捷指令"),
                    prompt: JSONField.string(q["prompt"]).isEmpty ? JSONField.string(q["text"]) : JSONField.string(q["prompt"])
                )
            }
            let defaultPersonaId = JSONField.string(lib["defaultPersonaId"])
            let personas = JSONField.list(lib["userPersonas"]).compactMap { $0 as? [String: Any] }
            personaName = (personas.first(where: { JSONField.string($0["id"]) == defaultPersonaId }) ?? personas.first)
                .map { JSONField.string($0["name"], default: "玩家") } ?? "玩家"

            activePresetId = JSONField.string(meta["activePresetId"])
            sessionPresetId = sessionPresetId.isEmpty ? activePresetId : sessionPresetId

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
            for url in sessFiles {
                guard let data = try? Data(contentsOf: url),
                      let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let charId = JSONField.string(dict["characterId"])
                if let cur = dict["current"] as? [String: Any] {
                    loadedSessions.append(parseSession(cur, charId: charId, archived: false))
                }
                for item in JSONField.list(dict["archived"]) {
                    if let s = item as? [String: Any] {
                        loadedSessions.append(parseSession(s, charId: charId, archived: true))
                    }
                }
            }
            sessions = loadedSessions.sorted { $0.createdAt > $1.createdAt }

            // 选定初始会话：优先当前激活角色且消息最多的会话，确保打开样品即看到正文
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
            lastLoadedAt = Date()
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
            msgs.append(ChatMessage(
                id: JSONField.string(md["id"], default: UUID().uuidString),
                role: JSONField.string(md["role"], default: "assistant"),
                content: JSONField.string(md["content"]),
                createdAt: JSONField.string(md["createdAt"], default: created),
                isLocalPreview: false,
                imageURLs: imgs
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
            mvuEnabled: JSONField.bool(mvu["enabled"], default: !statData.isEmpty),
            modelId: JSONField.string(s["modelId"])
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

    func character(for session: SessionItem) -> CharacterCard? {
        characters.first(where: { $0.id == session.characterId })
    }

    func messagesForCurrent() -> [ChatMessage] {
        guard let key = selectedSessionKey else { return [] }
        let base = currentSession?.messages ?? []
        let extra = localMessages[key] ?? []
        return base + extra
    }

    func selectSession(_ item: SessionItem) {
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

    func previewGreeting() {
        guard let card = currentCharacter else { return }
        let key: String
        if let s = currentSession { key = s.key } else { key = "local-\(card.id)" }
        var list = localMessages[key] ?? []
        guard list.isEmpty else { return }
        let greeting = card.firstMessage.isEmpty ? card.allGreetings.first ?? "" : card.firstMessage
        list.append(ChatMessage(id: "preview-\(UUID().uuidString)", role: "assistant", content: greeting, createdAt: ISO8601DateFormatter().string(from: Date()), isLocalPreview: true, imageURLs: []))
        localMessages[key] = list
        statusBanner = "已载入开场白进行本地预览（不写入磁盘存档）"
    }

    func appendLocalMessage(_ content: String, role: String = "user") {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let key: String
        if let s = currentSession { key = s.key } else if let cid = selectedCharacterId { key = "local-\(cid)" } else { return }
        var list = localMessages[key] ?? []
        list.append(ChatMessage(id: "local-\(UUID().uuidString)", role: role, content: trimmed, createdAt: ISO8601DateFormatter().string(from: Date()), isLocalPreview: true, imageURLs: []))
        localMessages[key] = list
        draftText = ""
        statusBanner = "已添加到本地预览流（样品模式不写回存档、不调用付费 API）"
    }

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
        // 从原始分片读出该角色原始 JSON，写进用户指定的新路径（绝不动原文件）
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

extension SessionItem {
    var key: String { "\(isArchived ? "arch" : "cur"):\(id)" }
}

enum SelfTest {
    @MainActor
    static func run() -> Int32 {
        var failures = 0
        func check(_ cond: Bool, _ name: String) {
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
        check(FeatureConsolidation.relocations.count == 14, "14 个旧页签全部有明确去向映射")
        check(Set(FeatureConsolidation.relocations.map { $0.legacyTabId }).count == 14, "映射表 legacyTabId 无重复")

        // 测试本地预览只改内存，不改分片文件
        let sessFile = store.shardsDirectory.appendingPathComponent("sessions")
        let before = try? FileManager.default.attributesOfItem(atPath: sessFile.path)[.modificationDate] as? Date
        store.previewGreeting()
        let after = try? FileManager.default.attributesOfItem(atPath: sessFile.path)[.modificationDate] as? Date
        check(before == after, "本地预览不触碰磁盘分片目录修改时间")

        print(failures == 0 ? "SELF-TEST PASSED (10/10)" : "SELF-TEST FAILED: \(failures)")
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
