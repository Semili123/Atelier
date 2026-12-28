import SwiftUI

struct NativeSettingsRootView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        TabView(selection: $store.settingsTab) {
            ModelSettingsPane()
                .tabItem { Label("模型与 API", systemImage: "cpu") }
                .tag("model")
            PromptSettingsPane()
                .tabItem { Label("提示词", systemImage: "text.alignleft") }
                .tag("prompts")
            LoreSettingsPane()
                .tabItem { Label("记忆与世界书", systemImage: "book.closed") }
                .tag("memory")
            AppearanceSettingsPane()
                .tabItem { Label("外观", systemImage: "paintbrush") }
                .tag("appearance")
            DataSettingsPane()
                .tabItem { Label("数据", systemImage: "externaldrive") }
                .tag("data")
        }
        .padding(12)
        .frame(minWidth: 700, idealWidth: 760, minHeight: 480, idealHeight: 540)
        .onAppear { normalizeTab() }
        .onChange(of: store.settingsTab) { _, _ in normalizeTab() }
    }

    private static let validTabs: Set<String> = ["model", "prompts", "memory", "appearance", "data"]

    private func normalizeTab() {
        if !Self.validTabs.contains(store.settingsTab) {
            store.settingsTab = "model"
        }
    }
}

struct ModelSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var keyDraft: String = ""
    @State private var keyNotice: String? = nil

    var body: some View {
        Form {
            Section("接口与当前模型（来自 meta.json）") {
                LabeledContent("当前接口来源") {
                    Text(store.providerName).foregroundStyle(.secondary)
                }
                LabeledContent("协议") {
                    Text(store.currentProvider?.protocolName ?? "—").foregroundStyle(.secondary)
                }
                LabeledContent("Base URL") {
                    Text(store.currentProvider?.baseURL ?? "—")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                LabeledContent("当前激活模型") {
                    Text(store.activeModel.isEmpty ? "未配置" : store.activeModel).foregroundStyle(.secondary)
                }
                LabeledContent("上下文预算") {
                    Text("\(store.contextLength) tokens（近似）").foregroundStyle(.secondary)
                }
            }
            Section("对话 API Key（原生样品专属）") {
                SecureField("粘贴 API Key（不写入仓库或 meta.json）", text: $keyDraft)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 10) {
                    Button("保存到样品钥匙串") {
                        if store.saveAPIKey(keyDraft) {
                            keyNotice = "已保存到本机钥匙串（service: com.atelier.native-sample）"
                            keyDraft = ""
                        } else {
                            keyNotice = "保存失败：请确认 Key 非空且钥匙串可访问"
                        }
                    }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let keyNotice {
                        Text(keyNotice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("发送时优先读取环境变量 ATELIER_API_KEY，其次读取样品专属钥匙串。正式版 Atelier 的 com.atelier.mac 钥匙串条目不会被读取、修改或删除。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("已配置模型") {
                ForEach(store.models, id: \.self) { m in
                    LabeledContent(m) {
                        if m == store.activeModel {
                            Text("当前激活")
                                .font(.caption)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                Text("每会话的模型、思考等级与流式/非流式在对话框左下角切换；切换模型只写回当前会话分片，不改动全局激活模型。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("对话框当前设置与采样（来自当前会话预设）") {
                LabeledContent("当前会话模型") {
                    Text(store.currentModelForSession).foregroundStyle(.secondary)
                }
                LabeledContent("思考等级") {
                    Text(store.thinkingLevel == .off ? "关闭" : "\(store.thinkingLevel.rawValue)（\(store.thinkingLevel.apiEffort ?? "-")）").foregroundStyle(.secondary)
                }
                LabeledContent("传输方式") {
                    Text(store.streamEnabled ? "流式 SSE" : "非流式完整响应").foregroundStyle(.secondary)
                }
                LabeledContent("温度") {
                    Text(String(format: "%.2f", store.currentPreset?.temperature ?? 0.85)).foregroundStyle(.secondary)
                }
                LabeledContent("top_p") {
                    Text(String(format: "%.2f", store.currentPreset?.topP ?? 0.95)).foregroundStyle(.secondary)
                }
                if let preset = store.currentPreset {
                    LabeledContent("预设") {
                        Text(preset.name).foregroundStyle(.secondary)
                    }
                }
                Text("开启思考时，OpenAI 兼容接口发送 reasoning_effort 且省略温度/top_p；Anthropic 发送 thinking.budget_tokens。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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
