import SwiftUI

struct NativeSettingsRootView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ModelSettingsPane()
            .frame(minWidth: 800, idealWidth: 900, minHeight: 580, idealHeight: 680)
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
        HStack(spacing: 0) {
            channelSidebar
            Divider()
            editorPane
        }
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

    // MARK: - 左侧通道列表

    private var channelSidebar: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("API 通道")
                    .font(.headline)
                Spacer()
                Text("\(store.providers.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 4) {
                    if isCreating {
                        newChannelRow
                    }
                    ForEach(orderedProviders) { p in
                        channelRow(p)
                    }
                    if store.providers.isEmpty && !isCreating {
                        Text("还没有 API 通道")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 18)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }

            Divider()
            Button {
                beginNew()
            } label: {
                Label("新增通道", systemImage: "plus")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 236)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private var newChannelRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("新通道")
                    .font(.callout.weight(.medium))
                Text("尚未保存")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.accentColor.opacity(0.16))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
        )
    }

    private func channelRow(_ p: ProviderConfig) -> some View {
        let selected = !isCreating && draftId == p.id
        let isCurrent = p.id == store.activeProviderId
        let status = keyStatus(for: p)
        return Button {
            beginEdit(p)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary.opacity(0.45))
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(p.name)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        if isCurrent {
                            Text("当前")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.accentColor.opacity(0.13)))
                        }
                    }
                    Text("\(protocolLabel(p.protocolName)) · \(p.baseURL)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 5) {
                        Text("\(p.models.count) 个模型")
                        Text("·")
                        Text(status.text)
                            .foregroundStyle(status.color)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(selected ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !isCurrent {
                Button("设为当前通道") { activate(p) }
            }
            Button("编辑") { beginEdit(p) }
            Divider()
            Button("删除通道…", role: .destructive) { pendingDelete = p }
                .disabled(store.providers.count <= 1)
        }
        .help("\(p.name) · \(protocolLabel(p.protocolName)) · \(p.models.count) 个模型")
    }

    // MARK: - 右侧编辑区

    private var editorPane: some View {
        VStack(spacing: 0) {
            editorHeader
            Divider()
            Form {
                Section("连接") {
                    LabeledContent("名称") {
                        TextField("", text: $draftName, prompt: Text("如 DeepSeek / OpenAI / 本地 Ollama"))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .frame(minWidth: 320)
                    }
                    LabeledContent("协议") {
                        Picker("协议", selection: $draftProtocol) {
                            Text("OpenAI 兼容").tag("openai")
                            Text("Anthropic").tag("anthropic")
                            Text("Ollama").tag("ollama")
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 320)
                    }
                    LabeledContent("Base URL") {
                        TextField("", text: $draftBaseURL, prompt: Text(baseURLPlaceholder))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .frame(minWidth: 320)
                    }
                    LabeledContent("API Key") {
                        SecureField("", text: $draftKey, prompt: Text(keyFieldPlaceholder))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .frame(minWidth: 320)
                    }
                    HStack(spacing: 6) {
                        Circle()
                            .fill(keyStatusColor)
                            .frame(width: 6, height: 6)
                        Text(draftKeyStatusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    Toggle("保存后设为当前通道，并让当前会话优先使用该通道模型", isOn: $makeActiveOnSave)
                    Text("API Key 只保存在本机数据目录的 native-api-keys.json（权限 0600），不写入系统钥匙串；通道配置写回 meta.json 并保留未知字段。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("模型") {
                    modelsEditor
                }
            }
            .formStyle(.grouped)
            .id(draftId)
            Divider()
            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var editorHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(headerTitle)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    if !isCreating && draftId == store.activeProviderId {
                        Text("当前通道")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    }
                }
                Text(isCreating ? "填写连接信息并保存后生效" : "\(protocolLabel(draftProtocol)) · \(draftModels.count) 个模型")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !isCreating {
                if draftId != store.activeProviderId {
                    Button("设为当前") {
                        if let p = store.providers.first(where: { $0.id == draftId }) {
                            activate(p)
                        }
                    }
                    .buttonStyle(.bordered)
                    .help("切换到该通道，并让当前会话优先使用该通道的模型")
                }
                Button(role: .destructive) {
                    pendingDelete = store.providers.first(where: { $0.id == draftId })
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(store.providers.count <= 1)
                .help(store.providers.count <= 1 ? "至少保留一个 API 通道" : "删除当前编辑的通道")
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 15)
        .padding(.bottom, 11)
    }

    private var modelsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("筛选模型…", text: $modelFilter)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
                    .frame(maxWidth: .infinity)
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
            HStack(spacing: 6) {
                Text("共 \(draftModels.count) 个模型")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !modelFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("· 筛选显示 \(filteredModels.count) 个")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if filteredModels.isEmpty {
                        Text(modelFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                             ? "暂无模型，可在下方添加，或点击底部「测试连接并获取模型」自动填充"
                             : "没有匹配的模型")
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
                                if model == store.currentModelForSession && store.selectedProvider?.id == draftId {
                                    Text("当前会话")
                                        .font(.caption2)
                                        .foregroundStyle(Color.accentColor)
                                }
                                Spacer(minLength: 8)
                                Button {
                                    draftModels.removeAll { $0 == model }
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("从列表移除 \(model)")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            Divider()
                        }
                    }
                }
            }
            .frame(height: 164)
            .defaultScrollAnchor(.top)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor), lineWidth: 1))

            HStack(spacing: 8) {
                TextField("输入模型名称，回车添加…", text: $newModelName)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
                    .frame(maxWidth: .infinity)
                    .onSubmit { addDraftModel() }
                Button("添加") { addDraftModel() }
                    .buttonStyle(.bordered)
                    .disabled(newModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var footerBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let probeNotice {
                statusRow(text: probeNotice, isError: probeIsError)
            }
            if let notice {
                statusRow(text: notice, isError: noticeIsError)
            }
            HStack(spacing: 10) {
                Button {
                    probeChannel()
                } label: {
                    HStack(spacing: 6) {
                        if isProbing { ProgressView().controlSize(.small) }
                        Text(isProbing ? "正在测试连接…" : "测试连接并获取模型")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isProbing || draftId.isEmpty || draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if isCreating {
                    Button("取消") { cancelNew() }
                        .buttonStyle(.bordered)
                }
                Spacer()
                Button(isCreating ? "添加通道" : "保存更改") {
                    saveDraft()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSaveDraft)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(.bar)
    }

    private func statusRow(text: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(isError ? Color.red : Color.green)
                .padding(.top, 1)
            Text(text)
                .font(.caption)
                .foregroundStyle(isError ? Color.red : Color.secondary)
                .lineLimit(2)
                .textSelection(.enabled)
            Spacer(minLength: 4)
            Button {
                notice = nil
                probeNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("清除提示")
        }
    }

    // MARK: - 状态派生

    private var orderedProviders: [ProviderConfig] {
        let active = store.providers.filter { $0.id == store.activeProviderId }
        return active + store.providers.filter { $0.id != store.activeProviderId }
    }

    private var filteredModels: [String] {
        let q = modelFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return draftModels }
        return draftModels.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    private var headerTitle: String {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        if isCreating { return trimmed.isEmpty ? "新增 API 通道" : trimmed }
        return trimmed.isEmpty ? "未命名通道" : trimmed
    }

    private var canSaveDraft: Bool {
        !draftId.isEmpty
            && !draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draftModels.isEmpty
    }

    private var baseURLPlaceholder: String {
        switch draftProtocol {
        case "anthropic": return "https://api.anthropic.com"
        case "ollama": return "http://localhost:11434"
        default: return "https://api.deepseek.com/v1"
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
        if !pending.isEmpty { return "保存时将写入新 Key" }
        if draftKeyConfigured { return "Key 已配置（本地文件）" }
        if draftProtocol == "ollama" || isLocalURL(draftBaseURL) { return "本地接口无需 API Key" }
        return "尚未配置 API Key"
    }

    private func keyStatus(for p: ProviderConfig) -> (text: String, color: Color) {
        if store.hasStoredAPIKey(for: p.id) {
            return ("Key 已配置", .green)
        }
        if p.protocolName.lowercased() == "ollama" || isLocalURL(p.baseURL) {
            return ("本地免 Key", .secondary)
        }
        return ("未填 Key", .orange)
    }

    private func isLocalURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return lower.contains("localhost") || lower.contains("127.0.0.1") || lower.contains("[::1]")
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

    // MARK: - 动作

    private func loadInitialIfNeeded() {
        guard !didLoadInitial else { return }
        didLoadInitial = true
        if let p = orderedProviders.first {
            beginEdit(p, resetNotice: false)
        } else {
            beginNew()
        }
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

    private func activate(_ p: ProviderConfig) {
        if store.setActiveProvider(p.id) {
            notice = "已切换为当前通道：\(p.name)"
            noticeIsError = false
        } else {
            notice = store.statusBanner ?? "切换通道失败。"
            noticeIsError = true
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
            notice = "已保存通道；当前通道：\(store.providerName)"
            noticeIsError = false
            probeNotice = nil
            isCreating = false
            makeActiveOnSave = false
        } else {
            notice = store.statusBanner ?? "保存失败，请检查通道名称、Base URL 与模型列表。"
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
            notice = store.statusBanner ?? "删除通道失败。"
            noticeIsError = true
        }
    }
}