import AppKit
import Foundation

struct LoreEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let keys: [String]
    let content: String
    let enabled: Bool
    let constant: Bool
}

struct CharacterCard: Identifiable, Hashable {
    let id: String
    let name: String
    let description: String
    let personality: String
    let scenario: String
    let firstMessage: String
    let alternateGreetings: [String]
    let tags: [String]
    let avatarURL: URL?
    let portraitURL: URL?
    let loreEntries: [LoreEntry]
    let creatorNotes: String

    var allGreetings: [String] {
        ([firstMessage] + alternateGreetings).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var worldBookTitle: String {
        "\(loreEntries.count) 条世界书"
    }
}

struct MessageImageMeta: Hashable {
    var prompt: String
    var model: String
    var size: String
    var negativePrompt: String
    var caption: String
}

struct ChatMessage: Identifiable, Hashable {
    let id: String
    let role: String
    var content: String
    let createdAt: String
    var imageURLs: [URL]
    /// 持久化的 media:// 引用（与 Tauri 版 ChatMessage.images 一致）
    var imageRefs: [String]
    var imageMeta: MessageImageMeta?
    /// AI 配图等独立展示消息不进入模型上下文
    let excludeFromContext: Bool
    /// 多版本回复（与 Tauri 侧 alternatives / alternativeIndex 字段一致，对齐 SillyTavern swipes）
    var alternatives: [String]
    var alternativeIndex: Int

    init(
        id: String,
        role: String,
        content: String,
        createdAt: String,
        imageURLs: [URL] = [],
        imageRefs: [String] = [],
        imageMeta: MessageImageMeta? = nil,
        excludeFromContext: Bool = false,
        alternatives: [String] = [],
        alternativeIndex: Int = 0
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.imageURLs = imageURLs
        self.imageRefs = imageRefs
        self.imageMeta = imageMeta
        self.excludeFromContext = excludeFromContext
        self.alternatives = alternatives
        self.alternativeIndex = alternativeIndex
    }

    var versionCount: Int { max(alternatives.count, 1) }

    var versionIndex: Int {
        guard !alternatives.isEmpty else { return 0 }
        return min(max(alternativeIndex, 0), alternatives.count - 1)
    }
}

struct SessionItem: Identifiable, Hashable {
    let id: String
    let characterId: String
    var title: String
    let createdAt: String
    var updatedAt: String
    var messages: [ChatMessage]
    let isArchived: Bool
    let mvuStatData: [String: Any]
    var modelId: String
    let presetId: String

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(isArchived)
    }

    static func == (lhs: SessionItem, rhs: SessionItem) -> Bool {
        lhs.id == rhs.id && lhs.isArchived == rhs.isArchived
    }

    var displayTitle: String {
        if !title.isEmpty && title != "新对话" { return title }
        return formattedDate(createdAt, style: .short) + " 开局"
    }

    var timeLabel: String {
        formattedDate(createdAt, style: .monthDayTime)
    }

    var previewLine: String {
        for msg in messages.reversed() {
            let shown = MessageTextSanitizer.displayText(msg.content)
            guard !shown.isEmpty else { continue }
            let flat = shown.replacingOccurrences(of: "\n", with: " ")
            return String(flat.prefix(46))
        }
        return "尚未开始"
    }
}

extension SessionItem {
    /// 会话在当前角色分片内的稳定键：characterId + 会话 id + 归档标记
    var key: String { "\(characterId):\(id)\(isArchived ? ":archived" : "")" }
}

struct PresetInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let temperature: Double
    let topP: Double
    let systemPrompt: String
    let authorNote: String
    let worldEntries: [LoreEntry]
}

struct ProviderConfig: Identifiable, Hashable {
    let id: String
    let name: String
    let protocolName: String
    let baseURL: String
    let models: [String]
    /// 在对话框模型菜单中隐藏的模型（仍保留在通道配置里，可随时重新勾选显示）。
    let hiddenModels: [String]

    init(
        id: String,
        name: String,
        protocolName: String,
        baseURL: String,
        models: [String],
        hiddenModels: [String] = []
    ) {
        self.id = id
        self.name = name
        self.protocolName = protocolName
        self.baseURL = baseURL
        self.models = models
        self.hiddenModels = hiddenModels
    }

    var hiddenModelSet: Set<String> { Set(hiddenModels) }
    var visibleModels: [String] { models.filter { !hiddenModelSet.contains($0) } }
}

struct QuickPhrase: Identifiable, Hashable {
    let id: String
    let name: String
    let text: String
}

struct QuickCommand: Identifiable, Hashable {
    let id: String
    let name: String
    let mode: String
    let text: String
    let prompt: String
    let rewrite: Bool
    let keepPrompt: Bool
    let temporary: Bool
}

/// 一轮对话送入模型的消息（纯值，便于自检与 SSE 区分层测试）
struct ChatTurnMessage: Codable, Equatable {
    let role: String
    let content: String
}

struct PromptSummary: Equatable {
    let messageCount: Int
    let systemPromptChars: Int
    let matchedLoreTitles: [String]
    let droppedHistoryCount: Int
    let model: String
    let generatedAt: String
    let streamed: Bool
    let thinking: String
}

enum MainContentTab: String, CaseIterable {
    case chat = "对话"
    case gallery = "画廊"
}

enum InspectorTab: String, CaseIterable {
    case status = "酒馆状态"
    case session = "本局设置"
}

/// 对话框内的思考等级：关闭 / 低 / 中 / 高。
/// OpenAI 兼容接口映射为 reasoning_effort（或 meta.json 的 thinking 兼容模式），
/// Anthropic 映射为 thinking.budget_tokens，Ollama 映射为 think 字段。
enum ThinkingLevel: String, CaseIterable, Identifiable {
    case off = "关闭"
    case low = "低"
    case medium = "中"
    case high = "高"

    var id: String { rawValue }

    var apiEffort: String? {
        switch self {
        case .off: return nil
        case .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        }
    }

    var thinkingBudget: Int? {
        switch self {
        case .off: return nil
        case .low: return 1024
        case .medium: return 4096
        case .high: return 8192
        }
    }

    static func fromAPIEffort(_ raw: String) -> ThinkingLevel {
        switch raw.lowercased() {
        case "low": return .low
        case "high": return .high
        default: return .medium
        }
    }

    var summaryLabel: String {
        self == .off ? "关闭" : "开启 · \(rawValue)"
    }
}

enum FormattingHelpers {
    static let fullFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func nowISO() -> String {
        fullFormatter.string(from: Date())
    }

    static func parseDate(_ raw: String) -> Date? {
        if raw.isEmpty { return nil }
        if let d = fullFormatter.date(from: raw) { return d }
        let plain = ISO8601DateFormatter()
        if let d = plain.date(from: raw) { return d }
        let num = Double(raw)
        if let t = num {
            return t > 10_000_000_000 ? Date(timeIntervalSince1970: t / 1000) : Date(timeIntervalSince1970: t)
        }
        return nil
    }

    static func formattedDate(_ raw: String, style: DateStyleKind) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        switch style {
        case .short:
            df.dateFormat = "M/d"
        case .monthDayTime:
            df.dateFormat = "M/d HH:mm"
        case .full:
            df.dateFormat = "M月d日 HH:mm"
        }
        guard let d = parseDate(raw) else { return raw.isEmpty ? "未知时间" : String(raw.prefix(10)) }
        return df.string(from: d)
    }

    enum DateStyleKind {
        case short, monthDayTime, full
    }
}

func formattedDate(_ raw: String, style: FormattingHelpers.DateStyleKind) -> String {
    FormattingHelpers.formattedDate(raw, style: style)
}

// 从 JSON 字典安全提取字段的工具，兼容不同来源的角色卡字段形态
enum JSONField {
    static func dict(_ obj: Any?) -> [String: Any] {
        obj as? [String: Any] ?? [:]
    }

    static func list(_ obj: Any?) -> [Any] {
        obj as? [Any] ?? []
    }

    static func string(_ obj: Any?, default defaultValue: String = "") -> String {
        if let s = obj as? String { return s }
        if let n = obj as? NSNumber { return n.stringValue }
        return defaultValue
    }

    static func bool(_ obj: Any?, default defaultValue: Bool = false) -> Bool {
        if let b = obj as? Bool { return b }
        if let n = obj as? NSNumber { return n.boolValue }
        return defaultValue
    }

    static func double(_ obj: Any?, default defaultValue: Double = 0) -> Double {
        if let d = obj as? Double { return d }
        if let n = obj as? NSNumber { return n.doubleValue }
        if let s = obj as? String, let v = Double(s) { return v }
        return defaultValue
    }

    static func int(_ obj: Any?, default defaultValue: Int = 0) -> Int {
        if let i = obj as? Int { return i }
        if let n = obj as? NSNumber { return n.intValue }
        if let s = obj as? String, let v = Int(s) { return v }
        return defaultValue
    }
}

extension NSImage {
    static func loadResized(from url: URL?, maxPixel: CGFloat = 512) -> NSImage? {
        guard let url = url else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        guard let img = NSImage(contentsOf: url) else { return nil }
        if max(img.size.width, img.size.height) <= maxPixel { return img }
        let ratio = maxPixel / max(img.size.width, img.size.height)
        let target = NSSize(width: max(1, img.size.width * ratio), height: max(1, img.size.height * ratio))
        let scaled = NSImage(size: target)
        scaled.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(origin: .zero, size: target), from: NSRect(origin: .zero, size: img.size), operation: .copy, fraction: 1.0)
        scaled.unlockFocus()
        return scaled
    }
}
