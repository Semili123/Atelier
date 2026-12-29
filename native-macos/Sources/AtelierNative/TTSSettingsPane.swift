import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 语音朗读设置（本机系统语音 / 本地 TTS 模型）

struct TTSSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var systemVoices: [AVSpeechSynthesisVoice] = []
    @State private var editingTTS: LocalTTSModel? = nil
    @State private var showingNewTTS = false
    @State private var editingCloud: CloudTTSModel? = nil
    @State private var newCloudPreset: CloudTTSModel? = nil

    var body: some View {
        SettingsPageScaffold("语音朗读", subtitle: "可选 macOS 系统语音（完全离线）、本地 TTS 模型（Piper / GPT-SoVITS / 本地 OpenAI 兼容）或云端 TTS 预设（OpenAI 兼容 / ElevenLabs / Azure OpenAI）。引擎状态、试听与模型库在同一页闭环。") {
            engineCard
            libraryCard
            cloudPresetCard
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
                store.ttsNotice = "已保存并切换到本地 TTS 模型「\(saved.name)」。"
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
                store.ttsNotice = "已添加本地 TTS 服务「\(m.name)」，并设为当前朗读引擎。"
                _ = store.persistMetaSettings()
            }
        }
        .sheet(item: $editingCloud) { model in
            CloudTTSModelEditorSheet(original: model, existingKey: store.ttsCloudAPIKey(for: model.id)) { saved, key in
                store.updateCloudTTSModel(saved, apiKey: key)
            }
        }
        .sheet(item: $newCloudPreset) { preset in
            CloudTTSModelEditorSheet(original: nil, preset: preset, existingKey: "") { saved, key in
                _ = store.addCloudTTSModel(saved, apiKey: key ?? "")
            }
        }
    }

    // MARK: 引擎与试听

    private var engineCard: some View {
        SettingsCard("朗读引擎", subtitle: "系统语音随 macOS 自带，不访问网络、不上传文本；本地模型只调用本机文件或本机端口。", icon: "speaker.wave.2.fill") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("回复完成后自动朗读（按句切分播放）", isOn: $store.ttsAutoRead)
                    .font(.callout)
                    .onChange(of: store.ttsAutoRead) { _, _ in _ = store.persistMetaSettings() }

                HStack(spacing: 10) {
                    engineOption(kind: "system", title: "本机系统语音", subtitle: "macOS 内置语音 · 无需模型", icon: "speaker.wave.2.fill")
                    engineOption(kind: "localModel", title: "本地 TTS 模型", subtitle: store.ttsLocalModels.isEmpty ? "尚未导入 · 在下方模型库导入" : "已导入 \(store.ttsLocalModels.count) 个模型", icon: "waveform.badge.mic")
                    engineOption(kind: "cloudTTS", title: "云端 TTS 预设", subtitle: store.ttsCloudModels.isEmpty ? "尚未添加 · 在下方云端预设添加" : "已添加 \(store.ttsCloudModels.count) 个预设", icon: "cloud.fill")
                }

                if store.ttsEngineKind == "system" {
                    systemVoiceBlock
                } else if store.ttsEngineKind == "cloudTTS" {
                    activeCloudModelBlock
                } else {
                    activeLocalModelBlock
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
                    Button {
                        store.previewTTS()
                    } label: {
                        Label("试听当前语音", systemImage: "play.fill")
                    }
                    .lmButton(.primary, size: .small)
                    Button("朗读最后回复") { store.speakLastAssistantMessage() }
                        .lmButton(.secondary, size: .small)
                        .disabled(store.lastAssistantMessage == nil)
                    Button("停止朗读") { store.stopSpeaking() }
                        .lmButton(.secondary, size: .small)
                        .disabled(!store.isSpeaking)
                    Spacer()
                    statusPill
                }

                if let notice = store.ttsNotice, !notice.isEmpty {
                    SettingsNotice(text: notice, isError: ttsNoticeIsError(notice))
                }
            }
        }
    }

    private func engineOption(kind: String, title: String, subtitle: String, icon: String) -> some View {
        let selected = store.ttsEngineKind == kind
        return Button {
            store.selectTTSEngine(kind)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.accent.opacity(selected ? 0.20 : 0.09))
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        if selected { SettingsTag(text: "当前", color: Brand.accent) }
                        Spacer(minLength: 0)
                    }
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Brand.accent)
                        .padding(.top, 2)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? Brand.accent.opacity(0.10) : Color(nsColor: .textBackgroundColor).opacity(0.62)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(selected ? Brand.accent.opacity(0.45) : Color.primary.opacity(0.07), lineWidth: selected ? 1.4 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(subtitle)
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
            Text("当前使用本机系统语音，无需导入任何模型；可随时在下方模型库添加本地模型后切换。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private var activeLocalModelBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let model = store.selectedLocalTTSModel {
                HStack(spacing: 8) {
                    Image(systemName: model.kind == "piper" ? "waveform" : (model.kind == "gpt-sovits" ? "person.wave.2.fill" : "server.rack"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                    Text("当前模型：\(model.name)")
                        .font(.system(size: 12.5, weight: .semibold))
                    SettingsTag(text: model.kindLabel, color: model.kind == "piper" ? .blue : (model.kind == "gpt-sovits" ? .purple : .teal))
                    if model.kind == "piper" && TTSEngine.piperExecutable(for: model) == nil {
                        SettingsTag(text: "缺少 piper 可执行文件", color: .orange)
                    }
                    Spacer(minLength: 0)
                    Button("修改") { editingTTS = model }.lmButton(.soft, size: .mini)
                }
                let path = model.modelPath.isEmpty ? (model.endpoint.isEmpty ? "未设置路径或端点" : model.endpoint) : model.modelPath
                Text(path)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    Text("当前没有可用的本地模型，请先在下方「本地模型库」导入模型或添加本地服务。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.55)))
    }

    private var activeCloudModelBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let model = store.selectedCloudTTSModel {
                let hasKey = !store.ttsCloudAPIKey(for: model.id).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                HStack(spacing: 8) {
                    Image(systemName: model.kind == "elevenlabs" ? "waveform.and.mic" : (model.kind == "azure" ? "square.stack.3d.up.fill" : "cloud.fill"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                    Text("当前预设：\(model.name)")
                        .font(.system(size: 12.5, weight: .semibold))
                    SettingsTag(text: model.kindLabel, color: model.kind == "elevenlabs" ? .purple : (model.kind == "azure" ? .blue : .teal))
                    SettingsTag(text: hasKey ? "Key 已配置" : "缺少 API Key", color: hasKey ? .green : .orange)
                    Spacer(minLength: 0)
                    Button("修改") { editingCloud = model }.lmButton(.soft, size: .mini)
                }
                Text("\(model.baseURL) · \(model.modelName.isEmpty ? "默认模型" : model.modelName) · 音色 \(model.voice.isEmpty ? "默认" : model.voice)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    Text("当前没有可用的云端 TTS 预设，请在下方「云端 TTS 预设」添加。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.55)))
    }

    private var statusPill: some View {
        let engineText: String = {
            if store.ttsEngineKind == "localModel" { return store.selectedLocalTTSModel.map { "本地模型 · \($0.name)" } ?? "本地模型" }
            if store.ttsEngineKind == "cloudTTS" { return store.selectedCloudTTSModel.map { "云端预设 · \($0.name)" } ?? "云端 TTS" }
            return "本机系统语音"
        }()
        return HStack(spacing: 5) {
            Circle()
                .fill(store.isSpeaking ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 7, height: 7)
            Text(store.isSpeaking ? "正在朗读…" : "就绪")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text("· \(engineText)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.primary.opacity(0.045)))
    }

    private func ttsNoticeIsError(_ text: String) -> Bool {
        ["失败", "无法", "找不到", "缺少", "错误", "无效", "不支持", "异常"].contains { text.contains($0) }
    }

    // MARK: 本地模型库

    private var libraryCard: some View {
        SettingsCard("本地模型库", subtitle: "支持 Piper（.onnx + .onnx.json）、GPT-SoVITS 权重目录、或含 engine / endpoint 的 tts-model.json（本地 OpenAI 兼容 /audio/speech 服务，如 Kokoro、LocalAI、LM Studio）。", icon: "shippingbox.fill") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Text("已导入模型")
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
                        if store.ttsEngineKind == "system" {
                            Text("还没有导入本地模型；当前使用本机系统语音，朗读功能可正常使用。")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("还没有导入本地模型，请点击右上角「导入模型目录…」或「添加本地服务…」。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Piper 需要本机 piper 可执行文件（可放在模型目录内或通过 brew install piper 安装）；GPT-SoVITS 与本地 OpenAI 兼容服务需先在本机启动对应端口。")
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

                Text("导入后会自动设为当前本地模型；在列表中选用模型即可切换引擎；删除当前模型后会自动回到本机系统语音。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: 云端 TTS 预设

    private var cloudPresetCard: some View {
        SettingsCard("云端 TTS 预设", subtitle: "通过 OpenAI 兼容 /audio/speech、ElevenLabs 或 Azure OpenAI 合成语音；文本会发送到对应云端服务。API Key 仅保存在本机 native-api-keys.json（0600），不写入 meta.json。", icon: "cloud.fill") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Text("已添加预设")
                        .font(.system(size: 12, weight: .semibold))
                    SettingsTag(text: "\(store.ttsCloudModels.count) 个", color: .secondary)
                    Spacer()
                    Menu {
                        Button("OpenAI TTS 预设（tts-1 / alloy）") { newCloudPreset = CloudTTSModel.preset("openai") }
                        Button("ElevenLabs 预设（eleven_multilingual_v2）") { newCloudPreset = CloudTTSModel.preset("elevenlabs") }
                        Button("Azure OpenAI 预设") { newCloudPreset = CloudTTSModel.preset("azure") }
                        Divider()
                        Button("自定义 OpenAI 兼容预设") {
                            newCloudPreset = CloudTTSModel(name: "自定义云端 TTS", kind: "openai", baseURL: "", modelName: "tts-1", voice: "alloy")
                        }
                    } label: {
                        Label("添加云端预设…", systemImage: "plus")
                    }
                    .lmButton(.secondary, size: .small)
                }

                if store.ttsCloudModels.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("还没有添加云端 TTS 预设；当前可使用本机系统语音或本地模型。")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("预设仅保存端点、模型与音色；API Key 在添加/编辑预设时填写。选择预设后会自动切换为当前朗读引擎。")
                            .font(.caption2).foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.55)))
                } else {
                    VStack(spacing: 5) {
                        ForEach(store.ttsCloudModels) { model in
                            cloudModelRow(model)
                        }
                    }
                }
            }
        }
    }

    private func cloudModelRow(_ model: CloudTTSModel) -> some View {
        let isActive = store.ttsEngineKind == "cloudTTS" && store.ttsCloudSelectedModelId == model.id
        let hasKey = !store.ttsCloudAPIKey(for: model.id).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let detail = "\(model.baseURL) · \(model.modelName.isEmpty ? "默认模型" : model.modelName) · 音色 \(model.voice.isEmpty ? "默认" : model.voice)"
        return HStack(spacing: 9) {
            Button {
                store.selectCloudTTSModel(model.id)
            } label: {
                Image(systemName: isActive ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(isActive ? Brand.accent : .secondary)
            }
            .buttonStyle(.plain)
            .help("设为当前朗读预设")

            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Brand.accent.opacity(0.11))
                Image(systemName: model.kind == "elevenlabs" ? "waveform.and.mic" : (model.kind == "azure" ? "square.stack.3d.up.fill" : "cloud.fill"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.accent)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(model.name)
                        .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                        .lineLimit(1)
                    SettingsTag(text: model.kindLabel, color: model.kind == "elevenlabs" ? .purple : (model.kind == "azure" ? .blue : .teal))
                    if isActive { SettingsTag(text: "当前引擎", color: Brand.accent) }
                    SettingsTag(text: hasKey ? "Key 已配置" : "缺少 API Key", color: hasKey ? .green : .orange)
                    Spacer(minLength: 0)
                }
                Text(detail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Button("修改") { editingCloud = model }
                .lmButton(.soft, size: .mini)
            Button("删除") {
                store.removeCloudTTSModel(model.id)
            }
            .lmButton(.ghost, size: .mini)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isActive ? Brand.accent.opacity(0.10) : Color(nsColor: .textBackgroundColor).opacity(0.62)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(isActive ? Brand.accent.opacity(0.38) : Color.primary.opacity(0.06), lineWidth: 1))
    }

    private func ttsModelRow(_ model: LocalTTSModel) -> some View {
        let isActive = store.ttsEngineKind == "localModel" && store.ttsSelectedModelId == model.id
        let path = model.modelPath.isEmpty ? (model.endpoint.isEmpty ? "未设置路径或端点" : model.endpoint) : model.modelPath
        return HStack(spacing: 9) {
            Button {
                store.selectLocalTTSModel(model.id)
            } label: {
                Image(systemName: isActive ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(isActive ? Brand.accent : .secondary)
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
                        .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                        .lineLimit(1)
                    SettingsTag(text: model.kindLabel, color: model.kind == "piper" ? .blue : (model.kind == "gpt-sovits" ? .purple : .teal))
                    if isActive { SettingsTag(text: "当前引擎", color: Brand.accent) }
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
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isActive ? Brand.accent.opacity(0.10) : Color(nsColor: .textBackgroundColor).opacity(0.62)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(isActive ? Brand.accent.opacity(0.38) : Color.primary.opacity(0.06), lineWidth: 1))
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


// MARK: - 云端 TTS 预设编辑 / 添加

struct CloudTTSModelEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let original: CloudTTSModel?
    var preset: CloudTTSModel? = nil
    let existingKey: String
    let onSave: (CloudTTSModel, String?) -> Void

    @State private var name = ""
    @State private var kind = "openai"
    @State private var baseURL = ""
    @State private var modelName = ""
    @State private var voice = ""
    @State private var notes = ""
    @State private var apiKey = ""
    @State private var didLoad = false

    private var isNew: Bool { original == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "添加云端 TTS 预设" : "编辑云端 TTS 预设")
                        .font(.system(size: 16, weight: .semibold))
                    Text("文本会发送到所选云端服务合成语音；API Key 只保存在本机数据目录，不写入设置 JSON。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }.lmButton(.ghost, size: .small)
            }
            .padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsCard("预设信息", icon: "cloud.fill") {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 10) {
                                field("显示名称") {
                                    TextField("", text: $name, prompt: Text("如：OpenAI TTS / ElevenLabs 旁白")).textFieldStyle(.plain).settingsFieldBackground()
                                }
                                field("服务类型") {
                                    Picker("", selection: $kind) {
                                        Text("OpenAI 兼容 /audio/speech").tag("openai")
                                        Text("ElevenLabs").tag("elevenlabs")
                                        Text("Azure OpenAI").tag("azure")
                                    }.labelsHidden().frame(width: 230)
                                    .onChange(of: kind) { oldKind, newKind in applyPresetDefaults(newKind, previous: oldKind) }
                                }
                            }
                            field("备注") {
                                TextField("", text: $notes, prompt: Text("可选：音色说明、套餐限制等")).textFieldStyle(.plain).settingsFieldBackground()
                            }
                        }
                    }
                    SettingsCard("端点与音色", icon: "link") {
                        VStack(alignment: .leading, spacing: 9) {
                            field(kind == "azure" ? "资源端点（如 https://xxx.openai.azure.com）" : (kind == "elevenlabs" ? "API 地址（默认 https://api.elevenlabs.io）" : "API 地址（如 https://api.openai.com/v1）")) {
                                TextField("", text: $baseURL, prompt: Text(basePrompt)).textFieldStyle(.plain).settingsFieldBackground()
                            }
                            HStack(spacing: 10) {
                                field(kind == "azure" ? "部署名（deployment）" : "模型（model）") {
                                    TextField("", text: $modelName, prompt: Text(modelPrompt)).textFieldStyle(.plain).settingsFieldBackground()
                                }
                                field(kind == "elevenlabs" ? "语音 ID（voice）" : "音色（voice）") {
                                    TextField("", text: $voice, prompt: Text(voicePrompt)).textFieldStyle(.plain).settingsFieldBackground()
                                }
                            }
                            field("API Key（留空则不修改/不校验，当前状态：\(existingKey.isEmpty ? "未配置" : "已配置")）") {
                                SecureField("", text: $apiKey, prompt: Text(existingKey.isEmpty ? "粘贴 API Key" : "已保存，留空保持不变")).textFieldStyle(.plain).settingsFieldBackground()
                            }
                        }
                    }
                    SettingsNotice(text: hintNotice)
                }
                .padding(18)
            }
            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }.lmButton(.secondary, size: .small)
                Button(isNew ? "添加" : "保存") { save() }.lmButton(.primary, size: .small)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || baseURL.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
        }
        .frame(width: 680, height: 570)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            if let m = original {
                name = m.name; kind = m.kind; baseURL = m.baseURL; modelName = m.modelName
                voice = m.voice; notes = m.notes
            } else if let p = preset {
                name = p.name; kind = p.kind; baseURL = p.baseURL; modelName = p.modelName
                voice = p.voice; notes = p.notes
            }
        }
    }

    private var basePrompt: String {
        switch kind {
        case "elevenlabs": return "https://api.elevenlabs.io"
        case "azure": return "https://your-resource.openai.azure.com"
        default: return "https://api.openai.com/v1"
        }
    }
    private var modelPrompt: String {
        switch kind {
        case "elevenlabs": return "eleven_multilingual_v2"
        case "azure": return "tts-deployment（部署名）"
        default: return "tts-1"
        }
    }
    private var voicePrompt: String {
        switch kind {
        case "elevenlabs": return "语音 ID（如 21m00Tcm4TlvDq8ikWAM）"
        default: return "alloy / nova / shimmer…"
        }
    }
    private var hintNotice: String {
        switch kind {
        case "elevenlabs": return "调用 POST {API}/v1/text-to-speech/{voice}?output_format=mp3_44100_128，使用 xi-api-key 请求头，返回 mp3 音频。"
        case "azure": return "调用 POST {资源端点}/openai/deployments/{部署名}/audio/speech?api-version=2024-10-21，使用 api-key 请求头。"
        default: return "调用 POST {API}/audio/speech（Base 已含 /v1 时自动补 /audio/speech），使用 Bearer API Key，支持任何兼容 OpenAI TTS 的云端服务。"
        }
    }

    private func applyPresetDefaults(_ newKind: String, previous oldKind: String) {
        let p = CloudTTSModel.preset(newKind)
        let old = CloudTTSModel.preset(oldKind)
        if baseURL.trimmingCharacters(in: .whitespaces).isEmpty || old.baseURL == baseURL { baseURL = p.baseURL }
        if name.trimmingCharacters(in: .whitespaces).isEmpty || old.name == name { name = p.name }
        if modelName.trimmingCharacters(in: .whitespaces).isEmpty || old.modelName == modelName { modelName = p.modelName }
        if voice.trimmingCharacters(in: .whitespaces).isEmpty || old.voice == voice { voice = p.voice }
        if notes.isEmpty || old.notes == notes { notes = p.notes }
    }

    @ViewBuilder
    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = CloudTTSModel(
            id: original?.id ?? UUID().uuidString,
            name: trimmed.isEmpty ? "云端 TTS 预设" : trimmed,
            kind: kind,
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            modelName: modelName.trimmingCharacters(in: .whitespacesAndNewlines),
            voice: voice.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            importedAt: original?.importedAt ?? isoNowString()
        )
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(saved, trimmedKey.isEmpty ? nil : trimmedKey)
        dismiss()
    }
}
