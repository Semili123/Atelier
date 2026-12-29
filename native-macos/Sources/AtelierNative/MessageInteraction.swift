import AppKit
import SwiftUI

// MARK: - 对话正文悬停操作（复制 / 编辑 / 重生成 / 版本切换）

/// 一条消息在正文视图中的可见锚点信息，供 SwiftUI 在消息右上角浮出操作条。
struct MessageHoverState: Equatable {
    let id: String
    let index: Int
    let role: String
    let anchorY: CGFloat
    let canRegenerate: Bool
    let versionIndex: Int
    let versionCount: Int
}

/// AppKit 正文与 SwiftUI 浮层之间的悬停保持器：
/// 鼠标从正文移入操作条时取消延迟隐藏，离开操作条后重新安排隐藏。
final class MessageHoverController {
    weak var coordinator: NativeReadingView.Coordinator?
    var isBarHovered: Bool = false

    func setBarHovered(_ inside: Bool) {
        isBarHovered = inside
        if inside {
            coordinator?.cancelPendingHoverHide()
        } else {
            coordinator?.scheduleHoverHide()
        }
    }

    /// SwiftUI `.onContinuousHover` 兜底入口：本地坐标（左上原点）转给 AppKit 正文视图。
    func updatePointer(at localPoint: CGPoint) {
        coordinator?.handleHover(atViewPoint: localPoint)
    }

    func pointerExited() {
        if isBarHovered { return }
        coordinator?.pointerExitedHoverArea()
    }
}

/// 正文滚动位置桥：供 SwiftUI 显示「回到最新」并触发一次性回到底部。
final class ReadingViewportModel: ObservableObject {
    @Published var isAtBottom: Bool = true
    var scrollToBottomHandler: (() -> Void)?

    func scrollToBottom() {
        scrollToBottomHandler?()
    }
}

struct MessageHoverBar: View {
    @EnvironmentObject var store: Store
    let hover: MessageHoverState
    let onEdit: (ChatMessage) -> Void

    private var message: ChatMessage? {
        store.currentSession?.messages.first(where: { $0.id == hover.id })
    }

    var body: some View {
        HStack(spacing: 3) {
            actionButton(icon: "doc.on.doc", title: "复制这条消息") {
                _ = store.copyMessage(hover.id)
            }
            if let msg = message {
                actionButton(icon: "pencil", title: "编辑这条消息") {
                    onEdit(msg)
                }
            }
            if hover.role == "assistant" && hover.canRegenerate && !store.isGenerating {
                actionButton(icon: "arrow.clockwise", title: "重新生成这条回复（保留旧版本）") {
                    store.regenerateAssistantMessage(id: hover.id)
                }
            }
            if hover.versionCount > 1 {
                Divider()
                    .frame(height: 14)
                    .padding(.horizontal, 2)
                actionButton(icon: "chevron.left", title: "上一个版本", disabled: hover.versionIndex <= 0) {
                    store.switchAlternative(messageId: hover.id, step: -1)
                }
                Text("\(hover.versionIndex + 1)/\(hover.versionCount)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 2)
                actionButton(icon: "chevron.right", title: "下一个版本", disabled: hover.versionIndex >= hover.versionCount - 1) {
                    store.switchAlternative(messageId: hover.id, step: 1)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.14), radius: 8, x: 0, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("消息操作")
    }

    private func actionButton(icon: String, title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(disabled ? Color.secondary.opacity(0.45) : Color.primary.opacity(0.82))
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// 轻量编辑消息弹窗：任何历史消息都可从悬停操作条进入，保存后走统一编辑/检查点链路。
struct MessageEditSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let message: ChatMessage
    @State private var text: String

    init(message: ChatMessage) {
        self.message = message
        _text = State(initialValue: message.content)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(message.role == "user" ? "编辑玩家消息" : "编辑角色消息", systemImage: "pencil")
                    .font(.headline)
                Spacer()
                Button("取消") { dismiss() }
                    .lmButton(.ghost, size: .small)
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if store.editMessage(message.id, newContent: text) {
                        dismiss()
                    }
                }
                .lmButton(.primary, size: .small)
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.currentSession?.isArchived == true)
            }
            .padding(14)
            Divider()
            TextEditor(text: $text)
                .font(.system(size: 14.5))
                .lineSpacing(5)
                .scrollContentBackground(.hidden)
                .padding(12)
                .background(Color(nsColor: .textBackgroundColor))
            Divider()
            HStack {
                Text("保存后会创建一个可回滚检查点；这条消息的旧版本会被清空。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(text.count) 字")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(width: 600, height: 420)
        .background(LamplitAmbientBackground())
    }
}