import SwiftUI

struct NativeSettingsRootView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ModelSettingsPane()
            .padding(12)
            .frame(minWidth: 740, idealWidth: 800, minHeight: 600, idealHeight: 660)
    }
}

struct ModelSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var draftId: String = ""
    @State private var draftName: String = ""
    @State private var draftProtocol: String = "openai"
    @State private var draftBaseURL: String = ""
    @State private var draftModels: [String] = []
    @State private var newModelName: String = ""
    @State private var modelFilter: String = ""
    @State private var draftKey: String = ""
    @State private var isCreating: Bool = false
    @State private var makeActiveOnSave: Bool = false
    @State private var notice: String? = nil
    @State private var noticeIsError: Bool = false
    @State private var probeNotice: String? = nil
    @State private var probeIsError: Bool = false
    @State private var isProbing: Bool = false
    @State private var pendingDelete: ProviderConfig? = nil
    @State private var didLoadInitial: Bool = false

    var body: some View {
        Form {
            Section("API 通道") {
                if store.providers.isEmpty {
                    Text("尚未配置任何 API 通道，请点击下方「新增通道」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(orderedProviders) { p in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(p.name).font(.callout.weight(.medium))
                                if p.id == store.activeProviderId {
                                    Text("当前通道")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                                if store.hasStoredAPIKey(for: p.id) {
                                    Text("Key 已配置")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                } else {
                                    Text("缺少 Key")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Text("\(protocolLabel(p.protocolName)) · \(p.baseURL)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(p.models.count) 个模型：\(p.models.prefix(3).joined(separator: "、"))\(p.models.count > 3 ? "…" : "")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        HStack(spacing: 8) {
                            Button("编辑") { beginEdit(p) }
                                .buttonStyle(.borderless)
                            Button("设为当前") { if store.setActiveProvider(p.id) { notice = "已切换为当前通道：\(p.name)"; noticeIsError = false } }
                                .buttonStyle(.borderless)
                                .disabled(p.id == store.activeProviderId)
                            Button("删除", role: .destructive) { pendingDelete = p }
                                .buttonStyle(.borderless)
                                .disabled(store.providers.count <= 1)
                        }
                    }
                    .padding(.vertical, 2)
                }
                Button {
                    beginNew()
                } label: {
                    Label("新增通道", systemImage: "plus")
                }
                .buttonStyle(.bordered)
            }

            Section(isCreating ? "新增 API 通道" : "编辑通道") {
                LabeledContent("通道名称") {
                    TextField("", text: $draftName, prompt: Text("如 DeepSeek / OpenAI / 本地 Ollama"))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .frame(minWidth: 340)
                }
                LabeledContent("协议") {
                    Picker("协议", selection: $draftProtocol) {
                        Text("OpenAI 兼容").tag("openai")
                        Text("Anthropic").tag("anthropic")
                        Text("Ollama").tag("ollama")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 360)
                }
                LabeledContent("Base URL") {
                    TextField("", text: $draftBaseURL, prompt: Text("如 https://api.deepseek.com/v1"))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .frame(minWidth: 340)
                }
                LabeledContent("API Key") {
                    SecureField("", text: $draftKey, prompt: Text(keyFieldPlaceholder))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .frame(minWidth: 340)
                }
                HStack(spacing: 8) {
                    Text("API Key 状态：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(draftKeyStatusText)
                        .font(.caption)
                        .foregroundStyle(draftKeyConfigured || !draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.green : Color.orange)
                }
                HStack(spacing: 10) {
                    Button("保存通道") { saveDraft() }
                        .buttonStyle(.borderedProminent)
                        .disabled(draftId.isEmpty || draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draftModels.isEmpty)
                    Button {
                        probeChannel()
                    } label: {
                        HStack(spacing: 6) {
                            if isProbing { ProgressView().controlSize(.small) }
                            Text(isProbing ? "正在测试连接…" : "测试连接并获取模型")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isProbing || draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draftId.isEmpty)
                    if !isCreating && !draftId.isEmpty {
                        Button("读取旧版 Key") {
                            if store.importLegacyAPIKey(providerId: draftId) {
                                notice = "已从旧版钥匙串导入到本地 Key 文件"
                                noticeIsError = false
                            } else {
                                notice = "未找到旧版钥匙串中的 Key，请手动粘贴"
                                noticeIsError = true
                            }
                        }
                        .buttonStyle(.bordered)
                        .help("仅在点击时访问一次系统钥匙串，把旧版已保存的 Key 复制到本地 native-api-keys.json；不会在启动时读取钥匙串。")
                    }
                    if isCreating {
                        Button("取消") { cancelNew() }
                            .buttonStyle(.bordered)
                    }
                }
                Toggle("保存后设为当前通道（并让当前会话优先使用该通道模型）", isOn: $makeActiveOnSave)
                if let probeNotice {
                    Text(probeNotice)
                        .font(.caption)
                        .foregroundStyle(probeIsError ? Color.red : Color.green)
                        .textSelection(.enabled)
                }
                if let notice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(noticeIsError ? Color.red : Color.secondary)
                        .textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("模型列表").font(.callout)
                        Spacer()
                        Text("\(draftModels.count) 个模型")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        TextField("筛选模型…", text: $modelFilter)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                        Button("A→Z 排序") {
                            draftModels = sortedUnique(draftModels)
                        }
                        .buttonStyle(.bordered)
                        .disabled(draftModels.count < 2)
                        Button("清空") {
                            draftModels = []
                            newModelName = ""
                        }
                        .buttonStyle(.bordered)
                        .disabled(draftModels.isEmpty)
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if filteredModels.isEmpty {
                                Text(modelFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "暂无模型，可在下方添加或点击「测试连接并获取模型」自动填充" : "没有匹配的模型")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                ForEach(filteredModels, id: \.self) { model in
                                    HStack(spacing: 8) {
                                        Text(model)
                                            .font(.system(.callout, design: .monospaced))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        if model == store.currentModelForSession && (store.selectedProvider?.id == draftId) {
                                            Text("当前会话使用")
                                                .font(.caption2)
                                                .foregroundStyle(Color.accentColor)
                                        }
                                        Spacer(minLength: 8)
                                        Button("移除") {
                                            draftModels.removeAll { $0 == model }
                                        }
                                        .buttonStyle(.borderless)
                                        .foregroundStyle(.red)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    Divider()
                                }
                            }
                        }
                    }
                    .frame(height: 136)
                    .defaultScrollAnchor(.top)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
                    if !modelFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("筛选显示 \(filteredModels.count) / \(draftModels.count) 个模型")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        TextField("添加模型名称…", text: $newModelName)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .onSubmit { addDraftModel() }
                        Button("添加") { addDraftModel() }
                            .buttonStyle(.bordered)
                            .disabled(newModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Text("保存会把通道写入 meta.json 的 providers（保留未知字段）；API Key 只写入数据目录的 native-api-keys.json（权限 0600），启动时不再读取系统钥匙串。对话框左下角模型菜单按通道分组展示，选择其他通道的模型会自动切换到该通道。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { loadInitialIfNeeded() }
        .confirmationDialog(
            "删除 API 通道？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { p in
            Button("删除「\(p.name)」", role: .destructive) { confirmDelete(p) }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { p in
            Text("将删除该通道配置及本机保存的 API Key，且不可撤销。")
        }
    }

    private var orderedProviders: [ProviderConfig] {
        let active = store.providers.filter { $0.id == store.activeProviderId }
        return active + store.providers.filter { $0.id != store.activeProviderId }
    }

    private var filteredModels: [String] {
        let q = modelFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return draftModels }
        return draftModels.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    private var draftKeyConfigured: Bool {
        !draftId.isEmpty && store.hasStoredAPIKey(for: draftId)
    }

    private var keyFieldPlaceholder: String {
        draftKeyConfigured ? "已配置 Key，留空则保持不变" : "粘贴 API Key"
    }

    private var draftKeyStatusText: String {
        let pending = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pending.isEmpty { return "保存时将写入新 Key" }
        if draftKeyConfigured { return "已配置" }
        return "未配置"
    }

    private func protocolLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "openai", "": return "OpenAI 兼容"
        case "anthropic": return "Anthropic"
        case "ollama": return "Ollama"
        default: return raw
        }
    }

    private func sortedUnique(_ list: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in list {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !seen.contains(trimmed) {
                seen.insert(trimmed)
                out.append(trimmed)
            }
        }
        return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func addDraftModel() {
        let trimmed = newModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !draftModels.contains(trimmed) {
            draftModels.append(trimmed)
        }
        newModelName = ""
    }

    private func loadInitialIfNeeded() {
        guard !didLoadInitial else { return }
        didLoadInitial = true
        let p = orderedProviders.first
        if let p { beginEdit(p, resetNotice: false) }
    }

    private func beginEdit(_ p: ProviderConfig, resetNotice: Bool = true) {
        draftId = p.id
        draftName = p.name
        draftProtocol = p.protocolName.lowercased().isEmpty ? "openai" : p.protocolName.lowercased()
        draftBaseURL = p.baseURL
        draftModels = p.models
        newModelName = ""
        modelFilter = ""
        draftKey = ""
        isCreating = false
        makeActiveOnSave = false
        if resetNotice { notice = nil; probeNotice = nil; probeIsError = false }
        noticeIsError = false
    }

    private func beginNew() {
        draftId = store.newProviderId()
        draftName = ""
        draftProtocol = "openai"
        draftBaseURL = ""
        draftModels = []
        newModelName = ""
        modelFilter = ""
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
        if let p = orderedProviders.first {
            beginEdit(p)
        }
    }

    private func saveDraft() {
        let cleanedModels = sortedUnique(draftModels)
        let provider = ProviderConfig(
            id: draftId,
            name: draftName,
            protocolName: draftProtocol,
            baseURL: draftBaseURL,
            models: cleanedModels
        )
        let ok = store.saveProvider(provider, apiKey: draftKey, makeActive: makeActiveOnSave)
        if ok {
            draftModels = cleanedModels
            draftKey = ""
            notice = "已保存通道到 meta.json；当前通道：\(store.providerName)"
            noticeIsError = false
            probeNotice = nil
            isCreating = false
            makeActiveOnSave = false
        } else {
            notice = "保存失败，请检查通道名称、Base URL 与模型列表。"
            noticeIsError = true
        }
    }

    private func probeChannel() {
        let pendingKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = pendingKey.isEmpty ? store.apiKeyForProviderID(draftId) : pendingKey
        let provider = ProviderConfig(
            id: draftId,
            name: draftName.isEmpty ? "未命名通道" : draftName,
            protocolName: draftProtocol,
            baseURL: draftBaseURL,
            models: draftModels
        )
        isProbing = true
        probeNotice = nil
        probeIsError = false
        Task { @MainActor in
            do {
                let list = try await ChatEngine.fetchModels(provider: provider, apiKey: key)
                draftModels = sortedUnique(list)
                probeNotice = "连接成功，获取到 \(draftModels.count) 个模型并已填入列表。"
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
            notice = "已删除通道：\(p.name)"
            noticeIsError = false
            if draftId == p.id {
                if let next = orderedProviders.first {
                    beginEdit(next, resetNotice: false)
                }
            }
        } else {
            notice = store.statusBanner
            noticeIsError = true
        }
    }
}

struct PromptSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var inspectPresetId: String = ""

    var body: some View {
        let current = store.presets.first(where: { $0.id == inspectPresetId })
            ?? store.presets.first(where: { $0.id == store.activePresetId })
            ?? store.presets.first
        Form {
            Section("查看预设") {
                Picker("预设", selection: Binding(
                    get: { current?.id ?? "" },
                    set: { inspectPresetId = $0 }
                )) {
                    ForEach(store.presets) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                if let current {
                    HStack {
                        Text("预设默认温度")
                        Spacer()
                        Text(String(format: "%.2f", current.temperature))
                            .foregroundStyle(.secondary)
                    }
                    if current.id == store.activePresetId {
                        LabeledContent("状态") {
                            Text("全局默认预设").foregroundStyle(.secondary)
                        }
                    }
                    if !current.worldEntries.isEmpty {
                        LabeledContent("预设世界书") {
                            Text("\(current.worldEntries.count) 条").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let current {
                Section("系统提示词") {
                    ScrollView {
                        Text(current.systemPrompt.isEmpty ? "该预设未填写自定义系统提示词。" : current.systemPrompt)
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(8)
                    }
                    .frame(minHeight: 170)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                }
                if !current.authorNote.isEmpty {
                    Section("作者注") {
                        Text(current.authorNote).textSelection(.enabled)
                    }
                }
            }
            Section("提示词组装说明") {
                Text("原生样品发送消息时会组装：预设系统提示词 + 角色卡描述/性格/场景 + 玩家人格 + 命中的预设/角色世界书词条 + 作者注 + 最近上下文；{{char}} / {{user}} 等基础宏会被展开。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct LoreSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var query: String = ""
    @State private var selectedCharId: String = ""

    var body: some View {
        let char = store.characters.first(where: { $0.id == selectedCharId }) ?? store.currentCharacter ?? store.characters.first
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack {
                        Picker("角色内嵌世界书", selection: Binding(
                            get: { char?.id ?? "" },
                            set: { selectedCharId = $0 }
                        )) {
                            ForEach(store.characters) { c in
                                Text("\(c.name)（\(c.loreEntries.count) 条）").tag(c.id)
                            }
                        }
                        Spacer(minLength: 12)
                        TextField("筛选标题或关键词…", text: $query)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: 108)

            List(filteredLore(for: char)) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(entry.title).font(.callout.weight(.medium))
                        Spacer()
                        if entry.constant {
                            Text("常驻").font(.caption2).foregroundStyle(.blue)
                        }
                        Text(entry.enabled ? "启用" : "停用")
                            .font(.caption2)
                            .foregroundStyle(entry.enabled ? .green : .secondary)
                    }
                    if !entry.keys.isEmpty {
                        Text("触发词：" + entry.keys.prefix(6).joined(separator: "、"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(entry.content)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.vertical, 3)
            }
            .listStyle(.inset)
            .padding(.horizontal, 12)
        }
    }

    private func filteredLore(for char: CharacterCard?) -> [LoreEntry] {
        let list = char?.loreEntries ?? []
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return list }
        return list.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.keys.joined(separator: " ").localizedCaseInsensitiveContains(q) || $0.content.localizedCaseInsensitiveContains(q) }
    }
}

struct AppearanceSettingsPane: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section("界面与阅读外观") {
                Picker("外观模式", selection: $store.appearanceChoice) {
                    Text("跟随系统").tag("跟随系统")
                    Text("浅色").tag("浅色")
                    Text("深色").tag("深色")
                }
                .pickerStyle(.segmented)
                .onChange(of: store.appearanceChoice) { _, _ in store.applyAppearance() }

                HStack {
                    Text("正文字号")
                    Slider(value: $store.fontSize, in: 12...22, step: 1)
                    Text("\(Int(store.fontSize)) pt").monospacedDigit().frame(width: 42)
                }
                Toggle("使用宋体衬线排版小说正文", isOn: $store.useSerifFont)
            }
            Section("排版实时预览") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.currentCharacter?.name ?? "角色")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("来到异国的第一个月，风从街角吹过来，带着陌生的语言与气息。你抬起头，看见故事才刚刚翻开第一页。")
                        .font(.system(size: store.fontSize, design: store.useSerifFont ? .serif : .default))
                        .lineSpacing(4)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .formStyle(.grouped)
    }
}

struct DataSettingsPane: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section("本地数据（会话分片）") {
                LabeledContent("数据目录") {
                    Text("~/Library/Application Support/com.atelier.mac")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("存储方式") {
                    Text("分片 JSON + media 原图").foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Button("在访达中打开…") { store.openDataFolderInFinder() }
                    Button("重新读取磁盘分片") { store.reloadFromDisk() }
                }
                .buttonStyle(.bordered)
                Text("发送消息后，原生样品会把当前会话写回 sessions/<角色>.json 的 current 分片（原子写入，保留未知字段）；归档会话与人物卡分片保持只读。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("当前加载概况") {
                LabeledContent("人物卡") { Text("\(store.characters.count) 张").foregroundStyle(.secondary) }
                LabeledContent("会话") { Text("\(store.sessions.count) 个").foregroundStyle(.secondary) }
                LabeledContent("预设") { Text("\(store.presets.count) 个").foregroundStyle(.secondary) }
                LabeledContent("已配置模型") { Text("\(store.models.count) 个").foregroundStyle(.secondary) }
                LabeledContent("快捷短语 / 指令") { Text("\(store.quickPhrases.count) / \(store.runnableQuickCommands.count)").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }
}
