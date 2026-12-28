import SwiftUI

struct NativeSettingsRootView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        TabView(selection: $store.settingsTab) {
            ModelSettingsPane()
                .tabItem { Label("模型与 API", systemImage: "cpu") }
                .tag("model")
            GenerationSettingsPane()
                .tabItem { Label("生成", systemImage: "slider.horizontal.3") }
                .tag("generation")
            PromptSettingsPane()
                .tabItem { Label("提示词", systemImage: "text.alignleft") }
                .tag("prompts")
            LoreSettingsPane()
                .tabItem { Label("记忆与世界书", systemImage: "book.closed") }
                .tag("memory")
            AppearanceSettingsPane()
                .tabItem { Label("外观", systemImage: "paintbrush") }
                .tag("appearance")
            MediaSettingsPane()
                .tabItem { Label("语音与配图", systemImage: "speaker.wave.2") }
                .tag("media")
            DataSettingsPane()
                .tabItem { Label("扩展与数据", systemImage: "externaldrive") }
                .tag("data")
            MappingSettingsPane()
                .tabItem { Label("功能整合对照", systemImage: "square.grid.2x2") }
                .tag("mapping")
        }
        .padding(12)
        .frame(minWidth: 700, idealWidth: 760, minHeight: 480, idealHeight: 540)
    }
}

struct ModelSettingsPane: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section("接口与当前模型") {
                LabeledContent("当前接口来源") {
                    Text(store.providerName).foregroundStyle(.secondary)
                }
                Picker("前台默认模型", selection: $store.selectedModel) {
                    ForEach(store.models, id: \.self) { m in
                        Text(m).tag(m)
                    }
                }
            }
            Section("已配置模型（只读来自 meta.json）") {
                ForEach(store.models, id: \.self) { m in
                    LabeledContent(m) {
                        if m == store.selectedModel {
                            Text("当前使用")
                                .font(.caption)
                                .foregroundStyle(Color.accentColor)
                        } else {
                            Button("设为当前") { store.selectedModel = m }
                                .buttonStyle(.link)
                                .font(.caption)
                        }
                    }
                }
            }
            Section("安全边界") {
                Text("API Key 仍保存在 macOS 钥匙串中，原生样品不读取、不上传、不写入钥匙串。样品内模型切换仅用于界面联动。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct GenerationSettingsPane: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section("采样与上下文") {
                HStack {
                    Slider(value: $store.temperatureDefault, in: 0...2, step: 0.05)
                    Text(String(format: "%.2f", store.temperatureDefault))
                        .monospacedDigit()
                        .frame(width: 40)
                }
                Picker("上下文长度 (tokens)", selection: $store.contextLength) {
                    ForEach([8192, 16384, 32768, 65536, 131072], id: \.self) { n in
                        Text("\(n)").tag(n)
                    }
                }
                Toggle("默认开启深度思考", isOn: $store.deepThinkingDefault)
            }
            Section("说明") {
                Text("此页对应原右栏「生成参数」。在原生设置窗口调整的是样品内存预览值，不会覆盖你正在使用的 Tauri 版本配置。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct PromptSettingsPane: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let current = store.presets.first(where: { $0.id == store.activePresetId }) ?? store.presets.first
        Form {
            Section("预设选择") {
                Picker("预设", selection: $store.activePresetId) {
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

struct MediaSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var ttsVoice = "默认音色"
    @State private var imageStyle = "角色立绘一致"
    var body: some View {
        Form {
            Section("语音合成（TTS API）") {
                Picker("默认音色", selection: $ttsVoice) {
                    ForEach(["默认音色", "温柔女声", "低沉男声", "清冷少女"], id: \.self) { Text($0).tag($0) }
                }
                Text("对应原右栏「画廊与配图」里的 TTS 接口参数。接口地址与密钥由正式引擎桥接统一读取钥匙串。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("AI 配图 API") {
                Picker("默认配图类型", selection: $imageStyle) {
                    ForEach(["角色立绘一致", "场景氛围插图", "剧情关键帧"], id: \.self) { Text($0).tag($0) }
                }
                HStack {
                    Spacer()
                    Button("打开中栏「画廊」页签") {
                        store.mainTab = .gallery
                        NSApp.sendAction(#selector(NSWindow.close), to: NSApp.keyWindow, from: nil)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct DataSettingsPane: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section("本地数据与备份") {
                LabeledContent("数据目录") {
                    Text("com.atelier.mac（分片模式）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Button("在访达中打开…") { store.openDataFolderInFinder() }
                    Button("重新读取磁盘分片") { store.reloadFromDisk() }
                }
                .buttonStyle(.bordered)
                Text("样品对本目录严格只读，不会执行 save_shard / delete_shard。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("快捷指令（原扩展脚本中的高频项）") {
                ForEach(store.quickCommands) { cmd in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cmd.name).font(.callout.weight(.medium))
                        if !cmd.prompt.isEmpty {
                            Text(cmd.prompt).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct MappingSettingsPane: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("原右栏 14 个页签 → 方案 B 功能整合去向")
                    .font(.headline)
                Text("右栏只保留「酒馆状态 / 本局设置」两个上下文页与按需出现的卡片详情；全局配置统一迁入此设置窗口。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            Table(FeatureConsolidation.relocations) {
                TableColumn("原右栏页签") { Text($0.legacyLabel).font(.callout.weight(.medium)) }
                    .width(min: 80, ideal: 95, max: 110)
                TableColumn("整合后位置") { Text($0.newHome).font(.callout).foregroundStyle(Color.accentColor) }
                    .width(min: 150, ideal: 190, max: 240)
                TableColumn("说明") { Text($0.detail).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 8)
        }
        .padding(8)
    }
}
