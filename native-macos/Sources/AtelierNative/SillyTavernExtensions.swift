import Foundation
import JavaScriptCore

// MARK: - SillyTavern manifest 解析

struct STExtensionManifest: Hashable {
    var displayName: String
    var js: String
    var css: String
    var author: String
    var version: String
    var homePage: String
    var loadingOrder: Int
    var requiresList: [String]
    var optionalList: [String]
    var dependencies: [String]
    var hooks: [String: String]
    var minimumClientVersion: String

    static func parse(_ dict: [String: Any]) -> STExtensionManifest? {
        let display = JSONField.string(dict["display_name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let js = JSONField.string(dict["js"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let css = JSONField.string(dict["css"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !display.isEmpty || !js.isEmpty || !css.isEmpty else { return nil }
        var hooks: [String: String] = [:]
        for (k, v) in JSONField.dict(dict["hooks"]) { hooks[k] = JSONField.string(v) }
        return STExtensionManifest(
            displayName: display,
            js: js,
            css: css,
            author: JSONField.string(dict["author"]),
            version: JSONField.string(dict["version"]),
            homePage: JSONField.string(dict["homePage"]).isEmpty ? JSONField.string(dict["homepage"]) : JSONField.string(dict["homePage"]),
            loadingOrder: JSONField.int(dict["loading_order"], default: 100),
            requiresList: JSONField.list(dict["requires"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
            optionalList: JSONField.list(dict["optional"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
            dependencies: JSONField.list(dict["dependencies"]).map { JSONField.string($0) }.filter { !$0.isEmpty },
            hooks: hooks,
            minimumClientVersion: JSONField.string(dict["minimum_client_version"])
        )
    }
}

enum STExtensionInstallerError: LocalizedError {
    case notFound(String)
    case invalidManifest(String)
    case badArchive(String)
    case tooLarge(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let m): return m
        case .invalidManifest(let m): return "manifest.json 无效：\(m)"
        case .badArchive(let m): return "扩展压缩包无法导入：\(m)"
        case .tooLarge(let m): return m
        }
    }
}

enum STExtensionInstaller {
    static func sanitizeFolderName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let scalars = trimmed.unicodeScalars.map { scalar -> Character in
            let ok = CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" || scalar == "."
            return ok ? Character(scalar) : "-"
        }
        var s = String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
        if s.isEmpty { s = "st-extension-\(UUID().uuidString.lowercased().prefix(6))" }
        return s
    }

    static func locateManifestRoot(in directory: URL) -> URL? {
        let fm = FileManager.default
        var queue: [(URL, Int)] = [(directory, 0)]
        while !queue.isEmpty {
            let (dir, depth) = queue.removeFirst()
            if fm.fileExists(atPath: dir.appendingPathComponent("manifest.json").path) { return dir }
            guard depth < 3 else { continue }
            let children = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            for child in children {
                let name = child.lastPathComponent
                if ["__MACOSX", "node_modules", ".git"].contains(name) { continue }
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir { queue.append((child, depth + 1)) }
            }
        }
        return nil
    }

    private static func zipEntryNames(_ zip: URL) throws -> [String] {
        // P1-15：改为 SafeArchive 带 20 秒超时与文件数上限的 unzip -Z1，避免无超时同步阻塞。
        do { return try SafeArchive.listEntries(zip: zip) }
        catch { throw STExtensionInstallerError.badArchive(error.localizedDescription) }
    }

    private static func extractZip(_ zip: URL, to destination: URL) throws {
        do { try SafeArchive.unzip(zip: zip, to: destination) }
        catch { throw STExtensionInstallerError.badArchive(error.localizedDescription) }
    }

    static func readManifest(root: URL) throws -> STExtensionManifest {
        let manifestURL = root.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw STExtensionInstallerError.invalidManifest("无法读取 manifest.json")
        }
        guard let manifest = STExtensionManifest.parse(dict) else {
            throw STExtensionInstallerError.invalidManifest("缺少 display_name / js / css 字段")
        }
        return manifest
    }

    /// 从目录或 zip 导入 SillyTavern 扩展：校验 manifest、复制文件到 data/extensions/<folder>、返回扩展记录。
    static func install(from url: URL, dataDirectory: URL) throws -> ExtensionInfo {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw STExtensionInstallerError.notFound("找不到扩展目录或压缩包：\(url.path)")
        }

        let staging = fm.temporaryDirectory.appendingPathComponent("fablewick-st-\(UUID().uuidString)")
        try? fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        var sourceRoot: URL
        if isDir.boolValue {
            guard let root = locateManifestRoot(in: url) else {
                throw STExtensionInstallerError.notFound("所选目录中找不到 manifest.json（SillyTavern 扩展目录需要包含 manifest.json）。")
            }
            sourceRoot = root
        } else {
            let extLower = url.pathExtension.lowercased()
            guard extLower == "zip" else {
                if extLower == "json", let d = try? Data(contentsOf: url),
                   let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    if (dict["type"] as? String) == "script" || (dict["content"] != nil && dict["display_name"] == nil && dict["js"] == nil) {
                        throw STExtensionInstallerError.invalidManifest("这是酒馆助手（JS-Slash-Runner）脚本库导出的脚本 JSON（type=script），依赖酒馆助手的网页运行环境，不能作为独立扩展导入。")
                    }
                    if dict["display_name"] != nil || dict["js"] != nil {
                        throw STExtensionInstallerError.invalidManifest("这是单独的 manifest.json 文件，请连同脚本一起放在文件夹或打包为 .zip 后导入。")
                    }
                    if dict["id"] != nil && dict["version"] != nil {
                        throw STExtensionInstallerError.invalidManifest("这是旧版 JSON 扩展文件，请通过「旧版 JSON 扩展」入口导入。")
                    }
                }
                throw STExtensionInstallerError.notFound("请选择 SillyTavern 扩展目录或 .zip 压缩包（也可选 .json 文件诊断格式）。")
            }
            let entries = try zipEntryNames(url)
            for entry in entries {
                if entry.hasPrefix("/") || entry.split(separator: "/").contains("..") {
                    throw STExtensionInstallerError.badArchive("压缩包包含不安全路径：\(entry)")
                }
            }
            let extracted = staging.appendingPathComponent("extracted")
            try extractZip(url, to: extracted)
            guard let root = locateManifestRoot(in: extracted) else {
                throw STExtensionInstallerError.notFound("压缩包内找不到 manifest.json。")
            }
            sourceRoot = root
        }

        let manifest = try readManifest(root: sourceRoot)
        if manifest.js.hasPrefix("/") || manifest.js.contains("..") {
            throw STExtensionInstallerError.invalidManifest("js 路径不合法：\(manifest.js)")
        }
        if !manifest.js.isEmpty {
            let jsURL = sourceRoot.appendingPathComponent(manifest.js)
            guard fm.fileExists(atPath: jsURL.path) else {
                throw STExtensionInstallerError.invalidManifest("manifest.js 指向的脚本不存在：\(manifest.js)")
            }
            let size = (try? fm.attributesOfItem(atPath: jsURL.path)[.size] as? NSNumber)?.intValue ?? 0
            if size > 2_500_000 { throw STExtensionInstallerError.tooLarge("扩展脚本超过 2.5 MB，暂不支持在兼容层加载。") }
        }

        let extensionsDir = dataDirectory.appendingPathComponent("extensions", isDirectory: true)
        try fm.createDirectory(at: extensionsDir, withIntermediateDirectories: true)
        let rawFolder = sourceRoot.lastPathComponent
        let folderName = sanitizeFolderName(rawFolder == "." || rawFolder.isEmpty ? manifest.displayName : rawFolder)
        let target = extensionsDir.appendingPathComponent(folderName, isDirectory: true)

        if sourceRoot.standardizedFileURL != target.standardizedFileURL {
            if fm.fileExists(atPath: target.path) { try? fm.removeItem(at: target) }
            try fm.copyItem(at: sourceRoot, to: target)
        }

        let id = "st-\(folderName.lowercased())"
        let descParts = [manifest.author.isEmpty ? "" : "作者 \(manifest.author)", manifest.version.isEmpty ? "" : "v\(manifest.version)", manifest.homePage].filter { !$0.isEmpty }
        let info = ExtensionInfo(
            id: id,
            name: manifest.displayName.isEmpty ? folderName : manifest.displayName,
            description: descParts.isEmpty ? "SillyTavern 扩展（manifest.json）" : "SillyTavern 扩展 · " + descParts.joined(separator: " · "),
            prompt: "",
            script: "",
            permissions: ["sillytavern-compat"],
            worldEntries: [],
            enabled: true,
            source: "sillytavern",
            version: manifest.version,
            author: manifest.author,
            homePage: manifest.homePage,
            installFolder: folderName,
            entryJS: manifest.js,
            entryCSS: manifest.css,
            loadingOrder: manifest.loadingOrder,
            manifestHooks: manifest.hooks,
            stRequires: manifest.requiresList,
            stOptional: manifest.optionalList,
            stDependencies: manifest.dependencies
        )
        return info
    }
}

// MARK: - SillyTavern 扩展兼容运行时（JavaScriptCore）

struct STExtensionDispatchResult {
    var text: String?
    var prompts: [String] = []
    /// 结构化的 setExtensionPrompt 注入：key / value / position / depth / role / scan
    var injections: [[String: Any]] = []
    var logs: [String] = []
    var error: String?
}

final class STExtensionInstance {
    let extensionId: String
    let folderURL: URL
    let entryJS: String
    let hooks: [String: String]
    private var context: JSContext?
    private var loadError: String?
    private var loaded = false

    init(extensionId: String, folderURL: URL, entryJS: String, hooks: [String: String]) {
        self.extensionId = extensionId
        self.folderURL = folderURL
        self.entryJS = entryJS
        self.hooks = hooks
        if !entryJS.isEmpty {
            load()
        } else {
            loaded = true
        }
    }

    var errorMessage: String? { loadError }

    func listenerStats() -> (total: Int, events: [String: Int])? {
        guard loaded, let js = context,
              let raw = js.atelierEvaluate("globalThis.__stListenerStats ? globalThis.__stListenerStats() : null;")?.toString(),
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var events: [String: Int] = [:]
        for (k, v) in (obj["events"] as? [String: Any]) ?? [:] {
            events[k] = (v as? NSNumber)?.intValue ?? Int("\(v)") ?? 0
        }
        return ((obj["total"] as? NSNumber)?.intValue ?? events.values.reduce(0, +), events)
    }

    private func makeContext() -> JSContext? {
        guard let js = JSContext() else { return nil }
        var exceptionText: String?
        js.exceptionHandler = { _, value in
            exceptionText = value?.toString() ?? "JavaScript 异常"
        }
        _ = js.atelierEvaluate(STExtensionJSRuntime.bootstrap)
        if let err = exceptionText { loadError = "兼容层初始化失败：\(err)"; return nil }
        if let eventsData = try? JSONSerialization.data(withJSONObject: STExtensionJSRuntime.eventTypes),
           let eventsJSON = String(data: eventsData, encoding: .utf8) {
            let eventsLiteral = jsLiteral(eventsJSON)
            _ = js.atelierEvaluate("__stSetEvents(\(eventsLiteral));")
        }
        // 宿主桥：JS 端 `__atelierHost(op, argsJSON)` 同步调用 Swift，用于 TavernHelper / 变量 / 消息 / 世界书 / 斜杠 / 正则。
        let extId = extensionId
        let hostBlock: @convention(block) (String, String) -> String = { op, args in
            if op == "slash.register" || op == "slash.unregister",
               let data = args.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let name = obj["name"] as? String {
                STExtensionRuntime.shared.noteSlash(name, owner: extId, registered: op == "slash.register")
            }
            return STExtensionRuntime.shared.hostHandler?(op, args) ?? "{}"
        }
        js.setObject(unsafeBitCast(hostBlock, to: AnyObject.self), forKeyedSubscript: "__stNativeHost" as NSString)
        return js
    }

    private func load() {
        guard let js = makeContext() else { return }
        context = js
        let scriptURL = folderURL.appendingPathComponent(entryJS)
        guard let raw = try? String(contentsOf: scriptURL, encoding: .utf8) else {
            loadError = "无法读取脚本文件：\(entryJS)"
            return
        }
        let transformed = STExtensionJSRuntime.preprocess(source: raw)
        var exceptionText: String?
        js.exceptionHandler = { _, value in exceptionText = value?.toString() ?? "JavaScript 异常" }
        _ = js.atelierEvaluate(transformed)
        if let err = exceptionText {
            loadError = "脚本加载失败：\(err)"
            return
        }
        if let activate = hooks["activate"], !activate.isEmpty {
            if let result = js.atelierEvaluate("__stRunHook(\(jsLiteral(activate)))"),
               let json = result.toString(),
               let data = json.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let err = obj["error"] as? String, !err.isEmpty {
                    loadError = "activate 钩子失败：\(err)"
                    return
                }
            }
        }
        loaded = true
    }

    private func jsLiteral(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s]),
           let str = String(data: data, encoding: .utf8) {
            return String(str.dropFirst().dropLast())
        }
        return "\"\""
    }

    private func payloadLiteral(_ payload: [String: Any]) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed]),
           let str = String(data: data, encoding: .utf8) {
            return jsLiteral(str)
        }
        return jsLiteral("{}")
    }

    func invokeSlash(name: String, argsJSON: String) -> (ok: Bool, output: String, error: String?) {
        if let err = loadError { return (false, "", err) }
        guard loaded, let js = context else { return (false, "", "扩展脚本尚未加载") }
        var exceptionText: String?
        js.exceptionHandler = { _, value in exceptionText = value?.toString() ?? "JavaScript 异常" }
        let lit = jsLiteral(argsJSON)
        guard let result = js.atelierEvaluate("__stRunSlash(\(jsLiteral(name)), \(lit))"),
              let json = result.toString(),
              let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (false, "", exceptionText ?? "斜杠命令返回格式无效")
        }
        if let err = exceptionText, !err.isEmpty { return (false, "", err) }
        let ok = (obj["ok"] as? Bool) ?? false
        return (ok, obj["output"] as? String ?? "", obj["error"] as? String)
    }

    func dispatch(event: String, payload: [String: Any]) -> STExtensionDispatchResult {
        if let err = loadError { return STExtensionDispatchResult(error: err) }
        guard loaded, let js = context else {
            return STExtensionDispatchResult(error: "扩展脚本尚未加载")
        }
        var exceptionText: String?
        js.exceptionHandler = { _, value in exceptionText = value?.toString() ?? "JavaScript 异常" }
        let pLit = payloadLiteral(payload)
        guard let result = js.atelierEvaluate("__stDispatch(\(jsLiteral(event)), \(pLit))"),
              let json = result.toString(),
              let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return STExtensionDispatchResult(error: exceptionText ?? "扩展调度返回格式无效")
        }
        if let err = exceptionText, !err.isEmpty {
            return STExtensionDispatchResult(error: err)
        }
        var out = STExtensionDispatchResult()
        out.text = obj["text"] as? String
        out.prompts = (obj["prompts"] as? [String]) ?? []
        out.injections = (obj["injections"] as? [[String: Any]]) ?? []
        out.logs = (obj["logs"] as? [String]) ?? []
        return out
    }
}

final class STExtensionRuntime {
    static let shared = STExtensionRuntime()
    private var instances: [String: STExtensionInstance] = [:]
    /// 由 Store 在调度前后设置，供 JS 同步调用宿主能力（变量、消息、世界书、斜杠、正则）。
    var hostHandler: ((String, String) -> String)?

    func instance(for ext: ExtensionInfo, dataDirectory: URL) -> STExtensionInstance {
        if let existing = instances[ext.id] { return existing }
        let folder = dataDirectory.appendingPathComponent("extensions", isDirectory: true).appendingPathComponent(ext.installFolder, isDirectory: true)
        let inst = STExtensionInstance(extensionId: ext.id, folderURL: folder, entryJS: ext.entryJS, hooks: ext.manifestHooks)
        instances[ext.id] = inst
        return inst
    }

    func reload(ext: ExtensionInfo, dataDirectory: URL) -> String? {
        instances.removeValue(forKey: ext.id)
        clearSlash(for: ext.id)
        let inst = instance(for: ext, dataDirectory: dataDirectory)
        return inst.errorMessage
    }

    func currentListenerStats(_ id: String) -> (total: Int, events: [String: Int])? {
        instances[id]?.listenerStats()
    }

    // P1-11：记录各扩展通过 registerSlashCommand 注册的斜杠命令名（按扩展归属）。
    private var slashOwners: [String: Set<String>] = [:]
    var registeredSlashNames: Set<String> { Set(slashOwners.keys) }

    func noteSlash(_ name: String, owner: String, registered: Bool) {
        let n = name.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !n.isEmpty else { return }
        var owners = slashOwners[n] ?? []
        if registered { owners.insert(owner) } else { owners.remove(owner) }
        if owners.isEmpty { slashOwners.removeValue(forKey: n) } else { slashOwners[n] = owners }
    }

    func clearSlash(for id: String) {
        for (name, owners) in slashOwners {
            var o = owners
            o.remove(id)
            if o.isEmpty { slashOwners.removeValue(forKey: name) } else { slashOwners[name] = o }
        }
    }

    func invokeSlash(_ ext: ExtensionInfo, dataDirectory: URL, name: String, argsJSON: String) -> (ok: Bool, output: String, error: String?) {
        instance(for: ext, dataDirectory: dataDirectory).invokeSlash(name: name, argsJSON: argsJSON)
    }

    func unload(_ id: String) { instances.removeValue(forKey: id); clearSlash(for: id) }
    func unloadAll() { instances.removeAll(); slashOwners.removeAll() }

    func dispatch(_ ext: ExtensionInfo, dataDirectory: URL, event: String, payload: [String: Any]) -> STExtensionDispatchResult {
        let inst = instance(for: ext, dataDirectory: dataDirectory)
        return inst.dispatch(event: event, payload: payload)
    }
}

// MARK: - JS 兼容层与 ESM 预处理

enum STExtensionJSRuntime {
    /// SillyTavern 的 event_types 常量表（与 public/scripts/events.js 对齐）。
    static let eventTypes: [String: String] = [
        "CUSTOM_PROVIDER_REGISTRY_CHANGED": "custom_provider_registry_changed",
        "CUSTOM_CONNECTION_CHANGED": "custom_connection_changed",
        "APP_INITIALIZED": "app_initialized",
        "APP_READY": "app_ready",
        "EXTRAS_CONNECTED": "extras_connected",
        "MESSAGE_SWIPED": "message_swiped",
        "MESSAGE_SENT": "message_sent",
        "MESSAGE_RECEIVED": "message_received",
        "MESSAGE_EDITED": "message_edited",
        "MESSAGE_DELETED": "message_deleted",
        "MESSAGE_UPDATED": "message_updated",
        "MESSAGE_FILE_EMBEDDED": "message_file_embedded",
        "MESSAGE_REASONING_EDITED": "message_reasoning_edited",
        "MESSAGE_REASONING_DELETED": "message_reasoning_deleted",
        "MESSAGE_SWIPE_DELETED": "message_swipe_deleted",
        "MORE_MESSAGES_LOADED": "more_messages_loaded",
        "IMPERSONATE_READY": "impersonate_ready",
        "CHAT_CHANGED": "chat_id_changed",
        "CHAT_LOADED": "chatLoaded",
        "GENERATION_AFTER_COMMANDS": "GENERATION_AFTER_COMMANDS",
        "GENERATION_STARTED": "generation_started",
        "GENERATION_STOPPED": "generation_stopped",
        "GENERATION_ENDED": "generation_ended",
        "SD_PROMPT_PROCESSING": "sd_prompt_processing",
        "EXTENSIONS_FIRST_LOAD": "extensions_first_load",
        "EXTENSION_SETTINGS_LOADED": "extension_settings_loaded",
        "SETTINGS_LOADED": "settings_loaded",
        "SETTINGS_UPDATED": "settings_updated",
        "THEME_UPDATED": "theme_updated",
        "GROUP_UPDATED": "group_updated",
        "SETTINGS_LOADED_BEFORE": "settings_loaded_before",
        "SETTINGS_LOADED_AFTER": "settings_loaded_after",
        "CHATCOMPLETION_SOURCE_CHANGED": "chatcompletion_source_changed",
        "CHATCOMPLETION_MODEL_CHANGED": "chatcompletion_model_changed",
        "OAI_PRESET_CHANGED_BEFORE": "oai_preset_changed_before",
        "OAI_PRESET_CHANGED_AFTER": "oai_preset_changed_after",
        "OAI_PRESET_EXPORT_READY": "oai_preset_export_ready",
        "OAI_PRESET_IMPORT_READY": "oai_preset_import_ready",
        "OAI_PRESET_SAVED": "oai_preset_saved",
        "WORLDINFO_SETTINGS_UPDATED": "worldinfo_settings_updated",
        "WORLDINFO_UPDATED": "worldinfo_updated",
        "CHARACTER_EDITOR_OPENED": "character_editor_opened",
        "CHARACTER_EDITED": "character_edited",
        "CHARACTER_PAGE_LOADED": "character_page_loaded",
        "USER_MESSAGE_RENDERED": "user_message_rendered",
        "CHARACTER_MESSAGE_RENDERED": "character_message_rendered",
        "CHAT_DELETED": "chat_deleted",
        "CHAT_CREATED": "chat_created",
        "CHAT_RENAMED": "chat_renamed",
        "GROUP_CHAT_DELETED": "group_chat_deleted",
        "GROUP_CHAT_CREATED": "group_chat_created",
        "GENERATE_BEFORE_COMBINE_PROMPTS": "generate_before_combine_prompts",
        "GENERATE_AFTER_COMBINE_PROMPTS": "generate_after_combine_prompts",
        "GENERATE_AFTER_DATA": "generate_after_data",
        "GROUP_MEMBER_DRAFTED": "group_member_drafted",
        "GROUP_WRAPPER_STARTED": "group_wrapper_started",
        "GROUP_WRAPPER_FINISHED": "group_wrapper_finished",
        "WORLD_INFO_ACTIVATED": "world_info_activated",
        "TEXT_COMPLETION_SETTINGS_READY": "text_completion_settings_ready",
        "CHAT_COMPLETION_SETTINGS_READY": "chat_completion_settings_ready",
        "CHAT_COMPLETION_PROMPT_READY": "chat_completion_prompt_ready",
        "CHARACTER_FIRST_MESSAGE_SELECTED": "character_first_message_selected",
        "CHARACTER_DELETED": "characterDeleted",
        "CHARACTER_DUPLICATED": "character_duplicated",
        "CHARACTER_RENAMED": "character_renamed",
        "CHARACTER_RENAMED_IN_PAST_CHAT": "character_renamed_in_past_chat",
        "SMOOTH_STREAM_TOKEN_RECEIVED": "stream_token_received",
        "STREAM_TOKEN_RECEIVED": "stream_token_received",
        "STREAM_REASONING_DONE": "stream_reasoning_done",
        "FILE_ATTACHMENT_DELETED": "file_attachment_deleted",
        "WORLDINFO_FORCE_ACTIVATE": "worldinfo_force_activate",
        "OPEN_CHARACTER_LIBRARY": "open_character_library",
        "ONLINE_STATUS_CHANGED": "online_status_changed",
        "IMAGE_SWIPED": "image_swiped",
        "CONNECTION_PROFILE_LOADED": "connection_profile_loaded",
        "CONNECTION_PROFILE_CREATED": "connection_profile_created",
        "CONNECTION_PROFILE_DELETED": "connection_profile_deleted",
        "CONNECTION_PROFILE_UPDATED": "connection_profile_updated",
        "TOOL_CALLS_PERFORMED": "tool_calls_performed",
        "TOOL_CALLS_RENDERED": "tool_calls_rendered",
        "PRESET_CHANGED": "preset_changed",
        "PRESET_DELETED": "preset_deleted",
        "PRESET_RENAMED": "preset_renamed",
        "PRESET_RENAMED_BEFORE": "preset_renamed_before",
        "MAIN_API_CHANGED": "main_api_changed",
        "WORLDINFO_ENTRIES_LOADED": "worldinfo_entries_loaded",
        "WORLDINFO_SCAN_DONE": "worldinfo_scan_done",
        "MEDIA_ATTACHMENT_DELETED": "media_attachment_deleted",
        "PERSONA_CHANGED": "persona_changed",
        "PERSONA_CREATED": "persona_created",
        "PERSONA_UPDATED": "persona_updated",
        "PERSONA_RENAMED": "persona_renamed",
        "PERSONA_DELETED": "persona_deleted",
        "TTS_JOB_STARTED": "tts_job_started",
        "TTS_AUDIO_READY": "tts_audio_ready",
        "TTS_JOB_COMPLETE": "tts_job_complete",
        "EXPRESSION_UPDATED": "expression_updated",
        "ITEMIZED_PROMPTS_LOADED": "itemized_prompts_loaded",
        "ITEMIZED_PROMPTS_SAVED": "itemized_prompts_saved",
        "ITEMIZED_PROMPTS_DELETED": "itemized_prompts_deleted",
        "POPUP_OPENED": "popup_opened",
        "POPUP_CLOSED": "popup_closed"
    ]

    /// 把 SillyTavern 常见的 ESM import/export 语法转换为可在单文件 JSCore 中执行的脚本。
    static func preprocess(source: String) -> String {
        let lines = source.components(separatedBy: .newlines)
        var out: [String] = []
        var exportNames: [String] = []
        var pendingImport: String? = nil
        let sideEffectRe = try? NSRegularExpression(pattern: #"^\s*import\s*['"][^'"]+['"]\s*;?\s*$"#)
        let importRe = try? NSRegularExpression(pattern: #"^\s*import\s+(?:([A-Za-z_$][\w$]*)\s*,?\s*)?(?:\{([^}]*)\}|\*\s+as\s+([A-Za-z_$][\w$]*))?\s*from\s*['"]([^'"]+)['"]\s*;?\s*$"#)
        let funcExportRe = try? NSRegularExpression(pattern: #"^(\s*)export\s+((?:async\s+)?function\s+([A-Za-z_$][\w$]*)[^\n]*)"#)
        let classExportRe = try? NSRegularExpression(pattern: #"^(\s*)export\s+(class\s+([A-Za-z_$][\w$]*)[^\n]*)"#)
        let varExportRe = try? NSRegularExpression(pattern: #"^(\s*)export\s+((?:const|let|var)\s+([A-Za-z_$][\w$]*)[^\n]*)"#)
        let listExportRe = try? NSRegularExpression(pattern: #"^\s*export\s*\{([^}]*)\}\s*;?\s*$"#)

        func nsRange(_ s: String) -> NSRange { NSRange(s.startIndex..<s.endIndex, in: s) }
        func jsString(_ s: String) -> String {
            if let data = try? JSONSerialization.data(withJSONObject: [s]), let str = String(data: data, encoding: .utf8) {
                return String(str.dropFirst().dropLast())
            }
            return "\"\""
        }
        func emitImport(_ stmt: String) -> [String] {
            if let re = sideEffectRe, re.firstMatch(in: stmt, range: nsRange(stmt)) != nil { return [] }
            guard let re = importRe, let m = re.firstMatch(in: stmt, range: nsRange(stmt)) else { return [] }
            let srcRange = Range(m.range(at: 4), in: stmt)
            let src = srcRange.map { jsString(String(stmt[$0])) } ?? "\"\""
            var result: [String] = []
            if m.range(at: 1).location != NSNotFound, let r = Range(m.range(at: 1), in: stmt) {
                let alias = String(stmt[r])
                result.append("const \(alias) = globalThis.__stImport(\(src), \"default\");")
            }
            if m.range(at: 3).location != NSNotFound, let r = Range(m.range(at: 3), in: stmt) {
                let alias = String(stmt[r])
                result.append("const \(alias) = globalThis.__stModule(\(src));")
            }
            if m.range(at: 2).location != NSNotFound, let r = Range(m.range(at: 2), in: stmt) {
                let named = String(stmt[r])
                for part in named.split(separator: ",") {
                    let pieces = part.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init)
                    guard let orig = pieces.first, !orig.isEmpty else { continue }
                    let alias = (pieces.count >= 3 && pieces[1] == "as") ? pieces[2] : orig
                    result.append("const \(alias) = globalThis.__stImport(\(src), \(jsString(orig)));")
                }
            }
            return result
        }

        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if let pending = pendingImport {
                let combined = pending + " " + trimmed
                if combined.contains("}") && combined.contains(" from ") || (importRe?.firstMatch(in: combined, range: nsRange(combined)) != nil) || (sideEffectRe?.firstMatch(in: combined, range: nsRange(combined)) != nil) {
                    out.append(contentsOf: emitImport(combined))
                    pendingImport = nil
                } else {
                    pendingImport = combined
                }
                continue
            }
            if trimmed.hasPrefix("import ") || trimmed.hasPrefix("import{") || trimmed.hasPrefix("import\"") || trimmed.hasPrefix("import'") {
                let isSideEffect = (sideEffectRe?.firstMatch(in: trimmed, range: nsRange(trimmed)) != nil)
                let isComplete = (importRe?.firstMatch(in: trimmed, range: nsRange(trimmed)) != nil)
                if isSideEffect { continue }
                if isComplete {
                    out.append(contentsOf: emitImport(trimmed))
                } else {
                    pendingImport = trimmed
                }
                continue
            }
            if let re = funcExportRe, let m = re.firstMatch(in: raw, range: nsRange(raw)),
               let indentR = Range(m.range(at: 1), in: raw), let bodyR = Range(m.range(at: 2), in: raw),
               let nameR = Range(m.range(at: 3), in: raw) {
                exportNames.append(String(raw[nameR]))
                out.append(String(raw[indentR]) + String(raw[bodyR]))
                continue
            }
            if let re = classExportRe, let m = re.firstMatch(in: raw, range: nsRange(raw)),
               let indentR = Range(m.range(at: 1), in: raw), let bodyR = Range(m.range(at: 2), in: raw),
               let nameR = Range(m.range(at: 3), in: raw) {
                exportNames.append(String(raw[nameR]))
                out.append(String(raw[indentR]) + String(raw[bodyR]))
                continue
            }
            if let re = varExportRe, let m = re.firstMatch(in: raw, range: nsRange(raw)),
               let indentR = Range(m.range(at: 1), in: raw), let bodyR = Range(m.range(at: 2), in: raw),
               let nameR = Range(m.range(at: 3), in: raw) {
                exportNames.append(String(raw[nameR]))
                out.append(String(raw[indentR]) + String(raw[bodyR]))
                continue
            }
            if let re = listExportRe, let m = re.firstMatch(in: raw, range: nsRange(raw)),
               let listR = Range(m.range(at: 1), in: raw) {
                for part in String(raw[listR]).split(separator: ",") {
                    let pieces = part.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                    guard let orig = pieces.first, !orig.isEmpty else { continue }
                    let alias = (pieces.count >= 3 && pieces[1] == "as") ? pieces[2] : orig
                    out.append("globalThis.__stExports[\(jsString(alias))] = \(orig);")
                }
                continue
            }
            if let r = raw.range(of: #"^\s*export\s+default\s+"#, options: .regularExpression) {
                let rest = String(raw[r.upperBound...])
                let indent = String(raw[..<r.lowerBound])
                let classRe = try? NSRegularExpression(pattern: #"^(?:async\s+)?function\s+([A-Za-z_$][\w$]*)"#)
                if let re = classRe, let m = re.firstMatch(in: rest, range: nsRange(rest)), let nr = Range(m.range(at: 1), in: rest) {
                    exportNames.append(String(rest[nr]))
                    out.append(indent + rest)
                } else {
                    out.append(indent + "globalThis.__stExports[\"default\"] = (" + rest + ");")
                }
                continue
            }
            if trimmed.hasPrefix("export ") && !trimmed.contains("=") {
                out.append(raw.replacingOccurrences(of: "export ", with: "", options: .regularExpression))
                continue
            }
            out.append(raw)
        }
        if let pending = pendingImport {
            out.append("// 未解析的导入：\(pending)")
        }
        for name in exportNames {
            out.append("globalThis.__stExports[\(jsString(name))] = \(name);")
        }
        return out.joined(separator: "\n")
    }

    static let bootstrap: String = #"""
    (function(global) {
      if (global.__stEnvReady) return;
      global.__stEnvReady = true;
      const logs = [];
      const listeners = {};
      const helperEmitter = {};
      const slashCallbacks = {};
      const injected = {};
      const extensionSettings = {};
      const settings = { power_user: {}, world_info: {}, extension_settings: extensionSettings, user_avatar: 'user' };
      const noop = function() {};
      // P1-11：不支持的兼容 API 不再静默 noop，而是记录明确诊断，方便 UI/日志定位扩展失效原因。
      const unsupported = function(name, fallback) {
        return function() {
          capture('unsupported', [name]);
          return fallback;
        };
      };
      const capture = function(kind, args) {
        try {
          const text = Array.prototype.slice.call(args || []).map(function(x) {
            if (typeof x === 'string') return x;
            try { return JSON.stringify(x); } catch (e) { return String(x); }
          }).join(' ');
          logs.push((kind ? kind + ': ' : '') + text);
          if (logs.length > 40) logs.shift();
        } catch (e) {}
      };
      function makeChain() {
        const target = function() { return chain; };
        const chain = new Proxy(target, {
          get(t, p) {
            if (p === Symbol.toPrimitive) return function() { return ''; };
            if (p === Symbol.iterator) return function*() {};
            if (p === 'then' || p === 'catch' || p === 'finally') return undefined;
            if (p === 'length') return 0;
            if (p === 'value' || p === 'textContent' || p === 'innerHTML' || p === 'id') return '';
            if (p === 'checked' || p === 'disabled' || p === 'hidden') return false;
            return chain;
          },
          apply() { return chain; },
          set() { return true; }
        });
        return chain;
      }
      const chain = makeChain();
      const storageData = {};
      function makeStorage(persistent, prefix) {
        const local = {};
        function fullKey(k) { return String(prefix || '') + String(k); }
        function read(k) {
          const key = fullKey(k);
          if (persistent) {
            const r = stHost('storage.get', { key: key });
            if (r && r.ok) return (typeof r.value === 'string') ? r.value : null;
          }
          return Object.prototype.hasOwnProperty.call(local, key) ? local[key] : null;
        }
        function write(k, v) {
          const key = fullKey(k);
          local[key] = String(v);
          if (persistent) stHost('storage.set', { key: key, value: String(v) });
        }
        function erase(k) {
          const key = fullKey(k);
          delete local[key];
          if (persistent) stHost('storage.remove', { key: key });
        }
        return {
          getItem: function(k) { return read(k); },
          setItem: function(k, v) { write(k, v); },
          removeItem: function(k) { erase(k); },
          clear: function() {
            const keys = Object.keys(local);
            for (let i = 0; i < keys.length; i++) erase(keys[i].slice(String(prefix || '').length - String(prefix || '').length));
          },
          key: function(i) {
            const keys = Object.keys(local);
            return i >= 0 && i < keys.length ? keys[i].slice(String(prefix || '').length) : null;
          },
          get length() { return Object.keys(local).length; }
        };
      }
      function stSaveSettings() { stHost('settings.save', {}); return Promise.resolve(true); }
      function stSaveChat() { stHost('chat.save', {}); return Promise.resolve(true); }
      function stSendUserMessage(text) {
        const r = stHost('chat.sendUser', { text: String(text == null ? '' : text) });
        stHost('chat.reload', {});
        return r || { ok: false, error: '宿主不可用' };
      }
      function stSendSystemMessage(text) {
        const r = stHost('chat.sendSystem', { text: String(text == null ? '' : text) });
        stHost('chat.reload', {});
        return r || { ok: false, error: '宿主不可用' };
      }
      function stReloadChat() { stHost('chat.reload', {}); return true; }
      function stDeleteLastMessage() {
        const r = stHost('chat.deleteLast', {});
        stHost('chat.reload', {});
        return Promise.resolve(!!(r && r.ok));
      }
      function stVarGet(scope, key) {
        const r = stHost(scope === 'global' ? 'vars.global.get' : 'vars.get', {});
        const vars = (r && r.ok && r.variables) ? r.variables : {};
        const k = String(key);
        if (!Object.prototype.hasOwnProperty.call(vars, k)) return undefined;
        const v = vars[k];
        if (typeof v === 'string') {
          try { const parsed = JSON.parse(v); if (parsed !== null && typeof parsed === 'object') return parsed; } catch (e) {}
        }
        return v;
      }
      function stVarSet(scope, key, value) {
        const obj = {};
        obj[String(key)] = (value === undefined || value === null) ? null : value;
        const r = stHost(scope === 'global' ? 'vars.global.set' : 'vars.set', { variables: obj });
        return !!(r && r.ok);
      }
      function stVarDel(scope, key) { return stVarSet(scope, key, null); }
      function stVarHas(scope, key) { return stVarGet(scope, key) !== undefined; }
      function stVarAdd(scope, key, delta) {
        const cur = Number(stVarGet(scope, key));
        const base = isFinite(cur) ? cur : 0;
        const d = Number(delta);
        const next = base + (isFinite(d) ? d : 0);
        stVarSet(scope, key, next);
        return next;
      }
      const chatMetadata = {};
      const extensionPrompts = {};
      const eventSource = {
        on: function(e, f) { if (typeof f === 'function') { (listeners[e] = listeners[e] || []).push(f); } return f; },
        once: function(e, f) { const w = function() { eventSource.removeListener(e, w); return f.apply(null, arguments); }; return eventSource.on(e, w); },
        removeListener: function(e, f) { if (!listeners[e]) return; listeners[e] = listeners[e].filter(function(h) { return h !== f; }); },
        off: function(e, f) { return eventSource.removeListener(e, f); },
        emit: function(e) {
          const args = Array.prototype.slice.call(arguments, 1);
          (listeners[e] || []).slice().forEach(function(h) {
            try { const r = h.apply(null, args); if (r && typeof r.then === 'function') r.catch(function(err) { logs.push(String(err)); }); }
            catch (err) { logs.push((err && err.message) ? err.message : String(err)); }
          });
        },
        listenerCount: function(e) { return (listeners[e] || []).length; }
      };
      const contextObj = {
        chat: [], characters: [], groups: [], groupId: null, characterId: 0,
        name1: 'User', name2: 'Character', userName: 'User', characterName: 'Character',
        chatId: 'atelier', chat_metadata: chatMetadata, chatMetadata: chatMetadata, extensionSettings: extensionSettings,
        extension_settings: extensionSettings, extension_prompts: extensionPrompts, extensionPrompts: extensionPrompts,
        eventTypes: {},
        eventSource: eventSource, event_types: {}, settings: settings,
        powerUserSettings: settings.power_user, world_info: {}, worldInfo: {},
        max_context: 4096, maxContext: 4096, main_api: 'openai', online_status: 'no_connection',
        menu_type: 'chat', isGenerating: false, streamingProcessor: null,
        saveSettingsDebounced: function() { return stSaveSettings(); }, saveSettings: function() { return stSaveSettings(); },
        saveMetadata: function() { return stSaveSettings(); }, saveMetadataDebounced: function() { return stSaveSettings(); },
        saveChatDebounced: function() { return stSaveChat(); }, saveChatConditional: function() { return stSaveChat(); },
        substituteParams: function(s) {
          return String(s == null ? '' : s)
            .replace(/\{\{char\}\}/gi, contextObj.name2)
            .replace(/\{\{user\}\}/gi, contextObj.name1);
        },
        substituteParamsExtended: function(s) { return contextObj.substituteParams(s); },
        setExtensionPrompt: function(key, value, position, depth, scan, role) {
          const k = String(key);
          const rawValue = String(value == null ? '' : value);
          const v = rawValue ? contextObj.substituteParams(rawValue) : '';
          if (!v) { delete injected[k]; } else { injected[k] = v; }
          contextObj.extension_prompts[k] = { value: v, position: position, depth: depth, scan: scan, role: role };
        },
        getExtensionPrompt: function(key) { return injected[String(key)] || ''; },
        getRequestHeaders: function() { return { 'Content-Type': 'application/json' }; },
        callPopup: function() { return Promise.resolve(1); },
        callGenericPopup: function() { return Promise.resolve(1); },
        registerSlashCommand: function(name, callback, options) {
          const n = String(name == null ? '' : name).replace(/^\/+/, '').trim();
          if (!n || typeof callback !== 'function') return;
          slashCallbacks[n] = callback;
          stHost('slash.register', { name: n, options: options || {} });
        },
        unregisterSlashCommand: function(name) {
          const n = String(name == null ? '' : name).replace(/^\/+/, '').trim();
          if (!n) return;
          delete slashCallbacks[n];
          stHost('slash.unregister', { name: n });
        },
        generateQuietPrompt: function(prompt) {
          // P1-11：真实走宿主模型通道（非流式），返回 Promise<string>。
          const r = stHost('generate.quiet', { prompt: String(prompt == null ? '' : prompt) });
          if (r && r.ok) return Promise.resolve(String(r.text == null ? '' : r.text));
          capture('error', ['generateQuietPrompt: ' + ((r && r.error) || '生成失败')]);
          return Promise.resolve('');
        },
        generateRaw: function(options) {
          const o = (options && typeof options === 'object') ? options : { prompt: String(options == null ? '' : options) };
          const r = stHost('generate.raw', o);
          if (r && r.ok) return Promise.resolve(String(r.text == null ? '' : r.text));
          capture('error', ['generateRaw: ' + ((r && r.error) || '生成失败')]);
          return Promise.resolve('');
        },
        sendSystemMessage: function(text) { stSendSystemMessage(text); return Promise.resolve(); },
        sendMessageAsUser: function(text) { stSendUserMessage(text); return Promise.resolve(); },
        reloadCurrentChat: function() { return stReloadChat(); }, sendChatInput: unsupported('sendChatInput'),
        getCharacters: function() { return contextObj.characters; },
        getCurrentChatId: function() { return contextObj.chatId; },
        getCharacterCardFields: function() {
          const list = contextObj.characters || [];
          const idx = Number(contextObj.characterId) || 0;
          const c = list[idx] || list[0] || {};
          return {
            description: String(c.description || c.data?.description || ''),
            personality: String(c.personality || c.data?.personality || ''),
            scenario: String(c.scenario || c.data?.scenario || ''),
            first_mes: String(c.first_mes || c.firstMessage || c.data?.first_mes || ''),
            mes_example: String(c.mes_example || c.exampleDialogues || c.data?.mes_example || ''),
            system_prompt: String(c.system_prompt || c.systemPrompt || ''),
            creator_notes: String(c.creator_notes || c.creatorNotes || '')
          };
        },
        updateMessageBlock: unsupported('updateMessageBlock'), addOneMessage: unsupported('addOneMessage'), printMessages: unsupported('printMessages'),
        saveReply: unsupported('saveReply'), deleteLastMessage: function() { return stDeleteLastMessage(); }, clearChat: unsupported('clearChat'),
        showSwipeButtons: unsupported('showSwipeButtons'), hideSwipeButtons: unsupported('hideSwipeButtons'),
        // P1-11：补齐 SillyTavern 1.20.1 getContext() 其余标准顶层键；能桥接宿主的接真实实现，不能桥接的显式记录 unsupported。
        customProviders: { apiVersion: 0, register: unsupported('customProviders.register'), get: unsupported('customProviders.get'), list: function() { return []; }, select: unsupported('customProviders.select'), active: function() { return null; }, controls: {} },
        providerRequests: { apiVersion: 0, send: unsupported('providerRequests.send', Promise.resolve({ ok: false, error: '当前版本不支持' })), hasKey: function() { return false; }, getKeyName: unsupported('providerRequests.getKeyName', ''), createKeyButton: unsupported('providerRequests.createKeyButton') },
        accountStorage: makeStorage(true, 'account:'),
        renameChat: unsupported('renameChat'),
        onlineStatus: 'no_connection',
        deleteMessage: function(id) {
          const n = Number(id);
          const r = stHost('chat.deleteMessages', { ids: [isFinite(n) ? n : 0] });
          stHost('chat.reload', {});
          return Promise.resolve(!!(r && r.ok));
        },
        generate: unsupported('generate', Promise.resolve('')),
        sendStreamingRequest: unsupported('sendStreamingRequest', Promise.resolve()),
        sendGenerationRequest: unsupported('sendGenerationRequest', Promise.resolve()),
        stopGeneration: unsupported('stopGeneration'),
        tokenizers: {},
        getTextTokens: unsupported('getTextTokens', []),
        getTokenCount: function(text) { return Math.max(0, Math.ceil(String(text == null ? '' : text).length / 4)); },
        getTokenCountAsync: function(text) { return Promise.resolve(contextObj.getTokenCount(text)); },
        updateChatMetadata: function(obj, save) { if (obj && typeof obj === 'object') Object.assign(chatMetadata, obj); if (save) stSaveChat(); },
        saveChat: function() { return stSaveChat(); },
        openCharacterChat: unsupported('openCharacterChat'),
        openGroupChat: unsupported('openGroupChat'),
        activateSendButtons: unsupported('activateSendButtons'),
        deactivateSendButtons: unsupported('deactivateSendButtons'),
        SlashCommandParser: {
          addCommandObject: function(def) {
            if (!def || !def.name) return def;
            const name = String(def.name).replace(/^\/+/, '').trim();
            const cb = def.callback;
            if (name && typeof cb === 'function') {
              slashCallbacks[name] = function(args, value) { return cb(args || {}, value == null ? '' : String(value)); };
              stHost('slash.register', { name: name, options: {} });
            }
            return def;
          },
          removeCommandObject: function(defOrName) {
            let name = typeof defOrName === 'string' ? defOrName : ((defOrName && defOrName.name) || '');
            name = String(name).replace(/^\/+/, '').trim();
            if (!name) return;
            delete slashCallbacks[name];
            stHost('slash.unregister', { name: name });
          }
        },
        SlashCommand: { fromProps: function(p) { return p || {}; } },
        SlashCommandArgument: { fromProps: function(p) { return p || {}; } },
        SlashCommandNamedArgument: { fromProps: function(p) { return p || {}; } },
        SlashCommandEnumValue: function(v, d) { return { value: v, description: d == null ? '' : String(d) }; },
        ARGUMENT_TYPE: { STRING: 'string', NUMBER: 'number', BOOLEAN: 'boolean', ENUM: 'enum', CLOSURE: 'closure', LIST: 'list', RANGE: 'range', VARIABLE: 'variable' },
        executeSlashCommandsWithOptions: function(text) {
          const r = stHost('slash.run', { command: String(text == null ? '' : text) });
          const pipe = r ? (r.pipe != null ? r.pipe : (r.output != null ? r.output : r.result)) : '';
          return { pipe: pipe == null ? '' : String(pipe), isError: !!(r && r.error), error: (r && r.error) ? String(r.error) : '', stop: false };
        },
        executeSlashCommands: function(text) { return contextObj.executeSlashCommandsWithOptions(text); },
        timestampToMoment: unsupported('timestampToMoment', null),
        registerHelper: function() { capture('unsupported', ['registerHelper（已弃用）']); },
        registerMacro: unsupported('registerMacro'),
        unregisterMacro: unsupported('unregisterMacro'),
        registerFunctionTool: unsupported('registerFunctionTool'),
        unregisterFunctionTool: unsupported('unregisterFunctionTool'),
        isToolCallingSupported: function() { return false; },
        canPerformToolCalls: function() { return false; },
        ToolManager: { registerFunctionTool: unsupported('ToolManager.registerFunctionTool'), unregisterFunctionTool: unsupported('ToolManager.unregisterFunctionTool'), isToolCallingSupported: function() { return false; }, canPerformToolCalls: function() { return false; } },
        registerDebugFunction: unsupported('registerDebugFunction'),
        renderExtensionTemplate: function() { capture('unsupported', ['renderExtensionTemplate（依赖模板 DOM）']); return Promise.resolve(''); },
        renderExtensionTemplateAsync: function() { capture('unsupported', ['renderExtensionTemplateAsync（依赖模板 DOM）']); return Promise.resolve(''); },
        registerDataBankScraper: unsupported('registerDataBankScraper'),
        showLoader: unsupported('showLoader'),
        hideLoader: unsupported('hideLoader'),
        mainApi: 'openai',
        ModuleWorkerWrapper: unsupported('ModuleWorkerWrapper'),
        getTokenizerModel: unsupported('getTokenizerModel', ''),
        generateRawData: function(options) { return contextObj.generateRaw(options); },
        writeExtensionField: unsupported('writeExtensionField', Promise.resolve()),
        writeExtensionFieldBulk: unsupported('writeExtensionFieldBulk', Promise.resolve()),
        getThumbnailUrl: unsupported('getThumbnailUrl', ''),
        selectCharacterById: unsupported('selectCharacterById'),
        messageFormatting: function(text) { return contextObj.substituteParams(String(text == null ? '' : text)); },
        shouldSendOnEnter: function() { return true; },
        isMobile: function() { return false; },
        t: function(s) { return String(s == null ? '' : s); },
        translate: function(s) { return String(s == null ? '' : s); },
        getCurrentLocale: function() { return 'zh-CN'; },
        addLocaleData: unsupported('addLocaleData'),
        tags: [], tagMap: {},
        menuType: 'chat',
        createCharacterData: unsupported('createCharacterData', {}),
        Popup: { show: function(opts) { return contextObj.callGenericPopup('', 0, opts); } },
        POPUP_TYPE: { TEXT: 1, CONFIRM: 2, INPUT: 3, DISPLAY: 4 },
        POPUP_RESULT: { AFFIRMATIVE: 1, NEGATIVE: 0, CANCELLED: 0, CUSTOM: 1 },
        chatCompletionSettings: {}, textCompletionSettings: {},
        getOneCharacter: function(index) { const list = contextObj.characters || []; const i = Number(index); return list[i] !== undefined ? list[i] : (list[0] || null); },
        getCharacterSource: unsupported('getCharacterSource', ''),
        importFromExternalUrl: unsupported('importFromExternalUrl', Promise.resolve(null)),
        importTags: unsupported('importTags'),
        uuidv4: function() { return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function(c) { const r = Math.random() * 16 | 0; const v = c === 'x' ? r : ((r & 3) | 8); return v.toString(16); }); },
        humanizedDateTime: function(ts) { const d = ts ? new Date(ts) : new Date(); return d.toLocaleString(); },
        appendMediaToMessage: unsupported('appendMediaToMessage'),
        ensureMessageMediaIsArray: function(m) { if (m && !Array.isArray(m.media)) { m.media = (m.media == null || m.media === '') ? [] : [m.media]; } return m; },
        getMediaDisplay: function(m) { return (m && Array.isArray(m.media) && m.media.length) ? 'image' : 'none'; },
        getMediaIndex: function() { return 0; },
        scrollChatToBottom: function() { capture('unsupported', ['scrollChatToBottom']); },
        scrollOnMediaLoad: function() { capture('unsupported', ['scrollOnMediaLoad']); },
        macros: { register: unsupported('macros.register'), unregister: unsupported('macros.unregister'), registry: { unregisterMacro: unsupported('macros.registry.unregisterMacro') } },
        messageFormatter: { format: unsupported('messageFormatter.format', '') },
        loader: { show: unsupported('loader.show'), hide: unsupported('loader.hide') },
        chatInput: { send: function(text) { return contextObj.sendChatInput(text); }, attachFiles: unsupported('chatInput.attachFiles'), getFiles: function() { return []; }, clearFiles: function() { capture('unsupported', ['chatInput.clearFiles（输入框附件清空未桥接）']); } },
        characterCards: { import: unsupported('characterCards.import', Promise.resolve([])) },
        actions: { register: function() { capture('unsupported', ['actions.register']); }, list: function() { return []; } },
        swipe: { left: unsupported('swipe.left', Promise.resolve()), right: unsupported('swipe.right', Promise.resolve()), to: unsupported('swipe.to', Promise.resolve()), show: unsupported('swipe.show'), hide: unsupported('swipe.hide'), refresh: unsupported('swipe.refresh'), isAllowed: function() { return false; }, state: function() { return {}; } },
        variables: {
          local: {
            get: function(k) { return stVarGet('local', k); },
            set: function(k, v) { return stVarSet('local', k, v); },
            del: function(k) { return stVarDel('local', k); },
            add: function(k, v) { return stVarAdd('local', k, v); },
            inc: function(k) { return stVarAdd('local', k, 1); },
            dec: function(k) { return stVarAdd('local', k, -1); },
            has: function(k) { return stVarHas('local', k); }
          },
          global: {
            get: function(k) { return stVarGet('global', k); },
            set: function(k, v) { return stVarSet('global', k, v); },
            del: function(k) { return stVarDel('global', k); },
            add: function(k, v) { return stVarAdd('global', k, v); },
            inc: function(k) { return stVarAdd('global', k, 1); },
            dec: function(k) { return stVarAdd('global', k, -1); },
            has: function(k) { return stVarHas('global', k); }
          }
        },
        loadWorldInfo: unsupported('loadWorldInfo', Promise.resolve(null)),
        saveWorldInfo: unsupported('saveWorldInfo', Promise.resolve()),
        reloadWorldInfoEditor: unsupported('reloadWorldInfoEditor'),
        updateWorldInfoList: unsupported('updateWorldInfoList', Promise.resolve()),
        convertCharacterBook: unsupported('convertCharacterBook', null),
        getWorldInfoPrompt: unsupported('getWorldInfoPrompt', Promise.resolve({ worldInfoBefore: '', worldInfoAfter: '', worldInfoDepth: [], worldInfoString: '', worldInfoExamples: [], worldInfoPosition: [] })),
        getWorldInfoNames: unsupported('getWorldInfoNames', []),
        CONNECT_API_MAP: {},
        getTextGenServer: unsupported('getTextGenServer', ''),
        extractMessageFromData: function(data) {
          if (typeof data === 'string') return data;
          if (data && typeof data.message === 'string') return data.message;
          return '';
        },
        getPresetManager: unsupported('getPresetManager', null),
        getChatCompletionModel: function() { return ''; },
        ChatCompletionService: { sendRequest: unsupported('ChatCompletionService.sendRequest', Promise.resolve({})) },
        TextCompletionService: { sendRequest: unsupported('TextCompletionService.sendRequest', Promise.resolve({})) },
        ConnectionManagerRequestService: { sendRequest: unsupported('ConnectionManagerRequestService.sendRequest', Promise.resolve({})) },
        updateReasoningUI: unsupported('updateReasoningUI'),
        parseReasoningFromString: function(s) { return { reasoning: '', content: String(s == null ? '' : s) }; },
        getReasoningTemplateByName: unsupported('getReasoningTemplateByName', null),
        unshallowCharacter: unsupported('unshallowCharacter', Promise.resolve()),
        unshallowGroupMembers: unsupported('unshallowGroupMembers', Promise.resolve()),
        getExtensionManifest: unsupported('getExtensionManifest', null),
        openThirdPartyExtensionMenu: unsupported('openThirdPartyExtensionMenu'),
        symbols: { ignore: '\u001f' },
        constants: { unset: null }
      };
      function getContext() { return contextObj; }
      const SillyTavern = { getContext: getContext, getContextSafe: getContext };
      const dom = {
        querySelector: function() { return chain; }, querySelectorAll: function() { return []; },
        getElementById: function() { return chain; }, createElement: function() { return chain; },
        createTextNode: function() { return chain; }, createDocumentFragment: function() { return chain; },
        addEventListener: noop, removeEventListener: noop, readyState: 'complete',
        body: chain, head: chain, documentElement: chain, execCommand: function() { return true; },
        getElementsByTagName: function() { return []; }, getElementsByClassName: function() { return []; },
        getElementsByName: function() { return []; }
      };
      const win = {
        document: dom, location: { href: 'about:blank', origin: '', pathname: '/', search: '', hash: '' },
        addEventListener: noop, removeEventListener: noop, innerWidth: 1280, innerHeight: 800,
        navigator: { userAgent: 'Fablewick/ST-compat' },
        setTimeout: function(fn) { try { if (typeof fn === 'function') fn(); } catch (e) { logs.push(String(e)); } return 1; },
        clearTimeout: noop, setInterval: function() { return 1; }, clearInterval: noop,
        requestAnimationFrame: function(fn) { try { if (typeof fn === 'function') fn(Date.now()); } catch (e) {} return 1; },
        cancelAnimationFrame: noop, getComputedStyle: function() { return chain; },
        localStorage: makeStorage(true, 'st:'), sessionStorage: makeStorage(false, 'sess:')
      };
      global.saveSettingsDebounced = contextObj.saveSettingsDebounced;
      win.window = win;
      dom.defaultView = win;
      global.window = win;
      global.document = dom;
      global.location = win.location;
      global.navigator = win.navigator;
      global.localStorage = win.localStorage;
      global.sessionStorage = win.sessionStorage;
      global.addEventListener = noop;
      global.removeEventListener = noop;
      global.setTimeout = win.setTimeout;
      global.clearTimeout = noop;
      global.setInterval = win.setInterval;
      global.clearInterval = noop;
      global.requestAnimationFrame = win.requestAnimationFrame;
      global.cancelAnimationFrame = noop;
      global.getComputedStyle = win.getComputedStyle;
      global.console = { log: function(){ capture('log', arguments); }, info: function(){ capture('info', arguments); }, warn: function(){ capture('warn', arguments); }, error: function(){ capture('error', arguments); }, debug: noop };
      global.toastr = { info: noop, success: noop, warning: noop, error: noop, clear: noop, remove: noop };
      global.notyf = function() { return { success: noop, error: noop, info: noop, warning: noop, dismissAll: noop }; };
      global.DOMPurify = { sanitize: function(x) { return x; } };
      global.structuredClone = function(x) { try { return JSON.parse(JSON.stringify(x)); } catch (e) { return x; } };
      global.fetch = function() { return Promise.reject(new Error('Fablewick 扩展兼容层未启用网络请求')); };
      global.XMLHttpRequest = function() { this.open = noop; this.send = noop; this.setRequestHeader = noop; this.addEventListener = noop; };
      global.SillyTavern = SillyTavern;
      global.getContext = getContext;
      global.eventSource = eventSource;
      global.extension_settings = extensionSettings;
      global.extensionSettings = extensionSettings;
      global.settings = settings;
      global.saveSettingsDebounced = contextObj.saveSettingsDebounced;
      global.saveMetadata = contextObj.saveMetadata;
      global.saveMetadataDebounced = contextObj.saveMetadataDebounced;
      global.saveChatDebounced = contextObj.saveChatDebounced;
      global.saveChatConditional = contextObj.saveChatConditional;
      global.substituteParams = contextObj.substituteParams;
      global.substituteParamsExtended = contextObj.substituteParamsExtended;
      global.setExtensionPrompt = contextObj.setExtensionPrompt;
      global.getExtensionPrompt = contextObj.getExtensionPrompt;
      global.getRequestHeaders = contextObj.getRequestHeaders;
      global.callPopup = contextObj.callPopup;
      global.callGenericPopup = contextObj.callGenericPopup;
      global.registerSlashCommand = noop;
      global.doExtrasFetch = function() { return Promise.reject(new Error('Extras 未连接')); };
      global.renderTemplate = function() { return Promise.resolve(''); };
      global.renderTemplateAsync = function() { return Promise.resolve(''); };
      global.delay = function() { return Promise.resolve(); };
      global.isAdmin = function() { return false; };
      global.t = function(s) { return s; };
      global.__stExports = {};
      const jQuery = function(sel) {
        if (typeof sel === 'function') { try { sel(); } catch (e) { logs.push(String(e)); } }
        return chain;
      };
      jQuery.fn = {};
      jQuery.extend = function(target) {
        target = target || {};
        for (let i = 1; i < arguments.length; i++) {
          const src = arguments[i] || {};
          for (const k in src) { if (Object.prototype.hasOwnProperty.call(src, k)) target[k] = src[k]; }
        }
        return target;
      };
      jQuery.each = function(arr, cb) {
        if (Array.isArray(arr)) { arr.forEach(function(v, i) { cb(i, v); }); }
        else if (arr) { Object.keys(arr).forEach(function(k) { cb(k, arr[k]); }); }
        return arr;
      };
      jQuery.map = function(arr, cb) { return Array.isArray(arr) ? arr.map(function(v, i) { return cb(v, i); }) : []; };
      global.$ = global.jQuery = jQuery;
      global.__stModule = function(src) {
        return new Proxy({}, {
          get: function(t, p) {
            if (p === 'default') return global;
            if (p === 'then' || p === Symbol.toPrimitive) return undefined;
            if (Object.prototype.hasOwnProperty.call(global, p)) return global[p];
            return chain;
          }
        });
      };
      global.__stImport = function(src, name) {
        if (name === 'default') return global.__stModule(src).default;
        if (name === 'event_types') return global.event_types;
        if (name === 'eventSource') return eventSource;
        if (name === 'extension_settings') return extensionSettings;
        if (name === 'SillyTavern') return SillyTavern;
        if (name === 'getContext') return getContext;
        if (name === 'saveSettingsDebounced') return contextObj.saveSettingsDebounced;
        if (name === 'saveSettings') return contextObj.saveSettings;
        if (name === 'substituteParams') return contextObj.substituteParams;
        if (name === 'setExtensionPrompt') return contextObj.setExtensionPrompt;
        if (Object.prototype.hasOwnProperty.call(global, name)) return global[name];
        return chain;
      };
      global.__stListenerStats = function() {
        const ev = {};
        let total = 0;
        for (const k in listeners) {
          if (listeners[k] && listeners[k].length) { ev[k] = listeners[k].length; total += listeners[k].length; }
        }
        return JSON.stringify({ total: total, events: ev });
      };
      global.__stSetEvents = function(obj) {
        if (typeof obj === 'string') { try { obj = JSON.parse(obj); } catch (e) { obj = {}; } }
        global.event_types = obj || {};
        contextObj.event_types = global.event_types;
        contextObj.eventTypes = global.event_types;
      };
      global.__stRunHook = function(name) {
        try {
          const fn = global.__stExports && global.__stExports[name];
          if (typeof fn === 'function') {
            const r = fn();
            if (r && typeof r.then === 'function') { r.catch(function(e) { logs.push('hook ' + name + ': ' + String(e)); }); }
          }
          return JSON.stringify({ ok: true });
        } catch (e) {
          return JSON.stringify({ ok: false, error: String(e && e.message ? e.message : e) });
        }
      };
      // ---- Atelier 宿主桥 + 酒馆助手（TavernHelper）兼容 API ----
      function stHost(op, args) {
        try {
          if (typeof __stNativeHost !== 'function') return null;
          const raw = __stNativeHost(String(op), JSON.stringify(args == null ? {} : args));
          if (typeof raw !== 'string' || !raw) return null;
          return JSON.parse(raw);
        } catch (e) { logs.push('host ' + op + ': ' + String(e)); return null; }
      }
      function helperOn(event, fn) {
        if (typeof fn === 'function') { (helperEmitter[event] = helperEmitter[event] || []).push(fn); }
        return { stop: function() { helperOff(event, fn); } };
      }
      function helperOnce(event, fn) {
        const wrapped = function() { helperOff(event, wrapped); return fn.apply(null, arguments); };
        return helperOn(event, wrapped);
      }
      function helperOff(event, fn) {
        if (!helperEmitter[event]) return;
        helperEmitter[event] = helperEmitter[event].filter(function(h) { return h !== fn; });
      }
      function helperEmit(event) {
        const args = Array.prototype.slice.call(arguments, 1);
        (helperEmitter[event] || []).slice().forEach(function(fn) {
          try {
            const ret = fn.apply(null, args);
            if (ret && typeof ret.then === 'function') ret.catch(function(e) { logs.push(String(e)); });
          } catch (e) { logs.push(String(e && e.message ? e.message : e)); }
        });
      }
      const TavernHelper = {
        getVariables: function(option) {
          const r = stHost('vars.get', {});
          return (r && r.variables) || {};
        },
        replaceVariables: function(vars) {
          const r = stHost('vars.set', { variables: vars || {} });
          return !!(r && r.ok !== false);
        },
        updateVariablesWith: function(updater) {
          const cur = TavernHelper.getVariables();
          let next = cur;
          try { next = typeof updater === 'function' ? updater(cur) : cur; } catch (e) { logs.push(String(e)); }
          if (next && typeof next === 'object') TavernHelper.replaceVariables(next);
          return next;
        },
        getChatMessages: function(range) {
          const r = stHost('chat.getMessages', {});
          let list = (r && r.messages) || [];
          if (typeof range === 'number') { list = list.slice(-Math.max(0, range)); }
          else if (typeof range === 'string' && /^\d+-\d+$/.test(range)) {
            const parts = range.split('-').map(function(x) { return parseInt(x, 10); });
            list = list.filter(function(m) { return m.message_id >= parts[0] && m.message_id <= parts[1]; });
          }
          return list;
        },
        setChatMessages: function(msgs) { return stHost('chat.setMessages', { messages: msgs || [] }); },
        createChatMessages: function(msgs) { return stHost('chat.createMessages', { messages: msgs || [] }); },
        deleteChatMessages: function(ids) { return stHost('chat.deleteMessages', { ids: ids || [] }); },
        getWorldbook: function(name) {
          const r = stHost('worldbook.get', { name: name == null ? '' : String(name) });
          let list = (r && r.entries) || [];
          if (name && typeof name === 'string') list = list.filter(function(e) { return e.book === name; });
          return list;
        },
        replaceWorldbook: function(entries) { return stHost('worldbook.replace', { entries: entries || [] }); },
        getLorebookEntries: function(name) { return TavernHelper.getWorldbook(name); },
        replaceLorebookEntries: function(entries) { return stHost('worldbook.replace', { entries: entries || [] }); },
        triggerSlash: function(cmd) {
          const r = stHost('slash.run', { command: String(cmd == null ? '' : cmd) });
          if (!r) return '';
          if (r.error) logs.push('slash: ' + r.error);
          return r.output || r.error || '';
        },
        formatAsTavernRegexedString: function(text, placement, options) {
          const r = stHost('regex.format', {
            text: String(text == null ? '' : text),
            placement: placement == null ? 2 : placement,
            depth: (options && options.depth) || 0,
            isMarkdown: (options && options.isMarkdown) !== false
          });
          return (r && r.text !== undefined) ? r.text : String(text == null ? '' : text);
        },
        substitudeMacros: function(text) {
          const r = stHost('macros.resolve', { text: String(text == null ? '' : text) });
          return (r && r.text !== undefined) ? r.text : String(text == null ? '' : text);
        },
        getCharData: function() {
          const r = stHost('char.data', {});
          return (r && r.char) || {};
        },
        getCurrentCharName: function() { return contextObj.characterName || contextObj.name2; },
        getUserName: function() { return contextObj.userName || contextObj.name1; },
        getCharacterNames: function() {
          return (contextObj.characters || []).map(function(c) { return c && c.name; }).filter(Boolean);
        },
        eventOn: helperOn, eventOnce: helperOnce, eventOff: helperOff,
        eventRemoveListener: helperOff, eventEmit: helperEmit,
        getVariablesLegacy: function() { return TavernHelper.getVariables(); },
        getButtonEvent: function() { return {}; }
      };
      TavernHelper.substituteMacros = TavernHelper.substitudeMacros;
      global.TavernHelper = TavernHelper;
      global.getVariables = TavernHelper.getVariables;
      global.replaceVariables = TavernHelper.replaceVariables;
      global.updateVariablesWith = TavernHelper.updateVariablesWith;
      global.getChatMessages = TavernHelper.getChatMessages;
      global.setChatMessages = TavernHelper.setChatMessages;
      global.createChatMessages = TavernHelper.createChatMessages;
      global.deleteChatMessages = TavernHelper.deleteChatMessages;
      global.getWorldbook = TavernHelper.getWorldbook;
      global.triggerSlash = TavernHelper.triggerSlash;
      global.formatAsTavernRegexedString = TavernHelper.formatAsTavernRegexedString;
      global.substitudeMacros = TavernHelper.substitudeMacros;
      global.substituteMacros = TavernHelper.substitudeMacros;
      global.getCharData = TavernHelper.getCharData;
      global.getCurrentCharName = TavernHelper.getCurrentCharName;
      global.getUserName = TavernHelper.getUserName;
      global.getCharacterNames = TavernHelper.getCharacterNames;
      global.eventOn = helperOn;
      global.eventOnce = helperOnce;
      global.eventOff = helperOff;
      global.eventEmit = helperEmit;
      global.__stHost = stHost;
      // P1-11：执行已注册的酒馆扩展斜杠命令（argsJSON 为参数数组 JSON）。
      global.__stRunSlash = function(name, argsJSON) {
        const fn = slashCallbacks[String(name || '').replace(/^\/+/, '')];
        if (!fn) return JSON.stringify({ ok: false, error: '未注册的命令' });
        let args = [];
        try { const p = JSON.parse(argsJSON || '[]'); args = Array.isArray(p) ? p : [p]; } catch (e) { args = argsJSON ? [String(argsJSON)] : []; }
        try {
          const ret = fn.call(contextObj, args, args[0] == null ? '' : args[0]);
          if (ret && typeof ret.then === 'function') {
            ret.catch(function(e) { logs.push('slash ' + name + ': ' + String(e && e.message ? e.message : e)); });
            return JSON.stringify({ ok: true, output: '' });
          }
          return JSON.stringify({ ok: true, output: ret == null ? '' : String(ret) });
        } catch (e) {
          return JSON.stringify({ ok: false, error: String(e && e.message ? e.message : e) });
        }
      };

      global.__stDispatch = function(event, payloadJSON) {
        const payload = JSON.parse(payloadJSON || '{}');
        if (payload.chat) contextObj.chat = payload.chat;
        if (payload.characters) contextObj.characters = payload.characters;
        if (payload.characterName !== undefined) { contextObj.name2 = payload.characterName; contextObj.characterName = payload.characterName; }
        if (payload.userName !== undefined) { contextObj.name1 = payload.userName; contextObj.userName = payload.userName; }
        if (payload.characterId !== undefined) contextObj.characterId = payload.characterId;
        if (payload.maxContext) { contextObj.max_context = payload.maxContext; contextObj.maxContext = payload.maxContext; }
        if (payload.chatId) contextObj.chatId = payload.chatId;
        if (event === 'generation_started' || event === 'generate_before_combine_prompts') {
          for (const k in injected) delete injected[k];
          for (const k in contextObj.extension_prompts) delete contextObj.extension_prompts[k];
        }
        let resultText = payload.text;
        let args = Array.isArray(payload.args) ? payload.args : [];
        if (event === 'message_received' || event === 'character_message_rendered') {
          args = [Math.max(0, contextObj.chat.length - 1), payload.messageType || 'normal'];
        } else if (event === 'message_sent' || event === 'user_message_rendered') {
          args = [Math.max(0, contextObj.chat.length - 1)];
        } else if (event === 'generation_started') {
          args = [payload.generationType || 'normal', { automatic_trigger: false, dryRun: false }, false];
        } else if (event === 'generation_ended') {
          args = [contextObj.chat.length];
        } else if (event === 'chat_id_changed' || event === 'chat_changed') {
          args = [contextObj.chatId];
        }
        (listeners[event] || []).slice().forEach(function(fn) {
          try {
            const ret = fn.apply(null, args);
            if (typeof ret === 'string' && ret.length) resultText = ret;
            if (ret && typeof ret.then === 'function') ret.catch(function(e) { logs.push(String(e)); });
          } catch (e) { logs.push(String(e && e.message ? e.message : e)); }
        });
        if (helperEmitter[event]) helperEmit(event, args);
        if ((event === 'message_received' || event === 'message_sent' || event === 'generation_ended') && Array.isArray(contextObj.chat) && contextObj.chat.length) {
          const last = contextObj.chat[contextObj.chat.length - 1];
          if (last && typeof last.mes === 'string' && last.mes !== payload.originalLastMessage) resultText = last.mes;
        }
        const injectionList = [];
        Object.keys(contextObj.extension_prompts || {}).forEach(function(k) {
          const ep = contextObj.extension_prompts[k];
          if (ep && ep.value !== undefined && ep.value !== null && String(ep.value).trim()) {
            injectionList.push({
              key: k, value: String(ep.value),
              position: ep.position == null ? 0 : ep.position,
              depth: ep.depth == null ? 4 : ep.depth,
              role: ep.role == null ? 0 : ep.role,
              scan: ep.scan !== false
            });
          }
        });
        return JSON.stringify({
          text: resultText === undefined ? null : resultText,
          prompts: Object.keys(injected).map(function(k) { return injected[k]; }),
          injections: injectionList,
          logs: logs.slice(-10)
        });
      };
    })(typeof globalThis !== 'undefined' ? globalThis : this);
    """#
}

// MARK: - Store 集成：导入、重载与生命周期

extension Store {
    func stExtensionsDirectory() -> URL {
        dataDirectory.appendingPathComponent("extensions", isDirectory: true)
    }

    /// P1-15：UI 入口在后台线程解压与校验 ZIP，避免最长 20 秒的安全解压超时阻塞主线程。
    @discardableResult
    func importSillyTavernExtensionAsync(from url: URL) async -> Bool {
        let dataDir = dataDirectory
        do {
            let info = try await Task.detached(priority: .userInitiated) {
                try STExtensionInstaller.install(from: url, dataDirectory: dataDir)
            }.value
            return registerSillyTavernExtension(info)
        } catch {
            extensionRuntimeNotice = "导入酒馆扩展失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func importSillyTavernExtension(from url: URL) -> Bool {
        do {
            let info = try STExtensionInstaller.install(from: url, dataDirectory: dataDirectory)
            return registerSillyTavernExtension(info)
        } catch {
            extensionRuntimeNotice = "导入酒馆扩展失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func registerSillyTavernExtension(_ info: ExtensionInfo) -> Bool {
        do {
            let err = withSTHost { STExtensionRuntime.shared.reload(ext: info, dataDirectory: dataDirectory) }
            if let idx = extensions.firstIndex(where: { $0.id == info.id }) { extensions[idx] = info } else { extensions.append(info) }
            let missingDeps = Store.missingSTDependencies(for: info, installed: extensions)
            if let err {
                extensionErrors[info.id] = err
                extensionRuntimeNotice = "已导入扩展「\(info.name)」，但脚本加载失败：\(err)"
                    + (missingDeps.isEmpty ? "" : "；另外缺少依赖扩展：\(missingDeps.joined(separator: "、"))")
            } else {
                extensionErrors.removeValue(forKey: info.id)
                let stats = STExtensionRuntime.shared.currentListenerStats(info.id)
                let hooksInfo = info.manifestHooks.isEmpty ? "" : "，声明 \(info.manifestHooks.count) 个钩子"
                let listenerInfo = stats.map { "，注册 \($0.total) 个事件监听" } ?? ""
                if !missingDeps.isEmpty {
                    extensionRuntimeNotice = "已导入酒馆扩展「\(info.name)」\(hooksInfo)\(listenerInfo)，但缺少依赖扩展：\(missingDeps.joined(separator: "、"))——请先导入并启用这些扩展，否则部分功能不会生效。"
                } else if let stats, stats.total == 0, info.manifestHooks.isEmpty {
                    extensionRuntimeNotice = "已导入「\(info.name)」：脚本语法通过，但未检测到事件监听或钩子（可能依赖网页界面/未兼容 API），在兼容沙盒内很可能不会生效。"
                } else {
                    extensionRuntimeNotice = "已导入酒馆扩展「\(info.name)」\(hooksInfo)\(listenerInfo)。仅提示词注入与回复文本改写会生效，界面/CSS 不会显示。"
                }
            }
            _ = persistLibrary()
            return true
        } catch {
            extensionRuntimeNotice = "导入酒馆扩展失败：\(error.localizedDescription)"
            return false
        }
    }

    func reloadExtensionRuntime(_ id: String) {
        guard let ext = extensions.first(where: { $0.id == id }) else { return }
        if ext.isSillyTavern {
            if let err = withSTHost({ STExtensionRuntime.shared.reload(ext: ext, dataDirectory: dataDirectory) }) {
                extensionErrors[id] = err
                extensionRuntimeNotice = "扩展「\(ext.name)」脚本加载失败：\(err)"
            } else {
                extensionErrors.removeValue(forKey: id)
                let total = STExtensionRuntime.shared.currentListenerStats(ext.id)?.total ?? 0
                let missingDeps = Store.missingSTDependencies(for: ext, installed: extensions)
                extensionRuntimeNotice = "已重载扩展「\(ext.name)」（\(total) 个事件监听）。仅提示词注入与文本改写生效。"
                    + (missingDeps.isEmpty ? "" : "缺少依赖扩展：\(missingDeps.joined(separator: "、"))。")
            }
        } else {
            extensionRuntimeNotice = "已重新载入旧版 JSON 扩展「\(ext.name)」。"
        }
    }

    /// 扫描 data/extensions/*/manifest.json，将未登记的 SillyTavern 扩展补进库中。
    @discardableResult
    func scanSillyTavernExtensionsOnDisk() -> Int {
        let fm = FileManager.default
        let root = stExtensionsDirectory()
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return 0 }
        var added = 0
        for dir in dirs {
            let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir, fm.fileExists(atPath: dir.appendingPathComponent("manifest.json").path) else { continue }
            let folder = dir.lastPathComponent
            let id = "st-\(STExtensionInstaller.sanitizeFolderName(folder).lowercased())"
            if extensions.contains(where: { $0.id == id || $0.installFolder == folder }) { continue }
            do {
                let manifest = try STExtensionInstaller.readManifest(root: dir)
                let info = ExtensionInfo(
                    id: id,
                    name: manifest.displayName.isEmpty ? folder : manifest.displayName,
                    description: "SillyTavern 扩展（磁盘扫描）",
                    prompt: "", script: "", permissions: ["sillytavern-compat"], worldEntries: [], enabled: true,
                    source: "sillytavern", version: manifest.version, author: manifest.author, homePage: manifest.homePage,
                    installFolder: folder, entryJS: manifest.js, entryCSS: manifest.css, loadingOrder: manifest.loadingOrder,
                    manifestHooks: manifest.hooks, stRequires: manifest.requiresList, stOptional: manifest.optionalList, stDependencies: manifest.dependencies
                )
                extensions.append(info)
                added += 1
            } catch {
                continue
            }
        }
        if added > 0 { _ = persistLibrary() }
        return added
    }
}
