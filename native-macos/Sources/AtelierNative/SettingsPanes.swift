import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 设置窗口外壳

struct SettingsNavItem: Identifiable {
    let id: String
    let title: String
    let icon: String
}

struct NativeSettingsRootView: View {
    @EnvironmentObject var store: Store

    private let groups: [(String, [SettingsNavItem])] = [
        ("AI 与叙事", [
            SettingsNavItem(id: "model", title: "模型与 API", icon: "cpu"),
            SettingsNavItem(id: "persona", title: "玩家身份", icon: "person.crop.circle.fill"),
            SettingsNavItem(id: "prompts", title: "提示词预设", icon: "text.alignleft"),
            SettingsNavItem(id: "stcontext", title: "STcontext 引擎", icon: "text.append"),
            SettingsNavItem(id: "memory", title: "世界书与记忆", icon: "book.closed.fill"),
            SettingsNavItem(id: "groups", title: "群聊", icon: "person.3.fill")
        ]),
        ("体验", [
            SettingsNavItem(id: "appearance", title: "外观与阅读", icon: "paintbrush.fill"),
            SettingsNavItem(id: "tts", title: "语音朗读", icon: "speaker.wave.2.fill"),
            SettingsNavItem(id: "extensions", title: "插件", icon: "puzzlepiece.extension.fill"),
            SettingsNavItem(id: "regex", title: "正则文本", icon: "curlybraces")
        ]),
        ("本机", [
            SettingsNavItem(id: "data", title: "数据与备份", icon: "externaldrive.fill")
        ])
    ]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                switch store.settingsTab {
                case "persona": PersonaSettingsPane()
                case "prompts": PromptSettingsPane()
                case "stcontext": STContextSettingsPane()
                case "memory": LoreSettingsPane()
                case "appearance": AppearanceSettingsPane()
                case "groups": GroupChatSettingsPane()
                case "tts": TTSSettingsPane()
                case "extensions", "extras", "plugins": ExtensionSettingsPane()
                case "regex": RegexSettingsPane()
                case "data": DataSettingsPane()
                default: ModelSettingsPane()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 1020, idealWidth: 1120, minHeight: 660, idealHeight: 760)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                BrandMark(size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("设置")
                        .font(.system(size: 14, weight: .semibold))
                    Text("灯下 Fablewick")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(groups, id: \.0) { group in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.0)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.bottom, 3)
                            ForEach(group.1) { item in
                                SettingsNavRow(item: item, selected: store.settingsTab == item.id || (item.id == "extensions" && store.settingsTab == "plugins")) {
                                    Motion.animate(Motion.snappy) { store.settingsTab = item.id }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 16)
            }

            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Image(systemName: "sparkle")
                    .font(.system(size: 9))
                    .foregroundStyle(Brand.accent)
                Text("把故事留在灯下")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
        .frame(width: 190)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.38))
    }
}

struct SettingsNavRow: View {
    let item: SettingsNavItem
    let selected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: item.icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected ? Brand.accent : .secondary)
                    .frame(width: 18)
                Text(item.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Brand.accent.opacity(0.14) : (hovering ? Color.primary.opacity(0.055) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .animation(reduceMotion ? nil : Motion.snappy, value: selected)
    }
}

// MARK: - 模型与 API

struct ModelSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var draftId: String = ""
    @State private var draftName: String = ""
    @State private var draftProtocol: String = "openai"
    @State private var draftBaseURL: String = ""
    @State private var draftModels: [String] = []
    @State private var draftHiddenModels: [String] = []
    @State private var newModelName: String = ""
    @State private var modelFilter: String = ""
    @State private var visibilityFilter: String = "all" // all / visible / hidden
    @State private var draftKey: String = ""
    @State private var showKey: Bool = false
    @State private var isCreating: Bool = false
    @State private var makeActiveOnSave: Bool = false
    @State private var notice: String? = nil
    @State private var noticeIsError: Bool = false
    @State private var probeNotice: String? = nil
    @State private var probeIsError: Bool = false
    @State private var isProbing: Bool = false
    @State private var pendingDelete: ProviderConfig? = nil
    @State private var didLoadInitial: Bool = false
    @State private var hoveredModel: String? = nil
    @State private var newProfileName: String = ""

    var body: some View {
        HStack(spacing: 0) {
            providerSidebar
            Divider()
            editorPane
        }
        .onAppear { loadInitialIfNeeded() }
        .confirmationDialog(
            "删除这个模型提供商？",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { p in
            Button("删除「\(p.name)」", role: .destructive) { confirmDelete(p) }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { p in
            Text("将删除该提供商的连接配置及本机保存的 API Key，且不可撤销。")
        }
    }

    // MARK: 左侧：提供商卡片

    private var providerSidebar: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("模型提供商")
                        .font(.system(size: 14, weight: .semibold))
                    Text("自定义连接 · 模型可见性")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(store.providers.count)")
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
                LazyVStack(spacing: 6) {
                    if isCreating { newChannelRow }
                    ForEach(orderedProviders) { p in
                        channelRow(p)
                    }
                    if store.providers.isEmpty && !isCreating {
                        VStack(spacing: 6) {
                            Image(systemName: "cpu")
                                .font(.system(size: 22))
                                .foregroundStyle(.tertiary)
                            Text("还没有模型提供商")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 34)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.bottom, 12)
            }

            Divider()
            Menu {
                Section("常用云端") {
                    ForEach(ProviderTemplate.all.filter { ["deepseek", "openai", "anthropic", "openrouter", "gemini", "azure", "vertex", "siliconflow", "groq", "xai", "mistral", "moonshot", "zai", "perplexity"].contains($0.id) }) { t in
                        Button { beginNew(template: t) } label: { Label(t.name, systemImage: t.symbol) }
                    }
                }
                Section("本地推理") {
                    ForEach(ProviderTemplate.all.filter { ["ollama", "lmstudio"].contains($0.id) }) { t in
                        Button { beginNew(template: t) } label: { Label("\(t.name) · \(t.hint)", systemImage: t.symbol) }
                    }
                }
                Divider()
                Button { beginNew() } label: { Label("自定义提供商", systemImage: "plus.circle") }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                    Text("新增提供商")
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Brand.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Brand.accent.opacity(0.11)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .padding(10)
        }
        .frame(width: 242)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.34))
    }

    private var newChannelRow: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.accent.opacity(0.16))
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Brand.accent)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "新提供商" : draftName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Text("尚未保存 · 填写连接信息")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.accent.opacity(0.11)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Brand.accent.opacity(0.35), lineWidth: 1))
    }

    private func channelRow(_ p: ProviderConfig) -> some View {
        let selected = !isCreating && draftId == p.id
        let isCurrent = p.id == store.activeProviderId
        let status = keyStatus(for: p)
        let tint = ProviderBranding.color(name: p.name, protocolName: p.protocolName, baseURL: p.baseURL)
        return Button {
            beginEdit(p)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.15))
                    Image(systemName: ProviderBranding.symbol(name: p.name, protocolName: p.protocolName, baseURL: p.baseURL))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(p.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        if isCurrent { SettingsTag(text: "当前", color: Brand.accent) }
                        Spacer(minLength: 0)
                    }
                    Text(hostLabel(p.baseURL))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 5) {
                        Text("\(visibleCount(p)) / \(p.models.count) 模型")
                        Circle().fill(status.color).frame(width: 5, height: 5)
                        Text(status.text).lineLimit(1)
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? Brand.accent.opacity(0.13) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(selected ? Brand.accent.opacity(0.35) : Color.primary.opacity(0.06), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !isCurrent { Button("设为当前提供商") { activate(p) } }
            Button("编辑") { beginEdit(p) }
            Divider()
            Button("删除提供商…", role: .destructive) { pendingDelete = p }
                .disabled(store.providers.count <= 1)
        }
        .help("\(p.name) · \(protocolLabel(p.protocolName)) · 显示 \(visibleCount(p)) / 共 \(p.models.count) 个模型")
    }

    // MARK: 右侧编辑区

    private var editorPane: some View {
        VStack(spacing: 0) {
            editorHeader
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let warning = store.secretStorageNotice, !warning.isEmpty {
                        SettingsNotice(text: warning)
                    }
                    profilesCard
                    connectionCard
                    modelsCard
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            Divider()
            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(draftId)
    }

    private var editorHeader: some View {
        let tint = ProviderBranding.color(name: draftName, protocolName: draftProtocol, baseURL: draftBaseURL)
        return HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.15))
                Image(systemName: ProviderBranding.symbol(name: draftName, protocolName: draftProtocol, baseURL: draftBaseURL))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(headerTitle)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                    if !isCreating && draftId == store.activeProviderId {
                        SettingsTag(text: "当前提供商", color: Brand.accent)
                    }
                }
                Text(isCreating ? "参考主流 Agent 工具：选模板 → 填 Key → 获取并筛选模型" : "\(protocolLabel(draftProtocol)) · 显示 \(visibleDraftModels.count) / 共 \(draftModels.count) 个模型")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !isCreating {
                if draftId != store.activeProviderId {
                    Button("设为当前") {
                        if let p = store.providers.first(where: { $0.id == draftId }) { activate(p) }
                    }
                    .lmButton(.secondary, size: .small)
                }
                Button(role: .destructive) {
                    pendingDelete = store.providers.first(where: { $0.id == draftId })
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .lmButton(.secondary, size: .small)
                .disabled(store.providers.count <= 1)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
    }

    private var profilesCard: some View {
        SettingsCard("连接配置档案", subtitle: "保存「通道 + 模型 + 提示词预设 + 思考等级 + 流式」组合并一键切换；开启自动上下文窗口后，切换模型会按模型能力自动匹配上下文长度。", icon: "square.stack.3d.up") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("按模型自动匹配上下文窗口（当前 \(store.contextLength) tokens）", isOn: Binding(
                    get: { store.autoContextLength },
                    set: { v in
                        store.autoContextLength = v
                        store.saveSettingsPatch(["autoContextLength": v])
                        if v { store.autoApplyContextWindow(for: store.currentModelForSession, force: true) }
                    }
                )).font(.caption).toggleStyle(.checkbox)
                HStack(spacing: 8) {
                    TextField("新配置名称（可留空）", text: $newProfileName)
                        .textFieldStyle(.roundedBorder).font(.caption).frame(maxWidth: 240)
                    Button("保存当前配置") {
                        store.saveConnectionProfile(name: newProfileName)
                        newProfileName = ""
                    }.lmButton(.primary, size: .small)
                }
                if store.connectionProfiles.isEmpty {
                    Text("还没有保存的连接配置。").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(store.connectionProfiles) { p in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name).font(.system(size: 12.5, weight: .medium))
                                Text([p.model.isEmpty ? "默认模型" : p.model, p.thinkingLevel, p.streamEnabled ? "流式" : "非流式"].joined(separator: " · "))
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if store.activeConnectionProfileId == p.id {
                                SettingsTag(text: "当前", color: Brand.accent)
                            }
                            Button("切换") { _ = store.applyConnectionProfile(p.id) }
                                .lmButton(.secondary, size: .small)
                                .disabled(store.isGenerating)
                            Button(role: .destructive) { store.deleteConnectionProfile(p.id) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }

    private var connectionCard: some View {
        SettingsCard("连接配置", subtitle: "原生支持 OpenAI 兼容 / DeepSeek / OpenRouter / Anthropic / Azure / Gemini / Vertex / Ollama。API Key 保存在本机数据目录的 native-api-keys.json（权限 0600，仅当前用户可读），不读取 macOS 钥匙串，也不随备份导出。", icon: "link") {
            VStack(alignment: .leading, spacing: 10) {
                fieldRow("显示名称") {
                    TextField("", text: $draftName, prompt: Text("如 DeepSeek / 公司中转 / Ollama"))
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                }
                fieldRow("协议") {
                    Picker("协议", selection: $draftProtocol) {
                        ForEach(ProviderAdapters.allProtocolIds, id: \.self) { pid in
                            Text(ProviderAdapters.protocolLabel(pid)).tag(pid)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 240, alignment: .leading)
                }
                fieldRow("Base URL") {
                    TextField("", text: $draftBaseURL, prompt: Text(baseURLPlaceholder))
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                        .font(.system(.callout, design: .monospaced))
                }
                fieldRow("API Key") {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Group {
                                if showKey {
                                    TextField("", text: $draftKey, prompt: Text(keyFieldPlaceholder))
                                } else {
                                    SecureField("", text: $draftKey, prompt: Text(keyFieldPlaceholder))
                                }
                            }
                            .textFieldStyle(.plain)
                            .settingsFieldBackground()
                            Button {
                                showKey.toggle()
                            } label: {
                                Image(systemName: showKey ? "eye.slash" : "eye")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 30, height: 28)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.055)))
                            }
                            .buttonStyle(.plain)
                            .help(showKey ? "隐藏 API Key" : "显示 API Key")
                        }
                        HStack(spacing: 6) {
                            Circle().fill(keyStatusColor).frame(width: 6, height: 6)
                            Text(draftKeyStatusText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Toggle("保存后设为当前提供商，并让当前会话优先使用该提供商模型", isOn: $makeActiveOnSave)
                    .font(.callout)
            }
        }
    }

    private var modelsCard: some View {
        SettingsCard("模型列表", subtitle: "支持搜索、按显示状态筛选与批量操作；模型顺序保持 API 返回顺序，不再二次排序。", icon: "square.stack.3d.up.fill") {
            VStack(alignment: .leading, spacing: 10) {
                // 筛选工具栏：参考 Cursor / Cherry Studio / Open WebUI 的模型管理
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("搜索模型名…", text: $modelFilter)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                        if !modelFilter.isEmpty {
                            Button { modelFilter = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .settingsFieldBackground()
                    .frame(maxWidth: .infinity)

                    Picker("显示状态", selection: $visibilityFilter) {
                        Text("全部").tag("all")
                        Text("显示").tag("visible")
                        Text("隐藏").tag("hidden")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 150)

                    Menu {
                        Button("显示全部模型") { draftHiddenModels = [] }
                        Button("隐藏全部模型") { draftHiddenModels = draftModels }
                        Divider()
                        Button("显示当前筛选结果") { draftHiddenModels.removeAll { filteredModels.contains($0) } }
                            .disabled(filteredModels.isEmpty)
                        Button("隐藏当前筛选结果") {
                            for m in filteredModels where draftModels.contains(m) && !draftHiddenModels.contains(m) { draftHiddenModels.append(m) }
                        }
                        .disabled(filteredModels.isEmpty)
                        Divider()
                        Button("移除已隐藏模型（\(draftHiddenModels.count)）") {
                            draftModels.removeAll { draftHiddenModels.contains($0) }
                            draftHiddenModels = []
                        }
                        .disabled(draftHiddenModels.isEmpty)
                    } label: {
                        Label("批量", systemImage: "checklist")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                HStack(spacing: 8) {
                    Text("共 \(draftModels.count)")
                    Text("·")
                    Text("显示 \(visibleDraftModels.count)")
                        .foregroundStyle(Brand.accent)
                    Text("·")
                    Text("隐藏 \(draftHiddenModels.count)")
                    if !modelFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("· 匹配 \(filteredModels.count)")
                    }
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                // 模型行：固定高度内部滚动，避免长列表溢出覆盖工具栏与底部栏
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if filteredModels.isEmpty {
                            VStack(spacing: 7) {
                                Image(systemName: draftModels.isEmpty ? "arrow.down.circle" : "line.3.horizontal.decrease.circle")
                                    .font(.system(size: 22))
                                    .foregroundStyle(.tertiary)
                                Text(draftModels.isEmpty ? "还没有模型。可手动添加，或点击下方「获取模型」自动填充。" : "没有符合当前搜索与筛选条件的模型")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 26)
                        } else {
                            ForEach(Array(filteredModels.enumerated()), id: \.element) { idx, model in
                                modelRow(model)
                                if idx < filteredModels.count - 1 { Divider().padding(.leading, 34) }
                            }
                        }
                    }
                }
                .frame(height: 268)
                .clipped()
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.8)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1))

                HStack(spacing: 8) {
                    TextField("手动添加模型名称，回车添加…", text: $newModelName)
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit { addDraftModel() }
                    Button("添加") { addDraftModel() }
                        .lmButton(.secondary, size: .small)
                        .disabled(newModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Spacer(minLength: 4)
                    Button {
                        probeChannel()
                    } label: {
                        HStack(spacing: 5) {
                            if isProbing { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.triangle.2.circlepath") }
                            Text(isProbing ? "正在获取…" : "获取模型 / 测试连接")
                        }
                    }
                    .lmButton(.secondary, size: .small)
                    .disabled(isProbing || draftId.isEmpty || draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func modelRow(_ model: String) -> some View {
        let visible = !draftHiddenModels.contains(model)
        let isCurrentModel = model == store.currentModelForSession && store.selectedProvider?.id == draftId
        let hovered = hoveredModel == model
        return HStack(spacing: 8) {
            Image(systemName: "cube")
                .font(.system(size: 10.5))
                .foregroundStyle(visible ? Brand.accent : Color.secondary.opacity(0.6))
                .frame(width: 14)
            Text(model)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(visible ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if isCurrentModel { SettingsTag(text: "当前会话", color: Brand.accent) }
            if !visible { SettingsTag(text: "已隐藏", color: .secondary) }
            Spacer(minLength: 8)
            Button {
                setModelVisible(model, !visible)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: visible ? "eye.fill" : "eye.slash")
                        .font(.system(size: 9.5))
                    Text(visible ? "显示" : "隐藏")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(visible ? Brand.accent : .secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill((visible ? Brand.accent : Color.primary).opacity(0.09)))
            }
            .buttonStyle(.plain)
            .help(visible ? "在对话模型菜单中显示 \(model)" : "在对话模型菜单中隐藏 \(model)")
            Button {
                draftModels.removeAll { $0 == model }
                draftHiddenModels.removeAll { $0 == model }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10.5))
                    .foregroundStyle(hovered ? Color.red.opacity(0.85) : Color.secondary.opacity(0.55))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("从提供商移除 \(model)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(hovered ? Color.primary.opacity(0.035) : Color.clear)
        .onHover { hovering in hoveredModel = hovering ? model : (hoveredModel == model ? nil : hoveredModel) }
    }

    private var footerBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let probeNotice { SettingsNotice(text: probeNotice, isError: probeIsError) }
            if let notice { SettingsNotice(text: notice, isError: noticeIsError) }
            HStack(spacing: 10) {
                Text(isCreating ? "选择预设模板可快速开始" : "修改仅保存到本机配置")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                if isCreating {
                    Button("取消") { cancelNew() }
                        .lmButton(.secondary, size: .small)
                }
                Button(isCreating ? "添加提供商" : "保存更改") { saveDraft() }
                    .lmButton(.primary, size: .small)
                    .disabled(!canSaveDraft)
            }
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

    // MARK: 状态派生

    private var orderedProviders: [ProviderConfig] {
        let active = store.providers.filter { $0.id == store.activeProviderId }
        return active + store.providers.filter { $0.id != store.activeProviderId }
    }

    private func visibleCount(_ p: ProviderConfig) -> Int {
        p.models.filter { !p.hiddenModels.contains($0) }.count
    }

    private func hostLabel(_ raw: String) -> String {
        guard let u = URL(string: raw), let host = u.host else { return raw }
        if let port = u.port { return "\(host):\(port)" }
        return host
    }

    private var filteredModels: [String] {
        let q = modelFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        return draftModels.filter { model in
            if !q.isEmpty && !model.localizedCaseInsensitiveContains(q) { return false }
            let hidden = draftHiddenModels.contains(model)
            switch visibilityFilter {
            case "visible": return !hidden
            case "hidden": return hidden
            default: return true
            }
        }
    }

    private var visibleDraftModels: [String] {
        draftModels.filter { !draftHiddenModels.contains($0) }
    }

    private func setModelVisible(_ model: String, _ visible: Bool) {
        if visible {
            draftHiddenModels.removeAll { $0 == model }
        } else if draftModels.contains(model), !draftHiddenModels.contains(model) {
            draftHiddenModels.append(model)
        }
    }

    private var headerTitle: String {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        if isCreating { return trimmed.isEmpty ? "新增模型提供商" : trimmed }
        return trimmed.isEmpty ? "未命名提供商" : trimmed
    }

    private var canSaveDraft: Bool {
        !draftId.isEmpty
            && !draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draftModels.isEmpty
    }

    private var baseURLPlaceholder: String {
        let preset = ProviderAdapters.defaultBaseURL(for: draftProtocol)
        if !preset.isEmpty { return preset }
        switch draftProtocol {
        case "anthropic": return "https://api.anthropic.com"
        case "ollama": return "http://localhost:11434"
        default: return "https://api.openai.com/v1"
        }
    }

    private var draftKeyConfigured: Bool {
        !draftId.isEmpty && store.hasStoredAPIKey(for: draftId)
    }

    private var keyFieldPlaceholder: String {
        if draftKeyConfigured { return "已配置，留空保持不变" }
        if draftProtocol == "ollama" || isLocalURL(draftBaseURL) { return "本地接口可留空" }
        return "粘贴 API Key"
    }

    private var keyStatusColor: Color {
        if !draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draftKeyConfigured { return .green }
        if draftProtocol == "ollama" || isLocalURL(draftBaseURL) { return .secondary }
        return .orange
    }

    private var draftKeyStatusText: String {
        let pending = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pending.isEmpty { return "保存时将写入本机密钥文件（权限 0600）" }
        if draftKeyConfigured { return "Key 已配置（本机密钥文件）" }
        if draftProtocol == "ollama" || isLocalURL(draftBaseURL) { return "本地接口无需 API Key" }
        return "尚未配置 API Key"
    }

    private func keyStatus(for p: ProviderConfig) -> (text: String, color: Color) {
        if store.hasStoredAPIKey(for: p.id) { return ("已配置 Key", .green) }
        if p.protocolName.lowercased() == "ollama" || isLocalURL(p.baseURL) { return ("本地免 Key", .secondary) }
        return ("未填 Key", .orange)
    }

    private func isLocalURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return lower.contains("localhost") || lower.contains("127.0.0.1") || lower.contains("[::1]")
    }

    private func protocolLabel(_ raw: String) -> String {
        ProviderAdapters.protocolLabel(raw)
    }

    /// 去重时保持 API 返回/用户维护的原始顺序，不做排序。
    private func dedupedPreservingOrder(_ list: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in list {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !seen.contains(trimmed) {
                seen.insert(trimmed)
                out.append(trimmed)
            }
        }
        return out
    }

    private func addDraftModel() {
        let trimmed = newModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !draftModels.contains(trimmed) { draftModels.append(trimmed) }
        newModelName = ""
    }

    // MARK: 动作

    private func loadInitialIfNeeded() {
        guard !didLoadInitial else { return }
        didLoadInitial = true
        if let p = orderedProviders.first { beginEdit(p, resetNotice: false) } else { beginNew() }
    }

    private func beginEdit(_ p: ProviderConfig, resetNotice: Bool = true) {
        draftId = p.id
        draftName = p.name
        draftProtocol = p.protocolName.lowercased().isEmpty ? "openai" : p.protocolName.lowercased()
        draftBaseURL = p.baseURL
        draftModels = p.models
        draftHiddenModels = p.hiddenModels.filter { p.models.contains($0) }
        newModelName = ""
        modelFilter = ""
        visibilityFilter = "all"
        showKey = false
        draftKey = ""
        isCreating = false
        makeActiveOnSave = false
        if resetNotice { notice = nil; probeNotice = nil; probeIsError = false }
        noticeIsError = false
    }

    private func beginNew(template: ProviderTemplate? = nil) {
        draftId = store.newProviderId()
        draftName = template?.name ?? ""
        draftProtocol = template?.protocolName ?? "openai"
        draftBaseURL = template?.baseURL ?? ""
        draftModels = template?.models ?? []
        draftHiddenModels = []
        newModelName = ""
        modelFilter = ""
        visibilityFilter = "all"
        showKey = false
        draftKey = ""
        isCreating = true
        makeActiveOnSave = true
        notice = nil
        probeNotice = nil
        probeIsError = false
        noticeIsError = false
    }

    private func cancelNew() {
        isCreating = false
        notice = nil
        probeNotice = nil
        if let p = orderedProviders.first { beginEdit(p) }
    }

    private func activate(_ p: ProviderConfig) {
        if store.setActiveProvider(p.id) {
            notice = "已切换为当前提供商：\(p.name)"
            noticeIsError = false
        } else {
            notice = store.statusBanner ?? "切换提供商失败。"
            noticeIsError = true
        }
    }

    private func saveDraft() {
        let cleanedModels = dedupedPreservingOrder(draftModels)
        let cleanedHidden = dedupedPreservingOrder(draftHiddenModels).filter { cleanedModels.contains($0) }
        let provider = ProviderConfig(id: draftId, name: draftName, protocolName: draftProtocol, baseURL: draftBaseURL, models: cleanedModels, hiddenModels: cleanedHidden)
        if store.saveProvider(provider, apiKey: draftKey, makeActive: makeActiveOnSave) {
            draftModels = cleanedModels
            draftHiddenModels = cleanedHidden
            draftKey = ""
            notice = "已保存提供商；当前提供商：\(store.providerName)"
            noticeIsError = false
            probeNotice = nil
            isCreating = false
            makeActiveOnSave = false
        } else {
            notice = store.statusBanner ?? "保存失败，请检查名称、Base URL 与模型列表。"
            noticeIsError = true
        }
    }

    private func probeChannel() {
        let pendingKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = pendingKey.isEmpty ? store.apiKeyForProviderID(draftId) : pendingKey
        let provider = ProviderConfig(
            id: draftId, name: draftName.isEmpty ? "未命名提供商" : draftName,
            protocolName: draftProtocol, baseURL: draftBaseURL, models: draftModels, hiddenModels: draftHiddenModels
        )
        isProbing = true
        probeNotice = nil
        probeIsError = false
        Task { @MainActor in
            do {
                let list = try await ChatEngine.fetchModels(provider: provider, apiKey: key)
                draftModels = dedupedPreservingOrder(list)
                draftHiddenModels = draftHiddenModels.filter { draftModels.contains($0) }
                probeNotice = "连接成功，获取到 \(draftModels.count) 个模型并已填入列表（显示 \(visibleDraftModels.count) 个）。"
                probeIsError = false
            } catch {
                probeNotice = "连接失败：\(error.localizedDescription)"
                probeIsError = true
            }
            isProbing = false
        }
    }

    private func confirmDelete(_ p: ProviderConfig) {
        pendingDelete = nil
        if store.deleteProvider(p.id) {
            notice = "已删除提供商：\(p.name)"
            noticeIsError = false
            if draftId == p.id, let next = orderedProviders.first { beginEdit(next, resetNotice: false) }
        } else {
            notice = store.statusBanner ?? "删除提供商失败。"
            noticeIsError = true
        }
    }
}

// MARK: - 外观与阅读

struct AppearanceSettingsPane: View {
    @EnvironmentObject var store: Store

    var body: some View {
        SettingsPageScaffold("外观与阅读", subtitle: "界面主题、正文字号与排版预览。所有设置即时生效。") {
            SettingsCard("界面主题", subtitle: "浅色模式使用更深的琥珀主色，深色模式使用暖光高亮。", icon: "circle.lefthalf.filled") {
                Picker("外观模式", selection: $store.appearanceChoice) {
                    Text("跟随系统").tag("跟随系统")
                    Text("浅色").tag("浅色")
                    Text("深色").tag("深色")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 320, alignment: .leading)
                .onChange(of: store.appearanceChoice) { _, _ in store.applyAppearance() }
            }

            SettingsCard("正文排版", subtitle: "调整对话区字号与字体；修改会立即应用到阅读视图。", icon: "textformat.size") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Text("正文字号")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 76, alignment: .leading)
                        Slider(value: $store.fontSize, in: 12...22, step: 1)
                        Text("\(Int(store.fontSize)) pt")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                    Toggle("使用宋体衬线排版小说正文", isOn: $store.useSerifFont)
                        .font(.callout)
                }
            }

            SettingsCard("对白辨识", subtitle: "为正文里引号内说的话添加强调色，方便在长段落中快速区分叙述与台词；立即生效并随设置保存。", icon: "quote.bubble.fill") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("启用台词着色（支持「」『』“”与英文双引号）", isOn: $store.dialogueHighlight)
                        .font(.callout)
                        .onChange(of: store.dialogueHighlight) { _, _ in _ = store.persistMetaSettings() }
                    HStack(spacing: 8) {
                        ForEach(DialogueHighlightPalette.all) { palette in
                            let selected = store.dialogueHighlightStyle == palette.id
                            Button {
                                store.dialogueHighlightStyle = palette.id
                                _ = store.persistMetaSettings()
                            } label: {
                                HStack(spacing: 5) {
                                    Circle().fill(palette.color).frame(width: 10, height: 10)
                                    Text(palette.name)
                                        .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? palette.color.opacity(0.16) : Color.primary.opacity(0.05)))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(selected ? palette.color.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: selected ? 1.3 : 1))
                            }
                            .buttonStyle(.plain)
                            .help("台词强调色：\(palette.name)")
                        }
                        Spacer(minLength: 0)
                    }
                    .disabled(!store.dialogueHighlight)
                    .opacity(store.dialogueHighlight ? 1 : 0.45)
                    Text("着色仅影响阅读视图中的显示，不会修改消息原文；关闭后恢复为正文默认文字颜色。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            SettingsCard("排版实时预览", subtitle: "以当前角色名、字号与字体渲染一段示例正文。", icon: "eye.fill") {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Image(systemName: "quote.opening")
                            .font(.system(size: 10))
                            .foregroundStyle(Brand.accent)
                        Text(store.currentCharacter?.name ?? "角色")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Brand.accent)
                    }
                    let previewColor = DialogueHighlightPalette.color(for: store.dialogueHighlightStyle)
                    (Text("来到异国的第一个月，风从街角吹过来，带着陌生的语言与气息。她轻声说：")
                        + Text("「今晚的风，像从故乡吹来的。」").foregroundColor(store.dialogueHighlight ? previewColor : Color.primary)
                        + Text("你抬起头，看见故事才刚刚翻开第一页。"))
                        .font(.system(size: store.fontSize, design: store.useSerifFont ? .serif : .default))
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.primary.opacity(0.06), lineWidth: 1))
            }
        }
    }
}

// MARK: - 数据与备份

@MainActor
private func exportBackupFromPanel(_ store: Store) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "atelier-backup-\(Int(Date().timeIntervalSince1970)).json"
    panel.allowedContentTypes = [.json]
    panel.canCreateDirectories = true
    if panel.runModal() == .OK, let url = panel.url {
        if store.exportBackup(to: url) { store.statusBanner = "已导出备份包：\(url.lastPathComponent)" }
    }
}

@MainActor
private func importBackupFromPanel(_ store: Store) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url {
        _ = store.importBackup(from: url)
    }
}

struct DataSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var notice: String? = nil
    @StateObject private var updater = UpdateChecker.shared
    @State private var updateRepo: String = UpdateChecker.shared.repository
    @State private var licenseDocument: LicenseSheetDocument? = nil

    var body: some View {
        let visibleCount = store.providers.reduce(0) { $0 + $1.visibleModels.count }
        let hiddenCount = store.providers.reduce(0) { $0 + $1.hiddenModels.count }
        let loreCount = store.characters.reduce(0) { $0 + $1.loreEntries.count }
            + store.presets.reduce(0) { $0 + $1.worldEntries.count }
            + store.worldBooks.reduce(0) { $0 + $1.entries.count }
        SettingsPageScaffold("数据与备份", subtitle: "本地优先：数据保存在本机数据目录，提供分片重载、备份恢复与一键打开。") {
            if let notice { SettingsNotice(text: notice) }

            SettingsCard("版本更新", subtitle: "默认指向官方公开仓库 \(UpdateChecker.defaultRepository)，通过 GitHub Releases 检查最新版本，并前往发布页手动下载（不自动安装）。当前版本 v\(updater.currentVersion)。", icon: "arrow.triangle.2.circlepath") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("GitHub 仓库 owner/repo", text: $updateRepo)
                            .textFieldStyle(.roundedBorder).font(.caption).frame(maxWidth: 260)
                        Button("检查更新") {
                            updater.repository = updateRepo
                            updater.check()
                        }
                        .lmButton(.primary, size: .small)
                        .disabled(updater.checking)
                        if let url = updater.latestURL {
                            Button("打开发布页") { NSWorkspace.shared.open(url) }
                                .lmButton(.secondary, size: .small)
                        }
                    }
                    if !updater.statusText.isEmpty {
                        Text(updater.statusText).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            HStack(alignment: .top, spacing: 14) {
                SettingsCard("本地数据", subtitle: "分片 JSON + media 原图；写入采用原子替换并保留未知字段。", icon: "folder.fill") {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("数据目录")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(store.dataDirectory.path)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.primary.opacity(0.85))
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
                        }
                        HStack(spacing: 8) {
                            Button { store.openDataFolderInFinder() } label: {
                                Label("在访达中打开", systemImage: "folder")
                            }
                            .lmButton(.secondary, size: .small)
                            Button {
                                store.reloadFromDisk()
                                notice = store.loadError.map { "重新读取失败：\($0)" } ?? "已重新读取磁盘分片。"
                            } label: {
                                Label("重新读取磁盘分片", systemImage: "arrow.clockwise")
                            }
                            .lmButton(.secondary, size: .small)
                        }
                        Text("发送消息后会把当前会话写回 sessions/<角色>.json 的 current 分片；归档会话与人物卡分片保持只读。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                SettingsCard("备份与恢复", subtitle: "每次启动自动保留最近 5 份自动备份（数据目录 backups/）。", icon: "clock.arrow.circlepath") {
                    VStack(alignment: .leading, spacing: 10) {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            Button { if store.createLocalBackup(prefix: "manual") != nil { notice = "已创建本地备份。" } } label: {
                                Label("立即本地备份", systemImage: "plus.square.on.square")
                                    .frame(maxWidth: .infinity)
                            }
                            .lmButton(.secondary, size: .small)
                            Button { exportBackupFromPanel(store) } label: {
                                Label("导出备份包…", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .lmButton(.secondary, size: .small)
                            Button { importBackupFromPanel(store) } label: {
                                Label("导入备份包…", systemImage: "square.and.arrow.down")
                                    .frame(maxWidth: .infinity)
                            }
                            .lmButton(.secondary, size: .small)
                            Button { if store.restoreLatestAutoBackup() { notice = "已恢复最近自动备份。" } } label: {
                                Label("恢复最近自动备份", systemImage: "clock.arrow.circlepath")
                                    .frame(maxWidth: .infinity)
                            }
                            .lmButton(.secondary, size: .small)
                        }
                        Text("分片被外部修改时会拒绝写入并提示，避免覆盖磁盘上的新内容；旧版状态备份格式不再支持直接导入，请使用原生备份包。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            SettingsCard("当前加载概况", subtitle: "来自本机数据目录的实时统计。", icon: "chart.bar.fill") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    SettingsStatTile(label: "人物卡", value: "\(store.characters.count)", icon: "person.2.fill")
                    SettingsStatTile(label: "会话", value: "\(store.sessions.count)", icon: "bubble.left.and.bubble.right.fill")
                    SettingsStatTile(label: "预设", value: "\(store.presets.count)", icon: "text.alignleft")
                    SettingsStatTile(label: "提供商 / 模型", value: "\(store.providers.count) / \(store.models.count)", icon: "cpu")
                    SettingsStatTile(label: "可见模型", value: "\(visibleCount)" + (hiddenCount > 0 ? " · 隐藏 \(hiddenCount)" : ""), icon: "eye.fill")
                    SettingsStatTile(label: "快捷短语 / 指令", value: "\(store.quickPhrases.count) / \(store.runnableQuickCommands.count)", icon: "command")
                    SettingsStatTile(label: "世界书条目", value: "\(loreCount)", icon: "book.closed.fill")
                    SettingsStatTile(label: "本地 TTS 模型", value: "\(store.ttsLocalModels.count)", icon: "waveform")
                }
            }

            SettingsCard("数据安全与同步", icon: "lock.shield.fill") {
                VStack(alignment: .leading, spacing: 6) {
                    Label("API Key 保存在本机数据目录的 native-api-keys.json（权限 0600，仅当前用户可读），不读取 macOS 系统钥匙串，也不随备份包导出；所有数据只写入本机。", systemImage: "checkmark.shield")
                    Label("之前保存在 macOS 钥匙串里的 Key 本版不会读取，需要在「模型与 API」重新填写并保存一次。", systemImage: "key.fill")
                    Label("会话分片写入前会校验外部修改，避免覆盖其他程序或手工编辑的内容。", systemImage: "checkmark.shield")
                    Label("备份包含分片与 media 原图；恢复与导入前会自动再做一份安全备份。", systemImage: "checkmark.shield")
                    if let notice = store.secretStorageNotice, !notice.isEmpty {
                        SettingsNotice(text: notice, isError: notice.contains("未能"))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            }

            SettingsCard("开源许可与第三方声明", subtitle: "Atelier（发布名「灯下 Fablewick」）为开源项目，仅提供 macOS 原生版，永久免费。", icon: "doc.text.fill") {
                HStack(spacing: 8) {
                    Button {
                        openLicenseResource(title: "MIT / 项目许可证（LICENSE）", resource: "LICENSE", ext: nil)
                    } label: {
                        Label("查看项目许可证", systemImage: "doc.text")
                    }
                    .lmButton(.secondary, size: .small)
                    Button {
                        openLicenseResource(title: "第三方来源与许可声明（THIRD_PARTY_NOTICES）", resource: "THIRD_PARTY_NOTICES", ext: "md")
                    } label: {
                        Label("查看第三方声明", systemImage: "list.bullet.rectangle")
                    }
                    .lmButton(.secondary, size: .small)
                    Spacer()
                }
            }
        }
        .sheet(item: $licenseDocument) { doc in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(doc.title)
                        .font(.headline)
                    Spacer()
                    Button("关闭") { licenseDocument = nil }
                        .lmButton(.secondary, size: .small)
                }
                ScrollView {
                    Text(doc.text)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                }
                .frame(minWidth: 560, minHeight: 420)
            }
            .padding(20)
            .frame(width: 640, height: 520)
        }
    }

    /// P3-04：从应用包内读取随包分发的 LICENSE / THIRD_PARTY_NOTICES.md；缺失时给出明确说明。
    private func openLicenseResource(title: String, resource: String, ext: String?) {
        let fm = FileManager.default
        let filename = ext.map { "\(resource).\($0)" } ?? resource
        let candidates: [URL] = [
            Bundle.main.url(forResource: resource, withExtension: ext),
            Bundle.main.url(forResource: resource, withExtension: ext, subdirectory: "Resources"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/\(filename)")
        ].compactMap { $0 }
        if let found = candidates.first(where: { fm.fileExists(atPath: $0.path) }),
           let text = try? String(contentsOf: found, encoding: .utf8), !text.isEmpty {
            licenseDocument = LicenseSheetDocument(title: title, text: text)
        } else {
            licenseDocument = LicenseSheetDocument(
                title: title,
                text: "未在当前应用包资源中找到 \(filename)。\n\n请查看源码仓库根目录下的 \(filename)，或运行 scripts/build_app.sh 重新打包以将其随应用分发。"
            )
        }
    }
}

private struct LicenseSheetDocument: Identifiable {
    let id = UUID()
    let title: String
    let text: String
}
