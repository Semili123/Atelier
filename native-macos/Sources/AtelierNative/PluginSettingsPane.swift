import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 内置插件目录（侧边导演 + 3 个内置 JS 插件）

enum BuiltinToolsCatalog {
    struct Entry: Identifiable, Equatable {
        let id: String
        let title: String
        let icon: String
        let detail: String
    }

    static let nativeEntries: [Entry] = [
        Entry(id: "director", title: "侧边导演", icon: "movieclapper.fill", detail: "在正文之外与导演模型讨论剧情、人物与节奏；导演给出的建议可一键写入 Guide 队列。"),
        Entry(id: "phone", title: "小手机", icon: "iphone.gen3", detail: "把当前会话装进手机外框：气泡浏览最近消息、快捷表情与草稿发送。")
    ]

    static let jsDetailOverrides: [String: String] = [
        "dsh-dice": "四骰制检定、对抗交锋与宿命带",
        "narrative-damper": "套路表达与重复用词自检",
        "story-compass": "明线与暗线盲盒追踪"
    ]

    /// 右侧「工具 → 快捷面板」：侧边导演 + 已启用的内置 JS 插件面板。
    static func enabledPanels(plugins: [InstalledPlugin]) -> [Entry] {
        var items = nativeEntries
        for p in plugins where p.builtin && p.enabled && p.panel != nil {
            items.append(Entry(
                id: "plugin:\(p.id)",
                title: p.panel?.title ?? p.manifest.name,
                icon: p.panel?.icon ?? p.manifest.icon,
                detail: jsDetailOverrides[p.id] ?? p.manifest.detail
            ))
        }
        return items
    }

    /// 设置 → 插件页「内置插件」卡：侧边导演 + 全部内置 JS 插件（含已停用）。
    static func allBuiltin(plugins: [InstalledPlugin]) -> [Entry] {
        var items = nativeEntries
        for p in plugins where p.builtin {
            items.append(Entry(
                id: "plugin:\(p.id)",
                title: p.manifest.name,
                icon: p.manifest.icon,
                detail: jsDetailOverrides[p.id] ?? p.manifest.detail
            ))
        }
        return items
    }
}

// MARK: - 灯下插件管理（manifest v2 / Atelier SDK 沙盒）

struct PluginSettingsPane: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        SettingsPageScaffold("插件", subtitle: "管理灯下插件：内置插件随应用更新，第三方灯下插件使用 id / name / version / entry 清单与 Atelier SDK 沙盒。") {
            PluginManagementCards()
        }
        .onDisappear { _ = store.persistLibrary() }
    }
}

struct PluginManagementCards: View {
    @EnvironmentObject var store: Store

    @State private var repoURL = ""
    @State private var isInstalling = false
    @State private var isChecking = false

    private var thirdPartyPlugins: [InstalledPlugin] {
        store.plugins.filter { !$0.builtin }
    }

    private var builtinPlugins: [InstalledPlugin] {
        store.plugins.filter { $0.builtin }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            builtinCard
            installCard
            listCard
            auditCard
        }
        .onDisappear { _ = store.persistLibrary() }
    }

    // MARK: 内置插件

    private var builtinCard: some View {
        let count = BuiltinToolsCatalog.allBuiltin(plugins: store.plugins).count
        return SettingsCard("内置插件", subtitle: "随应用更新、不可删除，可在此启停或打开面板（共 \(count) 个）。", icon: "shippingbox.fill") {
            VStack(alignment: .leading, spacing: 8) {
                sideDirectorRow
                ForEach(builtinPlugins) { plugin in
                    pluginRow(plugin, builtin: true)
                }
            }
        }
    }

    private var sideDirectorRow: some View {
        let entry = BuiltinToolsCatalog.nativeEntries[0]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: entry.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.accent)
                    .frame(width: 16)
                Text(entry.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                SettingsTag(text: "内置", color: Brand.accent)
                SettingsTag(text: "原生", color: .secondary)
                Spacer(minLength: 4)
                Button("打开面板") { store.openToolPanel("director") }
                    .lmButton(.soft, size: .mini)
            }
            Text(entry.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
    }

    // MARK: 安装第三方灯下插件

    private var installCard: some View {
        SettingsCard("安装灯下插件（GitHub / ZIP）", subtitle: "有 Release 时下载最新 Release，否则依次尝试 main / master 分支。只接受灯下插件清单（id / name / version / entry）；SillyTavern 扩展格式会被识别并说明原因。", icon: "square.and.arrow.down.on.square.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("灯下插件的 GitHub 地址，例如 https://github.com/作者/仓库", text: $repoURL)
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
                    Text("共 \(thirdPartyPlugins.count) 个第三方灯下插件 · 启用 \(thirdPartyPlugins.filter { $0.enabled }.count) 个")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Text("灯下插件使用 id / name / version / entry 清单和 Atelier SDK 沙盒，可生成原生面板；SillyTavern 扩展兼容已下线，热门酒馆能力会以灯下原生功能或灯下插件的形式重写提供。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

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
        ["失败", "无效", "错误", "不可用", "不能覆盖", "请改到", "不是灯下插件", "未安装"].contains(where: { notice.contains($0) })
    }

    private var listCard: some View {
        SettingsCard("已安装的灯下插件", subtitle: "启停、重载或卸载第三方灯下插件；内置插件见上方卡片。", icon: "puzzlepiece.extension.fill") {
            VStack(alignment: .leading, spacing: 8) {
                if thirdPartyPlugins.isEmpty {
                    Text("还没有安装第三方灯下插件。安装 GitHub 仓库或上传 ZIP 后会出现在这里。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(thirdPartyPlugins) { plugin in
                        pluginRow(plugin, builtin: false)
                    }
                }
            }
        }
    }

    private func pluginRow(_ plugin: InstalledPlugin, builtin: Bool) -> some View {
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
                if builtin {
                    SettingsTag(text: "内置", color: Brand.accent)
                } else {
                    SettingsTag(text: plugin.enabled ? "已启用" : "已停用", color: plugin.enabled ? .green : .secondary)
                }
                if !m.author.isEmpty {
                    Text(m.author).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if !builtin, let newVersion = store.pluginUpdates[plugin.id] {
                    Button("更新到 \(newVersion)") {
                        Task { @MainActor in await store.pluginManager.update(plugin.id) }
                    }
                    .lmButton(.primary, size: .mini)
                }
                Button("重载") { store.pluginManager.reload(plugin.id) }
                    .lmButton(.soft, size: .mini)
                if !builtin {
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
            if !builtin {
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
        SettingsCard("权限审计", subtitle: "记录灯下插件对宿主敏感接口的调用：未授权请求（拒绝）与写入 / 网络请求（允许）。", icon: "checkmark.shield.fill") {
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
        panel.title = "选择灯下插件 ZIP 压缩包"
        panel.message = "选择包含灯下插件 manifest.json（id / name / version / entry）的 .zip 安装包"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if let zipType = UTType(filenameExtension: "zip") {
            panel.allowedContentTypes = [zipType]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { _ = await store.installPluginFromZipAsync(url) }
    }
}