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
    var body: some View {
        Form {
            Section("接口与当前模型（只读来自 meta.json）") {
                LabeledContent("当前接口来源") {
                    Text(store.providerName).foregroundStyle(.secondary)
                }
                LabeledContent("当前激活模型") {
                    Text(store.activeModel.isEmpty ? "未配置" : store.activeModel).foregroundStyle(.secondary)
                }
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
            }
            Section("安全边界") {
                Text("API Key 保存在 macOS 钥匙串中，原生样品不读取、不上传、不写入钥匙串；未接入对话引擎，因此不提供可编辑的模型切换。")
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
            Section("查看预设（只读）") {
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
                }
            }
            if let current {
                Section("系统提示词（只读预览）") {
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
            Section("说明") {
                Text("会话实际使用的预设来自会话存档，可在右栏「本局设置」查看；此处仅用于只读浏览预设内容。")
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
            Section("本地数据（只读浏览）") {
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
                Text("原生界面仅读取本目录，不会执行 save_shard / delete_shard，也不会修改或删除你的存档。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("当前加载概况") {
                LabeledContent("人物卡") { Text("\(store.characters.count) 张").foregroundStyle(.secondary) }
                LabeledContent("会话") { Text("\(store.sessions.count) 个").foregroundStyle(.secondary) }
                LabeledContent("预设") { Text("\(store.presets.count) 个").foregroundStyle(.secondary) }
                LabeledContent("已配置模型") { Text("\(store.models.count) 个").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }
}
