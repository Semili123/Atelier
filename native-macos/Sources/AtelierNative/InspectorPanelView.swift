import AppKit
import SwiftUI

struct InspectorPanelView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            if let detailId = store.cardDetailId,
               let card = store.characters.first(where: { $0.id == detailId }) {
                CardDetailPanel(card: card)
            } else {
                tabHeader
                Divider()
                if store.inspectorTab == .status {
                    StatusContextForm()
                } else {
                    SessionSettingsForm()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var tabHeader: some View {
        HStack(spacing: 16) {
            ForEach([InspectorTab.status, InspectorTab.session], id: \.self) { tab in
                Button {
                    store.inspectorTab = tab
                } label: {
                    VStack(spacing: 5) {
                        Text(tab.rawValue)
                            .font(.system(size: 12.5, weight: store.inspectorTab == tab ? .semibold : .regular))
                            .foregroundStyle(store.inspectorTab == tab ? .primary : .secondary)
                        Rectangle()
                            .fill(store.inspectorTab == tab ? Color.accentColor : Color.clear)
                            .frame(height: 2)
                    }
                    .frame(width: 64)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Button {
                store.showInspector = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("收起右侧栏 (⌘⌥V)")
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .frame(height: 38)
    }
}

struct CardDetailPanel: View {
    @EnvironmentObject var store: Store
    let card: CharacterCard
    @State private var expandedInfo: Bool = true
    @State private var expandedGreetings: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    store.cardDetailId = nil
                } label: {
                    Label("返回", systemImage: "chevron.left")
                        .labelStyle(.titleAndIcon)
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                Spacer()
                Text(card.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button {
                    store.cardDetailId = nil
                    store.showInspector = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        Group {
                            if let img = store.cachedImage(for: card.portraitURL ?? card.avatarURL, maxPixel: 360) {
                                Image(nsImage: img).resizable().scaledToFill()
                            } else {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.secondary.opacity(0.15))
                                    .overlay(Image(systemName: "person").font(.title))
                            }
                        }
                        .frame(width: 78, height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 5) {
                            Text(card.name)
                                .font(.title3.bold())
                            Text("内嵌世界书 · \(card.worldBookTitle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !card.tags.isEmpty {
                                FlowTags(tags: Array(card.tags.prefix(3)))
                            }
                            Button {
                                store.cardDetailId = nil
                                if let own = store.sessions.first(where: { $0.characterId == card.id && !$0.isArchived }) {
                                    store.selectSession(own)
                                }
                                store.mainTab = .chat
                            } label: {
                                Label("开始游玩", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))

                    HStack(spacing: 8) {
                        Button("导出 JSON…") { store.exportCardJSON(card) }
                        Button("查看世界书（\(card.loreEntries.count) 条）…") {
                            store.settingsTab = "memory"
                            openNativeSettingsWindow()
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    GroupBox {
                        DisclosureGroup(isExpanded: $expandedInfo) {
                            VStack(alignment: .leading, spacing: 8) {
                                if !card.description.isEmpty {
                                    Text("角色描述")
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                    Text(card.description)
                                        .font(.caption)
                                        .lineLimit(8)
                                        .textSelection(.enabled)
                                }
                                if !card.personality.isEmpty {
                                    Text("性格")
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                    Text(card.personality)
                                        .font(.caption)
                                        .lineLimit(5)
                                        .textSelection(.enabled)
                                }
                                if card.description.isEmpty && card.personality.isEmpty && card.scenario.isEmpty && card.creatorNotes.isEmpty {
                                    Text("该人物卡未填写描述字段")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if !card.creatorNotes.isEmpty {
                                    Text("创作者说明")
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                    Text(card.creatorNotes)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(5)
                                        .textSelection(.enabled)
                                }
                                if !card.scenario.isEmpty {
                                    Text("背景场景")
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                    Text(card.scenario)
                                        .font(.caption)
                                        .lineLimit(6)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            Label("基本信息", systemImage: "info.circle")
                                .font(.callout.weight(.medium))
                        }
                    }

                    GroupBox {
                        DisclosureGroup(isExpanded: $expandedGreetings) {
                            VStack(alignment: .leading, spacing: 10) {
                                if !store.canAddLocalPreview {
                                    Label("当前为「只读存档」权限：不可载入开场白预览", systemImage: "lock")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                ForEach(Array(card.allGreetings.prefix(10).enumerated()), id: \.offset) { idx, g in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(idx == 0 ? "默认开场白" : "备选开场白 #\(idx)")
                                                .font(.caption.weight(.semibold))
                                            Spacer()
                                            Button("预览") {
                                                if store.previewGreeting(g) {
                                                    store.cardDetailId = nil
                                                    store.mainTab = .chat
                                                }
                                            }
                                            .buttonStyle(.link)
                                            .font(.caption)
                                            .help(store.canAddLocalPreview ? "在正文载入该开场白（仅内存）" : "当前为只读存档权限，请在输入框左下角切换为本地预览")
                                        }
                                        Text(String(g.prefix(90)) + (g.count > 90 ? "…" : ""))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(3)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                            .padding(.top, 8)
                        } label: {
                            Label("开场白 \(card.allGreetings.count)", systemImage: "text.quote")
                                .font(.callout.weight(.medium))
                        }
                    }
                }
                .padding(12)
            }
        }
    }
}

struct FlowTags: View {
    let tags: [String]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(tags, id: \.self) { t in
                    Text(t)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
            }
        }
    }
}

struct StatusContextForm: View {
    @EnvironmentObject var store: Store
    @State private var lastRoll: String = "—"
    @State private var loreExpanded: Bool = false

    var body: some View {
        Form {
            if let card = store.currentCharacter {
                Section("当前档案") {
                    HStack(spacing: 10) {
                        Group {
                            if let img = store.cachedImage(for: card.avatarURL, maxPixel: 120) {
                                Image(nsImage: img).resizable().scaledToFill()
                            } else {
                                RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.2))
                            }
                        }
                        .frame(width: 42, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.name).font(.callout.weight(.semibold))
                            if let s = store.currentSession {
                                Text("\(s.timeLabel) 开局 · \(s.messages.count) 条消息")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("尚无会话").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    HStack(spacing: 16) {
                        Button("打开人物卡 ↗") { store.openCardDetail(card) }
                            .buttonStyle(.link)
                            .font(.callout)
                        Button("打开世界书 ↗") {
                            store.settingsTab = "memory"
                            openNativeSettingsWindow()
                        }
                        .buttonStyle(.link)
                        .font(.callout)
                    }
                    .padding(.top, 2)
                }
            }

            Section("剧情状态 · \(effectiveMvu.isEmpty ? "未初始化" : "示例预览")") {
                if effectiveMvu.isEmpty {
                    Text("当前会话磁盘数据尚无已结算变量。可载入一组示例变量，仅用于预览状态卡的分组样式（不写回存档）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("载入示例变量（仅内存）") {
                        if let key = store.selectedSessionKey {
                            store.localMvuOverrides[key] = [
                                "世界": ["时间": "第 1 天 · 傍晚", "当前地点": "故事起点", "天气": "微雨"],
                                "主角": ["状态": "准备行动", "体力": 86]
                            ]
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    ForEach(flatten(effectiveMvu), id: \.path) { item in
                        LabeledContent(item.label) {
                            Text(item.value)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button("清除示例变量") {
                            if let key = store.selectedSessionKey {
                                store.localMvuOverrides[key] = [:]
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        Spacer()
                        Label("内存预览", systemImage: "lock")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Section("剧情罗盘与骰子") {
                DisclosureGroup("世界书与词条 (\(store.currentCharacter?.loreEntries.count ?? 0))", isExpanded: $loreExpanded) {
                    ForEach(Array((store.currentCharacter?.loreEntries ?? []).prefix(8))) { entry in
                        LabeledContent {
                            Text(entry.enabled ? "启用" : "停用")
                                .font(.caption2)
                                .foregroundStyle(entry.enabled ? .green : .secondary)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(entry.title).font(.caption).lineLimit(1)
                                if !entry.keys.isEmpty {
                                    Text(entry.keys.prefix(3).joined(separator: ", "))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
                HStack {
                    Button("掷 d20") { lastRoll = "d20 → \(Int.random(in: 1...20))" }
                    Button("掷 d100") { lastRoll = "d100 → \(Int.random(in: 1...100))" }
                    Spacer()
                    Text(lastRoll)
                        .font(.callout.monospacedDigit().weight(.semibold))
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var effectiveMvu: [String: Any] {
        if let key = store.selectedSessionKey, let local = store.localMvuOverrides[key], !local.isEmpty {
            return local
        }
        return store.currentSession?.mvuStatData ?? [:]
    }

    private struct KVItem { let path: String; let label: String; let value: String }

    private func flatten(_ dict: [String: Any], prefix: String = "") -> [KVItem] {
        var result: [KVItem] = []
        for key in dict.keys.sorted() {
            let full = prefix.isEmpty ? key : "\(prefix) / \(key)"
            let val = dict[key]
            if let sub = val as? [String: Any] {
                result.append(contentsOf: flatten(sub, prefix: full))
            } else {
                let s: String = (val as? CustomStringConvertible)?.description ?? String(describing: val ?? "")
                result.append(KVItem(path: full, label: key, value: s))
            }
        }
        return result
    }
}

struct SessionSettingsForm: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section("预设与模型") {
                Picker("当前预设", selection: $store.selectedPresetId) {
                    ForEach(store.presets) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                if let preset = store.presets.first(where: { $0.id == store.selectedPresetId }) {
                    LabeledContent("默认温度") {
                        Text(String(format: "%.2f", preset.temperature))
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("系统提示词") {
                        Text("\(preset.systemPrompt.count) 字")
                            .foregroundStyle(.secondary)
                    }
                    if !preset.authorNote.isEmpty {
                        LabeledContent("作者注") {
                            Text(String(preset.authorNote.prefix(40)) + (preset.authorNote.count > 40 ? "…" : ""))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                Picker("前台模型", selection: $store.selectedModel) {
                    ForEach(store.models, id: \.self) { Text($0).tag($0) }
                }
                if !store.providerName.isEmpty {
                    LabeledContent("提供方") {
                        Text(store.providerName)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("本地预览权限") {
                Picker("权限", selection: Binding(
                    get: { store.previewPermission },
                    set: { store.setPreviewPermission($0) }
                )) {
                    ForEach(PreviewPermission.allCases) { perm in
                        Text(perm.rawValue).tag(perm)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(store.previewPermission.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Text("当前会话本地预览：\(store.localPreviewCountForCurrent) 条")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("清空") { store.clearLocalPreviewForCurrentSession() }
                        .controlSize(.small)
                        .disabled(store.localPreviewCountForCurrent == 0)
                }
            }

            Section("当前会话") {
                if let s = store.currentSession {
                    LabeledContent("角色") {
                        Text(store.currentCharacter?.name ?? "—").foregroundStyle(.secondary)
                    }
                    LabeledContent("会话") {
                        Text("\(s.displayTitle) · \(s.timeLabel)").foregroundStyle(.secondary)
                    }
                    LabeledContent("磁盘消息") {
                        Text("\(s.messages.count) 条").foregroundStyle(.secondary)
                    }
                    LabeledContent("存档记录模型") {
                        Text(s.modelId.isEmpty ? "未记录" : s.modelId).foregroundStyle(.secondary)
                    }
                } else {
                    Text("尚未选择会话")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
