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
        let all = [firstMessage] + alternateGreetings
        return all.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var worldBookTitle: String {
        return "\(loreEntries.count) 条世界书"
    }
}

struct ChatMessage: Identifiable, Hashable {
    let id: String
    let role: String
    let content: String
    let createdAt: String
    let isLocalPreview: Bool
    let imageURLs: [URL]
}

struct SessionItem: Identifiable, Hashable {
    let id: String
    let characterId: String
    let title: String
    let createdAt: String
    let updatedAt: String
    let messages: [ChatMessage]
    let isArchived: Bool
    let mvuStatData: [String: Any]
    let mvuEnabled: Bool
    let modelId: String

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
        for msg in messages.reversed() where !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let flat = msg.content.replacingOccurrences(of: "\n", with: " ")
            return String(flat.prefix(46))
        }
        return "尚未开始，点击以开场白预览"
    }
}

struct PresetInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let temperature: Double
    let systemPrompt: String
    let authorNote: String
}

struct QuickCommand: Identifiable, Hashable {
    let id: String
    let name: String
    let prompt: String
}

enum FormattingHelpers {
    static let fullFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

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
