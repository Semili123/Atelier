import AppKit
import SwiftUI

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
        .defaultSize(width: 900, height: 680)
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
