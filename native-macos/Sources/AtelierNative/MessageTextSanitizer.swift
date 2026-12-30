import Foundation

/// 清理角色卡开场白/模型回复中夹带的 MVU 变量脚本、状态栏占位符等运行时控制标签。
/// 只作用于“显示、复制与发送给模型的上下文”，磁盘中的原始消息保持不变，以保持与既有数据格式互通。
/// 清理部分上游模型代理/网关在内容审核或检索失败时注入到 content 的固定拒绝文案，
/// 防止它们被当作正文拼进角色回复（续写）、玩家发言（扮演我）或继续喂给模型。
enum UpstreamNoiseFilter {
    /// 上游代理/内容审核在正文里夹带的固定拒绝或检索失败文案（含实测带零宽字符的变体）。
    static let phrases: [String] = [
        "Inappropriate input/output rejected for security reasons.",
        "Inappropriate input/output rejected for security reasons",
        "抱歉，您的问题我无法识别。",
        "抱歉，我无法回答这个问题。",
        "抱歉，这个问题我无法回答。",
        "抱歉，没有找到相关的结果。",
        "抱歉，没有找到相关结果。",
        "抱歉，这个问题未找到相关结果。",
        "抱歉，这个问题未找到相关的结果。",
        "抱歉，这个问题没有找到相关结果。",
        "你好，我无法给到相关内容。",
        "你好，我无法给到相关内容",
        "您的问题我无法回答。",
        "你好，这个问题我无法回答，很遗憾不能帮助你。",
        "这个问题我无法回答，很遗憾不能帮助你。"
    ]

    /// 整段回复都是拒绝话术（而非正常剧情里的一句对白）时整段丢弃。
    private static let refusalMarkers: [String] = [
        "我无法回应这段内容",
        "我无法继续参与这个角色扮演",
        "你所描述的内容涉及",
        "你描述的是涉及",
        "你描述的内容涉及",
        "我不能按照这样的内容进行回应",
        "这类内容我既不能参与创作",
        "无法给到相关内容",
        "无法回答这个问题",
        "未找到相关结果",
        "没有找到相关的结果",
        "没有找到相关结果"
    ]

    /// 去掉零宽字符（U+200B / U+200C / U+200D / U+2060 / U+FEFF），避免 "的" 被拆开导致漏过滤。
    static func normalized(_ raw: String) -> String {
        var out = raw
        for scalar in ["\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}"] {
            out = out.replacingOccurrences(of: scalar, with: "")
        }
        return out
    }

    static func isRefusalText(_ raw: String) -> Bool {
        let t = normalized(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count < 320 else { return false }
        let prefixes = ["我无法回应这段内容", "我无法继续参与", "你描述的内容涉及", "你所描述的内容涉及",
                        "我不能按照这样的内容", "这类内容我既不能参与创作", "抱歉", "你好", "对不起", "很抱歉"]
        if prefixes.contains(where: { t.hasPrefix($0) }) && refusalMarkers.contains(where: { t.contains($0) }) { return true }
        // 没有引号对白的短句里出现“无法回答/未找到相关结果”才算拒绝，避免误伤正文里的人物对白。
        return refusalMarkers.contains(where: { t.contains($0) }) && !t.contains("「") && !t.contains("“") && t.count < 120
    }

    static func isNoiseOnly(_ raw: String) -> Bool {
        let trimmed = normalized(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return strip(trimmed).isEmpty
    }

    static func strip(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var out = normalized(raw)
        for phrase in phrases {
            out = out.replacingOccurrences(of: phrase, with: "", options: [.caseInsensitive])
        }
        if isRefusalText(out) { return "" }
        out = out.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum MessageTextSanitizer {
    /// 角色卡前端脚本区块（开场页/状态栏/选项页）：保留原始 HTML，供隔离互动页面渲染。
    struct CardFrontendBlock: Equatable {
        let html: String
        let hosts: [String]
    }

    enum DisplaySegment: Equatable {
        case text(String)
        case cardFrontend(CardFrontendBlock)
    }

    /// 成对出现、连标签带内容一起隐藏的控制区块。
    private static let pairedControlTags = [
        "UpdateVariable", "JSONPatch", "Analysis", "initvar",
        "status_current_variables", "think"
    ]

    /// 通常自闭合或为空的状态栏/前端占位标签。
    private static let placeholderTags = ["StatusPlaceHolderImpl"]

    /// 角色卡前端脚本区块（开场页/状态栏/选项页）的识别逻辑，与旧版 renderRichText 保持一致。
    private static func isCardFrontendBlock(language: String, body: String) -> Bool {
        let normalized = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let htmlLike = normalized.isEmpty || ["html", "htm", "xml", "svg", "js", "javascript"].contains(normalized)
        guard htmlLike else { return false }
        if body.range(of: #"\$\s*\(\s*['"]body['"]\s*\)\.load\s*\("#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        if body.range(of: #"<script[^>]+\bsrc\s*=\s*['"]https?://"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        return body.range(of: "StatusPlaceHolderImpl", options: .caseInsensitive) != nil
    }

    private static func cardFrontendHosts(in body: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"https?://([^/\s'"<>)]+)"#, options: [.caseInsensitive]) else {
            return []
        }
        let ns = body as NSString
        var seen = Set<String>()
        var hosts: [String] = []
        for match in re.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges >= 2 else { continue }
            let host = ns.substring(with: match.range(at: 1))
            guard !host.isEmpty, seen.insert(host).inserted else { continue }
            hosts.append(host)
            if hosts.count >= 2 { break }
        }
        return hosts
    }

    private static func cardFrontendPlaceholder(for body: String) -> String {
        let hosts = cardFrontendHosts(in: body)
        let hostNote = hosts.isEmpty ? "" : "（\(hosts.joined(separator: "、"))）"
        return "【角色卡前端脚本未执行】\n此区块依赖 SillyTavern 前端脚本\(hostNote)渲染。灯下不会直接执行远程脚本，因此在这里以占位提示替代原始代码。"
    }

    /// 将角色卡常见的 HTML/JS 围栏区块（开场页、状态栏、选项页等）从正文中隐藏：
    /// 阅读区显示可读占位提示，模型上下文与摘要直接移除，避免原始脚本代码泄漏到界面或提示词。
    private static func replaceCardFrontendBlocks(in text: String, renderOptions: Bool, preserve: Bool = false) -> String {
        guard !preserve else { return text }
        let pattern = "(?:^|\\n)[ \\t]*(?:`{3,}|~{3,})[ \\t]*([A-Za-z]*)[ \\t]*\\n([\\s\\S]*?)\\n[ \\t]*(?:`{3,}|~{3,})[ \\t]*(?=\\n|$)"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var rebuilt = text
        for match in matches.reversed() {
            guard match.numberOfRanges >= 3, let range = Range(match.range, in: rebuilt) else { continue }
            let language = ns.substring(with: match.range(at: 1))
            let body = ns.substring(with: match.range(at: 2))
            guard isCardFrontendBlock(language: language, body: body) else { continue }
            let matched = ns.substring(with: match.range)
            let leadingNewline = matched.hasPrefix("\n") ? "\n" : ""
            let replacement = leadingNewline + (renderOptions ? cardFrontendPlaceholder(for: body) : "")
            rebuilt.replaceSubrange(range, with: replacement)
        }
        return rebuilt
    }

    @discardableResult
    static func displayTextAfterRules(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return replaceCardFrontendBlocks(in: normalized, renderOptions: true)
    }

    /// 把显示正则处理后的文本拆成普通正文段与角色卡前端页面段，阅读区据此插入可点击的互动页面入口。
    static func displaySegmentsAfterRules(_ raw: String) -> [DisplaySegment] {
        guard !raw.isEmpty else { return [.text("")] }
        let text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let pattern = "(?:^|\\n)[ \\t]*(?:`{3,}|~{3,})[ \\t]*([A-Za-z]*)[ \\t]*\\n([\\s\\S]*?)\\n[ \\t]*(?:`{3,}|~{3,})[ \\t]*(?=\\n|$)"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return [.text(text)]
        }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var segments: [DisplaySegment] = []
        var cursor = 0
        for match in matches {
            guard match.numberOfRanges >= 3, match.range.location >= cursor else { continue }
            let language = ns.substring(with: match.range(at: 1))
            let body = ns.substring(with: match.range(at: 2))
            guard isCardFrontendBlock(language: language, body: body) else { continue }
            if match.range.location > cursor {
                let before = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                    .trimmingCharacters(in: .newlines)
                if !before.isEmpty { segments.append(.text(before)) }
            }
            segments.append(.cardFrontend(CardFrontendBlock(html: body, hosts: cardFrontendHosts(in: body))))
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            let tail = ns.substring(from: cursor).trimmingCharacters(in: .newlines)
            if !tail.isEmpty { segments.append(.text(tail)) }
        }
        if segments.isEmpty { return [.text(text)] }
        return segments
    }

    /// 从消息里提取 `<options>选项1|选项2|...</options>` 的候选项（取最后一组）。
    static func options(in raw: String) -> [String] {
        guard !raw.isEmpty, let re = try? NSRegularExpression(
            pattern: "<\\s*options\\b[^>]*>([\\s\\S]*?)<\\s*/\\s*options\\s*>",
            options: [.caseInsensitive]
        ) else { return [] }
        let ns = raw as NSString
        let matches = re.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard let last = matches.last, last.numberOfRanges >= 2 else { return [] }
        let body = ns.substring(with: last.range(at: 1))
        return body
            .components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func displayText(_ raw: String, renderOptions: Bool = false, preserveCardBlocks: Bool = false) -> String {
        guard !raw.isEmpty else { return "" }
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        text = replaceCardFrontendBlocks(in: text, renderOptions: renderOptions, preserve: preserveCardBlocks)
        text = UpstreamNoiseFilter.strip(text)
        guard text.contains("<") else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // `<options>` 是角色卡给玩家的行动选项：给模型/摘要的上下文里隐藏避免复读，阅读区渲染为编号列表。
        let optionPattern = "<\\s*options\\b[^>]*>[\\s\\S]*?<\\s*/\\s*options\\s*>"
        if let re = try? NSRegularExpression(pattern: optionPattern, options: [.caseInsensitive]) {
            let ns = text as NSString
            let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                if renderOptions, let last = matches.last, last.numberOfRanges >= 1 {
                    let lastBody = ns.substring(with: last.range)
                    let opts = options(in: lastBody)
                    let block = opts.isEmpty ? "" : "【可选行动】\n" + opts.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
                    var rebuilt = text
                    for (idx, m) in matches.enumerated().reversed() {
                        let replacement = idx == matches.count - 1 ? block : ""
                        let r = Range(m.range, in: rebuilt)
                        if let r { rebuilt.replaceSubrange(r, with: replacement) }
                    }
                    text = rebuilt
                } else {
                    text = re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
                }
            }
        }
        text = text.replacingOccurrences(of: "<\\s*/?\\s*options\\b[^>]*>", with: "", options: [.regularExpression, .caseInsensitive])

        for tag in pairedControlTags {
            // 完整区块：<Tag ...>...</Tag>
            text = text.replacingOccurrences(
                of: "<\\s*\(tag)\\b[^>]*>[\\s\\S]*?<\\s*/\\s*\(tag)\\s*>",
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            // 被截断/未闭合的区块：从开标签一直隐藏到文本结尾，避免残余 JSON 或思维链泄露到正文。
            text = text.replacingOccurrences(
                of: "<\\s*\(tag)\\b[^>]*>[\\s\\S]*$",
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            // 孤立标签：<Tag/>、<Tag>、</Tag>
            text = text.replacingOccurrences(
                of: "<\\s*/?\\s*\(tag)\\b[^>]*>",
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }

        for tag in placeholderTags {
            text = text.replacingOccurrences(
                of: "<\\s*\(tag)\\b[^>]*>[\\s\\S]*?<\\s*/\\s*\(tag)\\s*>",
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            text = text.replacingOccurrences(
                of: "<\\s*/?\\s*\(tag)\\b[^>]*>",
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }

        // 清理行尾空白与因移除标签产生的多余空行，避免开场白末尾留下大片空白。
        text = text.replacingOccurrences(of: "[ \\t]+\\n", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return UpstreamNoiseFilter.strip(text)
    }
}