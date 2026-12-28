import Foundation

extension Store {
    func applyExtensionBeforePrompt(_ result: PromptBuilder.Result, characterName: String, userName: String) -> PromptBuilder.Result {
        let scripts = extensions.filter { $0.enabled && !$0.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !scripts.isEmpty, var first = result.messages.first, first.role == "system" else { return result }
        let chatMessages = (currentSession?.messages ?? []).map { ["role": $0.role, "content": MessageTextSanitizer.displayText($0.content)] }
        let world = extensions.filter { $0.enabled }.flatMap { $0.worldEntries }.map { loreToDict($0) }
        var logs: [String] = []
        for ext in scripts {
            let hook = ExtensionRuntime.execute(script: ext.script, hook: "beforePrompt", text: first.content, messages: chatMessages, worldEntries: world, characterName: characterName, userName: userName)
            if let err = hook.error { logs.append("\(ext.name)[beforePrompt]：\(err)") }
            else if let t = hook.text, !t.isEmpty { first = ChatTurnMessage(role: "system", content: t) }
        }
        extensionRuntimeNotice = logs.isEmpty ? nil : logs.joined(separator: "；")
        guard first.content != result.messages.first?.content else { return result }
        var hookedMessages = result.messages
        hookedMessages[0] = first
        return PromptBuilder.Result(messages: hookedMessages, matchedLoreTitles: result.matchedLoreTitles, droppedHistoryCount: result.droppedHistoryCount, systemPromptChars: first.content.count, diagnostics: result.diagnostics)
    }

    func applyExtensionAfterResponse(_ text: String, speakerName: String) -> String {
        let scripts = extensions.filter { $0.enabled && !$0.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !text.isEmpty, !scripts.isEmpty else { return text }
        let messages = (currentSession?.messages ?? []).map { ["role": $0.role, "content": MessageTextSanitizer.displayText($0.content)] }
        let world = extensions.filter { $0.enabled }.flatMap { $0.worldEntries }.map { loreToDict($0) }
        var out = text
        var logs: [String] = []
        for ext in scripts {
            let hook = ExtensionRuntime.execute(script: ext.script, hook: "afterResponse", text: out, messages: messages, worldEntries: world, characterName: speakerName.isEmpty ? (currentCharacter?.name ?? currentGroup?.name ?? "角色") : speakerName, userName: personaName)
            if let err = hook.error { logs.append("\(ext.name)[afterResponse]：\(err)") }
            else if let t = hook.text, !t.isEmpty { out = t }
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
            _ = persistLibrary()
            extensionRuntimeNotice = extensions[i].enabled ? "已启用扩展「\(extensions[i].name)」。" : "已停用扩展「\(extensions[i].name)」。"
        }
    }

    func deleteExtension(_ id: String) {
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

    func addTextRule(name: String, pattern: String, flags: String, replacement: String, scope: String, runOnPrompt: Bool, runOnDisplay: Bool) {
        let rule = TextRule(id: "rule-\(UUID().uuidString.lowercased())", name: name, pattern: pattern, flags: flags, replacement: replacement, enabled: true, scope: scope, runOnPrompt: runOnPrompt, runOnDisplay: runOnDisplay, minDepth: nil, maxDepth: nil)
        textRules.append(rule)
        _ = persistLibrary()
    }

    func reloadExtensionsFromDisk() {
        loadFromDisk()
        extensionRuntimeNotice = "已重新读取磁盘：当前 \(extensions.count) 个扩展、\(textRules.count) 条正则规则。"
    }
}
