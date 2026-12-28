import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ExtrasSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var ruleName = ""
    @State private var rulePattern = ""
    @State private var ruleReplacement = ""
    @State private var ruleFlags = "g"
    @State private var ruleScope = "assistant"
    @State private var ruleRunPrompt = true
    @State private var ruleRunDisplay = true
    @State private var extName = ""
    @State private var extPrompt = ""
    @State private var extScript = ""
    @State private var ragTitle = ""
    @State private var ragContent = ""
    @State private var ragTags = ""
    @State private var newFact = ""
    @State private var groupName = ""
    @State private var groupMembers: Set<String> = []
    @State private var regexNotice: String = ""

    var body: some View {
        Form {
            ttsSection
            groupChatSection
            regexSection
            extensionSection
            memoryRagSection
            diagnosticsSection
        }
        .formStyle(.grouped)
    }

    // MARK: - TTS

    private var ttsSection: some View {
        Section("语音朗读（OpenAI 兼容 /audio/speech）") {
            Toggle("回复完成后自动朗读（流式也按分句合成播放）", isOn: $store.ttsAutoRead)
            Picker("TTS 模型", selection: $store.ttsModel) {
                Text("tts-1").tag("tts-1")
                Text("tts-1-hd").tag("tts-1-hd")
                Text("gpt-4o-mini-tts").tag("gpt-4o-mini-tts")
            }
            Picker("音色", selection: $store.ttsVoice) {
                ForEach(TTSEngine.voices, id: \.self) { v in Text(v).tag(v) }
            }
            Picker("格式", selection: $store.ttsFormat) {
                ForEach(TTSEngine.formats, id: \.self) { f in Text(f).tag(f) }
            }
            HStack {
                Text("语速 \(String(format: "%.2f", store.ttsSpeed))x")
                Slider(value: $store.ttsSpeed, in: 0.5...2.0, step: 0.05)
            }
            HStack {
                Button(store.isSpeaking ? "正在朗读…" : "朗读最后一条回复") {
                    store.stopSpeaking()
                    store.speakLastAssistantMessage()
                }
                .lmButton(.primary, size: .small)
                .disabled(store.isSpeaking)
                Button("停止朗读") { store.stopSpeaking() }
                    .lmButton(.secondary, size: .small)
                    .disabled(!store.isSpeaking)
            }
            if let notice = store.ttsNotice, !notice.isEmpty {
                Text(notice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text("TTS 复用当前会话所选 API 通道与密钥；本地 Ollama 通道未配置密钥时会提示不可用。请确认服务商支持 /audio/speech。")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: - 群聊

    private var groupChatSection: some View {
        Section("群聊（多角色轮流 / 点名发言）") {
            if store.characters.isEmpty {
                Text("还没有人物卡，无法创建群聊。").font(.caption).foregroundStyle(.secondary)
            } else {
                TextField("群聊名称", text: $groupName)
                VStack(alignment: .leading, spacing: 4) {
                    Text("选择成员（至少 2 名）").font(.caption).foregroundStyle(.secondary)
                    ForEach(store.characters) { c in
                        Toggle(c.name, isOn: Binding(
                            get: { groupMembers.contains(c.id) },
                            set: { v in if v { groupMembers.insert(c.id) } else { groupMembers.remove(c.id) } }
                        ))
                    }
                }
                Button("创建群聊并打开") {
                    let ordered = store.characters.map { $0.id }.filter { groupMembers.contains($0) }
                    if let g = store.createGroup(name: groupName, memberIds: ordered) {
                        groupName = ""; groupMembers = []
                        store.openGroupSession(g)
                        store.statusBanner = "已打开群聊「\(g.name)」。在对话输入框发送消息，可用 @角色名 点名。"
                    }
                }
                .lmButton(.primary, size: .small)
                .disabled(groupMembers.count < 2 || groupName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !store.groups.isEmpty {
                Divider()
                ForEach(store.groups) { g in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(g.name).font(.callout.bold())
                            Text("(\(g.memberIds.count) 人)").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("打开") { store.openGroupSession(g) }
                                .lmButton(.soft, size: .mini)
                            Button("删除", role: .destructive) { store.deleteGroup(g) }
                                .lmButton(.danger, size: .mini)
                        }
                        HStack {
                            Text("发言方式").font(.caption).foregroundStyle(.secondary)
                            Picker("", selection: Binding(
                                get: { g.speakingMode },
                                set: { mode in var ng = g; ng.speakingMode = mode; store.updateGroup(ng) }
                            )) {
                                Text("轮流").tag("roundRobin")
                                Text("手动点名").tag("manual")
                            }.labelsHidden().frame(width: 160)
                            Toggle("合并世界书", isOn: Binding(
                                get: { g.combinedWorldBook },
                                set: { v in var ng = g; ng.combinedWorldBook = v; store.updateGroup(ng) }
                            ))
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            Text("群聊会话的每条回复会记录发言成员，侧栏和正文会显示【成员名】；在输入中 @成员名 可指定本轮发言者。")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: - 正则规则

    private var regexSection: some View {
        Section("正则文本规则（仅影响显示/提示词，不改磁盘原文）") {
            if store.textRules.isEmpty {
                Text("还没有正则规则。可导入 SillyTavern 正则脚本 JSON。").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.textRules) { rule in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Toggle("", isOn: Binding(
                            get: { rule.enabled },
                            set: { v in store.updateTextRule(rule.id) { $0.enabled = v } }
                        )).labelsHidden()
                        Text(rule.name.isEmpty ? "未命名规则" : rule.name).font(.callout.bold())
                        Spacer()
                        Button("删除", role: .destructive) { store.deleteTextRule(rule.id) }
                    }
                    if !rule.pattern.isEmpty {
                        Text("/\(rule.pattern)/\(rule.flags) → \(rule.replacement)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    HStack {
                        Picker("作用", selection: Binding(
                            get: { rule.scope },
                            set: { v in store.updateTextRule(rule.id) { $0.scope = v } }
                        )) {
                            Text("助手").tag("assistant"); Text("用户").tag("user"); Text("两者").tag("both")
                        }.frame(width: 180)
                        Toggle("提示词生效", isOn: Binding(
                            get: { rule.runOnPrompt },
                            set: { v in store.updateTextRule(rule.id) { $0.runOnPrompt = v } }
                        ))
                        Toggle("显示生效", isOn: Binding(
                            get: { rule.runOnDisplay },
                            set: { v in store.updateTextRule(rule.id) { $0.runOnDisplay = v } }
                        ))
                    }
                }
                .padding(.vertical, 2)
            }
            DisclosureGroup("新增规则") {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("名称", text: $ruleName)
                    TextField("正则表达式", text: $rulePattern)
                    TextField("替换文本（支持 $1、{{match}}）", text: $ruleReplacement)
                    HStack {
                        TextField("flags（g/i/m/s）", text: $ruleFlags).frame(width: 120)
                        Picker("作用", selection: $ruleScope) {
                            Text("助手").tag("assistant"); Text("用户").tag("user"); Text("两者").tag("both")
                        }.frame(width: 160)
                        Toggle("提示词", isOn: $ruleRunPrompt)
                        Toggle("显示", isOn: $ruleRunDisplay)
                    }
                    Button("添加规则") {
                        guard !rulePattern.isEmpty else { return }
                        store.addTextRule(name: ruleName.isEmpty ? "正则规则" : ruleName, pattern: rulePattern, flags: ruleFlags, replacement: ruleReplacement, scope: ruleScope, runOnPrompt: ruleRunPrompt, runOnDisplay: ruleRunDisplay)
                        ruleName = ""; rulePattern = ""; ruleReplacement = ""
                    }
                    .lmButton(.secondary, size: .small)
                    .disabled(rulePattern.isEmpty)
                }
            }
            HStack {
                Button("导入 ST 正则 JSON…") { importRegex() }
                    .lmButton(.secondary, size: .small)
                Button("导出 ST 正则 JSON…") { exportRegex() }
                    .lmButton(.secondary, size: .small)
                    .disabled(store.textRules.isEmpty)
            }
            if !regexNotice.isEmpty { Text(regexNotice).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func importRegex() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let rules = RegexTextEngine.importSTRegexJSON(data)
        guard !rules.isEmpty else { regexNotice = "没有从文件中解析到有效正则脚本。"; return }
        store.textRules.append(contentsOf: rules)
        _ = store.persistLibrary()
        regexNotice = "已导入 \(rules.count) 条正则规则。"
    }

    private func exportRegex() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "atelier-regex.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url, let data = RegexTextEngine.exportSTRegexJSON(store.textRules) else { return }
        try? data.write(to: url, options: .atomic)
        regexNotice = "已导出 \(store.textRules.count) 条正则规则。"
    }

    // MARK: - 扩展

    private var extensionSection: some View {
        Section("本地扩展（提示词 / 世界书 / 沙盒脚本钩子 beforePrompt · afterResponse）") {
            if store.extensions.isEmpty {
                Text("还没有扩展。扩展是本地 JSON 文件，不访问网络与 DOM 宿主对象，脚本同步执行。").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.extensions) { ext in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Toggle("", isOn: Binding(
                            get: { ext.enabled },
                            set: { _ in store.toggleExtension(ext.id) }
                        )).labelsHidden()
                        Text(ext.name).font(.callout.bold())
                        Spacer()
                        if !ext.script.isEmpty { Text("脚本").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1).background(Color.accentColor.opacity(0.15), in: Capsule()) }
                        if !ext.worldEntries.isEmpty { Text("\(ext.worldEntries.count) 世界书").font(.caption2).foregroundStyle(.secondary) }
                        Button("删除", role: .destructive) { store.deleteExtension(ext.id) }
                    }
                    if !ext.description.isEmpty { Text(ext.description).font(.caption2).foregroundStyle(.secondary) }
                }
            }
            HStack {
                Button("导入扩展 JSON…") { importExtensionFile() }
                    .lmButton(.secondary, size: .small)
                Button("重新读取扩展目录（数据目录/extensions）") { store.reloadExtensionsFromDisk() }
                    .lmButton(.secondary, size: .small)
            }
            DisclosureGroup("新建扩展") {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("扩展名称", text: $extName)
                    TextField("提示词（追加到系统提示词）", text: $extPrompt)
                    Text("脚本（可选，JS：context.hook / context.text / context.messages；同步返回字符串或 {text}）").font(.caption2).foregroundStyle(.secondary)
                    TextEditor(text: $extScript).font(.system(.caption, design: .monospaced)).frame(minHeight: 70)
                    Button("创建扩展") {
                        store.addExtension(name: extName, prompt: extPrompt, script: extScript)
                        extName = ""; extPrompt = ""; extScript = ""
                    }
                    .lmButton(.secondary, size: .small)
                    .disabled(extName.trimmingCharacters(in: .whitespaces).isEmpty || (extPrompt.isEmpty && extScript.isEmpty))
                }
            }
            if let notice = store.extensionRuntimeNotice, !notice.isEmpty {
                Text(notice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    private func importExtensionFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { _ = store.importExtension(from: url) }
    }

    // MARK: - 记忆、RAG 与向量

    private var memoryRagSection: some View {
        Section("记忆增强与 RAG 向量检索") {
            Toggle("启用记忆增强（发送前按相似度召回记忆事实与长程历史片段）", isOn: $store.memoryEnhancement)
            Toggle("启用 RAG 文档注入", isOn: $store.ragEnabled)
            Toggle("启用本地向量检索（特征哈希 384 维，无需外部 embedding）", isOn: $store.vectorSearchEnabled)
            Stepper("RAG 召回数量：\(store.ragTopK)", value: $store.ragTopK, in: 1...16)
            HStack {
                Button(store.isMemoryBusy ? "处理中…" : "立即总结当前会话") { store.startSummarizeMemory() }
                    .lmButton(.primary, size: .small)
                    .disabled(store.isMemoryBusy || store.currentSession == nil)
                Button(store.isMemoryBusy ? "处理中…" : "提取记忆事实") { store.startExtractMemoryFacts() }
                    .lmButton(.secondary, size: .small)
                    .disabled(store.isMemoryBusy || store.currentSession == nil)
                Button("重建向量索引") { _ = store.rebuildVectorIndices() }
                    .lmButton(.secondary, size: .small)
                Button("清空记忆总结") { store.clearMemorySummary() }
                    .lmButton(.ghost, size: .small)
            }
            if let notice = store.memoryNotice, !notice.isEmpty {
                Text(notice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let s = store.currentSession, !s.memorySummary.isEmpty {
                Text("当前会话记忆总结：").font(.caption.bold())
                Text(s.memorySummary).font(.caption).foregroundStyle(.secondary).lineLimit(6).textSelection(.enabled)
            }
            if let s = store.currentSession, !s.memoryBook.isEmpty {
                Text("记忆簿（\(s.memoryBook.count) 条）").font(.caption.bold())
                ForEach(s.memoryBook) { fact in
                    HStack(alignment: .top) {
                        Toggle("", isOn: Binding(
                            get: { fact.enabled },
                            set: { _ in store.toggleMemoryFact(fact.id) }
                        )).labelsHidden()
                        Button(fact.pinned ? "已置顶" : "置顶") { store.togglePinMemoryFact(fact.id) }
                            .font(.caption2)
                        Text(fact.content).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        Spacer()
                        Button("删除", role: .destructive) { store.deleteMemoryFact(fact.id) }.font(.caption2)
                    }
                }
            }
            HStack {
                TextField("手动添加一条记忆事实", text: $newFact)
                Button("添加") {
                    store.addMemoryFact(newFact)
                    newFact = ""
                }.disabled(newFact.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Divider()
            Text("RAG 文档（\(store.ragDocuments.count)）").font(.caption.bold())
            ForEach(store.ragDocuments) { doc in
                HStack(alignment: .top) {
                    Toggle("", isOn: Binding(
                        get: { doc.enabled },
                        set: { _ in store.toggleRagDocument(doc.id) }
                    )).labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(doc.title).font(.caption.bold())
                        Text(doc.content).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button("删除", role: .destructive) { store.deleteRagDocument(doc.id) }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                TextField("文档标题", text: $ragTitle)
                TextField("标签（空格或逗号分隔）", text: $ragTags)
                TextEditor(text: $ragContent).font(.callout).frame(minHeight: 60)
                Button("添加 RAG 文档并重建索引") {
                    store.addRagDocument(title: ragTitle, content: ragContent, tags: ragTags)
                    ragTitle = ""; ragTags = ""; ragContent = ""
                }
                .lmButton(.secondary, size: .small)
                .disabled(ragContent.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var diagnosticsSection: some View {
        Section("提示词诊断") {
            Text("在右栏“提示词诊断”标签页可查看每轮的 token 预算分段、世界书命中/跳过原因、记忆与 RAG 召回和历史裁剪。")
                .font(.caption).foregroundStyle(.secondary)
            Button("按当前会话计算一次诊断") { store.refreshPromptDiagnostics() }
                .lmButton(.secondary, size: .small)
                .disabled(store.currentSession == nil)
        }
    }
}
