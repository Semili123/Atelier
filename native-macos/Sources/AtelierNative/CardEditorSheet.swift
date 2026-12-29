import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CardEditorSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CharacterCard = CardEditorSheet.blankCard(id: "")
    @State private var loadedId: String = "__none__"
    @State private var auditIssues: [CardAuditIssue] = []
    @State private var instruction: String = ""
    @State private var pendingOps: [CardPatchOp] = []
    @State private var aiMessage: String = ""
    @State private var isBusy: Bool = false
    @State private var tagsText: String = ""
    @State private var greetingEditIndex: Int? = nil
    @State private var greetingDraft: String = ""
    @State private var savedNotice: String = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(store.cardEditorId == nil ? "新建人物卡" : "编辑人物卡", systemImage: "person.text.rectangle")
                    .font(.headline)
                Spacer()
                Button("导入 PNG/JSON…") { importCard() }
                    .lmButton(.secondary, size: .small)
                Button("导出 JSON…") { exportJSON() }
                    .lmButton(.secondary, size: .small)
                    .disabled(draft.name.isEmpty)
                Button("导出 PNG…") { exportPNG() }
                    .lmButton(.secondary, size: .small)
                    .disabled(draft.name.isEmpty)
                Button("对话式改卡…") {
                    let persisted = store.characters.first(where: { $0.id == draft.id })
                    if persisted == nil || persisted != draft {
                        savedNotice = "请先点击「保存」当前草稿，再打开对话式改卡工作台。"
                    } else {
                        store.cardEditorId = draft.id
                        store.openCardWorkbench()
                    }
                }
                .lmButton(.secondary, size: .small)
                .disabled(draft.name.isEmpty)
                Button("保存") { save() }
                    .lmButton(.primary, size: .small)
                    .keyboardShortcut(.defaultAction)
                Button("关闭") { dismiss() }
                    .lmButton(.ghost, size: .small)
            }
            .padding(12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GroupBox("基础设定") {
                        VStack(alignment: .leading, spacing: 8) {
                            labeledField("名称") { TextField("角色名", text: $draft.name) }
                            labeledEditor("描述 description", text: $draft.description, minHeight: 110)
                            labeledEditor("性格 personality", text: $draft.personality, minHeight: 70)
                            labeledEditor("场景 scenario", text: $draft.scenario, minHeight: 70)
                            labeledField("标签（逗号分隔）") { TextField("标签", text: $tagsText) }
                        }.padding(6)
                    }
                    GroupBox("开场白（共 \(draft.allGreetings.count) 条）") {
                        VStack(alignment: .leading, spacing: 8) {
                            labeledEditor("默认开场白", text: $draft.firstMessage, minHeight: 100)
                            ForEach(Array(draft.alternateGreetings.enumerated()), id: \.offset) { idx, g in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("备选开场白 \(idx + 1)").font(.caption).foregroundStyle(.secondary)
                                        Spacer()
                                        Button("编辑") { greetingEditIndex = idx; greetingDraft = g }
                                        Button("删除", role: .destructive) {
                                            draft.alternateGreetings.remove(at: idx)
                                        }
                                    }
                                    if greetingEditIndex == idx {
                                        TextEditor(text: $greetingDraft).frame(minHeight: 90).font(.callout)
                                        HStack {
                                            Button("保存此开场白") {
                                                if draft.alternateGreetings.indices.contains(idx) { draft.alternateGreetings[idx] = greetingDraft }
                                                greetingEditIndex = nil
                                            }
                                            Button("取消") { greetingEditIndex = nil }
                                        }
                                    } else {
                                        Text(MessageTextSanitizer.displayText(g)).font(.callout).lineLimit(3).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(8)
                                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            }
                            HStack {
                                Button("添加备选开场白") {
                                    draft.alternateGreetings.append("")
                                    greetingEditIndex = draft.alternateGreetings.count - 1
                                    greetingDraft = ""
                                }
                                Text("开场白中的 <UpdateVariable> / <JSONPatch> 等控制标签在显示与提示词中会自动清理。")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }.padding(6)
                    }
                    GroupBox("高级提示词") {
                        VStack(alignment: .leading, spacing: 8) {
                            labeledEditor("角色卡系统提示词（覆盖预设）", text: $draft.systemPrompt, minHeight: 80)
                            labeledEditor("历史后指令 post-history instructions", text: $draft.postHistoryInstructions, minHeight: 60)
                            labeledEditor("示例对话", text: $draft.exampleDialogues, minHeight: 70)
                            labeledEditor("深度提示 depth prompt", text: $draft.depthPrompt, minHeight: 60)
                            HStack {
                                Stepper("注入深度：\(draft.depthPromptDepth)", value: $draft.depthPromptDepth, in: 0...50)
                                Picker("角色", selection: $draft.depthPromptRole) {
                                    Text("系统").tag(0); Text("用户").tag(1); Text("助手").tag(2)
                                }.frame(width: 180)
                            }
                        }.padding(6)
                    }
                    GroupBox("世界书（\(draft.loreEntries.count) 条）") {
                        if draft.loreEntries.isEmpty {
                            Text("该人物卡没有内嵌世界书条目。").font(.caption).foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(draft.loreEntries) { e in
                                    HStack {
                                        Toggle("", isOn: Binding(get: { e.enabled }, set: { v in if let i = draft.loreEntries.firstIndex(where: { $0.id == e.id }) { draft.loreEntries[i].enabled = v } })).labelsHidden()
                                        Text(e.title.isEmpty ? (e.keys.first ?? "未命名") : e.title).font(.callout)
                                        Spacer()
                                        Text("\(e.keys.count) 键 · 位置 \(e.position)\(e.constant ? " · 常驻" : "")").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    GroupBox("卡片体检") {
                        VStack(alignment: .leading, spacing: 6) {
                            Button("运行体检") { auditIssues = CardTools.audit(draft) }
                            if auditIssues.isEmpty {
                                Text("点击“运行体检”检查缺失字段、重复开场白、空条目等问题。").font(.caption).foregroundStyle(.secondary)
                            } else {
                                ForEach(auditIssues) { issue in
                                    HStack(alignment: .top) {
                                        Text(issue.severity).font(.caption.bold()).foregroundStyle(issue.severity == "严重" ? .red : (issue.severity == "警告" ? .orange : .secondary)).frame(width: 34, alignment: .leading)
                                        VStack(alignment: .leading) {
                                            Text(issue.field).font(.caption.bold())
                                            Text(issue.message).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }.padding(6)
                    }
                    GroupBox("AI 改卡（白名单字段 + 预览后应用）") {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("例如：把描述压缩到 300 字，并给性格补充“外冷内热”", text: $instruction)
                            HStack {
                                Button(isBusy ? "生成中…" : "生成修改预览") { requestPatch() }
                                    .lmButton(.secondary, size: .small)
                                    .disabled(isBusy || instruction.trimmingCharacters(in: .whitespaces).isEmpty || draft.name.isEmpty)
                                if !pendingOps.isEmpty {
                                    Button("应用全部 \(pendingOps.count) 项修改") {
                                        draft = CardTools.applyPatch(pendingOps, to: draft)
                                        tagsText = draft.tags.joined(separator: ", ")
                                        pendingOps = []
                                        aiMessage = "已应用到草稿，记得点“保存”。"
                                    }
                                    .lmButton(.primary, size: .small)
                                    Button("放弃") { pendingOps = []; aiMessage = "" }
                                        .lmButton(.ghost, size: .small)
                                }
                            }
                            if !aiMessage.isEmpty { Text(aiMessage).font(.caption).foregroundStyle(.secondary) }
                            ForEach(pendingOps) { op in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(op.op == "append" ? "追加" : "替换") · \(op.field)").font(.caption.bold())
                                    Text(op.value).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                                }
                                .padding(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }.padding(6)
                    }
                    if !savedNotice.isEmpty {
                        Text(savedNotice).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(14)
            }
        }
        .frame(width: 820, height: 720)
        .onAppear { loadDraft() }
        .onChange(of: store.showCardWorkbench) { _, showing in
            if !showing {
                // 工作台确认应用后，重新载入已保存的角色卡，避免草稿把工作台改动覆盖掉
                loadedId = "__none__"
                loadDraft()
            }
        }
        .sheet(isPresented: $store.showCardWorkbench) {
            CardWorkbenchSheet().environmentObject(store)
        }
    }

    static func blankCard(id: String) -> CharacterCard {
        CharacterCard(id: id, name: "", description: "", personality: "", scenario: "", firstMessage: "", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "")
    }

    @ViewBuilder private func labeledField<C: View>(_ label: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content().textFieldStyle(.roundedBorder)
        }
    }

    @ViewBuilder private func labeledEditor(_ label: String, text: Binding<String>, minHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: text)
                .font(.callout)
                .frame(minHeight: minHeight)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.22), lineWidth: 1))
        }
    }

    private func loadDraft() {
        if loadedId == (store.cardEditorId ?? "__new__") { return }
        loadedId = store.cardEditorId ?? "__new__"
        if let id = store.cardEditorId, let c = store.characters.first(where: { $0.id == id }) {
            draft = c
        } else {
            draft = CardEditorSheet.blankCard(id: "char-\(UUID().uuidString.lowercased().prefix(8))")
        }
        tagsText = draft.tags.joined(separator: ", ")
    }

    private func save() {
        var d = draft
        d.name = d.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !d.name.isEmpty else { savedNotice = "名称不能为空。"; return }
        d.tags = tagsText.split(whereSeparator: { ",，\n".contains($0) }).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard store.saveCharacterCard(d) else { savedNotice = store.statusBanner ?? "保存失败。"; return }
        store.reloadKeepingSelection(store.selectedSessionKey)
        store.cardEditorId = d.id
        draft = d
        savedNotice = "已保存「\(d.name)」到 characters 分片。"
    }

    private func importCard() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = CardImportPanel.contentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url, let c = store.importCharacterCard(from: url) {
            draft = c
            store.cardEditorId = c.id
            tagsText = c.tags.joined(separator: ", ")
            savedNotice = store.statusBanner ?? "已导入。"
        }
    }

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(draft.name).json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { _ = store.exportCardJSONToFile(draft, to: url) }
    }

    private func exportPNG() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(draft.name).png"
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { _ = store.exportCardPNGToFile(draft, to: url) }
    }

    private func requestPatch() {
        isBusy = true
        aiMessage = "正在请求模型生成修改预览…"
        let card = draft
        let ins = instruction
        Task {
            let result = await store.requestCardPatch(for: card, instruction: ins)
            await MainActor.run {
                isBusy = false
                switch result {
                case .success(let ops):
                    pendingOps = ops
                    aiMessage = "模型返回 \(ops.count) 项修改，请确认后应用。"
                case .failure(let err):
                    pendingOps = []
                    aiMessage = "改卡失败：\(err.localizedDescription)"
                }
            }
        }
    }
}
