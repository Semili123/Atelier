import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 正则文本规则（显示 / 提示词双向，兼容 SillyTavern 正则脚本）

struct RegexSettingsPane: View {
    @EnvironmentObject var store: Store
    @State private var ruleName = ""
    @State private var rulePattern = ""
    @State private var ruleReplacement = ""
    @State private var ruleFlags = "g"
    @State private var ruleScope = "assistant"
    @State private var ruleRunPrompt = true
    @State private var ruleRunDisplay = true
    @State private var regexNotice: String = ""

    var body: some View {
        SettingsPageScaffold("正则文本", subtitle: "仅影响显示与发送给模型的提示词，不改磁盘原文；支持导入/导出 SillyTavern 正则脚本 JSON（scriptName、findRegex、replaceString、placement、markdownOnly/promptOnly、disabled）。") {
            regexCard
        }
        .onDisappear { _ = store.persistLibrary() }
    }

    private var regexCard: some View {
        SettingsCard("正则规则", subtitle: "可分别控制“提示词生效”与“显示生效”，并限定助手/用户/两者。", icon: "curlybraces") {
            VStack(alignment: .leading, spacing: 9) {
                if store.textRules.isEmpty {
                    Text("还没有正则规则。可导入 SillyTavern 正则脚本 JSON，或在下方展开「新增规则」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.textRules) { rule in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Toggle("", isOn: Binding(
                                get: { rule.enabled },
                                set: { v in store.updateTextRule(rule.id) { $0.enabled = v } }
                            )).labelsHidden()
                            Text(rule.name.isEmpty ? "未命名规则" : rule.name)
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Button("删除", role: .destructive) { store.deleteTextRule(rule.id) }
                                .lmButton(.ghost, size: .mini)
                        }
                        if !rule.pattern.isEmpty {
                            Text("/\(rule.pattern)/\(rule.flags) → \(rule.replacement)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .padding(.leading, 2)
                        }
                        HStack(spacing: 10) {
                            Picker("作用", selection: Binding(
                                get: { rule.scope },
                                set: { v in store.updateTextRule(rule.id) { $0.scope = v } }
                            )) {
                                Text("助手").tag("assistant"); Text("用户").tag("user"); Text("两者").tag("both")
                            }
                            .labelsHidden()
                            .frame(width: 120)
                            Toggle("提示词生效", isOn: Binding(
                                get: { rule.runOnPrompt },
                                set: { v in store.updateTextRule(rule.id) { $0.runOnPrompt = v } }
                            )).font(.caption)
                            Toggle("显示生效", isOn: Binding(
                                get: { rule.runOnDisplay },
                                set: { v in store.updateTextRule(rule.id) { $0.runOnDisplay = v } }
                            )).font(.caption)
                            Spacer()
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                }
                DisclosureGroup("新增规则") {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            TextField("名称", text: $ruleName).textFieldStyle(.plain).settingsFieldBackground()
                            TextField("flags（g/i/m/s）", text: $ruleFlags).textFieldStyle(.plain).settingsFieldBackground().frame(width: 130)
                        }
                        TextField("正则表达式", text: $rulePattern).textFieldStyle(.plain).settingsFieldBackground()
                        TextField("替换文本（支持 $1、{{match}}）", text: $ruleReplacement).textFieldStyle(.plain).settingsFieldBackground()
                        HStack(spacing: 10) {
                            Picker("作用", selection: $ruleScope) {
                                Text("助手").tag("assistant"); Text("用户").tag("user"); Text("两者").tag("both")
                            }.labelsHidden().frame(width: 130)
                            Toggle("提示词", isOn: $ruleRunPrompt).font(.caption)
                            Toggle("显示", isOn: $ruleRunDisplay).font(.caption)
                            Spacer()
                            Button("添加规则") {
                                guard !rulePattern.isEmpty else { return }
                                store.addTextRule(name: ruleName.isEmpty ? "正则规则" : ruleName, pattern: rulePattern, flags: ruleFlags, replacement: ruleReplacement, scope: ruleScope, runOnPrompt: ruleRunPrompt, runOnDisplay: ruleRunDisplay)
                                ruleName = ""; rulePattern = ""; ruleReplacement = ""
                            }
                            .lmButton(.secondary, size: .small)
                            .disabled(rulePattern.isEmpty)
                        }
                    }
                    .padding(.top, 6)
                }
                HStack(spacing: 8) {
                    Button("导入 ST 正则 JSON…") { importRegex() }
                        .lmButton(.secondary, size: .small)
                    Button("导出 ST 正则 JSON…") { exportRegex() }
                        .lmButton(.secondary, size: .small)
                        .disabled(store.textRules.isEmpty)
                    Spacer()
                }
                if !regexNotice.isEmpty {
                    SettingsNotice(text: regexNotice, isError: regexNotice.contains("没有") || regexNotice.contains("失败"))
                }
            }
        }
    }

    private func importRegex() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let rules = RegexTextEngine.importSTRegexJSON(data)
        guard !rules.isEmpty else { regexNotice = "没有从文件中解析到有效正则脚本。"; return }
        store.textRules.append(contentsOf: rules)
        _ = store.persistLibrary()
        regexNotice = "已导入 \(rules.count) 条正则规则。"
    }

    private func exportRegex() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "atelier-regex.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url, let data = RegexTextEngine.exportSTRegexJSON(store.textRules) else { return }
        try? data.write(to: url, options: .atomic)
        regexNotice = "已导出 \(store.textRules.count) 条正则规则。"
    }
}
