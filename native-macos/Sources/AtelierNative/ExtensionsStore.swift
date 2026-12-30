import Foundation

extension Store {
    private func stChatEntries(appendAssistantText: String?, speakerName: String, userName: String) -> [[String: Any]] {
        let charName = speakerName.isEmpty ? (currentCharacter?.name ?? currentGroup?.name ?? "角色") : speakerName
        var entries: [[String: Any]] = (currentSession?.messages ?? []).map { msg in
            let isUser = msg.role == "user"
            let name: String
            if isUser { name = userName } else if msg.role == "assistant" { name = msg.speakerName.isEmpty ? charName : msg.speakerName } else { name = "System" }
            return ["name": name, "is_user": isUser, "mes": MessageTextSanitizer.displayText(msg.content), "is_system": msg.role == "system"]
        }
        if let assistant = appendAssistantText {
            entries.append(["name": charName, "is_user": false, "mes": assistant, "is_system": false])
        }
        return entries
    }

    private func stCharactersPayload(characterName: String, userName: String) -> [[String: Any]] {
        var list: [[String: Any]] = []
        for c in characters.prefix(64) {
            list.append(["name": c.name, "avatar": c.avatarURL?.lastPathComponent ?? "none", "description": c.description, "personality": c.personality, "scenario": c.scenario])
        }
        if list.isEmpty { list.append(["name": characterName, "avatar": "none", "description": "", "personality": "", "scenario": ""]) }
        _ = userName
        return list
    }

    /// 在调度期间安装宿主桥回调，让酒馆扩展 JS 能同步读写变量/消息/世界书/斜杠/正则。
    func withSTHost<T>(_ body: () -> T) -> T {
        let previous = STExtensionRuntime.shared.hostHandler
        STExtensionRuntime.shared.hostHandler = makeSTHostHandler()
        defer { STExtensionRuntime.shared.hostHandler = previous }
        return body()
    }

    func applyExtensionBeforePrompt(_ result: PromptBuilder.Result, characterName: String, userName: String) -> PromptBuilder.Result {
        let scripts = extensions.filter { $0.enabled && $0.source != "sillytavern" && !$0.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let stExts = extensions.filter { $0.enabled && $0.isSillyTavern && !$0.entryJS.isEmpty }
        guard !scripts.isEmpty || !stExts.isEmpty else { return result }
        // P2-10：首条消息不一定是 system（自定义预设可把首块设为 user/assistant）；优先改写首条 system，
        // 没有 system 时在开头补一条 system 承载扩展钩子与注入，而不是静默跳过全部扩展。
        let originalSystemIndex = result.messages.firstIndex(where: { $0.role == "system" })
        let originalSystemContent = originalSystemIndex.map { result.messages[$0].content } ?? ""
        var first = originalSystemIndex.map { result.messages[$0] } ?? ChatTurnMessage(role: "system", content: "")
        let chatMessages = (currentSession?.messages ?? []).map { ["role": $0.role, "content": MessageTextSanitizer.displayText($0.content)] }
        let world = extensions.filter { $0.enabled }.flatMap { $0.worldEntries }.map { loreToDict($0) }
        var logs: [String] = []
        for ext in scripts {
            let hook = ExtensionRuntime.execute(script: ext.script, hook: "beforePrompt", text: first.content, messages: chatMessages, worldEntries: world, characterName: characterName, userName: userName)
            if let err = hook.error { logs.append("\(ext.name)[beforePrompt]：\(err)") }
            else if let t = hook.text, !t.isEmpty { first = ChatTurnMessage(role: "system", content: t) }
        }
        // 结构化注入：position=2（in-chat）按 depth 插入聊天轮次，position=0/1 追加到系统提示词。
        var depthInjects: [(depth: Int, role: String, title: String, content: String)] = []
        var seenInjections = Set<String>()
        if !stExts.isEmpty {
            let stChat = stChatEntries(appendAssistantText: nil, speakerName: characterName, userName: userName)
            let stChars = stCharactersPayload(characterName: characterName, userName: userName)
            withSTHost {
                for ext in stExts {
                    var payload: [String: Any] = [
                        "text": first.content,
                        "chat": stChat,
                        "characters": stChars,
                        "characterName": characterName,
                        "userName": userName,
                        "characterId": 0,
                        "chatId": currentSession?.id ?? "atelier",
                        "maxContext": contextLength
                    ]
                    var prompts: [String] = []
                    var structured: [[String: Any]] = []
                    var failed: String?
                    for ev in ["generation_started", "generate_before_combine_prompts", "chat_completion_prompt_ready"] {
                        let r = STExtensionRuntime.shared.dispatch(ext, dataDirectory: dataDirectory, event: ev, payload: payload)
                        if let err = r.error { failed = err; break }
                        prompts.append(contentsOf: r.prompts)
                        structured.append(contentsOf: r.injections)
                        if let t = r.text, !t.isEmpty { payload["text"] = t }
                    }
                    if let failed {
                        extensionErrors[ext.id] = failed
                        logs.append("\(ext.name)[ST]：\(failed)")
                        continue
                    }
                    extensionErrors.removeValue(forKey: ext.id)
                    let base = (payload["text"] as? String) ?? first.content
                    if base != first.content { first = ChatTurnMessage(role: "system", content: base) }
                    // 结构化注入优先（保留深度/角色）；没有结构化信息的旧式 prompts 继续并入系统提示词。
                    if structured.isEmpty {
                        let uniquePrompts = Array(NSOrderedSet(array: prompts)) as? [String] ?? prompts
                        let nonEmpty = uniquePrompts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        if !nonEmpty.isEmpty {
                            let injected = "【扩展：\(ext.name)】\n" + nonEmpty.joined(separator: "\n")
                            first = ChatTurnMessage(role: "system", content: first.content + "\n\n" + injected)
                        }
                    } else {
                        for inj in structured {
                            let key = (inj["key"] as? String) ?? "inject"
                            let value = ((inj["value"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !value.isEmpty else { continue }
                            let dedupe = "\(ext.id)|\(key)|\(value)"
                            if seenInjections.contains(dedupe) { continue }
                            seenInjections.insert(dedupe)
                            let pos = (inj["position"] as? NSNumber)?.intValue ?? 0
                            let depth = (inj["depth"] as? NSNumber)?.intValue ?? 4
                            let roleNum = (inj["role"] as? NSNumber)?.intValue ?? 0
                            let role = roleNum == 1 ? "user" : (roleNum == 2 ? "assistant" : "system")
                            let title = "\(ext.name)·\(key)"
                            if pos == 2 {
                                depthInjects.append((depth: max(0, depth), role: role, title: title, content: value))
                            } else {
                                first = ChatTurnMessage(role: "system", content: first.content + "\n\n【扩展：\(title)】\n" + value)
                            }
                        }
                    }
                }
            }
        }
        extensionRuntimeNotice = logs.isEmpty ? nil : logs.joined(separator: "；")
        var hookedMessages = result.messages
        let systemChanged = first.content != originalSystemContent
        if systemChanged {
            if let si = originalSystemIndex { hookedMessages[si] = first } else { hookedMessages.insert(first, at: 0) }
        }
        if !depthInjects.isEmpty {
            // 深度大的先插入（更靠近历史前部）；相同深度按出现顺序追加在后。
            for inj in depthInjects.sorted(by: { $0.depth > $1.depth }) {
                let pos = max(1, min(hookedMessages.count, hookedMessages.count - inj.depth))
                let msgRole = inj.role == "user" ? "user" : (inj.role == "assistant" ? "assistant" : "system")
                hookedMessages.insert(ChatTurnMessage(role: msgRole, content: "【扩展：\(inj.title)】\n\(inj.content)"), at: pos)
            }
        }
        guard systemChanged || !depthInjects.isEmpty else { return result }
        return PromptBuilder.Result(messages: hookedMessages, matchedLoreTitles: result.matchedLoreTitles, droppedHistoryCount: result.droppedHistoryCount, systemPromptChars: max(first.content.count, result.systemPromptChars), diagnostics: result.diagnostics)
    }

    func applyExtensionAfterResponse(_ text: String, speakerName: String) -> String {
        let scripts = extensions.filter { $0.enabled && $0.source != "sillytavern" && !$0.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let stExts = extensions.filter { $0.enabled && $0.isSillyTavern && !$0.entryJS.isEmpty }
        guard !text.isEmpty, (!scripts.isEmpty || !stExts.isEmpty) else { return text }
        let charName = speakerName.isEmpty ? (currentCharacter?.name ?? currentGroup?.name ?? "角色") : speakerName
        let messages = (currentSession?.messages ?? []).map { ["role": $0.role, "content": MessageTextSanitizer.displayText($0.content)] }
        let world = extensions.filter { $0.enabled }.flatMap { $0.worldEntries }.map { loreToDict($0) }
        var out = text
        var logs: [String] = []
        for ext in scripts {
            let hook = ExtensionRuntime.execute(script: ext.script, hook: "afterResponse", text: out, messages: messages, worldEntries: world, characterName: charName, userName: personaName)
            if let err = hook.error { logs.append("\(ext.name)[afterResponse]：\(err)") }
            else if let t = hook.text, !t.isEmpty { out = t }
        }
        if !stExts.isEmpty {
            let original = out
            let stChat = stChatEntries(appendAssistantText: out, speakerName: charName, userName: personaName)
            let stChars = stCharactersPayload(characterName: charName, userName: personaName)
            withSTHost {
            for ext in stExts {
                let payload: [String: Any] = [
                    "text": out,
                    "originalLastMessage": original,
                    "chat": stChat,
                    "characters": stChars,
                    "characterName": charName,
                    "userName": personaName,
                    "characterId": 0,
                    "chatId": currentSession?.id ?? "atelier",
                    "maxContext": contextLength
                ]
                var failed: String?
                var updated: String?
                for ev in ["message_received", "character_message_rendered", "generation_ended"] {
                    let r = STExtensionRuntime.shared.dispatch(ext, dataDirectory: dataDirectory, event: ev, payload: payload)
                    if let err = r.error { failed = err; break }
                    if let t = r.text, !t.isEmpty { updated = t }
                }
                if let failed {
                    extensionErrors[ext.id] = failed
                    logs.append("\(ext.name)[ST]：\(failed)")
                    continue
                }
                extensionErrors.removeValue(forKey: ext.id)
                if let updated, !updated.isEmpty { out = updated }
            }
            }
        }
        if !logs.isEmpty { extensionRuntimeNotice = logs.joined(separator: "；") }
        return out
    }

    func importExtension(from url: URL) -> Bool {
        do {
            let data = try Data(contentsOf: url)
            guard let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CardToolsError.invalidFile("扩展 JSON 不是对象。")
            }
            if (raw["type"] as? String) == "script" || (raw["content"] != nil && raw["display_name"] == nil) {
                throw CardToolsError.invalidFile("这是酒馆助手脚本库 JSON（type=script），依赖酒馆助手网页环境，灯下扩展系统无法直接导入。")
            }
            if raw["display_name"] != nil || raw["js"] != nil {
                throw CardToolsError.invalidFile("这是 SillyTavern 扩展 manifest，请通过「设置 → 插件 → 酒馆扩展」导入酒馆扩展目录或 ZIP（JavaScriptCore 兼容层；依赖真实 DOM 的界面扩展不会渲染）；灯下原生插件请用「设置 → 插件 → 灯下插件」的 ZIP 安装。")
            }
            let id = JSONField.string(raw["id"])
            let name = JSONField.string(raw["name"])
            guard JSONField.int(raw["version"], default: 1) == 1, !id.isEmpty, !name.isEmpty else {
                throw CardToolsError.invalidFile("扩展需要 version: 1、id 与 name。")
            }
            let info = ExtensionInfo(
                id: id, name: name,
                description: JSONField.string(raw["description"]),
                prompt: JSONField.string(raw["prompt"]),
                script: JSONField.string(raw["script"]),
                permissions: JSONField.list(raw["permissions"]).map { JSONField.string($0) },
                worldEntries: ShardParsing.parseLoreEntries(from: raw["worldInfo"], prefix: "ext-\(id)"),
                enabled: JSONField.bool(raw["enabled"], default: true)
            )
            guard !info.prompt.isEmpty || !info.script.isEmpty || !info.worldEntries.isEmpty else {
                throw CardToolsError.invalidFile("扩展至少需要提示词、世界书条目或脚本之一。")
            }
            if let idx = extensions.firstIndex(where: { $0.id == id }) { extensions[idx] = info } else { extensions.append(info) }
            _ = persistLibrary()
            extensionRuntimeNotice = "已导入扩展「\(name)」。"
            return true
        } catch {
            extensionRuntimeNotice = "导入扩展失败：\(error.localizedDescription)"
            return false
        }
    }

    func toggleExtension(_ id: String) {
        if let i = extensions.firstIndex(where: { $0.id == id }) {
            extensions[i].enabled.toggle()
            if extensions[i].isSillyTavern {
                if extensions[i].enabled {
                    if let err = withSTHost({ STExtensionRuntime.shared.reload(ext: extensions[i], dataDirectory: dataDirectory) }) {
                        extensionErrors[id] = err
                        extensionRuntimeNotice = "已启用扩展「\(extensions[i].name)」，但脚本加载失败：\(err)"
                    } else {
                        extensionErrors.removeValue(forKey: id)
                        let total = STExtensionRuntime.shared.currentListenerStats(extensions[i].id)?.total ?? 0
                        extensionRuntimeNotice = total > 0
                            ? "已启用扩展「\(extensions[i].name)」（注册 \(total) 个事件监听；界面与 CSS 不生效）。"
                            : "已启用扩展「\(extensions[i].name)」，但未检测到事件监听，兼容沙盒内可能不会生效。"
                    }
                } else {
                    STExtensionRuntime.shared.unload(id)
                    extensionRuntimeNotice = "已停用扩展「\(extensions[i].name)」。"
                }
            } else {
                extensionRuntimeNotice = extensions[i].enabled ? "已启用扩展「\(extensions[i].name)」。" : "已停用扩展「\(extensions[i].name)」。"
            }
            _ = persistLibrary()
        }
    }

    func deleteExtension(_ id: String) {
        if let ext = extensions.first(where: { $0.id == id }), ext.isSillyTavern, !ext.installFolder.isEmpty {
            STExtensionRuntime.shared.unload(id)
            let folder = stExtensionsDirectory().appendingPathComponent(ext.installFolder, isDirectory: true)
            let standardRoot = stExtensionsDirectory().standardizedFileURL.path
            if folder.standardizedFileURL.path.hasPrefix(standardRoot + "/") {
                try? FileManager.default.removeItem(at: folder)
            }
        }
        extensionErrors.removeValue(forKey: id)
        extensions.removeAll { $0.id == id }
        _ = persistLibrary()
        extensionRuntimeNotice = "已删除扩展。"
    }

    func addExtension(name: String, prompt: String, script: String = "") {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        let id = "ext-\(UUID().uuidString.lowercased().prefix(8))"
        extensions.append(ExtensionInfo(id: id, name: n, description: "本地创建", prompt: prompt, script: script, permissions: ["text", "messages"], worldEntries: [], enabled: true))
        _ = persistLibrary()
        extensionRuntimeNotice = "已创建扩展「\(n)」。"
    }
}

extension Store {
    func updateTextRule(_ id: String, _ mutate: (inout TextRule) -> Void) {
        if let i = textRules.firstIndex(where: { $0.id == id }) {
            mutate(&textRules[i])
            _ = persistLibrary()
        }
    }

    func deleteTextRule(_ id: String) {
        textRules.removeAll { $0.id == id }
        _ = persistLibrary()
    }

    func addTextRule(name: String, pattern: String, flags: String, replacement: String, scope: String, runOnPrompt: Bool, runOnDisplay: Bool, placements: [Int] = [], minDepth: Int? = nil, maxDepth: Int? = nil, trimStrings: [String] = [], substituteRegex: Int = 0, runOnEdit: Bool = false) {
        let rule = TextRule(id: "rule-\(UUID().uuidString.lowercased())", name: name, pattern: pattern, flags: flags, replacement: replacement, enabled: true, scope: scope, runOnPrompt: runOnPrompt, runOnDisplay: runOnDisplay, minDepth: minDepth, maxDepth: maxDepth, placements: placements, trimStrings: trimStrings, substituteRegex: substituteRegex, runOnEdit: runOnEdit)
        textRules.append(rule)
        _ = persistLibrary()
    }

    func reloadExtensionsFromDisk() {
        STExtensionRuntime.shared.unloadAll()
        // 只刷新扩展目录与扩展列表，不调用 loadFromDisk() 重载整个数据库，避免覆盖内存中的会话与角色修改。
        if let dirs = try? FileManager.default.contentsOfDirectory(at: stExtensionsDirectory(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for dir in dirs {
                let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDir, let manifest = try? STExtensionInstaller.readManifest(root: dir) else { continue }
                let folder = dir.lastPathComponent
                let id = "st-\(STExtensionInstaller.sanitizeFolderName(folder).lowercased())"
                guard let idx = extensions.firstIndex(where: { $0.id == id || $0.installFolder == folder }) else { continue }
                var ext = extensions[idx]
                ext.name = manifest.displayName.isEmpty ? folder : manifest.displayName
                ext.version = manifest.version
                ext.author = manifest.author
                ext.entryJS = manifest.js
                ext.entryCSS = manifest.css
                ext.loadingOrder = manifest.loadingOrder
                ext.manifestHooks = manifest.hooks
                ext.stRequires = manifest.requiresList
                ext.stOptional = manifest.optionalList
                ext.stDependencies = manifest.dependencies
                extensions[idx] = ext
            }
        }
        let scanned = scanSillyTavernExtensionsOnDisk()
        var errors = 0
        withSTHost {
            for ext in extensions where ext.isSillyTavern && ext.enabled && !ext.entryJS.isEmpty {
                if let err = STExtensionRuntime.shared.reload(ext: ext, dataDirectory: dataDirectory) {
                    extensionErrors[ext.id] = err
                    errors += 1
                } else {
                    extensionErrors.removeValue(forKey: ext.id)
                }
            }
        }
        _ = persistLibrary()
        let stCount = extensions.filter { $0.isSillyTavern }.count
        extensionRuntimeNotice = "已重新扫描扩展目录：\(stCount) 个 SillyTavern 扩展（新发现 \(scanned) 个）\(errors > 0 ? "，\(errors) 个脚本加载失败" : "")。"
    }

    // MARK: - 酒馆扩展事件派发（补全 SillyTavern 事件）

    /// 向所有已启用酒馆扩展派发一个 SillyTavern 事件（不覆盖 applyExtensionBeforePrompt / applyExtensionAfterResponse
    /// 已负责的提示词与回复改写类事件）。每个扩展的返回值这里只用于发现脚本错误，不写回文本。
    /// 构造酒馆扩展 / 酒馆助手脚本事件的载荷：chat 取会话当前真实消息，不再额外追加合成消息
    /// （事件触发点都在消息写入会话之后，追加会把同一条消息在 chat 里重复一份）。
    func stEventBasePayload(text: String? = nil, speakerName: String? = nil, extra: [String: Any] = [:]) -> [String: Any] {
        let charName = speakerName ?? currentCharacter?.name ?? currentGroup?.name ?? "角色"
        let textValue = text ?? (currentSession?.messages.last(where: { !$0.excludeFromContext })?.content ?? "")
        let stChat = stChatEntries(appendAssistantText: nil, speakerName: charName, userName: personaName)
        let stChars = stCharactersPayload(characterName: charName, userName: personaName)
        var payload: [String: Any] = [
            "text": textValue,
            "chat": stChat,
            "characters": stChars,
            "characterName": charName,
            "userName": personaName,
            "characterId": 0,
            "chatId": currentSession?.id ?? "atelier",
            "maxContext": contextLength
        ]
        for (k, v) in extra { payload[k] = v }
        guard JSONSerialization.isValidJSONObject(payload) else { return [:] }
        return payload
    }

    func emitSTEvent(_ event: String, text: String? = nil, speakerName: String? = nil, extra: [String: Any] = [:]) {
        // P1-10：酒馆助手脚本与 ST 扩展一起响应会话/消息生命周期事件（chat_changed / message_received 在调用点单独触发，这里避免重复）。
        if event != "chat_id_changed" && event != "chat_changed" && event != "message_received" {
            STScriptAutoRunner.shared.run(event: event, store: self)
        }
        let stExts = extensions.filter { $0.enabled && $0.isSillyTavern && !$0.entryJS.isEmpty }
        guard !stExts.isEmpty else { return }
        let payload = stEventBasePayload(text: text, speakerName: speakerName, extra: extra)
        guard !payload.isEmpty else { return }
        withSTHost {
            for ext in stExts {
                let r = STExtensionRuntime.shared.dispatch(ext, dataDirectory: dataDirectory, event: event, payload: payload)
                if let err = r.error { extensionErrors[ext.id] = err }
            }
        }
    }

    /// 检查扩展声明的 requires / dependencies 是否已安装并启用，返回缺失项名称。
    static func missingSTDependencies(for ext: ExtensionInfo, installed: [ExtensionInfo]) -> [String] {
        let need = (ext.stRequires + ext.stDependencies).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !need.isEmpty else { return [] }
        var have = Set<String>()
        for e in installed where e.enabled && e.id != ext.id {
            have.insert(e.id.lowercased())
            have.insert(e.installFolder.lowercased())
            have.insert(e.name.lowercased())
        }
        return need.filter { !have.contains($0.lowercased()) }
    }
}
