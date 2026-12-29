import Foundation

/// 状态提示的类型：决定图标、优先级与自动消失策略。
enum StatusToastKind: Equatable {
    case info
    case progress
    case success
    case failure

    static func infer(from text: String) -> StatusToastKind {
        let failureMarkers = [
            "失败", "错误", "无法", "未能", "异常", "拦截", "不能",
            "检测到", "至少", "没有可用", "没有返回", "还没有", "未找到", "未生成", "暂不支持"
        ]
        if failureMarkers.contains(where: { text.contains($0) }) || text.hasPrefix("请") { return .failure }
        if text.hasPrefix("正在") || text.hasPrefix("已提交") || text.hasSuffix("…") { return .progress }
        if text.hasPrefix("已") { return .success }
        return .info
    }

    var icon: String {
        switch self {
        case .info: return "info.circle"
        case .progress: return "ellipsis.circle"
        case .success: return "checkmark.circle.fill"
        case .failure: return "exclamationmark.triangle.fill"
        }
    }

    /// 失败与进行中提示不自动消失：失败需要用户看到，进行中等待下一步结果替换。
    var autoDismissNanoseconds: UInt64? {
        switch self {
        case .failure, .progress: return nil
        case .info, .success: return 3_400_000_000
        }
    }
}

struct StatusToastItem: Identifiable, Equatable {
    let id: UUID
    let text: String
    let kind: StatusToastKind

    init(id: UUID = UUID(), text: String) {
        self.id = id
        self.text = text
        self.kind = StatusToastKind.infer(from: text)
    }

    var autoDismissNanoseconds: UInt64? { kind.autoDismissNanoseconds }
}

/// 轻量 Toast 队列：同一时间只展示一条，最多排队 3 条；重复文案去重；
/// 失败提示可以插队，进行中提示会被结果即时替换，避免“正在生成…”挡住完成提示。
struct StatusToastQueue {
    private(set) var current: StatusToastItem?
    private(set) var pending: [StatusToastItem] = []
    private let maxPending = 3

    init(current: StatusToastItem? = nil, pending: [StatusToastItem] = []) {
        self.current = current
        self.pending = Array(pending.prefix(maxPending))
    }

    /// 返回 true 表示当前正在显示的 Toast 发生了变化（需要重置计时器）。
    @discardableResult
    mutating func enqueue(_ rawText: String) -> Bool {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let incoming = StatusToastItem(text: text)

        guard let active = current else {
            current = incoming
            return true
        }

        // 相同文案正在展示：刷新为新的 id，让自动消失计时器重新开始。
        if active.text == incoming.text {
            current = incoming
            return true
        }
        // 已经在排队中的相同文案直接忽略。
        if pending.contains(where: { $0.text == incoming.text }) {
            return false
        }

        // 新的进行中提示取代正在展示的软提示（成功/普通提示）。
        if incoming.kind == .progress, active.kind == .success || active.kind == .info {
            current = incoming
            return true
        }
        // 失败提示优先展示；把尚未消失的软提示放回队首，关闭失败提示后继续展示。
        if incoming.kind == .failure, active.kind != .failure {
            if active.kind == .success || active.kind == .info {
                pushPending(active, atFront: true)
            }
            current = incoming
            return true
        }
        // 生成完成等结果提示立即替换旧的进行中提示。
        if active.kind == .progress, incoming.kind != .progress {
            current = incoming
            return true
        }

        pushPending(incoming, atFront: false)
        return false
    }

    /// 关闭当前 Toast 并展示下一条；返回 false 表示队列本来就是空的。
    @discardableResult
    mutating func dismissCurrent() -> Bool {
        guard current != nil else { return false }
        current = pending.isEmpty ? nil : pending.removeFirst()
        return true
    }

    mutating func removeAll() {
        current = nil
        pending.removeAll()
    }

    private mutating func pushPending(_ item: StatusToastItem, atFront: Bool) {
        if pending.count >= maxPending {
            if item.kind == .failure, let idx = pending.firstIndex(where: { $0.kind != .failure }) {
                pending.remove(at: idx)
            } else if atFront {
                if let idx = pending.firstIndex(where: { $0.kind != .failure }) {
                    pending.remove(at: idx)
                } else {
                    return
                }
            } else {
                pending.removeFirst()
            }
        }
        if atFront {
            pending.insert(item, at: 0)
        } else {
            pending.append(item)
        }
    }
}

/// 回复完成后短暂停留在操作栏的轻提示，由视图做淡入淡出。
struct CompletionPulse: Identifiable, Equatable {
    let id = UUID()
    let text: String
}
