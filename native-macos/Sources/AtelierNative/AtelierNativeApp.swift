import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
enum AtelierNativeEntry {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
            let code = MainActor.assumeIsolated { SelfTest.run() }
            exit(code)
        }
        AtelierNativeApp.main()
    }
}

struct AtelierNativeApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup("Atelier Native") {
            RootSplitView()
                .environmentObject(store)
                .frame(minWidth: 1060, minHeight: 680)
                .background(WindowConfigurator())
        }
        .windowToolbarStyle(.unifiedCompact(showsTitle: true))
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开人物卡库") {
                    store.sidebarMode = .cards
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("导出当前人物卡 JSON…") {
                    if let card = store.currentCharacter { store.exportCardJSON(card) }
                }
                .keyboardShortcut("e", modifiers: [.command, .option])
                .disabled(store.currentCharacter == nil)

                Button("预览外部人物卡 JSON…") {
                    previewExternalCard()
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandMenu("酒馆") {
                Button("酒馆状态（右栏）") {
                    store.cardDetailId = nil; store.inspectorTab = .status; store.showInspector = true
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("本局设置（右栏）") {
                    store.cardDetailId = nil; store.inspectorTab = .session; store.showInspector = true
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("画廊（中栏）") {
                    store.mainTab = .gallery
                }
                .keyboardShortcut("3", modifiers: .command)

                Divider()

                Button("命运骰子检定…") { store.showDiceSheet = true }
                    .keyboardShortcut("d", modifiers: .command)

                Button("命令面板与快速跳转…") { store.showCommandPalette = true }
                    .keyboardShortcut("k", modifiers: .command)

                Button("在正文中查找") { ReaderTextViewRegistry.openFindBar() }
                    .keyboardShortcut("f", modifiers: [.command, .option])

                Divider()

                Button("重新读取磁盘分片（只读）") { store.reloadFromDisk() }
                    .keyboardShortcut("r", modifiers: [.command, .option])

                Button("在访达中打开数据目录") { store.openDataFolderInFinder() }
            }

            CommandGroup(after: .sidebar) {
                Button(store.showInspector ? "隐藏右侧栏" : "显示右侧栏") {
                    withAnimation { store.showInspector.toggle() }
                }
                .keyboardShortcut("v", modifiers: [.command, .option])

                Button("专注阅读模式") {
                    store.focusMode.toggle()
                    store.showInspector = !store.focusMode
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])

                Divider()

                Button("浅色外观") { store.appearanceChoice = "浅色"; store.applyAppearance() }
                    .keyboardShortcut("0", modifiers: [.command, .shift])
                Button("深色外观") { store.appearanceChoice = "深色"; store.applyAppearance() }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                Button("跟随系统外观") { store.appearanceChoice = "跟随系统"; store.applyAppearance() }
            }
        }

        Settings {
            NativeSettingsRootView()
                .environmentObject(store)
        }
    }

    private func previewExternalCard() {
        let panel = NSOpenPanel()
        panel.title = "选择人物卡 JSON（只读预览，不写入 Atelier 数据目录）"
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
                window.title = "Atelier"
                window.subtitle = "原生样品 · AppKit/SwiftUI"
                window.minSize = NSSize(width: 1040, height: 660)
                window.isReleasedWhenClosed = false
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                window.title = "Atelier"
                window.subtitle = "原生样品 · AppKit/SwiftUI"
            }
        }
    }
}
