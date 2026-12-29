import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let stContextPanelBox = RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.6))

// MARK: - STcontext 独立预设引擎：设置页 / 工具台快捷面板

extension Store {
    func pickSTContextPresetToImport() {
        let panel = NSOpenPanel()
        panel.title = "导入 SillyTavern / dsh-tavern 预设 JSON 到 STcontext 预设库"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url) else {
            stContextNotice = "读取文件失败：\(url.lastPathComponent)"
            return
        }
        _ = importSTContextPresetJSON(data, fallbackName: url.deletingPathExtension().lastPathComponent)
    }

    func pickExportSTContextPreset(_ preset: PresetInfo) {
        guard let data = exportSTContextPresetJSON(preset) else {
            stContextNotice = "导出失败：无法序列化该预设。"
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出 STcontext 预设 JSON"
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = preset.name.replacingOccurrences(of: "/", with: "-") + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            stContextNotice = "已导出 STcontext 预设「\(preset.name)」到 \(url.lastPathComponent)。"
        } catch {
            stContextNotice = "导出失败：\(error.localizedDescription)"
        }
    }

    var stContextSelectedProvider: ProviderConfig? {
        if let p = providers.first(where: { $0.id == stContextConfig.providerId }) { return p }
        return providerForModel(stContextConfig.modelId)
    }

    func setSTContextIndependentModelEnabled(_ on: Bool) {
        stContextConfig.useIndependentModel = on
        if on {
            if stContextConfig.providerId.isEmpty || !providers.contains(where: { $0.id == stContextConfig.providerId }) {
                stContextConfig.providerId = providerForModel(currentModelForSession)?.id ?? activeProviderId
            }
            if stContextConfig.modelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let p = providers.first(where: { $0.id == stContextConfig.providerId }), let first = p.models.first {
                    stContextConfig.modelId = first
                } else {
                    stContextConfig.modelId = currentModelForSession
                }
            }
        }
        _ = saveSTContextSettings()
    }

    func setSTContextProvider(_ id: String) {
        stContextConfig.providerId = id
        if let p = providers.first(where: { $0.id == id }),
           !p.models.contains(stContextConfig.modelId) {
            stContextConfig.modelId = p.models.first ?? ""
        }
        _ = saveSTContextSettings()
    }
}

struct STContextSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var renamingId: String? = nil
    @State private var renameDraft: String = ""

    var body: some View {
        SettingsPageScaffold(
            "STcontext 引擎",
            subtitle: "独立于普通预设库的 SillyTavern / dsh-tavern chat completion 预设引擎：可选用独立通道/模型，默认用完整可见历史生成下一楼或重生成最后一楼；不会读取或改写当前会话的普通预设。"
        ) {
            if !store.stContextNotice.isEmpty {
                SettingsNotice(text: store.stContextNotice)
            }
            statusCard
            presetLibraryCard
            modelCard
            optionsCard
            usageCard
        }
    }

    // MARK: 状态与预览

    private var statusCard: some View {
        SettingsCard("启用与提示词预览", subtitle: "总开关关闭时不会改动普通聊天；预览只更新 STcontext 诊断，不影响主提示词诊断。", icon: "text.append") {
            Toggle("启用 STcontext 引擎", isOn: Binding(
                get: { store.stContextConfig.enabled },
                set: { store.stContextConfig.enabled = $0; _ = store.saveSTContextSettings() }
            ))
            if let preset = store.activeSTContextPreset {
                HStack(spacing: 8) {
                    badge("当前预设：\(preset.name)")
                    badge("提示词块 \(preset.prompts.count)")
                    badge("预设世界书 \(preset.worldEntries.count)")
                    badge("内嵌正则 \(preset.regexScripts.count)")
                }
                HStack(spacing: 8) {
                    Button("预览 STcontext 提示词") { store.refreshSTContextPreview() }
                        .lmButton(.primary, size: .small)
                    Button("清空预览") { store.clearSTContextPreview() }
                        .lmButton(.ghost, size: .small)
                    Text("模型：\(store.stContextEffectiveModelName) · \(store.stContextConfig.useFullVisibleHistory ? "完整可见历史" : "按预算裁剪")")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Text("尚未导入 STcontext 预设。下一步：在下方「STcontext 预设库」导入 SillyTavern / dsh-tavern 的 chat completion 预设 JSON。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !store.stContextLastBuildSummary.isEmpty {
                Text(store.stContextLastBuildSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !store.stContextPreviewText.isEmpty {
                DisclosureGroup("查看上次预览的完整提示词（最多显示 12000 字）", isExpanded: $previewExpanded) {
                    ScrollView {
                        Text(store.stContextPreviewText)
                            .font(.system(size: 10.5, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .frame(minHeight: 140, maxHeight: 300)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
                }
                .font(.caption)
            }
        }
    }

    @State private var previewExpanded: Bool = true

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Color.primary.opacity(0.05), in: Capsule())
    }

    // MARK: 预设库

    private var presetLibraryCard: some View {
        SettingsCard("STcontext 预设库", subtitle: "独立保存在 library.json 的 stContextPresets 键下，不会出现在普通「提示词预设」列表。支持 SillyTavern / dsh-tavern 预设 JSON（prompts、prompt_order、采样参数、regex_scripts）。", icon: "tray.and.arrow.down") {
            HStack(spacing: 8) {
                Button("导入 ST / dsh 预设 JSON…") { store.pickSTContextPresetToImport() }
                    .lmButton(.primary, size: .small)
                Text("已保存 \(store.stContextPresets.count) 个 STcontext 预设")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            if store.stContextPresets.isEmpty {
                Text("还没有 STcontext 预设。导入后会默认选中并启用，可在当前会话点击「用 STcontext 生成下一楼」。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(store.stContextPresets) { preset in
                        presetRow(preset)
                    }
                }
            }
        }
    }

    private func presetRow(_ preset: PresetInfo) -> some View {
        let selected = store.activeSTContextPreset?.id == preset.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Brand.accent : .secondary)
                if renamingId == preset.id {
                    TextField("预设名称", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                    Button("保存") {
                        _ = store.renameSTContextPreset(preset.id, to: renameDraft)
                        renamingId = nil
                    }
                    .lmButton(.primary, size: .mini)
                    Button("取消") { renamingId = nil }
                        .lmButton(.ghost, size: .mini)
                } else {
                    Text(preset.name).font(.callout.weight(selected ? .semibold : .regular))
                    if selected { badge("当前生效") }
                    Spacer(minLength: 6)
                    Button("设为当前") { store.selectSTContextPreset(preset.id) }
                        .lmButton(.soft, size: .mini)
                        .disabled(selected)
                    Button("重命名") {
                        renameDraft = preset.name
                        renamingId = preset.id
                    }
                    .lmButton(.ghost, size: .mini)
                    Button("导出…") { store.pickExportSTContextPreset(preset) }
                        .lmButton(.ghost, size: .mini)
                    Button("删除", role: .destructive) { _ = store.deleteSTContextPreset(preset.id) }
                        .lmButton(.danger, size: .mini)
                }
            }
            Text("温度 \(String(format: "%.2f", preset.temperature)) · topP \(String(format: "%.2f", preset.topP)) · 预算比例 \(Int(preset.contextBudgetRatio * 100))% · \(preset.prompts.count) 块（启用 \(preset.prompts.filter(\.enabled).count)）· 作者注 \(preset.authorNote.isEmpty ? "无" : "有") · 预设世界书 \(preset.worldEntries.count) 条")
                .font(.caption2).foregroundStyle(.secondary)
            if !preset.prompts.isEmpty {
                Text(preset.prompts.prefix(8).map { "\($0.enabled ? "✓" : "○") \($0.name)\($0.identifier.isEmpty ? "" : "[\($0.identifier)]")" }.joined(separator: "  ·  ") + (preset.prompts.count > 8 ? "  …" : ""))
                    .font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((selected ? Brand.accent.opacity(0.07) : Color.primary.opacity(0.025)), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Brand.accent.opacity(0.3) : Color.primary.opacity(0.06), lineWidth: 1))
    }

    // MARK: 独立模型

    private var modelCard: some View {
        SettingsCard("独立模型（可选）", subtitle: "开启后可给 STcontext 单独指定 API 通道与模型；关闭时跟随当前会话模型。采样参数使用 STcontext 预设自带值。", icon: "cpu") {
            Toggle("使用独立通道与模型", isOn: Binding(
                get: { store.stContextConfig.useIndependentModel },
                set: { store.setSTContextIndependentModelEnabled($0) }
            ))
            if store.stContextConfig.useIndependentModel {
                let provider = store.stContextSelectedProvider
                Picker("STcontext 通道", selection: Binding(
                    get: { store.stContextConfig.providerId },
                    set: { store.setSTContextProvider($0) }
                )) {
                    Text("自动匹配模型所属通道").tag("")
                    ForEach(store.providers) { p in
                        Text("\(p.name) · \(p.protocolName)").tag(p.id)
                    }
                }
                if let p = provider, !p.models.isEmpty {
                    Picker("通道内模型", selection: Binding(
                        get: { p.models.contains(store.stContextConfig.modelId) ? store.stContextConfig.modelId : "" },
                        set: { store.stContextConfig.modelId = $0; _ = store.saveSTContextSettings() }
                    )) {
                        Text("自定义 / 未选择").tag("")
                        ForEach(p.models, id: \.self) { m in Text(m).tag(m) }
                    }
                }
                TextField("STcontext 模型名（可手动输入，如 deepseek-chat）", text: Binding(
                    get: { store.stContextConfig.modelId },
                    set: { store.stContextConfig.modelId = $0; _ = store.saveSTContextSettings() }
                ))
                .textFieldStyle(.roundedBorder)
                Text("当前将使用：\(provider?.name ?? "未找到通道") · \(store.stContextEffectiveModelName)。不需要额外填 Key，复用「模型与 API」里该通道已保存的 Key（本地 Ollama 免 Key）。")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("当前跟随会话模型：\(store.currentModelForSession)（通道：\(store.selectedProvider?.name ?? "自动匹配")）。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 装配选项

    private var optionsCard: some View {
        SettingsCard("装配选项", subtitle: "无论开关如何，STcontext 都只读取自己的预设与正则；这里控制附加注入，方便复现 dsh-tavern 的独立上下文体验。", icon: "slider.horizontal.3") {
            Toggle("完整可见历史（不按 Token 预算裁剪，忽略上下文压缩截止点）", isOn: Binding(
                get: { store.stContextConfig.useFullVisibleHistory },
                set: { store.stContextConfig.useFullVisibleHistory = $0; _ = store.saveSTContextSettings() }
            ))
            Toggle("附带插件 beforePrompt 注入（叙事阻尼器 / 剧情罗盘等）", isOn: Binding(
                get: { store.stContextConfig.injectPluginPrompts },
                set: { store.stContextConfig.injectPluginPrompts = $0; _ = store.saveSTContextSettings() }
            ))
            Toggle("附带命运之骰状态与最近权威检定结果", isOn: Binding(
                get: { store.stContextConfig.injectDiceResults },
                set: { store.stContextConfig.injectDiceResults = $0; _ = store.saveSTContextSettings() }
            ))
            Toggle("附带前台写作 Skill 目录与已加载正文", isOn: Binding(
                get: { store.stContextConfig.injectForegroundSkills },
                set: { store.stContextConfig.injectForegroundSkills = $0; _ = store.saveSTContextSettings() }
            ))
            Toggle("附带记忆增强与 RAG 文档", isOn: Binding(
                get: { store.stContextConfig.injectMemoryAndRAG },
                set: { store.stContextConfig.injectMemoryAndRAG = $0; _ = store.saveSTContextSettings() }
            ))
            Text("提示：完整可见历史开启且长对话超过模型上下文时，上游可能返回超长错误；可在「模型与 API」调整上下文长度或关闭本项改为预算裁剪。")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: 当前会话使用

    private var usageCard: some View {
        SettingsCard("在当前会话使用", subtitle: "需要先打开一个单角色、未归档的游玩会话；群聊暂不支持 STcontext。生成结果会写回当前会话并照常触发 MVU 结算、后台任务与导出。", icon: "play.circle") {
            HStack(spacing: 8) {
                Button {
                    store.generateWithSTContext(regenerate: false)
                } label: {
                    Label("用 STcontext 生成下一楼", systemImage: "arrow.forward.circle.fill")
                }
                .lmButton(.primary, size: .small)
                .disabled(store.isGenerating || store.currentSession == nil || store.currentSession?.isArchived == true)

                Button {
                    store.generateWithSTContext(regenerate: true)
                } label: {
                    Label("用 STcontext 重生成最后一楼", systemImage: "arrow.clockwise.circle.fill")
                }
                .lmButton(.secondary, size: .small)
                .disabled(store.isGenerating || store.currentSession == nil || store.currentSession?.isArchived == true)
            }
            if let s = store.currentSession {
                Text("当前会话：\(s.displayTitle) · \(s.messages.count) 条消息 · \(store.currentCharacter?.name ?? "无角色卡")")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("当前没有打开的游玩会话。").font(.caption).foregroundStyle(.secondary)
            }
            Text("也可以从主窗口顶部「STcontext」菜单、右栏「灯下工具台 → STcontext 引擎」触发；面板里同样支持预览提示词与导入预设。")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 右栏工具台快捷面板

struct STContextQuickPanel: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "text.append")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                        .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("STcontext 引擎")
                            .font(.system(size: 14, weight: .semibold))
                        Text("独立预设 · 独立模型 · 完整可见历史")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                if !store.stContextNotice.isEmpty {
                    SettingsNotice(text: store.stContextNotice)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用 STcontext 引擎", isOn: Binding(
                        get: { store.stContextConfig.enabled },
                        set: { store.stContextConfig.enabled = $0; _ = store.saveSTContextSettings() }
                    ))
                    .font(.caption)
                    if store.stContextPresets.isEmpty {
                        Text("还没有 STcontext 预设。")
                            .font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Picker("STcontext 预设", selection: Binding(
                            get: { store.activeSTContextPreset?.id ?? "" },
                            set: { store.selectSTContextPreset($0) }
                        )) {
                            ForEach(store.stContextPresets) { p in Text(p.name).tag(p.id) }
                        }
                        .font(.caption)
                    }
                    HStack(spacing: 6) {
                        Button("导入预设…") { store.pickSTContextPresetToImport() }
                            .lmButton(.soft, size: .mini)
                        Button("完整设置…") {
                            store.settingsTab = "stcontext"
                            openNativeSettingsWindow()
                        }
                        .lmButton(.ghost, size: .mini)
                    }
                    Text("模型：\(store.stContextEffectiveModelName) · \(store.stContextConfig.useFullVisibleHistory ? "完整可见历史" : "预算裁剪")")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(9)
                .background(stContextPanelBox)

                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        store.generateWithSTContext(regenerate: false)
                    } label: {
                        Label("用 STcontext 生成下一楼", systemImage: "arrow.forward.circle.fill")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .lmButton(.primary, size: .small, fullWidth: true)
                    .disabled(store.isGenerating || store.currentSession == nil || store.currentSession?.isArchived == true)

                    Button {
                        store.generateWithSTContext(regenerate: true)
                    } label: {
                        Label("用 STcontext 重生成最后一楼", systemImage: "arrow.clockwise.circle.fill")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .lmButton(.secondary, size: .small, fullWidth: true)
                    .disabled(store.isGenerating || store.currentSession == nil || store.currentSession?.isArchived == true)

                    HStack(spacing: 6) {
                        Button("预览提示词") { store.refreshSTContextPreview() }
                            .lmButton(.soft, size: .mini)
                        Button("清空") { store.clearSTContextPreview() }
                            .lmButton(.ghost, size: .mini)
                    }
                }
                .padding(9)
                .background(stContextPanelBox)

                if !store.stContextLastBuildSummary.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("上次构建")
                            .font(.caption2.bold()).foregroundStyle(.secondary)
                        Text(store.stContextLastBuildSummary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(stContextPanelBox)
                }

                if !store.stContextPreviewText.isEmpty {
                    DisclosureGroup("提示词预览（最多 12000 字）") {
                        ScrollView {
                            Text(store.stContextPreviewText)
                                .font(.system(size: 10, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(7)
                        }
                        .frame(minHeight: 120, maxHeight: 240)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .font(.caption)
                }

                Text("STcontext 面板只影响自己：不改写当前会话的普通预设、不切换会话模型；独立模型可在「完整设置」里配置。")
                    .font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        }
    }
}
