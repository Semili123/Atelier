import AppKit
import SwiftUI
import UniformTypeIdentifiers

// 统一触发菜单栏中 SwiftUI 官方生成的「设置… ⌘,」菜单项，确保与按 ⌘, 完全等价
func openNativeSettingsWindow() {
    func findSettingsItem(in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.keyEquivalent == "," && item.keyEquivalentModifierMask.contains(.command) {
                return item
            }
            if let sub = item.submenu, let hit = findSettingsItem(in: sub) {
                return hit
            }
        }
        return nil
    }
    if let main = NSApp.mainMenu, let item = findSettingsItem(in: main), let action = item.action {
        NSApp.sendAction(action, to: item.target, from: item)
    }
}

@main
enum AtelierNativeEntry {
    static func main() {
        #if ATELIER_SELF_TEST
        if CommandLine.arguments.contains("--self-test") {
            let code = MainActor.assumeIsolated { SelfTest.run() }
            exit(code)
        }
        #endif
        AtelierNativeApp.main()
    }
}

struct AtelierNativeApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup("\(Brand.chineseName) \(Brand.englishName)") {
            RootSplitView()
                .environmentObject(store)
                .environmentObject(store.composerDraft)
                .frame(minWidth: 1060, minHeight: 680)
                .background(WindowConfigurator())
                .tint(Brand.accent)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    // P2-04：退出前落盘所有后台排队中的会话分片。
                    ShardIO.flushPendingWrites()
                }
        }
        .windowToolbarStyle(.unifiedCompact(showsTitle: true))
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("选择人物卡 · 新开游玩") {
                    if let card = store.currentCharacter ?? store.characters.first {
                        store.openCardDetail(card)
                    }
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("预览外部人物卡 JSON…") {
                    previewExternalCard()
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandMenu("酒馆") {
                Button("状态星盘（右栏）") {
                    store.cardDetailId = nil
                    store.inspectorTab = .status
                    store.showInspector = true
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("本局设置（右栏）") {
                    store.cardDetailId = nil
                    store.inspectorTab = .session
                    store.showInspector = true
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("画廊（中栏）") {
                    store.mainTab = .gallery
                }
                .keyboardShortcut("3", modifiers: .command)

                Divider()

                Button("命运骰子检定…") { store.showDiceSheet = true }
                    .keyboardShortcut("d", modifiers: .command)

                Button("增强输入提示词") { store.enhanceDraftPrompt() }
                    .disabled(store.isGenerating || store.isEnhancingPrompt)
                Button("生成候选发言") { store.generateCandidateReplies() }

                Button("命令面板与快速跳转…") { store.showCommandPalette = true }
                    .keyboardShortcut("k", modifiers: .command)

                Button("在正文中查找") { ReaderTextViewRegistry.openFindBar() }
                    .keyboardShortcut("f", modifiers: [.command, .option])

                Divider()

                Button("重新读取磁盘分片") { store.reloadFromDisk() }
                    .keyboardShortcut("r", modifiers: [.command, .option])

                Button("在访达中打开数据目录") { store.openDataFolderInFinder() }
            }

            CommandGroup(after: .sidebar) {
                Button(store.sidebarCollapsed ? "显示左侧栏" : "隐藏左侧栏") {
                    if store.focusMode { store.focusMode = false }
                    store.sidebarCollapsed.toggle()
                }
                .keyboardShortcut("b", modifiers: [.command, .option])

                Button(store.showInspector ? "隐藏右侧栏" : "显示右侧栏") {
                    store.showInspector.toggle()
                }
                .keyboardShortcut("v", modifiers: [.command, .option])

                Button("专注阅读模式") {
                    store.focusMode.toggle()
                }
                .keyboardShortcut("f", modifiers: [.command, .control])

                Divider()

                Button("浅色外观") { store.appearanceChoice = "浅色"; store.applyAppearance() }
                Button("深色外观") { store.appearanceChoice = "深色"; store.applyAppearance() }
                Button("跟随系统外观") { store.appearanceChoice = "跟随系统"; store.applyAppearance() }
            }
        }
        Settings {
            NativeSettingsRootView()
                .environmentObject(store)
                .environmentObject(store.composerDraft)
                .tint(Brand.accent)
        }
        .defaultSize(width: 1120, height: 760)
    }

    private func previewExternalCard() {
        let panel = NSOpenPanel()
        panel.title = "选择人物卡 JSON（只读预览，不写入\(Brand.chineseName)数据目录）"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw NSError(domain: "Preview", code: 1, userInfo: [NSLocalizedDescriptionKey: "不是 JSON 对象"])
            }
            let name = JSONField.string(dict["name"], default: url.deletingPathExtension().lastPathComponent)
            let desc = JSONField.string(dict["description"])
            let alt = JSONField.list(dict["alternateGreetings"]).count
            let alert = NSAlert()
            alert.messageText = "已读取角色卡：\(name)"
            alert.informativeText = "这是原生 NSOpenPanel 读取的文件，不会自动写入你的正式存档。\n角色描述长度：\(desc.count) 字 · 备选开场白：\(alt) 条。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法解析该 JSON"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                // 窗口标题交给 .navigationTitle / .navigationSubtitle 统一管理，不异步回写覆盖。
                window.minSize = NSSize(width: 1040, height: 660)
                window.isReleasedWhenClosed = false
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // 避免每次 SwiftUI 更新都 async 写 window.title 触发标题栏与根视图约束重入。
    }
}
