import Foundation

/// 清理角色卡开场白/模型回复中夹带的 MVU 变量脚本、状态栏占位符等运行时控制标签。
/// 只作用于“显示、复制与发送给模型的上下文”，磁盘中的原始消息保持不变，便于与旧 Tauri 版互通。
/// 清理部分上游模型代理/网关在内容审核或检索失败时注入到 content 的固定拒绝文案，
/// 防止它们被当作正文拼进角色回复（续写）、玩家发言（扮演我）或继续喂给模型。
enum UpstreamNoiseFilter {
    static let phrases: [String] = [
        "Inappropriate input/output rejected for security reasons.",
        "Inappropriate input/output rejected for security reasons",
        "抱歉，您的问题我无法识别。",
        "抱歉，我无法回答这个问题。",
        "抱歉，没有找到相关的结果。",
        "抱歉，没有找到相关结果。"
    ]

    static func isNoiseOnly(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return strip(trimmed).isEmpty
    }

    static func strip(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var out = raw
        for phrase in phrases {
            out = out.replacingOccurrences(of: phrase, with: "", options: [.caseInsensitive])
        }
        out = out.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum MessageTextSanitizer {
    /// 成对出现、连标签带内容一起隐藏的控制区块。
    private static let pairedControlTags = [
        "UpdateVariable", "JSONPatch", "Analysis", "initvar",
        "status_current_variables", "think"
    ]

    /// 通常自闭合或为空的状态栏/前端占位标签。
    private static let placeholderTags = ["StatusPlaceHolderImpl"]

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

    static func displayText(_ raw: String, renderOptions: Bool = false) -> String {
        guard !raw.isEmpty else { return "" }
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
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