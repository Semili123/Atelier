import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 原生插件管理（灯下 SDK / manifest v2；独立于 SillyTavern 扩展）

struct PluginSettingsPane: View {
    var body: some View {
        SettingsPageScaffold("原生插件", subtitle: "安装并管理使用灯下插件格式（manifest v2）的第三方原生插件。它们不是 SillyTavern 扩展。") {
            PluginManagementCards(onOpenSillyTavern: nil)
        }
        .onDisappear { _ = store.persistLibrary() }
    }

    @EnvironmentObject private var store: Store
}

struct PluginManagementCards: View {
    @EnvironmentObject var store: Store
    /// 嵌入「扩展与插件」页面时用于跳转到 SillyTavern 扩展分段；独立页面传 nil。
    var onOpenSillyTavern: (() -> Void)? = nil

    @State private var repoURL = ""
    @State private var isInstalling = false
    @State private var isChecking = false

    private var thirdPartyPlugins: [InstalledPlugin] {
        store.plugins.filter { !$0.builtin }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            installCard
            listCard
            auditCard
        }
        .onDisappear { _ = store.persistLibrary() }
    }

    private var installCard: some View {
        SettingsCard("安装原生插件（GitHub / ZIP）", subtitle: "有 Release 时下载最新 Release，否则依次尝试 main / master 分支。识别到 SillyTavern 扩展格式会直接给出原因并指引到正确入口。", icon: "square.and.arrow.down.on.square.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("原生插件的 GitHub 地址，例如 https://github.com/作者/仓库", text: $repoURL)
                        .textFieldStyle(.plain)
                        .settingsFieldBackground()
                        .onSubmit { startGitHubInstall() }
                    Button {
                        startGitHubInstall()
                    } label: {
                        if isInstalling {
                            ProgressView().controlSize(.mini).frame(width: 34)
                        } else {
                            Text("安装")
                        }
                    }
                    .lmButton(.primary, size: .small)
                    .disabled(isInstalling || repoURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("上传 ZIP") { uploadZip() }
                        .lmButton(.secondary, size: .small)
                        .disabled(isInstalling)
                }

                HStack(spacing: 8) {
                    Button {
                        checkUpdates()
                    } label: {
                        Label(isChecking ? "正在检查更新…" : "检查更新", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .lmButton(.secondary, size: .small)
                    .disabled(isChecking || thirdPartyPlugins.isEmpty)
                    Button {
                        store.pluginManager.reloadAll()
                    } label: {
                        Label("重新加载全部插件", systemImage: "arrow.clockwise")
                    }
                    .lmButton(.secondary, size: .small)
                    Spacer()
                    Text("共 \(thirdPartyPlugins.count) 个原生插件 · 启用 \(thirdPartyPlugins.filter { $0.enabled }.count) 个")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Text("与 SillyTavern 扩展不同：原生插件使用 id/name/version/entry 清单和 Atelier SDK 沙盒，可生成 SwiftUI 面板，但不能直接安装 SillyTavern 扩展包。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let onOpenSillyTavern {
                        Button("去 SillyTavern 扩展") { onOpenSillyTavern() }
                            .lmButton(.soft, size: .mini)
                    }
                }

                Text("安全提示：只安装你信任的作者发布的脚本。权限标签只展示实际生效的权限（本地存储、提示词注入、写入指引、网络白名单），所有网络请求和指引写入都会记录在下方审计日志。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let notice = store.pluginNotice, !notice.isEmpty {
                    SettingsNotice(text: notice, isError: isPluginErrorNotice(notice))
                }
            }
        }
    }

    private func isPluginErrorNotice(_ notice: String) -> Bool {
        ["失败", "无效", "错误", "不可用", "不能覆盖", "请改到", "不是原生插件", "未安装"].contains(where: { notice.contains($0) })
    }

    private var listCard: some View {
        SettingsCard("已安装的原生插件", subtitle: "启停、重载或卸载第三方原生插件。内置插件（命运之骰、叙事阻尼器、剧情罗盘、侧边导演）随应用更新，请在右侧「工具 → 内置插件」使用。", icon: "puzzlepiece.extension.fill") {
            VStack(alignment: .leading, spacing: 8) {
                if thirdPartyPlugins.isEmpty {
                    Text("还没有安装第三方原生插件。安装原生插件 GitHub 仓库或上传 ZIP 后会出现在这里。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(thirdPartyPlugins) { plugin in
                        pluginRow(plugin)
                    }
                }
            }
        }
    }

    private func pluginRow(_ plugin: InstalledPlugin) -> some View {
        let m = plugin.manifest
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Toggle("", isOn: Binding(
                    get: { plugin.enabled },
                    set: { v in store.pluginManager.setEnabled(plugin.id, v) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                Image(systemName: plugin.panel?.icon ?? m.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.accent)
                Text(m.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                SettingsTag(text: "v\(m.version)", color: .secondary)
                SettingsTag(text: plugin.enabled ? "已启用" : "已停用", color: plugin.enabled ? .green : .secondary)
                if !m.author.isEmpty {
                    Text(m.author).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let newVersion = store.pluginUpdates[plugin.id] {
                    Button("更新到 \(newVersion)") {
                        Task { @MainActor in await store.pluginManager.update(plugin.id) }
                    }
                    .lmButton(.primary, size: .mini)
                }
                Button("重载") { store.pluginManager.reload(plugin.id) }
                    .lmButton(.soft, size: .mini)
                Button("删除", role: .destructive) { store.pluginManager.uninstall(plugin.id) }
                    .lmButton(.danger, size: .mini)
            }
            if !m.detail.isEmpty {
                Text(m.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 5) {
                ForEach(m.permissions.summaryChips, id: \.self) { chip in
                    Text(chip)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
            }
            HStack(spacing: 6) {
                Text("id \(m.id) · 入口 \(m.entry)" + (m.homepage.isEmpty ? "" : " · \(m.homepage)"))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                if !plugin.sourceURL.isEmpty && plugin.sourceURL != "builtin" {
                    Text("· 来源 \(plugin.sourceURL)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            if let err = plugin.loadError, !err.isEmpty {
                SettingsNotice(text: err, isError: true)
            }
            if let panel = plugin.panel {
                HStack(spacing: 6) {
                    Text("面板：\(panel.title)（\(panel.controls.count) 个控件 / \(panel.actions.count) 个动作 / \(panel.fields.count) 个输出字段）")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("打开面板") { store.openToolPanel("plugin:\(plugin.id)") }
                        .lmButton(.soft, size: .mini)
                        .disabled(!plugin.enabled)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
        .opacity(plugin.enabled ? 1 : 0.65)
    }

    private var auditCard: some View {
        SettingsCard("权限审计", subtitle: "记录原生插件对宿主敏感接口的调用：未授权请求（拒绝）与写入 / 网络请求（允许）。", icon: "checkmark.shield.fill") {
            VStack(alignment: .leading, spacing: 6) {
                if store.pluginAudit.isEmpty {
                    Text("暂无审计记录。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.pluginAudit.prefix(40)) { entry in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: entry.allowed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(entry.allowed ? Color.green : Color.red)
                            Text(entry.line)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if store.pluginAudit.count > 40 {
                        Text("仅显示最近 40 条，共 \(store.pluginAudit.count) 条。")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private func startGitHubInstall() {
        let url = repoURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty, !isInstalling else { return }
        isInstalling = true
        Task { @MainActor in
            _ = await store.pluginManager.installFromGitHub(url)
            isInstalling = false
            if store.pluginNotice?.contains("已安装") == true { repoURL = "" }
        }
    }

    private func checkUpdates() {
        guard !isChecking else { return }
        isChecking = true
        Task { @MainActor in
            await store.pluginManager.checkForUpdates()
            isChecking = false
        }
    }

    private func uploadZip() {
        let panel = NSOpenPanel()
        panel.title = "选择原生插件 ZIP 压缩包"
        panel.message = "选择包含原生插件 manifest.json（id/name/version/entry）的 .zip 安装包"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if let zipType = UTType(filenameExtension: "zip") {
            panel.allowedContentTypes = [zipType]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = store.installPluginFromZip(url)
    }
}
