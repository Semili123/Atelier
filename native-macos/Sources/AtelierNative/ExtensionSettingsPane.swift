import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 扩展与插件（SillyTavern 扩展 / 灯下原生插件 / 快捷回复 三分段）

struct ExtensionSettingsPane: View {
    @EnvironmentObject var store: Store

    enum Section: String, CaseIterable, Identifiable {
        case sillyTavern = "SillyTavern 扩展"
        case native = "原生插件"
        case quickReply = "快捷回复 / STScript"
        var id: String { rawValue }
    }

    @State private var section: Section = .sillyTavern
    @State private var qrLabel = ""
    @State private var qrMessage = ""
    @State private var qrImportMessage = ""

    var body: some View {
        SettingsPageScaffold("扩展与插件", subtitle: "三类扩展来源与运行时不同，请按来源选择标签：SillyTavern 扩展走受限兼容沙盒；原生插件使用灯下插件格式与 SDK 沙盒；快捷回复兼容酒馆 STScript。") {
            Picker("", selection: sectionBinding) {
                ForEach(Section.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch section {
            case .sillyTavern:
                stImportCard
                listCard
                legacyJSONCard
            case .native:
                PluginManagementCards(onOpenSillyTavern: {
                    sectionBinding.wrappedValue = .sillyTavern
                })
            case .quickReply:
                quickReplyCard
            }
        }
        .onAppear { syncSectionFromStore() }
        .onChange(of: store.settingsTab) { _, _ in syncSectionFromStore() }
        .onDisappear { _ = store.persistLibrary() }
    }

    private var sectionBinding: Binding<Section> {
        Binding(
            get: { section },
            set: { newValue in
                section = newValue
                store.settingsTab = newValue == .native ? "plugins" : "extensions"
            }
        )
    }

    private func syncSectionFromStore() {
        if store.settingsTab == "plugins" {
            if section != .native { section = .native }
        } else if store.settingsTab == "extensions" || store.settingsTab == "extras" {
            // 外部跳转（如工具页 settings:extensions）或侧栏点击时落到 SillyTavern 扩展；
            // 已经在 extensions 下的快捷回复分段不被重置。
            if section == .native { section = .sillyTavern }
        }
    }

    // MARK: 快捷回复与 STScript

    private var quickReplyCard: some View {
        SettingsCard("快捷回复栏与 STScript", subtitle: "兼容 SillyTavern 快捷回复集合 JSON（version 2 / qrList）导入导出；按钮文本可直接发送，也可写 STScript：变量读写/增减、/if 条件块、/send、/sys、/continue、/impersonate、/regenerate、/abort 与 | 管道、{{pipe}} 宏。也可在输入框直接输入 /setvar 等命令执行。", icon: "bolt.bubble.fill") {
            VStack(alignment: .leading, spacing: 9) {
                Toggle("在输入框上方显示快捷回复按钮栏", isOn: Binding(
                    get: { store.quickReplyBarVisible },
                    set: { store.setQuickReplyBarVisible($0) }
                ))
                HStack(spacing: 8) {
                    Button {
                        importQuickReplies()
                    } label: {
                        Label("导入酒馆快捷回复 JSON…", systemImage: "square.and.arrow.down")
                    }
                    .lmButton(.secondary, size: .small)
                    Button {
                        exportQuickReplies()
                    } label: {
                        Label("导出快捷回复 JSON…", systemImage: "square.and.arrow.up")
                    }
                    .lmButton(.secondary, size: .small)
                    .disabled(store.quickReplies.isEmpty)
                    Spacer()
                }
                if store.quickReplies.isEmpty {
                    Text("还没有快捷回复。可在下方新增，或导入 SillyTavern 快捷回复集合 JSON。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(store.quickReplies) { item in
                            QuickReplyManageRow(item: item)
                        }
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("新增快捷回复").font(.caption.bold())
                    TextField("按钮名称（留空自动取内容开头）", text: $qrLabel)
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                    TextField("消息内容或 STScript，例如 /setvar mood 平静 | /send 我推开门…", text: $qrMessage, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .lineLimit(1...4)
                        .settingsFieldBackground()
                    HStack {
                        Spacer()
                        Button("添加快捷回复") {
                            if store.addQuickReply(label: qrLabel, message: qrMessage) {
                                qrLabel = ""; qrMessage = ""
                            }
                        }
                        .lmButton(.primary, size: .small)
                        .disabled(qrMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                if !qrImportMessage.isEmpty {
                    SettingsNotice(text: qrImportMessage, isError: qrImportMessage.contains("失败") || qrImportMessage.contains("无效"))
                }
            }
        }
    }

    private func importQuickReplies() {
        let panel = NSOpenPanel()
        panel.title = "导入 SillyTavern 快捷回复集合"
        panel.message = "选择快捷回复集合 JSON（包含 qrList 字段，或快捷回复条目数组）"
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        qrImportMessage = ""
        do {
            let data = try Data(contentsOf: url)
            if let count = store.importQuickReplies(from: data) {
                qrImportMessage = "已导入 \(count) 个快捷回复按钮。"
            } else {
                qrImportMessage = store.statusBanner ?? "导入失败。"
            }
        } catch {
            qrImportMessage = "读取文件失败：\(error.localizedDescription)"
        }
    }

    private func exportQuickReplies() {
        guard let data = store.exportQuickReplies() else {
            qrImportMessage = store.statusBanner ?? "导出失败。"
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出快捷回复集合"
        panel.nameFieldStringValue = "atelier-quick-replies.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            qrImportMessage = "已导出 \(store.quickReplies.count) 个快捷回复按钮到 \(url.lastPathComponent)。"
        } catch {
            qrImportMessage = "写入文件失败：\(error.localizedDescription)"
        }
    }

    // MARK: SillyTavern 扩展导入与说明

    private var stImportCard: some View {
        SettingsCard("SillyTavern 扩展（受限兼容）", subtitle: "导入包含 SillyTavern manifest.json（display_name / js）的本地目录或 .zip；也支持选择 .json 文件以诊断格式不兼容的原因。", icon: "puzzlepiece.extension.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Button {
                        importSTFolder()
                    } label: {
                        Label("导入酒馆扩展目录…", systemImage: "folder.badge.plus")
                    }
                    .lmButton(.primary, size: .small)
                    Button {
                        importSTZipOrDiagnoseJSON()
                    } label: {
                        Label("导入扩展 .zip / 检测 JSON…", systemImage: "shippingbox")
                    }
                    .lmButton(.secondary, size: .small)
                    Button {
                        store.reloadExtensionsFromDisk()
                    } label: {
                        Label("重新扫描扩展目录", systemImage: "arrow.clockwise")
                    }
                    .lmButton(.secondary, size: .small)
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("可以生效：eventSource 事件监听、setExtensionPrompt 提示词注入、回复文本改写、activate 钩子、substituteParams / getContext 基础读取（extension_settings 仅本次运行内存态，重启不保留）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("不能生效：浏览器 DOM/CSS 界面、设置面板与弹窗按钮（扩展里的 CSS 不会注入界面）、真实 window.fetch 网络拦截与流式转发、酒馆 Extras。酒馆助手（JS-Slash-Runner）扩展及其脚本 JSON、双马尾插件等前端型插件无法在本沙盒运行。")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text("仅支持本地目录 / ZIP 导入，不从这里下载 GitHub 链接；需要界面面板的脚本请考虑原生插件。")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("切到原生插件") { sectionBinding.wrappedValue = .native }
                            .lmButton(.soft, size: .mini)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.55)))

                if let notice = store.extensionRuntimeNotice, !notice.isEmpty {
                    SettingsNotice(text: notice, isError: isExtensionErrorNotice(notice))
                }
            }
        }
    }

    private func isExtensionErrorNotice(_ notice: String) -> Bool {
        ["失败", "错误", "无效", "不能作为", "无法", "不会生效", "可能依赖"].contains(where: { notice.contains($0) })
    }

    // MARK: 已安装扩展列表（SillyTavern + 保留的旧版 JSON 扩展）

    private var listCard: some View {
        SettingsCard("已安装的扩展", subtitle: "启停、重载或删除扩展；扩展脚本失败时会显示原因。旧版 JSON 扩展保留运行与删除支持。", icon: "square.stack.3d.up.fill") {
            VStack(alignment: .leading, spacing: 8) {
                if store.extensions.isEmpty {
                    Text("还没有扩展。可导入 SillyTavern 扩展目录 / zip 包，或在下方导入历史旧版 JSON 扩展。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ForEach(sortedExtensions) { ext in
                            extensionRow(ext)
                        }
                    }
                }
            }
        }
    }

    private var sortedExtensions: [ExtensionInfo] {
        store.extensions.sorted { a, b in
            if a.isSillyTavern != b.isSillyTavern { return a.isSillyTavern && !b.isSillyTavern }
            if a.loadingOrder != b.loadingOrder { return a.loadingOrder < b.loadingOrder }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private func extensionRow(_ ext: ExtensionInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Toggle("", isOn: Binding(
                    get: { ext.enabled },
                    set: { _ in store.toggleExtension(ext.id) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                Image(systemName: ext.isSillyTavern ? "puzzlepiece.extension.fill" : "shippingbox.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(ext.isSillyTavern ? Brand.accent : .secondary)
                Text(ext.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                if ext.isSillyTavern {
                    SettingsTag(text: "SillyTavern", color: .teal)
                    SettingsTag(text: "界面受限", color: .orange)
                    if !ext.version.isEmpty { SettingsTag(text: "v\(ext.version)", color: .secondary) }
                    if !ext.author.isEmpty {
                        Text(ext.author)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    SettingsTag(text: "旧版 JSON 扩展", color: .secondary)
                }
                Spacer(minLength: 4)
                Button("重载") { store.reloadExtensionRuntime(ext.id) }
                    .lmButton(.soft, size: .mini)
                Button("删除", role: .destructive) { store.deleteExtension(ext.id) }
                    .lmButton(.danger, size: .mini)
            }
            .help(ext.isSillyTavern ? "「界面受限」表示 CSS、面板和弹窗不会显示，只有事件与文本钩子生效" : "旧版 JSON 扩展：使用 prompt / script / worldInfo 字段")
            if !ext.description.isEmpty {
                Text(ext.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if ext.isSillyTavern {
                HStack(spacing: 6) {
                    Text("入口 \(ext.entryJS.isEmpty ? "（无脚本）" : ext.entryJS)")
                    Text("· 顺序 \(ext.loadingOrder)")
                    if !ext.manifestHooks.isEmpty {
                        Text("· 钩子 " + ext.manifestHooks.sorted { $0.key < $1.key }.map { "\($0.key)→\($0.value)" }.joined(separator: "、"))
                    }
                }
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .padding(.leading, 2)
            } else {
                let bits = [
                    ext.prompt.isEmpty ? "" : "提示词 \(ext.prompt.count) 字",
                    ext.script.isEmpty ? "" : "脚本 \(ext.script.count) 字",
                    ext.worldEntries.isEmpty ? "" : "世界书 \(ext.worldEntries.count) 条"
                ].filter { !$0.isEmpty }
                if !bits.isEmpty {
                    Text(bits.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            if let err = store.extensionErrors[ext.id], !err.isEmpty {
                SettingsNotice(text: err, isError: true)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
        .opacity(ext.enabled ? 1 : 0.65)
    }

    // MARK: 旧版 JSON 扩展（仅保留导入与运行，不再提供重复的新建表单）

    private var legacyJSONCard: some View {
        SettingsCard("旧版 JSON 扩展（仅保留兼容）", subtitle: "早期 version: 1 格式（id / name / prompt / script / worldInfo）。为避免与原生插件重复，已收起新建表单；已有数据不受影响。", icon: "shippingbox.fill") {
            DisclosureGroup("导入或了解旧版 JSON 格式") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("支持导入包含 version: 1、id、name 以及 prompt / script / worldInfo 至少一项的 JSON。酒馆助手导出的 type: script 脚本、SillyTavern manifest 都会被识别并给出对应错误提示。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button {
                            importLocalJSON()
                        } label: {
                            Label("导入旧版 JSON 扩展…", systemImage: "square.and.arrow.down")
                        }
                        .lmButton(.secondary, size: .small)
                        Spacer()
                    }
                }
                .padding(.top, 6)
            }
            .font(.caption)
        }
    }

    // MARK: 文件选择

    private func importSTFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择 SillyTavern 扩展目录"
        panel.message = "选择一个包含 manifest.json 的扩展文件夹（或包含它的上层目录）"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.extensionRuntimeNotice = nil
        _ = store.importSillyTavernExtension(from: url)
    }

    private func importSTZipOrDiagnoseJSON() {
        let panel = NSOpenPanel()
        panel.title = "选择 SillyTavern 扩展压缩包或 JSON 诊断"
        panel.message = "选择扩展的 .zip 压缩包（须包含 manifest.json）；也可以选中扩展 JSON 或酒馆助手脚本 JSON 查看能否导入的原因。"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.json]
        if let zipType = UTType(filenameExtension: "zip") { types.append(zipType) }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.extensionRuntimeNotice = nil
        _ = store.importSillyTavernExtension(from: url)
    }

    private func importLocalJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = store.importExtension(from: url)
    }
}
