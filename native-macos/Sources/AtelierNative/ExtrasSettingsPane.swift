import AppKit
import AVFoundation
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
    @State private var groupName = ""
    @State private var groupMembers: Set<String> = []
    @State private var regexNotice: String = ""
    @State private var systemVoices: [AVSpeechSynthesisVoice] = []
    @State private var editingTTS: LocalTTSModel? = nil
    @State private var showingNewTTS = false

    var body: some View {
        SettingsPageScaffold("扩展与语音", subtitle: "语音朗读采用本机系统语音或导入本地 TTS 模型（Piper / GPT-SoVITS / 本地 OpenAI 兼容服务），可完全离线运行。记忆增强与 RAG 已合并至「世界书与记忆」，旧的提示词诊断与远程 TTS 入口已移除。") {
            ttsCard
            groupChatCard
            regexCard
            extensionCard
        }
        .onAppear {
            if systemVoices.isEmpty { systemVoices = TTSEngine.systemVoices() }
        }
        .onDisappear { _ = store.persistMetaSettings() }
        .sheet(item: $editingTTS) { model in
            LocalTTSModelEditorSheet(original: model) { saved in
                store.updateLocalTTSModel(saved)
                store.ttsSelectedModelId = saved.id
                store.ttsEngineKind = "localModel"
                _ = store.persistMetaSettings()
            }
        }
        .sheet(isPresented: $showingNewTTS) {
            LocalTTSModelEditorSheet(original: nil) { saved in
                var m = saved
                if m.name.trimmingCharacters(in: .whitespaces).isEmpty { m.name = "本地 TTS 服务" }
                store.ttsLocalModels.append(m)
                store.ttsSelectedModelId = m.id
                store.ttsEngineKind = "localModel"
                store.ttsNotice = "已添加本地 TTS 服务「\(m.name)」。"
                _ = store.persistMetaSettings()
            }
        }
    }

    // MARK: - 本地 TTS

    private var ttsCard: some View {
        SettingsCard("语音朗读 · 本地离线", subtitle: "回复完成后可按句切分、依次播放。系统语音使用 macOS 内置语音；导入模型后在模型列表中切换并测试。", icon: "speaker.wave.2.fill") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("回复完成后自动朗读（流式也按句切分播放）", isOn: $store.ttsAutoRead)

                VStack(alignment: .leading, spacing: 6) {
                    Text("朗读引擎").font(.caption).foregroundStyle(.secondary)
                    Picker("朗读引擎", selection: Binding(
                        get: { store.ttsEngineKind },
                        set: { v in
                            store.ttsEngineKind = v
                            if v == "localModel" {
                                if store.ttsSelectedModelId.isEmpty { store.ttsSelectedModelId = store.ttsLocalModels.first?.id ?? "" }
                                if store.ttsLocalModels.isEmpty { store.ttsNotice = "还没有导入本地 TTS 模型，请点击下方「导入模型目录…」。" }
                            }
                            _ = store.persistMetaSettings()
                        }
                    )) {
                        Text("本机系统语音").tag("system")
                        Text("导入本地模型").tag("localModel")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 300)
                }

                if store.ttsEngineKind == "system" {
                    systemVoiceBlock
                } else {
                    localModelBlock
                }

                HStack(spacing: 10) {
                    Text("语速")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .leading)
                    Slider(value: $store.ttsSpeed, in: 0.5...2.0, step: 0.05)
                    Text(String(format: "%.2fx", store.ttsSpeed))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 46, alignment: .trailing)
                }
                .onChange(of: store.ttsSpeed) { _, _ in _ = store.persistMetaSettings() }

                HStack(spacing: 8) {
                    Button(store.isSpeaking ? "正在朗读…" : "测试朗读最后一条回复") {
                        store.stopSpeaking(announce: false)
                        if store.lastAssistantMessage == nil {
                            store.speakText("灯下语音测试成功。这是当前本机语音的朗读效果。")
                        } else {
                            store.speakLastAssistantMessage()
                        }
                    }
                    .lmButton(.primary, size: .small)
                    Button("停止朗读") { store.stopSpeaking() }
                        .lmButton(.secondary, size: .small)
                        .disabled(!store.isSpeaking)
                    Spacer()
                }
                if let notice = store.ttsNotice, !notice.isEmpty {
                    SettingsNotice(text: notice, isError: notice.contains("失败") || notice.contains("无法") || notice.contains("尚未"))
                }
            }
        }
    }

    private var systemVoiceBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("系统语音")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .leading)
                Picker("系统语音", selection: Binding(
                    get: { store.ttsSystemVoice },
                    set: { store.ttsSystemVoice = $0; _ = store.persistMetaSettings() }
                )) {
                    Text("跟随系统默认语音").tag("")
                    ForEach(systemVoices, id: \.identifier) { voice in
                        Text("\(voice.name) · \(voice.language)").tag(voice.identifier)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 360)
                Spacer()
            }
            Text("系统语音随 macOS 自带，不访问网络，也不上传任何文本。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private var localModelBlock: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("本地 TTS 模型")
                    .font(.system(size: 12, weight: .semibold))
                SettingsTag(text: "\(store.ttsLocalModels.count) 个", color: .secondary)
                Spacer()
                Button {
                    importTTSModelFromDisk()
                } label: {
                    Label("导入模型目录…", systemImage: "square.and.arrow.down")
                }
                .lmButton(.secondary, size: .small)
                Button {
                    showingNewTTS = true
                } label: {
                    Label("添加本地服务…", systemImage: "plus")
                }
                .lmButton(.secondary, size: .small)
            }
            if store.ttsLocalModels.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("还没有导入本地 TTS 模型。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("支持：① Piper 模型目录（.onnx + .onnx.json，可选同目录 piper 可执行文件）；② GPT-SoVITS 模型目录（.ckpt/.pth + 参考音频，填写本地推理服务地址后调用其 /tts）；③ 含 engine / endpoint 的 tts-model.json（本地 OpenAI 兼容 /audio/speech 服务，如 LM Studio、LocalAI、Kokoro-FastAPI）。")
                        .font(.caption2).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.55)))
            } else {
                VStack(spacing: 5) {
                    ForEach(store.ttsLocalModels) { model in
                        ttsModelRow(model)
                    }
                }
            }
            if let selected = store.selectedLocalTTSModel {
                Text("当前模型：\(selected.name) · \(selected.kindLabel)" + (selected.endpoint.isEmpty ? "" : " · \(selected.endpoint)"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func ttsModelRow(_ model: LocalTTSModel) -> some View {
        let selected = store.ttsSelectedModelId == model.id
        let path = model.modelPath.isEmpty ? (model.endpoint.isEmpty ? "未设置路径或端点" : model.endpoint) : model.modelPath
        return HStack(spacing: 9) {
            Button {
                store.ttsSelectedModelId = model.id
                store.ttsEngineKind = "localModel"
                _ = store.persistMetaSettings()
            } label: {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? Brand.accent : .secondary)
            }
            .buttonStyle(.plain)
            .help("设为当前朗读模型")

            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Brand.accent.opacity(0.11))
                Image(systemName: model.kind == "piper" ? "waveform" : (model.kind == "gpt-sovits" ? "person.wave.2.fill" : "server.rack"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.accent)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(model.name)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                    SettingsTag(text: model.kindLabel, color: model.kind == "piper" ? .blue : (model.kind == "gpt-sovits" ? .purple : .teal))
                    if model.kind == "piper" && TTSEngine.piperExecutable(for: model) == nil {
                        SettingsTag(text: "缺少 piper 可执行文件", color: .orange)
                    }
                    Spacer(minLength: 0)
                }
                Text(path)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Button("修改") { editingTTS = model }
                .lmButton(.soft, size: .mini)
            Button("删除") {
                store.removeLocalTTSModel(model.id)
            }
            .lmButton(.ghost, size: .mini)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(selected ? Brand.accent.opacity(0.10) : Color(nsColor: .textBackgroundColor).opacity(0.62)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(selected ? Brand.accent.opacity(0.38) : Color.primary.opacity(0.06), lineWidth: 1))
    }

    private func importTTSModelFromDisk() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = "选择本地 TTS 模型目录或配置文件"
        panel.prompt = "导入"
        if panel.runModal() == .OK, let url = panel.url {
            _ = store.importLocalTTSModel(from: url)
        }
    }

    // MARK: - 群聊

    private var groupChatCard: some View {
        SettingsCard("群聊 · 多角色轮流 / 点名发言", subtitle: "每条回复会记录发言成员，侧栏与正文显示【成员名】；输入中 @成员名 可指定本轮发言者。", icon: "person.3.fill") {
            VStack(alignment: .leading, spacing: 10) {
                if store.characters.isEmpty {
                    Text("还没有人物卡，无法创建群聊。").font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        TextField("群聊名称", text: $groupName)
                            .textFieldStyle(.plain)
                            .settingsFieldBackground()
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
                    VStack(alignment: .leading, spacing: 6) {
                        Text("选择成员（至少 2 名）").font(.caption).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], alignment: .leading, spacing: 6) {
                            ForEach(store.characters) { c in
                                Toggle(c.name, isOn: Binding(
                                    get: { groupMembers.contains(c.id) },
                                    set: { v in if v { groupMembers.insert(c.id) } else { groupMembers.remove(c.id) } }
                                ))
                                .toggleStyle(.checkbox)
                                .lineLimit(1)
                            }
                        }
                    }
                }
                if !store.groups.isEmpty {
                    Divider()
                    VStack(spacing: 6) {
                        ForEach(store.groups) { g in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: "bubble.left.and.bubble.right.fill")
                                        .font(.system(size: 11)).foregroundStyle(Brand.accent)
                                    Text(g.name).font(.system(size: 12.5, weight: .semibold))
                                    Text("\(g.memberIds.count) 人").font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("打开") { store.openGroupSession(g) }
                                        .lmButton(.soft, size: .mini)
                                    Button("删除", role: .destructive) { store.deleteGroup(g) }
                                        .lmButton(.danger, size: .mini)
                                }
                                HStack(spacing: 10) {
                                    Text("发言方式").font(.caption).foregroundStyle(.secondary)
                                    Picker("", selection: Binding(
                                        get: { g.speakingMode },
                                        set: { mode in var ng = g; ng.speakingMode = mode; store.updateGroup(ng) }
                                    )) {
                                        Text("轮流").tag("roundRobin")
                                        Text("手动点名").tag("manual")
                                    }
                                    .labelsHidden().frame(width: 140)
                                    Toggle("合并世界书", isOn: Binding(
                                        get: { g.combinedWorldBook },
                                        set: { v in var ng = g; ng.combinedWorldBook = v; store.updateGroup(ng) }
                                    ))
                                    .font(.caption)
                                    Spacer()
                                }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                        }
                    }
                }
            }
        }
    }

    // MARK: - 正则规则

    private var regexCard: some View {
        SettingsCard("正则文本规则", subtitle: "仅影响显示/提示词，不改磁盘原文；可导入/导出 SillyTavern 正则脚本 JSON（作用范围、提示词/显示开关、flags）。", icon: "curlybraces") {
            VStack(alignment: .leading, spacing: 9) {
                if store.textRules.isEmpty {
                    Text("还没有正则规则。可导入 SillyTavern 正则脚本 JSON，或在下方新增。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(store.textRules) { rule in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Toggle("", isOn: Binding(
                                get: { rule.enabled },
                                set: { v in store.updateTextRule(rule.id) { $0.enabled = v } }
                            )).labelsHidden()
                            Text(rule.name.isEmpty ? "未命名规则" : rule.name).font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Button("删除", role: .destructive) { store.deleteTextRule(rule.id) }
                                .lmButton(.ghost, size: .mini)
                        }
                        if !rule.pattern.isEmpty {
                            Text("/\(rule.pattern)/\(rule.flags) → \(rule.replacement)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .padding(.leading, 2)
                        }
                        HStack(spacing: 10) {
                            Picker("作用", selection: Binding(
                                get: { rule.scope },
                                set: { v in store.updateTextRule(rule.id) { $0.scope = v } }
                            )) {
                                Text("助手").tag("assistant"); Text("用户").tag("user"); Text("两者").tag("both")
                            }
                            .labelsHidden().frame(width: 120)
                            Toggle("提示词生效", isOn: Binding(
                                get: { rule.runOnPrompt },
                                set: { v in store.updateTextRule(rule.id) { $0.runOnPrompt = v } }
                            )).font(.caption)
                            Toggle("显示生效", isOn: Binding(
                                get: { rule.runOnDisplay },
                                set: { v in store.updateTextRule(rule.id) { $0.runOnDisplay = v } }
                            )).font(.caption)
                            Spacer()
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                }
                DisclosureGroup("新增规则") {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            TextField("名称", text: $ruleName).textFieldStyle(.plain).settingsFieldBackground()
                            TextField("flags（g/i/m/s）", text: $ruleFlags).textFieldStyle(.plain).settingsFieldBackground().frame(width: 130)
                        }
                        TextField("正则表达式", text: $rulePattern).textFieldStyle(.plain).settingsFieldBackground()
                        TextField("替换文本（支持 $1、{{match}}）", text: $ruleReplacement).textFieldStyle(.plain).settingsFieldBackground()
                        HStack(spacing: 10) {
                            Picker("作用", selection: $ruleScope) {
                                Text("助手").tag("assistant"); Text("用户").tag("user"); Text("两者").tag("both")
                            }.labelsHidden().frame(width: 130)
                            Toggle("提示词", isOn: $ruleRunPrompt).font(.caption)
                            Toggle("显示", isOn: $ruleRunDisplay).font(.caption)
                            Spacer()
                            Button("添加规则") {
                                guard !rulePattern.isEmpty else { return }
                                store.addTextRule(name: ruleName.isEmpty ? "正则规则" : ruleName, pattern: rulePattern, flags: ruleFlags, replacement: ruleReplacement, scope: ruleScope, runOnPrompt: ruleRunPrompt, runOnDisplay: ruleRunDisplay)
                                ruleName = ""; rulePattern = ""; ruleReplacement = ""
                            }
                            .lmButton(.secondary, size: .small)
                            .disabled(rulePattern.isEmpty)
                        }
                    }
                    .padding(.top, 6)
                }
                HStack(spacing: 8) {
                    Button("导入 ST 正则 JSON…") { importRegex() }
                        .lmButton(.secondary, size: .small)
                    Button("导出 ST 正则 JSON…") { exportRegex() }
                        .lmButton(.secondary, size: .small)
                        .disabled(store.textRules.isEmpty)
                    Spacer()
                }
                if !regexNotice.isEmpty { SettingsNotice(text: regexNotice, isError: regexNotice.contains("没有")) }
            }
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

    // MARK: - 本地扩展

    private var extensionCard: some View {
        SettingsCard("本地扩展", subtitle: "本地 JSON 文件，不访问网络与 DOM 宿主对象；脚本同步执行钩子 beforePrompt · afterResponse。可在扩展内附带提示词与世界书条目。", icon: "puzzlepiece.extension.fill") {
            VStack(alignment: .leading, spacing: 9) {
                if store.extensions.isEmpty {
                    Text("还没有扩展。扩展是本地 JSON 文件，不访问网络与 DOM 宿主对象，脚本同步执行。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(store.extensions) { ext in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Toggle("", isOn: Binding(
                                get: { ext.enabled },
                                set: { _ in store.toggleExtension(ext.id) }
                            )).labelsHidden()
                            Text(ext.name).font(.system(size: 12.5, weight: .semibold))
                            if !ext.script.isEmpty { SettingsTag(text: "脚本", color: Brand.accent) }
                            if !ext.worldEntries.isEmpty { SettingsTag(text: "\(ext.worldEntries.count) 世界书", color: .teal) }
                            Spacer()
                            Button("删除", role: .destructive) { store.deleteExtension(ext.id) }
                                .lmButton(.ghost, size: .mini)
                        }
                        if !ext.description.isEmpty {
                            Text(ext.description).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                }
                HStack(spacing: 8) {
                    Button("导入扩展 JSON…") { importExtensionFile() }
                        .lmButton(.secondary, size: .small)
                    Button("重新读取扩展目录") { store.reloadExtensionsFromDisk() }
                        .lmButton(.secondary, size: .small)
                    Spacer()
                }
                DisclosureGroup("新建扩展") {
                    VStack(alignment: .leading, spacing: 7) {
                        TextField("扩展名称", text: $extName).textFieldStyle(.plain).settingsFieldBackground()
                        TextField("提示词（追加到系统提示词）", text: $extPrompt).textFieldStyle(.plain).settingsFieldBackground()
                        Text("脚本（可选，JS：context.hook / context.text / context.messages；同步返回字符串或 {text}）").font(.caption2).foregroundStyle(.secondary)
                        TextEditor(text: $extScript)
                            .font(.system(.caption, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(minHeight: 70)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1))
                        Button("创建扩展") {
                            store.addExtension(name: extName, prompt: extPrompt, script: extScript)
                            extName = ""; extPrompt = ""; extScript = ""
                        }
                        .lmButton(.secondary, size: .small)
                        .disabled(extName.trimmingCharacters(in: .whitespaces).isEmpty || (extPrompt.isEmpty && extScript.isEmpty))
                    }
                    .padding(.top, 6)
                }
                if let notice = store.extensionRuntimeNotice, !notice.isEmpty {
                    SettingsNotice(text: notice)
                }
            }
        }
    }

    private func importExtensionFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { _ = store.importExtension(from: url) }
    }
}

// MARK: - 本地 TTS 模型编辑 / 添加本地服务

struct LocalTTSModelEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let original: LocalTTSModel?
    let onSave: (LocalTTSModel) -> Void

    @State private var name = ""
    @State private var kind = "openai-local"
    @State private var modelPath = ""
    @State private var modelName = ""
    @State private var executablePath = ""
    @State private var endpoint = ""
    @State private var voice = ""
    @State private var referenceAudio = ""
    @State private var referenceText = ""
    @State private var promptLang = "zh"
    @State private var notes = ""
    @State private var didLoad = false

    private var isNew: Bool { original == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "添加本地 TTS 服务" : "编辑本地 TTS 模型")
                        .font(.system(size: 16, weight: .semibold))
                    Text("不会上传任何文本；Piper 由本机进程合成，GPT-SoVITS 与 OpenAI 兼容服务调用本机端口。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }.lmButton(.ghost, size: .small)
            }
            .padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsCard("模型信息", icon: "waveform") {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 10) {
                                field("显示名称") {
                                    TextField("", text: $name, prompt: Text("如：本地 GPT-SoVITS / Piper 中文")).textFieldStyle(.plain).settingsFieldBackground()
                                }
                                field("引擎类型") {
                                    Picker("", selection: $kind) {
                                        Text("Piper（本地进程）").tag("piper")
                                        Text("GPT-SoVITS（本地 HTTP）").tag("gpt-sovits")
                                        Text("本地 OpenAI 兼容服务").tag("openai-local")
                                    }.labelsHidden().frame(width: 220)
                                }
                            }
                            field("备注") {
                                TextField("", text: $notes, prompt: Text("可选：模型版本、音色说明")).textFieldStyle(.plain).settingsFieldBackground()
                            }
                        }
                    }
                    SettingsCard("路径与连接", icon: "folder") {
                        VStack(alignment: .leading, spacing: 9) {
                            field("模型路径（.onnx / .ckpt / .pth / 目录）") {
                                HStack(spacing: 6) {
                                    TextField("", text: $modelPath, prompt: Text("如：/Users/you/models/piper/zh_CN-huayan-medium.onnx")).textFieldStyle(.plain).settingsFieldBackground()
                                    Button("选择…") { pickFile(savePath: true, directory: kind == "piper" && modelPath.isEmpty) }.lmButton(.soft, size: .mini)
                                }
                            }
                            if kind == "piper" {
                                field("piper 可执行文件（留空时自动在同目录或 PATH 查找）") {
                                    HStack(spacing: 6) {
                                        TextField("", text: $executablePath, prompt: Text("如：/opt/homebrew/bin/piper")).textFieldStyle(.plain).settingsFieldBackground()
                                        Button("选择…") { pickFile(savePath: false, directory: false) }.lmButton(.soft, size: .mini)
                                    }
                                }
                            } else {
                                field("本地服务地址（endpoint）") {
                                    TextField("", text: $endpoint, prompt: Text(kind == "gpt-sovits" ? "如：http://127.0.0.1:9880/tts" : "如：http://127.0.0.1:8880/v1/audio/speech")).textFieldStyle(.plain).settingsFieldBackground()
                                }
                                HStack(spacing: 10) {
                                    if kind == "gpt-sovits" {
                                        field("参考音频路径（ref_audio_path）") {
                                            HStack(spacing: 6) {
                                                TextField("", text: $referenceAudio, prompt: Text("如：/Users/you/ref.wav")).textFieldStyle(.plain).settingsFieldBackground()
                                                Button("选择…") { pickFile(savePath: true, directory: false) }.lmButton(.soft, size: .mini)
                                            }
                                        }
                                    } else {
                                        field("服务端模型名（model）") {
                                            TextField("", text: $modelName, prompt: Text("如：kokoro / tts-1")).textFieldStyle(.plain).settingsFieldBackground()
                                        }
                                    }
                                    field("音色（voice）") {
                                        TextField("", text: $voice, prompt: Text(kind == "gpt-sovits" ? "可选：角色名" : "如：af_heart / alloy")).textFieldStyle(.plain).settingsFieldBackground()
                                    }
                                }
                                if kind == "gpt-sovits" {
                                    HStack(spacing: 10) {
                                        field("参考音频文本（prompt_text）") {
                                            TextField("", text: $referenceText, prompt: Text("参考音频里说的内容")).textFieldStyle(.plain).settingsFieldBackground()
                                        }
                                        field("参考文本语言") {
                                            Picker("", selection: $promptLang) {
                                                Text("中文 zh").tag("zh")
                                                Text("英文 en").tag("en")
                                                Text("日文 ja").tag("ja")
                                                Text("自动 auto").tag("auto")
                                            }.labelsHidden().frame(width: 120)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if kind == "gpt-sovits" {
                        SettingsNotice(text: "GPT-SoVITS 需先在本机启动 API 服务（如 api_v2.py，默认端口 9880），模型路径与参考音频文件会在调用时传给该服务。")
                    } else if kind == "piper" {
                        SettingsNotice(text: "Piper 合成需要本机安装 piper 可执行文件（brew install piper 或下载官方二进制）；仅导入 .onnx 模型而没有可执行文件时会提示缺失。")
                    } else {
                        SettingsNotice(text: "本地 OpenAI 兼容服务需支持 POST /audio/speech，返回音频字节（mp3/wav/ogg 等）。例如 Kokoro-FastAPI、LocalAI、LM Studio 本地 TTS。")
                    }
                }
                .padding(18)
            }
            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }.lmButton(.secondary, size: .small)
                Button(isNew ? "添加" : "保存") { save() }.lmButton(.primary, size: .small)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
        }
        .frame(width: 680, height: 590)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            guard let m = original else { return }
            name = m.name; kind = m.kind; modelPath = m.modelPath; modelName = m.modelName
            executablePath = m.executablePath; endpoint = m.endpoint; voice = m.voice
            referenceAudio = m.referenceAudio; referenceText = m.referenceText
            promptLang = m.promptLang.isEmpty ? "zh" : m.promptLang; notes = m.notes
        }
    }

    @ViewBuilder
    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    private func pickFile(savePath: Bool, directory: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !directory
        panel.canChooseDirectories = directory
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if savePath { modelPath = url.path } else { executablePath = url.path }
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = LocalTTSModel(
            id: original?.id ?? UUID().uuidString,
            name: trimmed.isEmpty ? "本地 TTS 服务" : trimmed,
            kind: kind,
            modelPath: modelPath.trimmingCharacters(in: .whitespacesAndNewlines),
            modelName: modelName.trimmingCharacters(in: .whitespacesAndNewlines),
            executablePath: executablePath.trimmingCharacters(in: .whitespacesAndNewlines),
            endpoint: endpoint.trimmingCharacters(in: .whitespacesAndNewlines),
            voice: voice.trimmingCharacters(in: .whitespacesAndNewlines),
            referenceAudio: referenceAudio.trimmingCharacters(in: .whitespacesAndNewlines),
            referenceText: referenceText.trimmingCharacters(in: .whitespacesAndNewlines),
            promptLang: promptLang,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            importedAt: original?.importedAt ?? isoNowString()
        )
        onSave(model)
        dismiss()
    }
}
