import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 扩展系统（兼容 SillyTavern 插件 + 本地 JSON 扩展）

struct ExtensionSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var newName = ""
    @State private var newPrompt = ""
    @State private var newScript = ""
    @State private var importMessage: String = ""
    @State private var qrLabel = ""
    @State private var qrMessage = ""
    @State private var qrImportMessage = ""

    var body: some View {
        SettingsPageScaffold("扩展系统", subtitle: "统一管理 SillyTavern 第三方扩展（manifest.json 目录 / zip 包）、酒馆快捷回复 / STScript 按钮栏与灯下本地 JSON 扩展：按事件注入提示词、改写回复、附带世界书或脚本。") {
            importCard
            quickReplyCard
            listCard
            localCard
        }
        .onDisappear { _ = store.persistLibrary() }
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

    // MARK: 酒馆扩展导入

    private var importCard: some View {
        SettingsCard("SillyTavern 插件兼容", subtitle: "导入酒馆扩展目录或 .zip 压缩包；自动读取 manifest.json（display_name / js / css / author / version / loading_order / requires / optional / dependencies / hooks），复制到本机 extensions 目录并按加载顺序运行。", icon: "puzzlepiece.extension.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Button {
                        importSTFolder()
                    } label: {
                        Label("导入酒馆扩展目录…", systemImage: "folder.badge.plus")
                    }
                    .lmButton(.primary, size: .small)
                    Button {
                        importSTZip()
                    } label: {
                        Label("导入扩展 .zip…", systemImage: "shippingbox")
                    }
                    .lmButton(.secondary, size: .small)
                    Button {
                        store.reloadExtensionsFromDisk()
                    } label: {
                        Label("重新读取扩展目录", systemImage: "arrow.clockwise")
                    }
                    .lmButton(.secondary, size: .small)
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("兼容范围：基于 JavaScriptCore 的事件 / 提示词 / 文本处理型扩展可直接运行（eventSource.on、SillyTavern.getContext()、setExtensionPrompt、extension_settings、substituteParams、localStorage、钩子 activate 等）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("限制：灯下是原生 App，没有浏览器 DOM / CSS 界面；依赖弹窗按钮、DOM 渲染、网络请求或 SillyTavern Extras 的插件会安全降级加载，界面元素不会显示，事件型逻辑仍会执行。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor).opacity(0.55)))

                if let notice = store.extensionRuntimeNotice, !notice.isEmpty {
                    SettingsNotice(text: notice, isError: notice.contains("失败") || notice.contains("错误") || notice.contains("无效"))
                }
                if !importMessage.isEmpty {
                    SettingsNotice(text: importMessage, isError: importMessage.contains("失败") || importMessage.contains("找不到") || importMessage.contains("无效"))
                }
            }
        }
    }

    // MARK: 扩展列表

    private var listCard: some View {
        SettingsCard("已安装扩展", subtitle: "启停、重载或删除扩展；酒馆扩展脚本失败时会在此显示错误原因，可修正后点「重载脚本」。", icon: "square.stack.3d.up.fill") {
            VStack(alignment: .leading, spacing: 8) {
                if store.extensions.isEmpty {
                    Text("还没有扩展。可导入 SillyTavern 扩展目录 / zip 包，或新建灯下本地扩展。")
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
                    if !ext.version.isEmpty { SettingsTag(text: "v\(ext.version)", color: .secondary) }
                    if !ext.author.isEmpty {
                        Text(ext.author)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    SettingsTag(text: "本地扩展", color: .secondary)
                }
                Spacer(minLength: 4)
                if ext.isSillyTavern {
                    Button("重载脚本") { store.reloadExtensionRuntime(ext.id) }
                        .lmButton(.soft, size: .mini)
                } else {
                    Button("重载") { store.reloadExtensionRuntime(ext.id) }
                        .lmButton(.soft, size: .mini)
                }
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
            if ext.isSillyTavern {
                HStack(spacing: 6) {
                    Text("入口 \(ext.entryJS.isEmpty ? "（无脚本）" : ext.entryJS)")
                    if !ext.entryCSS.isEmpty { Text("· CSS \(ext.entryCSS)") }
                    Text("· 顺序 \(ext.loadingOrder)")
                    if !ext.manifestHooks.isEmpty {
                        Text("· 钩子 " + ext.manifestHooks.sorted { $0.key < $1.key }.map { "\($0.key)→\($0.value)" }.joined(separator: "、"))
                    }
                }
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .padding(.leading, 2)
                if !ext.stRequires.isEmpty || !ext.stOptional.isEmpty || !ext.stDependencies.isEmpty {
                    let parts = [
                        ext.stRequires.isEmpty ? "" : "requires: " + ext.stRequires.joined(separator: ", "),
                        ext.stOptional.isEmpty ? "" : "optional: " + ext.stOptional.joined(separator: ", "),
                        ext.stDependencies.isEmpty ? "" : "dependencies: " + ext.stDependencies.joined(separator: ", ")
                    ].filter { !$0.isEmpty }
                    Text(parts.joined(separator: " · "))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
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

    // MARK: 本地扩展

    private var localCard: some View {
        SettingsCard("本地 JSON 扩展", subtitle: "灯下自有格式（version / id / name / prompt / script / worldInfo），可用 JavaScriptCore 在 beforePrompt / afterResponse 钩子中处理文本。", icon: "shippingbox.fill") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        importLocalJSON()
                    } label: {
                        Label("导入本地扩展 JSON…", systemImage: "square.and.arrow.down")
                    }
                    .lmButton(.secondary, size: .small)
                    Spacer()
                }
                DisclosureGroup("新建本地扩展") {
                    VStack(alignment: .leading, spacing: 7) {
                        TextField("扩展名称", text: $newName).textFieldStyle(.plain).settingsFieldBackground()
                        TextField("提示词（可选，发送前追加到系统提示）", text: $newPrompt).textFieldStyle(.plain).settingsFieldBackground()
                        TextField("beforePrompt / afterResponse 脚本（可选）", text: $newScript).textFieldStyle(.plain).settingsFieldBackground()
                        HStack {
                            Spacer()
                            Button("创建扩展") {
                                let n = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !n.isEmpty else { return }
                                store.addExtension(name: n, prompt: newPrompt, script: newScript)
                                newName = ""; newPrompt = ""; newScript = ""
                            }
                            .lmButton(.primary, size: .small)
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding(.top, 6)
                }
            }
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
        importMessage = ""
        if store.importSillyTavernExtension(from: url) {
            importMessage = "已从目录导入酒馆扩展：\(url.lastPathComponent)。"
        } else if let n = store.extensionRuntimeNotice {
            importMessage = n
        }
    }

    private func importSTZip() {
        let panel = NSOpenPanel()
        panel.title = "选择 SillyTavern 扩展压缩包"
        panel.message = "选择扩展的 .zip 压缩包（须包含 manifest.json）"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if let zipType = UTType(filenameExtension: "zip") {
            panel.allowedContentTypes = [zipType]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importMessage = ""
        if store.importSillyTavernExtension(from: url) {
            importMessage = "已从压缩包导入酒馆扩展：\(url.lastPathComponent)。"
        } else if let n = store.extensionRuntimeNotice {
            importMessage = n
        }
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
