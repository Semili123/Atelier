import SwiftUI

struct PaletteItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let run: () -> Void
}

struct CommandPaletteView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var selection: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                TextField("输入命令、角色或面板名称…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .onSubmit { executeSelected() }
                Text("esc")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            }
            .padding(14)
            Divider()

            List(filteredItems, selection: $selection) { item in
                HStack(spacing: 10) {
                    Image(systemName: item.icon)
                        .frame(width: 20)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.body)
                        Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .tag(item.id)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { item.run(); dismiss() }
            }
            .listStyle(.inset)
            .frame(minHeight: 300)

            Divider()
            HStack {
                Text("回车执行 · 双击也可执行 · 原生面板")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .lmButton(.ghost, size: .mini)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 580, height: 440)
        .onAppear {
            selection = filteredItems.first?.id
        }
        .onChange(of: query) { _, _ in
            selection = filteredItems.first?.id
        }
        .onExitCommand { dismiss() }
        .background(KeyHandler(onUp: { moveSelection(-1) }, onDown: { moveSelection(1) }, onReturn: { executeSelected() }))
    }

    private var filteredItems: [PaletteItem] {
        var all: [PaletteItem] = [
            PaletteItem(id: "cmd-status", title: "切换到状态星盘", subtitle: "右栏 · 角色状态变量与阶段", icon: "rectangle.righthalf.inset.filled") {
                self.store.cardDetailId = nil; self.store.inspectorTab = .status; self.store.showInspector = true
            },
            PaletteItem(id: "cmd-session", title: "打开本局设置", subtitle: "右栏 · 会话信息与预设/模型", icon: "slider.horizontal.3") {
                self.store.cardDetailId = nil; self.store.inspectorTab = .session; self.store.showInspector = true
            },
            PaletteItem(id: "cmd-gallery", title: "打开画廊页", subtitle: "中栏 · AI 绘画与当前会话配图", icon: "photo.on.rectangle") {
                self.store.mainTab = .gallery
            },
            PaletteItem(id: "cmd-chat", title: "回到对话正文", subtitle: "中栏 · 阅读与输入", icon: "text.bubble") {
                self.store.mainTab = .chat
            },
            PaletteItem(id: "cmd-dice", title: "命运骰子检定", subtitle: "掷骰工具窗口", icon: "dice") {
                self.store.showDiceSheet = true
            },
            PaletteItem(id: "cmd-settings-model", title: "打开模型与 API 设置", subtitle: "设置窗口 · 通道与模型显示 (⌘,)", icon: "cpu") {
                self.store.settingsTab = "model"
                openNativeSettingsWindow()
            },
            PaletteItem(id: "cmd-settings-prompts", title: "查看提示词预设", subtitle: "设置窗口 · 系统提示词与作者注", icon: "text.alignleft") {
                self.store.settingsTab = "prompts"
                openNativeSettingsWindow()
            },
            PaletteItem(id: "cmd-settings-memory", title: "查看记忆与世界书", subtitle: "设置窗口 · 角色与预设世界书", icon: "book.closed") {
                self.store.settingsTab = "memory"
                openNativeSettingsWindow()
            },
            PaletteItem(id: "cmd-settings-appearance", title: "打开外观设置", subtitle: "设置窗口 · 主题、字号与宋体排版", icon: "paintbrush") {
                self.store.settingsTab = "appearance"
                openNativeSettingsWindow()
            },
            PaletteItem(id: "cmd-settings-data", title: "打开数据设置", subtitle: "设置窗口 · 本地分片与加载概况", icon: "externaldrive") {
                self.store.settingsTab = "data"
                openNativeSettingsWindow()
            },
            PaletteItem(id: "cmd-card-detail", title: "打开当前人物卡详情", subtitle: "右栏 · 人物卡资料、开场白与导出", icon: "person.crop.square") {
                if let card = self.store.currentCharacter { self.store.openCardDetail(card) }
            },
            PaletteItem(id: "cmd-export-card", title: "导出当前人物卡 JSON…", subtitle: "NSSavePanel · 导出角色卡副本", icon: "square.and.arrow.up") {
                if let card = self.store.currentCharacter { self.store.exportCardJSON(card) }
            },
            PaletteItem(id: "cmd-folder", title: "在访达中打开数据目录", subtitle: "查看 shards 与 media 文件夹", icon: "folder") {
                self.store.openDataFolderInFinder()
            },
            PaletteItem(id: "cmd-reload", title: "重新读取磁盘分片", subtitle: "加载最新存档数据", icon: "arrow.clockwise") {
                self.store.reloadFromDisk()
            }
        ]
        for c in store.characters {
            all.append(PaletteItem(id: "char-\(c.id)", title: "人物卡：\(c.name)", subtitle: c.worldBookTitle, icon: "person.crop.square") {
                self.store.openCardDetail(c)
            })
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q) }
    }

    private func moveSelection(_ delta: Int) {
        let list = filteredItems
        guard !list.isEmpty else { return }
        guard let idx = list.firstIndex(where: { $0.id == selection }) else {
            selection = list.first?.id
            return
        }
        let next = max(0, min(list.count - 1, idx + delta))
        selection = list[next].id
    }

    private func executeSelected() {
        let list = filteredItems
        guard let target = list.first(where: { $0.id == selection }) ?? list.first else { return }
        target.run()
        dismiss()
    }
}

// 用 AppKit NSEvent local monitor 处理方向键/回车（保留中文 IME 组词 Return 上屏）
struct KeyHandler: NSViewRepresentable {
    let onUp: () -> Void
    let onDown: () -> Void
    let onReturn: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.start()
        return NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator {
        var parent: KeyHandler
        var monitor: Any?

        init(_ parent: KeyHandler) { self.parent = parent }

        func start() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self = self else { return event }
                // 输入法候选窗口正在组合（keyWindow.firstResponder 有 marked text）时放行 Return 给 IME
                if let fr = event.window?.firstResponder as? NSTextView, fr.hasMarkedText() {
                    return event
                }
                if event.keyCode == 125 { self.parent.onDown(); return nil }
                if event.keyCode == 126 { self.parent.onUp(); return nil }
                if event.keyCode == 36 {
                    self.parent.onReturn()
                    return nil
                }
                if event.keyCode == 53 { return event }
                return event
            }
        }

        func stop() {
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        }

        deinit { stop() }
    }
}

struct DiceSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sides: Int = 20
    @State private var advantage: Bool = false
    @State private var rolls: [Int] = [12]
    @State private var result: Int = 12

    var body: some View {
        VStack(spacing: 16) {
            Text("命运骰子检定")
                .font(.title3.bold())
            Picker("骰子面数", selection: $sides) {
                ForEach([4, 6, 8, 10, 12, 20, 100], id: \.self) { Text("d\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: sides) { _, _ in roll() }

            Toggle("优势掷骰（取较大值）", isOn: $advantage)
                .onChange(of: advantage) { _, _ in roll() }

            Text("\(result)")
                .font(.system(size: 64, weight: .bold, design: .rounded))
                .monospacedDigit()
                .frame(minWidth: 140)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))

            Text(rolls.count > 1 ? "各骰：" + rolls.map(String.init).joined(separator: ", ") : "点击「掷骰」重新检定")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button("关闭") { dismiss() }
                    .lmButton(.secondary, size: .regular)
                Spacer()
                Button("掷骰", action: roll)
                    .lmButton(.primary, size: .regular)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 380)
    }

    private func roll() {
        if advantage {
            let a = Int.random(in: 1...sides)
            let b = Int.random(in: 1...sides)
            rolls = [a, b]
            result = max(a, b)
        } else {
            let r = Int.random(in: 1...sides)
            rolls = [r]
            result = r
        }
    }
}
