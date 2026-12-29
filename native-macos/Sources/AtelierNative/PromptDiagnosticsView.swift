import SwiftUI

struct PromptDiagnosticsView: View {
    @EnvironmentObject var store: Store
    @State private var copyNotice = ""
    @State private var showFullPrompt = false

    private var fullPromptText: String {
        if !store.lastPromptMessages.isEmpty {
            return store.lastPromptMessages.enumerated().map { idx, m in
                let roleLabel: String
                switch m.role {
                case "system": roleLabel = "system"
                case "user": roleLabel = "user"
                case "assistant": roleLabel = "assistant"
                default: roleLabel = m.role
                }
                return "===== [\(idx + 1)/\(store.lastPromptMessages.count)] \(roleLabel) · \(m.content.count) 字 =====\n\(m.content)"
            }.joined(separator: "\n\n")
        }
        // 兜底：只有分段诊断时输出分段标题 + 字数
        if let d = store.promptDiagnostics {
            return d.sections.map { "## \($0.name)（\($0.chars) 字 · \($0.tokens) tok）\n\($0.detail)" }.joined(separator: "\n")
        }
        return ""
    }

    private var injectionSources: [PromptSectionDiag] {
        guard let d = store.promptDiagnostics else { return [] }
        return d.sections.filter { sec in
            sec.id.hasPrefix("inject-") || sec.name.contains("注入") || sec.name.contains("扩展") || sec.name.contains("作者注") || sec.name.contains("世界书")
        }
    }

    private func copyFullPrompt() {
        let text = fullPromptText
        guard !text.isEmpty else { copyNotice = "当前没有可复制的提示词。"; return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copyNotice = "已复制完整提示词（\(store.lastPromptMessages.count) 条消息，\(text.count) 字）。"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("本轮提示词诊断", systemImage: "stethoscope")
                        .font(.headline)
                    Spacer()
                    Button("复制完整提示词") { copyFullPrompt() }
                        .lmButton(.soft, size: .small)
                        .help("把最近一次实际送入模型的所有消息（含角色标注与字数）复制到剪贴板")
                    Button("用调试 Agent 分析") { store.openDebugAgent() }
                        .lmButton(.soft, size: .small)
                    Button("刷新") { store.refreshPromptDiagnostics() }
                }
                if !copyNotice.isEmpty {
                    Text(copyNotice).font(.caption).foregroundStyle(.secondary)
                }
                if !store.lastPromptMessages.isEmpty {
                    SectionBlock(title: "实际送入消息（\(store.lastPromptMessages.count) 条）") {
                        DisclosureGroup(isExpanded: $showFullPrompt) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(store.lastPromptMessages.enumerated()), id: \.offset) { idx, m in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text("#\(idx + 1)").font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                                            Text(m.role).font(.caption2.bold())
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(Capsule().fill(roleColor(m.role).opacity(0.16)))
                                                .foregroundStyle(roleColor(m.role))
                                            Text("\(m.content.count) 字 · ≈\(TokenEstimator.estimate(m.content)) tok")
                                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                            Spacer(minLength: 0)
                                            Button("复制") {
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(m.content, forType: .string)
                                                copyNotice = "已复制第 \(idx + 1) 条（\(m.role)）。"
                                            }
                                            .lmButton(.ghost, size: .mini)
                                        }
                                        Text(m.content)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(6)
                                            .textSelection(.enabled)
                                    }
                                    .padding(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                            .padding(.top, 4)
                        } label: {
                            Text(showFullPrompt ? "收起完整消息" : "展开查看全部送入消息（可逐条复制）")
                                .font(.caption)
                        }
                    }
                }
                if let summary = store.promptSummary {
                    SectionBlock(title: "上一轮提示词（实际发送）") {
                        LabeledContent("模型") {
                            Text(summary.model).foregroundStyle(.secondary)
                        }
                        LabeledContent("传输") {
                            Text(summary.streamed ? "流式 SSE" : "非流式完整响应").foregroundStyle(.secondary)
                        }
                        LabeledContent("思考") {
                            Text(summary.thinking).foregroundStyle(.secondary)
                        }
                        LabeledContent("送入消息") {
                            Text("\(summary.messageCount) 条（系统提示词 \(summary.systemPromptChars) 字）").foregroundStyle(.secondary)
                        }
                        LabeledContent("命中世界书") {
                            Text(summary.matchedLoreTitles.isEmpty ? "无" : "\(summary.matchedLoreTitles.count) 条")
                                .foregroundStyle(.secondary)
                        }
                        if !summary.matchedLoreTitles.isEmpty {
                            Text(summary.matchedLoreTitles.prefix(6).joined(separator: "、"))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(3)
                        }
                        if summary.droppedHistoryCount > 0 {
                            LabeledContent("上下文裁剪") {
                                Text("省略较早 \(summary.droppedHistoryCount) 条").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let d = store.promptDiagnostics {
                    VStack(alignment: .leading, spacing: 6) {
                        let ratio = d.maxContextTokens > 0 ? min(1.0, Double(d.estimatedTokens) / Double(d.maxContextTokens)) : 0
                        ProgressView(value: ratio)
                            .tint(ratio > 0.9 ? .orange : .accentColor)
                        Text("预计 \(d.estimatedTokens) / 预算 \(d.maxContextTokens) tokens（\(Int(ratio * 100))%）")
                            .font(.caption.monospacedDigit())
                        Text("模型：\(d.model) · 生成于 \(formattedDate(d.generatedAt, style: .full))")
                            .font(.caption2).foregroundStyle(.secondary)
                        if d.droppedHistory > 0 {
                            Text("已按预算裁剪 \(d.droppedHistory) 条较早历史消息")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))

                    if !injectionSources.isEmpty {
                        SectionBlock(title: "注入来源（\(injectionSources.count)）") {
                            ForEach(injectionSources) { sec in
                                HStack(spacing: 6) {
                                    Image(systemName: injectIcon(sec))
                                        .font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 14)
                                    Text(sec.name).font(.caption.bold()).lineLimit(1)
                                    if !sec.detail.isEmpty {
                                        Text(sec.detail).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    Text("\(sec.chars) 字 · \(sec.tokens) tok")
                                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                            Text("包括预设注入 / 世界书 / 作者注 / 扩展与插件注入的提示词块；具体位置由分段详情中的深度与角色决定。")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }

                    SectionBlock(title: "提示词分段（\(d.sections.count)）") {
                        if d.sections.isEmpty {
                            Text("没有分段信息。").font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(d.sections) { sec in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(sec.name).font(.caption.bold())
                                    Spacer()
                                    Text("\(sec.chars) 字 · \(sec.tokens) tok").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                let frac = d.estimatedTokens > 0 ? min(1.0, Double(sec.tokens) / Double(max(1, d.estimatedTokens))) : 0
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.15))
                                        RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.75)).frame(width: max(2, geo.size.width * frac))
                                    }
                                }.frame(height: 4)
                            }
                        }
                    }

                    SectionBlock(title: "命中的世界书（\(d.matchedLore.count)）") {
                        if d.matchedLore.isEmpty { Text("无").font(.caption).foregroundStyle(.secondary) }
                        ForEach(d.matchedLore, id: \.self) { t in Text("• \(t)").font(.caption) }
                    }
                    SectionBlock(title: "跳过的世界书（\(d.skippedLore.count)）") {
                        if d.skippedLore.isEmpty { Text("无").font(.caption).foregroundStyle(.secondary) }
                        ForEach(d.skippedLore) { s in
                            Text("• \(s.title)：\(s.reason)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    SectionBlock(title: "召回的记忆事实（\(d.recalledMemoryFacts.count)）") {
                        if d.recalledMemoryFacts.isEmpty { Text("无").font(.caption).foregroundStyle(.secondary) }
                        ForEach(d.recalledMemoryFacts, id: \.self) { t in Text("• \(t)").font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                    }
                    SectionBlock(title: "长程历史召回（\(d.recalledHistorySnippets.count)）") {
                        if d.recalledHistorySnippets.isEmpty { Text("无").font(.caption).foregroundStyle(.secondary) }
                        ForEach(d.recalledHistorySnippets, id: \.self) { t in Text("• \(t)").font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                    }
                    SectionBlock(title: "RAG 文档召回（\(d.recalledDocuments.count)）") {
                        if d.recalledDocuments.isEmpty { Text("无").font(.caption).foregroundStyle(.secondary) }
                        ForEach(d.recalledDocuments, id: \.self) { t in Text("• \(t)").font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                    }
                } else {
                    Text("发送一条消息或重新生成后，这里会显示分段 token 预算、世界书命中/跳过原因、记忆与 RAG 召回以及历史裁剪情况。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("按当前会话计算诊断") { store.refreshPromptDiagnostics() }
                        .lmButton(.primary, size: .small)
                }
            }
            .padding(12)
        }
        .sheet(isPresented: $store.showDebugAgent) {
            DebugAgentSheet().environmentObject(store)
        }
    }
}

private func roleColor(_ role: String) -> Color {
    switch role {
    case "system": return .orange
    case "user": return .blue
    case "assistant": return .green
    default: return .secondary
    }
}

private func injectIcon(_ sec: PromptSectionDiag) -> String {
    let n = sec.name
    if n.contains("世界书") || n.contains("词条") { return "book.closed" }
    if n.contains("扩展") || n.contains("插件") { return "puzzlepiece.extension" }
    if n.contains("作者注") || n.contains("后置") || n.contains("前置") { return "text.below.photo" }
    if n.contains("记忆") { return "brain" }
    return "arrow.down.to.line"
}

private struct SectionBlock<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            content()
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
    }
}
