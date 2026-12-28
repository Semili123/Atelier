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
        Settings {
            NativeSettingsRootView()
                .environmentObject(store)
        }
        .defaultSize(width: 820, height: 700)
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
                }
        }
    }
}
