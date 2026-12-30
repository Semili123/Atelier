import Foundation
import SwiftUI

/// 快捷回复按钮（兼容 SillyTavern Quick Reply Set 的 label / message / title / isHidden 字段）。
struct QuickReplyItem: Identifiable, Hashable {
    var id: String
    var label: String
    var message: String
    var title: String = ""
    var isHidden: Bool = false

    func toDict() -> [String: Any] {
        [
            "id": id,
            "label": label,
            "message": message,
            "title": title,
            "isHidden": isHidden
        ]
    }

    static func parseList(_ raw: Any?) -> [QuickReplyItem] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        var out: [QuickReplyItem] = []
        for dict in arr {
            let message = JSONField.string(dict["message"])
            var label = JSONField.string(dict["label"])
            if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let firstLine = message.split(whereSeparator: { $0 == "\n" || $0 == "|" }).first.map(String.init) ?? ""
                label = String(firstLine.trimmingCharacters(in: .whitespaces).prefix(12))
            }
            guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !label.isEmpty else { continue }
            var id = JSONField.string(dict["id"])
            if id.isEmpty || seen.contains(id) { id = "qr-\(UUID().uuidString.lowercased())" }
            seen.insert(id)
            out.append(QuickReplyItem(
                id: id,
                label: label,
                message: message,
                title: JSONField.string(dict["title"]),
                isHidden: JSONField.bool(dict["isHidden"])
            ))
        }
        return out
    }

    /// 解析 SillyTavern 快捷回复集合 JSON：`{ version, name, qrList: [...] }` 或纯数组。
    static func parseImport(_ data: Data) throws -> (name: String, items: [QuickReplyItem]) {
        let obj = try JSONSerialization.jsonObject(with: data)
        if let dict = obj as? [String: Any] {
            let name = JSONField.string(dict["name"], default: "导入的快捷回复")
            let rawList = dict["qrList"] ?? dict["quickReplies"] ?? dict["items"]
            let items = parseList(rawList)
            guard !items.isEmpty else {
                throw NSError(domain: "QuickReply", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON 中没有可用的快捷回复条目（qrList 为空）"])
            }
            return (name.isEmpty ? "导入的快捷回复" : name, items)
        }
        if let arr = obj as? [[String: Any]] {
            let items = parseList(arr)
            guard !items.isEmpty else {
                throw NSError(domain: "QuickReply", code: 2, userInfo: [NSLocalizedDescriptionKey: "JSON 数组中没有可用的快捷回复条目"])
            }
            return ("导入的快捷回复", items)
        }
        throw NSError(domain: "QuickReply", code: 3, userInfo: [NSLocalizedDescriptionKey: "不是有效的快捷回复 JSON"])
    }

    /// 导出为 SillyTavern v2 Quick Reply Set 格式。
    static func exportSet(name: String, items: [QuickReplyItem]) throws -> Data {
        let qrList: [[String: Any]] = items.enumerated().map { idx, item in
            [
                "id": idx + 1,
                "label": item.label,
                "message": item.message,
                "title": item.title,
                "isHidden": item.isHidden,
                "icon": "",
                "showLabel": true,
                "preventAutoExecute": true,
                "executeOnStartup": false,
                "executeOnUser": false,
                "executeOnAi": false,
                "executeOnChatChange": false,
                "executeOnGroupMemberDraft": false,
                "executeOnNewChat": false,
                "executeBeforeGeneration": false,
                "automationId": ""
            ]
        }
        let payload: [String: Any] = [
            "version": 2,
            "name": name,
            "disableSend": false,
            "placeBeforeInput": false,
            "injectInput": false,
            "color": "transparent",
            "onlyBorderColor": false,
            "qrList": qrList,
            "idIndex": items.count
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    }
}

extension Store {
    func consumePendingSystemInstruction(_ extra: String = "") -> String {
        guard !pendingSystemInstruction.isEmpty else { return extra }
        let pending = pendingSystemInstruction
        pendingSystemInstruction = ""
        return extra.isEmpty ? pending : pending + "\n\n" + extra
    }

    // MARK: - 快捷回复管理

    @discardableResult
    func addQuickReply(label: String, message: String) -> Bool {
        let l = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !m.isEmpty else {
            statusBanner = "快捷回复内容不能为空。"
            return false
        }
        let finalLabel = l.isEmpty ? String(m.split(whereSeparator: { $0 == "\n" || $0 == "|" }).first.map(String.init)?.prefix(12) ?? "快捷") : l
        quickReplies.append(QuickReplyItem(id: "qr-\(UUID().uuidString.lowercased())", label: finalLabel, message: m))
        _ = persistLibrary()
        return true
    }

    func updateQuickReply(_ item: QuickReplyItem) {
        guard let idx = quickReplies.firstIndex(where: { $0.id == item.id }) else { return }
        var cleaned = item
        cleaned.label = cleaned.label.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.message = cleaned.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.message.isEmpty else { return }
        if cleaned.label.isEmpty { cleaned.label = String(cleaned.message.prefix(12)) }
        quickReplies[idx] = cleaned
        _ = persistLibrary()
    }

    func deleteQuickReply(_ id: String) {
        quickReplies.removeAll { $0.id == id }
        _ = persistLibrary()
    }

    func moveQuickReply(_ id: String, by offset: Int) {
        guard let idx = quickReplies.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + offset
        guard quickReplies.indices.contains(target) else { return }
        quickReplies.swapAt(idx, target)
        _ = persistLibrary()
    }

    func setQuickReplyBarVisible(_ visible: Bool) {
        quickReplyBarVisible = visible
        _ = persistLibrary()
    }

    func importQuickReplies(from data: Data, replace: Bool = false) -> Int? {
        do {
            let parsed = try QuickReplyItem.parseImport(data)
            if replace { quickReplies = parsed.items } else { quickReplies.append(contentsOf: parsed.items) }
            _ = persistLibrary()
            statusBanner = "已从酒馆快捷回复「\(parsed.name)」\(replace ? "替换为" : "导入") \(parsed.items.count) 个按钮。"
            return parsed.items.count
        } catch {
            statusBanner = "导入快捷回复失败：\(error.localizedDescription)"
            return nil
        }
    }

    func exportQuickReplies() -> Data? {
        do {
            return try QuickReplyItem.exportSet(name: "Atelier Quick Replies", items: quickReplies)
        } catch {
            statusBanner = "导出快捷回复失败：\(error.localizedDescription)"
            return nil
        }
    }

    // MARK: - 执行

    func makeStScriptContext() -> StScriptContext {
        let session = currentSession
        let character = currentCharacter
        let persona = userPersonas.first(where: { $0.id == (session?.contextBinding?.personaId ?? defaultPersonaId) }) ?? userPersonas.first
        let messages = (session?.messages ?? []).filter { !$0.excludeFromContext && ($0.role == "user" || $0.role == "assistant") }
        let last = messages.last
        let lastUser = messages.last(where: { $0.role == "user" })
        let lastChar = messages.last(where: { $0.role == "assistant" })
        return StScriptContext(
            charName: character?.name ?? "角色",
            userName: persona?.name ?? personaName,
            description: character?.description ?? "",
            personality: character?.personality ?? "",
            scenario: character?.scenario ?? "",
            persona: persona?.description ?? "",
            systemPrompt: character?.systemPrompt ?? "",
            postHistory: character?.postHistoryInstructions ?? "",
            examples: character?.exampleDialogues ?? "",
            lastMessage: MessageTextSanitizer.displayText(last?.content ?? ""),
            lastUserMessage: MessageTextSanitizer.displayText(lastUser?.content ?? ""),
            lastCharMessage: MessageTextSanitizer.displayText(lastChar?.content ?? ""),
            messageCount: messages.count,
            inputGetter: { [weak self] in self?.draftText ?? "" },
            inputSetter: { [weak self] in self?.draftText = $0 },
            chatVariables: session?.macroVariables ?? [:],
            globalVariables: globalMacroVariables,
            pluginCommandHandler: { [weak self] name, raw in
                self?.pluginManager.runPluginCommand(name, rawArgs: raw)
            }
        )
    }

    /// 点击快捷回复按钮：非斜杠文本按普通消息发送，斜杠命令走 STScript 解释器。
    func executeQuickReply(_ item: QuickReplyItem) {
        let source = item.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        if source.hasPrefix("/") {
            executeStScript(source)
            return
        }
        let expanded = StScriptEngine.expandMacros(source, context: makeStScriptContext()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expanded.isEmpty else { return }
        if StScriptEngine.isStScriptInput(expanded, extraCommands: pluginManager.registeredSlashCommands()) {
            executeStScript(expanded)
        } else {
            sendMessage(expanded)
        }
    }

    /// 执行 STScript：变量改动写回会话/全局设置；生成动作（/send /sys /continue /impersonate /regenerate /abort）按顺序触发。
    func executeStScript(_ source: String) {
        guard let session = currentSession else {
            statusBanner = "请先选择一个会话再执行脚本。"
            return
        }
        let ctx = makeStScriptContext()
        let result = StScriptEngine.run(source, context: ctx)

        if result.chatVariables != ctx.chatVariables {
            let key = session.key
            let updated = result.chatVariables
            mutateSession(key: key) { $0.macroVariables = updated }
            _ = persistSession(key: key)
        }
        if result.globalVariables != ctx.globalVariables {
            globalMacroVariables = result.globalVariables
            _ = persistLibrary()
        }
        if !result.errors.isEmpty {
            statusBanner = "STScript 错误：" + result.errors.joined(separator: "；")
            return
        }
        guard !result.actions.isEmpty else {
            if !result.output.isEmpty {
                statusBanner = result.output
            } else if !result.pipe.isEmpty {
                statusBanner = result.pipe
            }
            return
        }

        let outcome = executeSlashActions(result.actions)
        if !outcome.pendingExtra.isEmpty {
            pendingSystemInstruction = outcome.pendingExtra.joined(separator: "\n")
            statusBanner = "已记录系统指令（/sys），将在下一条消息、续写或重生成时附带生效。"
        }
        if outcome.truncated {
            statusBanner = "STScript 已执行；一次操作只能触发一个生成动作，后续动作已忽略。"
        }
    }

    /// 统一消费 STScript 动作（快捷回复、酒馆助手桥、卡前端 triggerSlash 共用）。
    /// 返回是否触发了生成动作、被截断的后续动作与待附带系统指令。
    func executeSlashActions(_ actions: [StScriptAction]) -> (triggered: Bool, truncated: Bool, pendingExtra: [String], note: String) {
        var pendingExtra: [String] = []
        var triggered = false
        var truncated = false
        for action in actions {
            switch action {
            case .system(let text):
                pendingExtra.append(text)
            case .send(let text):
                guard !triggered, !isGenerating else { truncated = true; break }
                sendMessage(text, extraInstruction: pendingExtra.joined(separator: "\n"))
                pendingExtra.removeAll()
                triggered = true
            case .continueGeneration:
                guard !triggered, !isGenerating else { truncated = true; break }
                continueLastMessage(extraInstruction: pendingExtra.joined(separator: "\n"))
                pendingExtra.removeAll()
                triggered = true
            case .impersonate:
                guard !triggered, !isGenerating else { truncated = true; break }
                impersonateNext(extraInstruction: pendingExtra.joined(separator: "\n"))
                pendingExtra.removeAll()
                triggered = true
            case .regenerate:
                guard !triggered, !isGenerating else { truncated = true; break }
                regenerateLast(extraInstruction: pendingExtra.joined(separator: "\n"))
                pendingExtra.removeAll()
                triggered = true
            case .trigger:
                guard !triggered, !isGenerating else { truncated = true; break }
                triggerGeneration(extraInstruction: pendingExtra.joined(separator: "\n"))
                pendingExtra.removeAll()
                triggered = true
            case .abort:
                stopGenerating()
            }
        }
        if !pendingExtra.isEmpty && !triggered {
            pendingSystemInstruction = pendingExtra.joined(separator: "\n")
        }
        let note: String
        if isGenerating && !triggered && actions.contains(where: { action in
            switch action { case .send, .continueGeneration, .impersonate, .regenerate, .trigger: return true; default: return false }
        }) {
            note = "正在生成中，无法立即触发新的生成动作"
        } else if truncated {
            note = "一次操作只能触发一个生成动作，后续动作已忽略"
        } else { note = "" }
        return (triggered, truncated, pendingExtra, note)
    }
}
// MARK: - 输入框上方的快捷回复按钮栏

/// 角色卡 `<options>...</options>` 行动选项的原生按钮栏：只读取最后一条助手回复，点击直接发送。
struct CharacterOptionsBar: View {
    @EnvironmentObject var store: Store

    private var options: [String] {
        guard let session = store.currentSession, !session.isArchived,
              let last = session.messages.last(where: { !$0.excludeFromContext }),
              last.role == "assistant", !store.isGenerating else { return [] }
        return MessageTextSanitizer.options(in: last.content)
    }

    var body: some View {
        let items = options
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 10))
                        .foregroundStyle(Brand.accent.opacity(0.85))
                        .padding(.leading, 2)
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, option in
                        Button {
                            store.sendMessage(option)
                        } label: {
                            Text("\(idx + 1). \(option)")
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .lmButton(.soft, size: .mini)
                        .help(option)
                    }
                }
                .padding(.horizontal, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct QuickReplyBarView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let visible = store.quickReplies.filter { !$0.isHidden }
        if store.quickReplyBarVisible && !visible.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Brand.accent.opacity(0.85))
                        .padding(.leading, 2)
                    ForEach(visible) { item in
                        Button {
                            store.executeQuickReply(item)
                        } label: {
                            Text(item.label)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .lmButton(.soft, size: .mini)
                        .help(item.title.isEmpty ? item.message : item.title)
                        .contextMenu {
                            if item.title.isEmpty && !item.message.isEmpty {
                                Text(String(item.message.prefix(60)))
                            }
                            Button("删除快捷回复", role: .destructive) { store.deleteQuickReply(item.id) }
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - 设置页里的快捷回复管理行

struct QuickReplyManageRow: View {
    @EnvironmentObject var store: Store
    let item: QuickReplyItem
    @State private var label: String
    @State private var message: String
    @State private var title: String
    @State private var isHidden: Bool
    @State private var dirty = false

    init(item: QuickReplyItem) {
        self.item = item
        _label = State(initialValue: item.label)
        _message = State(initialValue: item.message)
        _title = State(initialValue: item.title)
        _isHidden = State(initialValue: item.isHidden)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                TextField("按钮名称", text: $label)
                    .textFieldStyle(.plain)
                    .settingsFieldBackground()
                    .onChange(of: label) { _, _ in dirty = true }
                Toggle("隐藏", isOn: $isHidden)
                    .toggleStyle(.checkbox)
                    .font(.caption2)
                    .onChange(of: isHidden) { _, _ in dirty = true }
                Button("上移") { store.moveQuickReply(item.id, by: -1) }.lmButton(.ghost, size: .mini)
                Button("下移") { store.moveQuickReply(item.id, by: 1) }.lmButton(.ghost, size: .mini)
                Button("保存") {
                    var updated = item
                    updated.label = label
                    updated.message = message
                    updated.title = title
                    updated.isHidden = isHidden
                    store.updateQuickReply(updated)
                    dirty = false
                }
                .lmButton(.primary, size: .mini)
                .disabled(!dirty || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("删除", role: .destructive) { store.deleteQuickReply(item.id) }
                    .lmButton(.danger, size: .mini)
            }
            TextField("消息内容或 STScript，例如 /setvar mood 平静 | /send 我推开门…", text: $message, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .lineLimit(1...4)
                .settingsFieldBackground()
                .onChange(of: message) { _, _ in dirty = true }
            TextField("悬停提示（可选）", text: $title)
                .textFieldStyle(.plain)
                .font(.caption2)
                .settingsFieldBackground()
                .onChange(of: title) { _, _ in dirty = true }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.6)))
        .opacity(isHidden ? 0.68 : 1)
        .onChange(of: item) { _, newItem in
            if !dirty {
                label = newItem.label
                message = newItem.message
                title = newItem.title
                isHidden = newItem.isHidden
            }
        }
    }
}
