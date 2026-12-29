import SwiftUI

struct PromptDiagnosticsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("本轮提示词诊断", systemImage: "stethoscope")
                        .font(.headline)
                    Spacer()
                    Button("用调试 Agent 分析") { store.openDebugAgent() }
                        .lmButton(.soft, size: .small)
                    Button("刷新") { store.refreshPromptDiagnostics() }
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
