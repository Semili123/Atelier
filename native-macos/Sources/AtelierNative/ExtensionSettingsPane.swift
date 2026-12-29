import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 插件（灯下插件 / 快捷回复 / 历史扩展归档）

struct ExtensionSettingsPane: View {
    @EnvironmentObject var store: Store

    enum Section: String, CaseIterable, Identifiable {
        case plugins = "灯下插件"
        case stCompat = "酒馆扩展"
        case quickReply = "快捷回复 / STScript"
        var id: String { rawValue }
    }

    @State private var section: Section = .plugins
    @State private var qrLabel = ""
    @State private var qrMessage = ""
    @State private var qrImportMessage = ""

    var body: some View {
        SettingsPageScaffold("插件", subtitle: "灯下插件使用 id / name / version / entry 清单与 Atelier SDK 沙盒，可生成原生面板；内置插件随应用更新。快捷回复栏兼容酒馆 STScript。") {
            Picker("", selection: sectionBinding) {
                ForEach(Section.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch section {
            case .plugins:
                PluginManagementCards()
                legacyExtensionsCard
            case .stCompat:
                STCompatCards()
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
                store.settingsTab = newValue == .plugins ? "plugins" : (newValue == .stCompat ? "stcompat" : "extensions")
            }
        )
    }

    private func syncSectionFromStore() {
        if store.settingsTab == "plugins" {
            if section != .plugins { section = .plugins }
        } else if store.settingsTab == "stcompat" {
            if section != .stCompat { section = .stCompat }
        } else if store.settingsTab == "extensions" || store.settingsTab == "extras" {
            // 侧栏点击「插件」或深链进来时默认落在「灯下插件」主分段；
            // 已在本页快捷回复分段时不重置（快捷回复分段会把 settingsTab 记为 extensions）。
            if section != .quickReply { section = .plugins }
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

    // MARK: 历史扩展（兼容入口已下线，仅保留已安装数据的管理）

    @ViewBuilder
    private var legacyExtensionsCard: some View {
        if !store.extensions.isEmpty {
            SettingsCard("已安装的扩展（旧入口）", subtitle: "SillyTavern 扩展请切换到「酒馆扩展」分段导入与管理；这里保留旧版已安装扩展，可停用或删除。", icon: "archivebox.fill") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sortedExtensions) { ext in
                        legacyExtensionRow(ext)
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

    private func legacyExtensionRow(_ ext: ExtensionInfo) -> some View {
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
                SettingsTag(text: ext.isSillyTavern ? "SillyTavern" : "旧版 JSON 扩展", color: ext.isSillyTavern ? .teal : .secondary)
                Spacer(minLength: 4)
                Button("删除", role: .destructive) { store.deleteExtension(ext.id) }
                    .lmButton(.danger, size: .mini)
            }
            if !ext.description.isEmpty {
                Text(ext.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let err = store.extensionErrors[ext.id], !err.isEmpty {
                SettingsNotice(text: err, isError: true)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
        .opacity(ext.enabled ? 1 : 0.65)
    }
}