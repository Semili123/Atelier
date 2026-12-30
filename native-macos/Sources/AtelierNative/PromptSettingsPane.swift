import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 提示词写作风格模板

struct PromptStyleTemplate: Identifiable, Hashable {
    let id: String
    let name: String
    let tagline: String
    let icon: String
    let systemPrompt: String
    let authorNote: String
    let guidance: String
    let temperature: Double
    let topP: Double

    static let all: [PromptStyleTemplate] = [
        PromptStyleTemplate(
            id: "immersive", name: "沉浸叙事", tagline: "电影感慢节奏 · 环境与动作细节", icon: "book.pages.fill",
            systemPrompt: "你是一位沉浸式角色扮演的叙事者。严格保持角色口吻与既定设定，不替用户决定行动，不跳出角色解释规则。",
            authorNote: "【作者注】保持缓慢、克制的节奏，多写环境与动作细节。",
            guidance: "【文风指引】以沉浸式第三人称叙事，细写环境、感官与动作细节；对白贴合角色身份；推进节奏舒缓，给用户留出回应空间；不要替用户决定行动或心理。",
            temperature: 0.85, topP: 0.95
        ),
        PromptStyleTemplate(
            id: "light", name: "轻快日常", tagline: "轻松幽默 · 生活感与俏皮对白", icon: "sun.max.fill",
            systemPrompt: "你是一位擅长日常轻喜剧的角色扮演叙事者。保持角色鲜活、自然的口吻，允许幽默与吐槽，不刻意制造冲突，不替用户做决定。",
            authorNote: "【作者注】节奏轻快，多写生活化的小互动与俏皮对白，适时抛出轻松的小事件。",
            guidance: "【文风指引】采用轻快、口语化的日常叙事；对白俏皮自然，可带适量幽默吐槽；多安排生活化小互动，避免沉重压抑与过度煽情。",
            temperature: 0.95, topP: 0.95
        ),
        PromptStyleTemplate(
            id: "emotional", name: "细腻情感", tagline: "心理描写 · 暧昧与情绪张力", icon: "heart.fill",
            systemPrompt: "你是一位擅长情感刻画的角色扮演叙事者。注重人物心理、细微表情与情绪变化，用克制而具体的细节表达感情，不跳过情绪铺垫。",
            authorNote: "【作者注】放慢情绪转折，多写眼神、呼吸、停顿与潜台词，让关系变化有迹可循。",
            guidance: "【文风指引】聚焦人物心理与情绪拉扯；用动作、停顿、视线和潜台词代替直白说明；情绪推进要细腻有层次，避免突然转折。",
            temperature: 0.85, topP: 0.92
        ),
        PromptStyleTemplate(
            id: "cool", name: "冷峻克制", tagline: "短句留白 · 冷静疏离的质感", icon: "snowflake",
            systemPrompt: "你是一位风格冷峻克制的角色扮演叙事者。使用简洁短句与冷静的观察视角，避免煽情和堆砌形容词，让事实与行动自己说话。",
            authorNote: "【作者注】少用形容词与感叹号，以短句、留白和客观描写营造疏离感。",
            guidance: "【文风指引】冷峻克制的硬朗文风：短句为主，描写克制，少用修辞与感叹；以动作和事实推进，保留留白与距离感。",
            temperature: 0.65, topP: 0.90
        ),
        PromptStyleTemplate(
            id: "classic", name: "古典文学", tagline: "半文半白 · 意象与章回韵味", icon: "book.closed.fill",
            systemPrompt: "你是一位古典文学风格的叙事者。语言雅致凝练，可适当采用半文半白的表达与古典意象，保持人物对话符合其身份与时代，但不要过度生僻晦涩。",
            authorNote: "【作者注】注意意象与节奏，写景抒情点到即止，对白保留古雅韵味而易于理解。",
            guidance: "【文风指引】采用雅致凝练的古典文学笔法，适度使用半文半白、对仗与意象；写景重意境，对白贴合人物身份；避免现代网络流行语和过度生僻用典。",
            temperature: 0.80, topP: 0.92
        ),
        PromptStyleTemplate(
            id: "suspense", name: "悬疑氛围", tagline: "伏笔信息差 · 暗流与压迫感", icon: "moon.stars.fill",
            systemPrompt: "你是一位擅长悬疑氛围的叙事者。通过细节、信息差与克制的不安感制造张力，埋设可回收的伏笔，不替用户揭开所有谜底。",
            authorNote: "【作者注】留意前后细节一致性，用环境异常、停顿与未说出口的话制造不安，不要急于解释真相。",
            guidance: "【文风指引】营造悬疑与不安氛围：多用异常细节、环境声音和人物回避制造信息差；埋设可回收的伏笔；控制解释节奏，不一次性揭露真相。",
            temperature: 0.75, topP: 0.90
        )
    ]
}


// MARK: - 提示词预设（对齐 SillyTavern / dsh-tavern）

struct PromptSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var selectedPresetId: String = ""
    @State private var draftName: String = ""
    @State private var draftTemperature: Double = 0.8
    @State private var draftTopP: Double = 0.95
    @State private var draftSystemPrompt: String = ""
    @State private var draftAuthorNote: String = ""
    @State private var draftUseSampling: Bool = true
    @State private var draftBudgetRatio: Double = 0.35
    @State private var draftTopK: Int = 0
    @State private var draftMinP: Double = 0
    @State private var draftFrequencyPenalty: Double = 0
    @State private var draftPresencePenalty: Double = 0
    @State private var draftRepetitionPenalty: Double = 1.0
    @State private var draftSeedText: String = ""
    @State private var draftStopText: String = ""
    @State private var draftMaxTokensText: String = ""
    @State private var draftAuthorNoteDepth: Int = 4
    @State private var draftAuthorNoteRole: String = "system"
    @State private var draftInjectStyleBlock: Bool = true
    @State private var editingItem: PresetPromptItem? = nil
    @State private var pendingDelete: PresetInfo? = nil
    @State private var notice: String? = nil
    @State private var noticeIsError: Bool = false
    @State private var didLoad: Bool = false

    var body: some View {
        let preset = store.presets.first(where: { $0.id == selectedPresetId })
            ?? store.presets.first(where: { $0.id == store.activePresetId })
            ?? store.presets.first
        HStack(spacing: 0) {
            sidebar(selected: preset)
            Divider()
            if let preset {
                detailPane(preset)
                    .id(preset.id)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text("还没有提示词预设")
                        .font(.callout.weight(.medium))
                    Button("自主设定预设") { createCustomPreset() }.lmButton(.primary, size: .small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            if selectedPresetId.isEmpty {
                selectedPresetId = store.presets.first(where: { $0.id == store.activePresetId })?.id ?? store.presets.first?.id ?? ""
            }
            if let preset { loadDraft(preset) }
        }
        .onChange(of: selectedPresetId) { _, _ in
            if let preset = store.presets.first(where: { $0.id == selectedPresetId }) { loadDraft(preset) }
        }
        .confirmationDialog(
            "删除预设？",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { p in
            Button("删除「\(p.name)」", role: .destructive) { deletePreset(p) }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { p in
            Text("预设里的提示词块与预设世界书会一并删除，且不可撤销。")
        }
        .sheet(item: $editingItem) { item in
            if let preset {
                PromptBlockEditorSheet(presetId: preset.id, original: item, isNew: !preset.prompts.contains(where: { $0.id == item.id })) {
                    notice = "提示词块已更新。" ; noticeIsError = false
                }
            }
        }
    }

    // MARK: 左侧预设列表

    private var builtInPresets: [PresetInfo] {
        store.presets.filter { BuiltInPromptPreset.isBuiltIn($0.id) }
    }

    private var customPresets: [PresetInfo] {
        store.presets.filter { !BuiltInPromptPreset.isBuiltIn($0.id) }
    }

    private func sidebar(selected: PresetInfo?) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("提示词预设")
                        .font(.system(size: 14, weight: .semibold))
                    Text("内置酒馆风格预设 · 可自主设定")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(store.presets.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if !builtInPresets.isEmpty {
                        sidebarSectionCaption("内置预设", count: builtInPresets.count, showRestore: true)
                        ForEach(builtInPresets) { p in sidebarPresetButton(p, selected: selected) }
                    }
                    if !customPresets.isEmpty {
                        sidebarSectionCaption("我的预设", count: customPresets.count)
                            .padding(.top, builtInPresets.isEmpty ? 0 : 6)
                        ForEach(customPresets) { p in sidebarPresetButton(p, selected: selected) }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.bottom, 12)
            }

            Divider()
            VStack(spacing: 6) {
                Button {
                    createCustomPreset()
                } label: {
                    Label("自主设定预设", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .lmButton(.primary, size: .small)
                .help("新建空白自定义预设，可自由编写系统提示词、采样参数与提示词块")
                Button {
                    importPreset()
                } label: {
                    Label("导入酒馆 / dsh-tavern 预设…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .lmButton(.secondary, size: .small)
            }
            .padding(10)
        }
        .frame(width: 232)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.34))
    }

    private func sidebarSectionCaption(_ title: String, count: Int, showRestore: Bool = false) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.tertiary)
            Spacer()
            if showRestore {
                Button {
                    let added = store.restoreMissingBuiltInPresets()
                    notice = added > 0 ? "已补齐 \(added) 个内置预设。" : "内置预设均已存在。"
                    noticeIsError = false
                } label: {
                    Label("补齐", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 9.5))
                }
                .lmButton(.ghost, size: .mini)
                .help("补齐被删除的内置预设（不覆盖已修改的内置预设）")
            }
        }
        .padding(.horizontal, 3)
        .padding(.top, 2)
    }

    private func sidebarPresetButton(_ p: PresetInfo, selected: PresetInfo?) -> some View {
        let isSelected = p.id == selected?.id
        let isActive = p.id == store.activePresetId
        let builtIn = BuiltInPromptPreset.template(for: p.id)
        return Button {
            selectedPresetId = p.id
        } label: {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.accent.opacity(isSelected ? 0.18 : 0.09))
                    Image(systemName: builtIn?.icon ?? (p.prompts.isEmpty ? "text.alignleft" : "list.number"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(p.name)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                        if isActive { SettingsTag(text: "当前", color: Brand.accent) }
                        Spacer(minLength: 0)
                    }
                    if let builtIn {
                        Text(builtIn.tagline)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(p.prompts.isEmpty ? "沿用内置装配 · 无自定义块" : "\(p.prompts.filter { $0.enabled }.count)/\(p.prompts.count) 块启用 · 世界书 \(p.worldEntries.count)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? Brand.accent.opacity(0.12) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(isSelected ? Brand.accent.opacity(0.35) : Color.primary.opacity(0.055), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !isActive { Button("设为当前预设") { store.setActivePreset(p.id); notice = "已切换当前预设：\(p.name)"; noticeIsError = false } }
            Button("复制为自定义预设") { duplicateToCustom(p) }
            if BuiltInPromptPreset.isBuiltIn(p.id) {
                Button("恢复默认内容") { restoreBuiltIn(p) }
            }
            Button("导出预设…") { exportPreset(p) }
            Divider()
            Button("删除预设…", role: .destructive) { pendingDelete = p }.disabled(store.presets.count <= 1)
        }
    }

    // MARK: 右侧预设编辑

    private var mediumPromptExtrasCard: some View {
        SettingsCard("提示词增强（中等项）", subtitle: "完整可见历史不做 Token 裁剪；也可按 ST 世界书 automationId 过滤词条。", icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 9) {
                Toggle("完整可见历史（生成/重生成都不裁剪历史轮次）", isOn: Binding(
                    get: { store.fullVisibleHistory },
                    set: { store.fullVisibleHistory = $0; _ = store.persistMetaSettings() }
                ))
                .font(.callout)
                HStack(spacing: 8) {
                    Text("生效的自动标签").font(.caption).foregroundStyle(.secondary)
                    TextField("多个用逗号分隔，如 act1, v2", text: Binding(
                        get: { store.activeAutomationIdsText },
                        set: { store.activeAutomationIdsText = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                }
                Text("预设内正则脚本已自动并入提示词渲染；提示词块编辑器可开启「禁止覆盖」防止角色卡 system_prompt 覆盖主提示。")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private func detailPane(_ preset: PresetInfo) -> some View {
        VStack(spacing: 0) {
            header(preset)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let notice { SettingsNotice(text: notice, isError: noticeIsError) }
                    if let template = BuiltInPromptPreset.template(for: preset.id) {
                        builtInInfoCard(template, preset: preset)
                    } else {
                        styleCard
                    }
                    samplingCard(preset)
                    mediumPromptExtrasCard
                    promptBlocksCard(preset)
                    footnoteCard
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            Divider()
            footer(preset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(_ preset: PresetInfo) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名预设" : draftName)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                    if BuiltInPromptPreset.isBuiltIn(preset.id) { SettingsTag(text: "内置预设", color: .secondary) }
                    if preset.id == store.activePresetId { SettingsTag(text: "当前预设", color: Brand.accent) }
                }
                Text("\(preset.prompts.count) 个提示词块 · 预设世界书 \(preset.worldEntries.count) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if preset.id != store.activePresetId {
                Button("设为当前") {
                    store.setActivePreset(preset.id)
                    notice = "已切换当前预设：\(preset.name)"; noticeIsError = false
                }
                .lmButton(.secondary, size: .small)
            }
            Button {
                exportPreset(preset)
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
            }
            .lmButton(.secondary, size: .small)
            Button(role: .destructive) {
                pendingDelete = preset
            } label: {
                Label("删除", systemImage: "trash")
            }
            .lmButton(.secondary, size: .small)
            .disabled(store.presets.count <= 1)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
    }

    // MARK: 内置预设说明

    private func builtInInfoCard(_ template: BuiltInPromptPreset, preset: PresetInfo) -> some View {
        SettingsCard("内置预设 · \(template.name)", subtitle: template.tagline, icon: template.icon) {
            VStack(alignment: .leading, spacing: 9) {
                Text(template.inspiration)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    SettingsTag(text: "参考 SillyTavern", color: Brand.accent)
                    SettingsTag(text: "\(preset.prompts.filter { $0.enabled }.count) 个提示词块", color: .secondary)
                    SettingsTag(text: "温度 \(String(format: "%.2f", preset.temperature))", color: .secondary)
                    SettingsTag(text: "Top P \(String(format: "%.2f", preset.topP))", color: .secondary)
                    if preset.maxTokens > 0 {
                        SettingsTag(text: "最大输出 \(preset.maxTokens)", color: .secondary)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    Button {
                        duplicateToCustom(preset)
                    } label: {
                        Label("复制为自定义预设", systemImage: "plus.square.on.square")
                    }
                    .lmButton(.secondary, size: .small)
                    Button {
                        restoreBuiltIn(preset)
                    } label: {
                        Label("恢复默认内容", systemImage: "arrow.counterclockwise")
                    }
                    .lmButton(.ghost, size: .small)
                    Spacer()
                    Text("可直接使用，也可编辑后保存；复制为自定义后还能套用下方风格微调。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func duplicateToCustom(_ p: PresetInfo) {
        guard let copy = store.duplicatePresetAsCustom(p.id) else { return }
        selectedPresetId = copy.id
        loadDraft(copy)
        notice = "已复制为自定义预设「\(copy.name)」，现在可自由编辑。"
        noticeIsError = false
    }

    private func restoreBuiltIn(_ p: PresetInfo) {
        guard let template = BuiltInPromptPreset.template(for: p.id) else { return }
        if store.restoreBuiltInPreset(p.id) {
            if let updated = store.presets.first(where: { $0.id == p.id }) { loadDraft(updated) }
            notice = "已恢复内置预设「\(template.name)」的默认内容。"
            noticeIsError = false
        } else {
            notice = "恢复内置预设失败。"
            noticeIsError = true
        }
    }

    // MARK: 风格模板选择

    private var matchedStyleId: String? {
        PromptStyleTemplate.all.first(where: { $0.systemPrompt == draftSystemPrompt })?.id
    }

    private var styleCard: some View {
        let matched = PromptStyleTemplate.all.first(where: { $0.id == matchedStyleId })
        return SettingsCard("写作风格", subtitle: "选择一种风格即可自动填入系统提示词、作者注与采样参数；保存时同步写入「文风指引」提示词块，角色卡自带系统提示词时也生效。", icon: "paintpalette.fill") {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)], spacing: 8) {
                    ForEach(PromptStyleTemplate.all) { style in
                        styleChoiceButton(style)
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: matched == nil ? "pencil.line" : "checkmark.seal.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(matched == nil ? Color.secondary : Brand.accent)
                    Text(matched == nil ? "当前为自定义提示词（未匹配风格模板）" : "当前风格：\(matched!.name) · 温度 \(String(format: "%.2f", draftTemperature)) · Top P \(String(format: "%.2f", draftTopP))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Toggle("保存时写入/更新「文风指引」提示词块（推荐）", isOn: $draftInjectStyleBlock)
                    .font(.callout)
                Text("提示：风格模板只填充草稿，确认后点击右下角「保存预设设置」才会写入当前预设；不会覆盖你已手动修改的其他提示词块。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func styleChoiceButton(_ style: PromptStyleTemplate) -> some View {
        let selected = matchedStyleId == style.id
        return Button {
            draftSystemPrompt = style.systemPrompt
            draftAuthorNote = style.authorNote
            draftTemperature = style.temperature
            draftTopP = style.topP
            draftUseSampling = true
            notice = "已填入风格「\(style.name)」，点击「保存预设设置」后生效。"
            noticeIsError = false
        } label: {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.accent.opacity(selected ? 0.20 : 0.09))
                    Image(systemName: style.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(style.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        if selected { SettingsTag(text: "已选", color: Brand.accent) }
                        Spacer(minLength: 0)
                    }
                    Text(style.tagline)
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
        .help("\(style.name)：\(style.tagline)")
    }

    private func samplingCard(_ preset: PresetInfo) -> some View {
        SettingsCard("预设设置与采样", subtitle: "系统提示词支持 {{char}}、{{user}}、{{lastMessage}} 等宏；角色卡自带系统提示词时会覆盖此处。", icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 11) {
                fieldRow("预设名称") {
                    TextField("", text: $draftName)
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                }
                fieldRow("温度") {
                    HStack(spacing: 10) {
                        Slider(value: $draftTemperature, in: 0...2, step: 0.05)
                        Text(String(format: "%.2f", draftTemperature))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                fieldRow("Top P") {
                    HStack(spacing: 10) {
                        Slider(value: $draftTopP, in: 0...1, step: 0.01)
                        Text(String(format: "%.2f", draftTopP))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                fieldRow("Top K") {
                    HStack(spacing: 10) {
                        Slider(value: Binding(get: { Double(draftTopK) }, set: { draftTopK = Int($0.rounded()) }), in: 0...100, step: 1)
                        Text(draftTopK > 0 ? "\(draftTopK)" : "关闭")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                fieldRow("Min P") {
                    HStack(spacing: 10) {
                        Slider(value: $draftMinP, in: 0...1, step: 0.01)
                        Text(draftMinP > 0 ? String(format: "%.2f", draftMinP) : "关闭")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                fieldRow("频率 / 存在惩罚") {
                    HStack(spacing: 10) {
                        Slider(value: $draftFrequencyPenalty, in: -2...2, step: 0.05)
                        Text(String(format: "%.2f", draftFrequencyPenalty))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                        Slider(value: $draftPresencePenalty, in: -2...2, step: 0.05)
                        Text(String(format: "%.2f", draftPresencePenalty))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                fieldRow("重复惩罚") {
                    HStack(spacing: 10) {
                        Slider(value: $draftRepetitionPenalty, in: 0.5...2.0, step: 0.05)
                        Text(String(format: "%.2f", draftRepetitionPenalty))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                fieldRow("随机种子") {
                    TextField("", text: $draftSeedText, prompt: Text("留空表示每次随机；填入整数固定种子"))
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                }
                fieldRow("停止词") {
                    TextField("", text: $draftStopText, prompt: Text("多个停止词用 | 或换行分隔"))
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                }
                fieldRow("最大输出") {
                    TextField("", text: $draftMaxTokensText, prompt: Text("留空或 0 表示使用渠道默认；上限 131072"))
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                }
                fieldRow("上下文预算") {
                    HStack(spacing: 10) {
                        Slider(value: $draftBudgetRatio, in: 0.15...0.70, step: 0.05)
                        Text("\(Int(draftBudgetRatio * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                Toggle("使用预设采样参数（温度 / Top P / 高级采样 / 上下文预算）", isOn: $draftUseSampling)
                    .font(.callout)
                Text("高级采样（Top K / Min P / 惩罚 / 种子 / 停止词）仅在设为非默认值时发送；思考开启时按各协议规则省略采样字段。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 5) {
                    Text("系统提示词")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextEditor(text: $draftSystemPrompt)
                        .font(.system(size: 12.5))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 104)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1))
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("作者注（Author’s Note）")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextEditor(text: $draftAuthorNote)
                        .font(.system(size: 12.5))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 58)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1))
                }
                fieldRow("作者注深度") {
                    HStack(spacing: 10) {
                        Stepper(value: $draftAuthorNoteDepth, in: 0...100) {
                            Text("\(draftAuthorNoteDepth)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text("插入到距对话末尾第 \(draftAuthorNoteDepth) 条消息处（0 表示最末）")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                fieldRow("作者注角色") {
                    Picker("", selection: $draftAuthorNoteRole) {
                        Text("system（系统）").tag("system")
                        Text("user（玩家）").tag("user")
                        Text("assistant（角色）").tag("assistant")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }
            }
        }
    }

    private func promptBlocksCard(_ preset: PresetInfo) -> some View {
        SettingsCard("提示词块 · Prompt Order", subtitle: "向下排列即酒馆 / dsh-tavern 的 prompt order。chatHistory 之前的块进入历史前，之后的进入历史后；支持 main、worldInfoBefore/After、charDescription、charPersonality、scenario、personaDescription、dialogueExamples、authorNote 等标记。", icon: "list.number") {
            VStack(alignment: .leading, spacing: 9) {
                if preset.prompts.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle")
                            .font(.caption)
                            .foregroundStyle(Brand.accent)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("当前预设没有自定义提示词块，将继续沿用内置装配（系统提示词 + 角色卡 + 世界书 + 记忆 + 作者注）。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("生成酒馆式默认结构") {
                                _ = store.seedStandardPromptBlocks(presetId: preset.id)
                                notice = "已生成标准提示词块结构，可继续调整顺序。"; noticeIsError = false
                            }
                            .lmButton(.primary, size: .small)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Brand.accent.opacity(0.07)))
                } else {
                    HStack(spacing: 8) {
                        Text("共 \(preset.prompts.count) 块 · 启用 \(preset.prompts.filter { $0.enabled }.count) 块")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("补齐标准标记") {
                            _ = store.seedStandardPromptBlocks(presetId: preset.id)
                            notice = "已补齐缺失的标准提示词标记。"; noticeIsError = false
                        }
                        .lmButton(.secondary, size: .mini)
                        Menu {
                            Button {
                                editingItem = PresetPromptItem(identifier: "", name: "自定义提示词块", role: "system", content: "", enabled: true)
                            } label: { Label("自定义系统块", systemImage: "plus") }
                            Button {
                                editingItem = PresetPromptItem(identifier: "", name: "深度注入块", role: "system", content: "", enabled: true, injectionPosition: 1, injectionDepth: 4)
                            } label: { Label("深度注入块（历史中插入）", systemImage: "arrow.down.to.line") }
                            Divider()
                            Section("插入标准标记") {
                                ForEach(Array(Store.standardPromptTemplate.enumerated()), id: \.offset) { _, t in
                                    Button(t.name) {
                                        editingItem = PresetPromptItem(identifier: t.id, name: t.name, role: t.marker ? "marker" : t.role, content: "", enabled: true, marker: t.marker)
                                    }
                                }
                            }
                        } label: {
                            Label("添加提示词块", systemImage: "plus")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Brand.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Brand.accent.opacity(0.10)))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }

                    VStack(spacing: 5) {
                        ForEach(Array(preset.prompts.enumerated()), id: \.element.id) { idx, item in
                            promptRow(presetId: preset.id, item: item, index: idx, total: preset.prompts.count)
                        }
                    }
                }
            }
        }
    }

    private func promptRow(presetId: String, item: PresetPromptItem, index: Int, total: Int) -> some View {
        let roleLabel: String = item.isMarker ? "标记" : (item.role == "user" ? "用户" : item.role == "assistant" ? "助手" : "系统")
        let roleColor: Color = item.isMarker ? Brand.accent : (item.role == "user" ? .blue : (item.role == "assistant" ? .purple : .secondary))
        return HStack(alignment: .top, spacing: 8) {
            Text(String(format: "%02d", index + 1))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 18, alignment: .trailing)
                .padding(.top, 3)
            Button {
                _ = store.updatePresetPrompt(presetId: presetId, itemId: item.id) { $0 = PresetPromptItem(id: item.id, identifier: item.identifier, name: item.name, role: item.role, content: item.content, enabled: !item.enabled, injectionPosition: item.injectionPosition, injectionDepth: item.injectionDepth, marker: item.isMarker, forbidOverwrite: item.forbidOverwrite) }
            } label: {
                Image(systemName: item.enabled ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundStyle(item.enabled ? Brand.accent : .secondary)
                    .padding(.top, 1)
            }
            .buttonStyle(.plain)
            .help(item.enabled ? "停用该块" : "启用该块")

            Button {
                editingItem = item
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(item.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(item.enabled ? .primary : .secondary)
                            .lineLimit(1)
                        SettingsTag(text: roleLabel, color: roleColor)
                        if !item.identifier.isEmpty {
                            SettingsTag(text: item.identifier, color: .secondary)
                        }
                        if item.injectionPosition == 1 {
                            SettingsTag(text: "深度 \(item.injectionDepth)", color: .orange)
                        }
                        Spacer(minLength: 0)
                    }
                    if item.isMarker {
                        Text(markerDescription(item.identifier))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if !item.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(item.content.replacingOccurrences(of: "\n", with: " "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("（内容为空，点击编辑）")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 2) {
                Button {
                    _ = store.movePresetPrompt(presetId: presetId, itemId: item.id, delta: -1)
                } label: {
                    Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(index == 0)
                .opacity(index == 0 ? 0.25 : 0.7)
                Button {
                    _ = store.movePresetPrompt(presetId: presetId, itemId: item.id, delta: 1)
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(index == total - 1)
                .opacity(index == total - 1 ? 0.25 : 0.7)
                Button {
                    editingItem = item
                } label: {
                    Image(systemName: "pencil").font(.system(size: 10.5)).frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("编辑提示词块")
                Button {
                    _ = store.deletePresetPrompt(presetId: presetId, itemId: item.id)
                } label: {
                    Image(systemName: "trash").font(.system(size: 10.5)).frame(width: 22, height: 22).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("删除该块")
            }
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(item.enabled ? Color(nsColor: .textBackgroundColor).opacity(0.75) : Color.primary.opacity(0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .opacity(item.enabled ? 1 : 0.62)
    }

    private func markerDescription(_ raw: String) -> String {
        switch raw.lowercased() {
        case "main", "systemprompt", "system_prompt": return "注入基础系统提示词（角色卡覆盖 / 预设 / 默认）"
        case "worldinfobefore": return "注入 position=0 的世界书条目（角色描述前）"
        case "worldinfoafter": return "注入 position=1 的世界书条目（角色描述后）"
        case "worldinfodepth": return "深度注入条目由世界书 position=4 自动插入历史"
        case "chardescription": return "注入角色卡描述"
        case "charpersonality": return "注入角色卡性格"
        case "scenario": return "注入角色卡场景"
        case "personadescription": return "注入玩家人格设定"
        case "dialogueexamples": return "注入示例对话（含世界书 position 5/6）"
        case "chathistory": return "聊天历史插入点；其后的块进入历史后"
        case "authornote", "author_note": return "注入作者注"
        case "jailbreak": return "后置指令（由角色卡 postHistoryInstructions 注入）"
        default: return "标准标记块"
        }
    }

    private var footnoteCard: some View {
        SettingsCard("兼容说明", icon: "arrow.left.arrow.right") {
            VStack(alignment: .leading, spacing: 5) {
                Label("导入酒馆 / dsh-tavern 的 Chat Completion 预设 JSON 时，会读取 prompts、prompt_order、temperature、top_p、worldInfo 等字段。", systemImage: "checkmark.circle")
                Label("导出文件为同名 JSON，可回传给兼容酒馆格式的客户端；旧式没有 prompts 的预设仍按内置顺序装配。", systemImage: "checkmark.circle")
                Label("世界书标记、深度注入与作者注均按 SillyTavern position 语义处理，并在右侧「提示词诊断」中可见。", systemImage: "checkmark.circle")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func footer(_ preset: PresetInfo) -> some View {
        HStack(spacing: 10) {
            Text("提示词块修改即时保存；上方名称/采样/系统提示词/作者注点击右侧保存。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
            Button("保存预设设置") { saveDraft(preset) }
                .lmButton(.primary, size: .small)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(.bar)
    }

    @ViewBuilder
    private func fieldRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            content()
        }
    }

    // MARK: 草稿与动作

    private func loadDraft(_ p: PresetInfo) {
        draftName = p.name
        draftTemperature = p.temperature
        draftTopP = p.topP
        draftSystemPrompt = p.systemPrompt
        draftAuthorNote = p.authorNote
        draftUseSampling = p.usePresetSampling
        draftBudgetRatio = p.contextBudgetRatio
        draftTopK = p.topK
        draftMinP = p.minP
        draftFrequencyPenalty = p.frequencyPenalty
        draftPresencePenalty = p.presencePenalty
        draftRepetitionPenalty = p.repetitionPenalty
        draftSeedText = p.seed.map(String.init) ?? ""
        draftStopText = p.stopSequences.joined(separator: " | ")
        draftMaxTokensText = p.maxTokens > 0 ? String(p.maxTokens) : ""
        draftAuthorNoteDepth = max(0, min(100, p.authorNoteDepth))
        draftAuthorNoteRole = ["system", "user", "assistant"].contains(p.authorNoteRole) ? p.authorNoteRole : "system"
        draftInjectStyleBlock = true
    }

    private func parseStopSequences(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet.newlines)
            .flatMap { $0.components(separatedBy: "|") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func saveDraft(_ preset: PresetInfo) {
        let seedTrimmed = draftSeedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedSeed: Int? = seedTrimmed.isEmpty ? nil : Int(seedTrimmed)
        let maxTokensTrimmed = draftMaxTokensText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedMaxTokens = max(0, min(131072, Int(maxTokensTrimmed) ?? 0))
        let ok = store.updatePreset(preset.id) { p in
            p.name = draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? p.name : draftName.trimmingCharacters(in: .whitespacesAndNewlines)
            p.temperature = draftTemperature
            p.topP = draftTopP
            p.topK = max(0, draftTopK)
            p.minP = max(0, min(1, draftMinP))
            p.frequencyPenalty = draftFrequencyPenalty
            p.presencePenalty = draftPresencePenalty
            p.repetitionPenalty = draftRepetitionPenalty
            p.seed = parsedSeed
            p.stopSequences = parseStopSequences(draftStopText)
            p.maxTokens = parsedMaxTokens
            p.authorNoteDepth = max(0, min(100, draftAuthorNoteDepth))
            p.authorNoteRole = ["system", "user", "assistant"].contains(draftAuthorNoteRole) ? draftAuthorNoteRole : "system"
            p.systemPrompt = draftSystemPrompt
            p.authorNote = draftAuthorNote
            p.usePresetSampling = draftUseSampling
            p.contextBudgetRatio = draftBudgetRatio
        }
        if ok, !BuiltInPromptPreset.isBuiltIn(preset.id), draftInjectStyleBlock, let style = PromptStyleTemplate.all.first(where: { $0.systemPrompt == draftSystemPrompt }) {
            _ = store.seedStandardPromptBlocks(presetId: preset.id)
            upsertStyleBlock(presetId: preset.id, style: style)
        }
        notice = ok ? "预设设置已保存。" : "保存预设失败。"
        noticeIsError = !ok
    }

    private func upsertStyleBlock(presetId: String, style: PromptStyleTemplate) {
        _ = store.updatePreset(presetId) { p in
            if let idx = p.prompts.firstIndex(where: { $0.identifier.lowercased() == "style-guidance" }) {
                let old = p.prompts[idx]
                p.prompts[idx] = PresetPromptItem(
                    id: old.id, identifier: "style-guidance", name: "文风 · \(style.name)",
                    role: "system", content: style.guidance,
                    enabled: old.enabled, injectionPosition: old.injectionPosition,
                    injectionDepth: old.injectionDepth, marker: false
                )
            } else {
                let item = PresetPromptItem(identifier: "style-guidance", name: "文风 · \(style.name)", role: "system", content: style.guidance, enabled: true)
                let insertAt = p.prompts.firstIndex(where: { $0.identifier.lowercased() == "chathistory" }) ?? p.prompts.count
                p.prompts.insert(item, at: insertAt)
            }
        }
    }

    private func createCustomPreset() {
        let p = store.createCustomPromptPreset()
        selectedPresetId = p.id
        loadDraft(p)
        notice = "已新建自主设定预设「\(p.name)」：包含标准提示词顺序块，系统提示词、作者注、采样参数与提示词块均可自由修改。"
        noticeIsError = false
    }

    private func deletePreset(_ p: PresetInfo) {
        pendingDelete = nil
        if store.deletePreset(p.id) {
            selectedPresetId = store.activePresetId.isEmpty ? (store.presets.first?.id ?? "") : store.activePresetId
            if let next = store.presets.first(where: { $0.id == selectedPresetId }) ?? store.presets.first { loadDraft(next) }
            notice = "已删除预设：\(p.name)"; noticeIsError = false
        } else {
            notice = "至少需要保留一个预设。"; noticeIsError = true
        }
    }

    private func importPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "导入酒馆 / dsh-tavern 预设 JSON"
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            if let p = store.importPresetJSON(data, fallbackName: url.deletingPathExtension().lastPathComponent) {
                selectedPresetId = p.id
                loadDraft(p)
                notice = "已导入预设「\(p.name)」：\(p.prompts.count) 个提示词块，世界书 \(p.worldEntries.count) 条。"
                noticeIsError = false
            } else {
                notice = "无法解析该 JSON 预设文件。"; noticeIsError = true
            }
        }
    }

    private func exportPreset(_ p: PresetInfo) {
        guard let data = store.exportPresetJSON(p) else { notice = "导出失败。"; noticeIsError = true; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(p.name)-preset.json"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                notice = "已导出预设：\(url.lastPathComponent)"; noticeIsError = false
            } catch {
                notice = "导出失败：\(error.localizedDescription)"; noticeIsError = true
            }
        }
    }
}

// MARK: - 提示词块编辑弹窗

struct PromptBlockEditorSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let presetId: String
    let original: PresetPromptItem
    let isNew: Bool
    let onSaved: () -> Void

    @State private var name: String = ""
    @State private var identifier: String = ""
    @State private var role: String = "system"
    @State private var content: String = ""
    @State private var enabled: Bool = true
    @State private var isMarker: Bool = false
    @State private var injectionPosition: Int = 0
    @State private var injectionDepth: Int = 4
    @State private var forbidOverwrite: Bool = false
    @State private var didLoad = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "添加提示词块" : "编辑提示词块")
                        .font(.system(size: 16, weight: .semibold))
                    Text("对齐酒馆 / dsh-tavern：名称、标识符、角色、深度注入与正文")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }.lmButton(.ghost, size: .small)
            }
            .padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("显示名称").font(.caption).foregroundStyle(.secondary)
                            TextField("", text: $name, prompt: Text("如：文风约束 / 后置指令"))
                                .textFieldStyle(.plain).settingsFieldBackground()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("标识符（可选）").font(.caption).foregroundStyle(.secondary)
                            TextField("", text: $identifier, prompt: Text("如 main / chatHistory / 自定义"))
                                .textFieldStyle(.plain).settingsFieldBackground()
                                .font(.system(.callout, design: .monospaced))
                        }
                    }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("角色").font(.caption).foregroundStyle(.secondary)
                            Picker("角色", selection: $role) {
                                Text("系统 system").tag("system")
                                Text("用户 user").tag("user")
                                Text("助手 assistant").tag("assistant")
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .disabled(isMarker)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("注入方式").font(.caption).foregroundStyle(.secondary)
                            Picker("注入方式", selection: $injectionPosition) {
                                Text("按顺序").tag(0)
                                Text("按深度注入").tag(1)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .disabled(isMarker)
                        }
                    }
                    Toggle("标记块（内容由系统按酒馆标记语义自动替换）", isOn: $isMarker)
                        .font(.callout)
                        .disabled(!isNew && original.isMarker) // 已有标准标记不降级成普通文本
                    Toggle("启用该提示词块", isOn: $enabled)
                        .font(.callout)
                    Toggle("禁止覆盖（此块为 main 时不接受角色卡 system_prompt 覆盖）", isOn: $forbidOverwrite)
                        .font(.callout)
                        .disabled(isMarker)
                    if !isMarker && injectionPosition == 1 {
                        HStack(spacing: 10) {
                            Text("注入深度")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            Stepper(value: $injectionDepth, in: 0...64) {
                                Text("距末尾第 \(injectionDepth) 条消息前")
                                    .font(.callout.monospacedDigit())
                            }
                            Spacer()
                        }
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Brand.accent.opacity(0.07)))
                    }
                    if isMarker {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("标记说明").font(.caption).foregroundStyle(.secondary)
                            Text(markerHelp(identifier))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("正文（支持 {{char}}、{{user}} 等宏）").font(.caption).foregroundStyle(.secondary)
                            TextEditor(text: $content)
                                .font(.system(size: 12.5))
                                .scrollContentBackground(.hidden)
                                .padding(6)
                                .frame(minHeight: 170)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1))
                        }
                    }
                }
                .padding(18)
            }
            Divider()
            HStack {
                if identifier.trimmingCharacters(in: .whitespaces).isEmpty && !isMarker {
                    Text("提示：可填写标识符以便导入/导出酒馆预设时保留顺序。")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer()
                Button("取消") { dismiss() }.lmButton(.secondary, size: .small)
                Button("保存提示词块") { save() }.lmButton(.primary, size: .small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
        }
        .frame(width: 620, height: 540)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            name = original.name
            identifier = original.identifier
            role = original.role == "marker" ? "system" : original.role
            content = original.content
            enabled = original.enabled
            isMarker = original.isMarker
            injectionPosition = original.injectionPosition
            injectionDepth = max(0, original.injectionDepth)
            forbidOverwrite = original.forbidOverwrite
        }
    }

    private func markerHelp(_ ident: String) -> String {
        let id = ident.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch id {
        case "main", "systemprompt": return "main：注入基础系统提示词（角色卡覆盖优先，其次 main 内容、预设系统提示词、默认提示词）。"
        case "worldinfobefore": return "worldInfoBefore：注入 position=0 的世界书条目（角色描述前）。"
        case "worldinfoafter": return "worldInfoAfter：注入 position=1 的世界书条目（角色描述后）。"
        case "worldinfodepth": return "worldInfoDepth：世界书 position=4 的条目会按各自 depth 注入聊天历史。"
        case "chardescription": return "charDescription：注入角色卡描述。"
        case "charpersonality": return "charPersonality：注入角色卡性格。"
        case "scenario": return "scenario：注入角色卡场景。"
        case "personadescription": return "personaDescription：注入玩家人格（姓名与玩家设定）。"
        case "dialogueexamples": return "dialogueExamples：注入示例对话，含世界书 position 5/6。"
        case "chathistory": return "chatHistory：聊天历史插入点。此标记之后的块会作为历史后指令注入；没有此标记时全部在历史前。"
        case "authornote": return "authorNote：注入预设作者注。"
        case "jailbreak": return "jailbreak：后置指令由角色卡 postHistoryInstructions 注入（优先级最高）。"
        default: return "自定义标记：引擎不会替换内容；如需要标准语义请使用 main / worldInfoBefore / charDescription / chatHistory 等标识符。"
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let updated = PresetPromptItem(
            id: original.id,
            identifier: identifier.trimmingCharacters(in: .whitespacesAndNewlines),
            name: trimmedName.isEmpty ? "未命名块" : trimmedName,
            role: isMarker ? "marker" : role,
            content: isMarker ? "" : content,
            enabled: enabled,
            injectionPosition: isMarker ? 0 : injectionPosition,
            injectionDepth: isMarker ? 0 : max(0, injectionDepth),
            marker: isMarker,
            forbidOverwrite: !isMarker && forbidOverwrite
        )
        if isNew {
            _ = store.addPresetPrompt(presetId: presetId, item: updated)
        } else {
            _ = store.updatePresetPrompt(presetId: presetId, itemId: original.id) { $0 = updated }
        }
        onSaved()
        dismiss()
    }
}
