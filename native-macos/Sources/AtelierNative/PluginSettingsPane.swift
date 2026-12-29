import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 设置页「酒馆插件」（插件安装器 / 生命周期 / 权限审计）

struct PluginSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var repoURL = ""
    @State private var isInstalling = false
    @State private var isChecking = false

    /// 酒馆插件页只管理第三方安装的插件；内置插件（命运之骰 / 叙事阻尼器 / 剧情罗盘 / 侧边导演）随应用内置，不在此列表。
    private var thirdPartyPlugins: [InstalledPlugin] {
        store.plugins.filter { !$0.builtin }
    }

    var body: some View {
        SettingsPageScaffold("酒馆插件", subtitle: "安装并管理运行在本机的第三方酒馆插件：粘贴 GitHub 仓库地址或上传 ZIP 包；插件在 JavaScriptCore 沙盒中运行，只能使用清单声明的权限（存储、提示词注入、写入、网络白名单）并留下审计记录。内置插件（侧边导演、命运之骰、叙事阻尼器、剧情罗盘）随应用内置，不在本页管理，请从右侧「工具 → 内置插件」打开。") {
            installCard
            listCard
            auditCard
        }
        .onDisappear { _ = store.persistLibrary() }
    }

    // MARK: 安装与更新

    private var installCard: some View {
        SettingsCard("插件获取", subtitle: "有 Release 时自动安装最新 Release，否则安装默认分支（main / master）；连不上 GitHub 时可在仓库页面下载 ZIP 后用「上传 ZIP」安装。", icon: "square.and.arrow.down.on.square.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("粘贴插件的 GitHub 地址，例如 https://github.com/作者/仓库", text: $repoURL)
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

                    Button {
                        uploadZip()
                    } label: {
                        Text("上传 ZIP")
                    }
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
                    .disabled(isChecking || store.plugins.filter { $0.sourceURL.hasPrefix("https://github.com/") }.isEmpty)
                    Button {
                        store.pluginManager.reloadAll()
                    } label: {
                        Label("重新加载全部插件", systemImage: "arrow.clockwise")
                    }
                    .lmButton(.secondary, size: .small)
                    Spacer()
                    Text("共 \(thirdPartyPlugins.count) 个酒馆插件 · 启用 \(thirdPartyPlugins.filter { $0.enabled }.count) 个")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Text("安全提示：插件脚本运行在你的电脑上，请只安装你信任的作者发布的插件。清单声明的权限会在下方插件条目里列出；未授权操作（如白名单外的网络请求）会被拒绝并记录在审计日志。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let notice = store.pluginNotice, !notice.isEmpty {
                    SettingsNotice(text: notice, isError: notice.contains("失败") || notice.contains("无效") || notice.contains("错误") || notice.contains("不可用") || notice.contains("不能覆盖"))
                }
            }
        }
    }

    // MARK: 已安装插件

    private var listCard: some View {
        SettingsCard("已安装的酒馆插件", subtitle: "启停、重载或卸载第三方酒馆插件。内置插件随应用更新，不属于酒馆插件。", icon: "puzzlepiece.extension.fill") {
            VStack(alignment: .leading, spacing: 8) {
                if thirdPartyPlugins.isEmpty {
                    Text("还没有安装第三方酒馆插件。安装 GitHub 仓库或上传 ZIP 后会出现在这里。")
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
                if plugin.builtin {
                    SettingsTag(text: "内置插件", color: .teal)
                }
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
                if !plugin.builtin {
                    Button("删除", role: .destructive) { store.pluginManager.uninstall(plugin.id) }
                        .lmButton(.danger, size: .mini)
                }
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
                    Button("打开面板") {
                        store.openToolPanel("plugin:\(plugin.id)")
                    }
                    .lmButton(.soft, size: .mini)
                    .disabled(!plugin.enabled)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
        .opacity(plugin.enabled ? 1 : 0.65)
    }

    // MARK: 权限审计

    private var auditCard: some View {
        SettingsCard("权限审计", subtitle: "记录插件对宿主敏感接口的调用：未授权请求（拒绝）与写入 / 网络请求（允许）。", icon: "checkmark.shield.fill") {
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

    // MARK: 动作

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
        panel.title = "选择插件 ZIP 压缩包"
        panel.message = "选择包含 manifest.json（v2 插件清单）的 .zip 安装包"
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