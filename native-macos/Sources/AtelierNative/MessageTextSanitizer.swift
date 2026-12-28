import Foundation

/// 清理角色卡开场白/模型回复中夹带的 MVU 变量脚本、状态栏占位符等运行时控制标签。
/// 只作用于“显示、复制与发送给模型的上下文”，磁盘中的原始消息保持不变，便于与旧 Tauri 版互通。
enum MessageTextSanitizer {
    /// 成对出现、连标签带内容一起隐藏的控制区块。
    private static let pairedControlTags = [
        "UpdateVariable", "JSONPatch", "Analysis", "initvar",
        "status_current_variables", "think"
    ]

    /// 通常自闭合或为空的状态栏/前端占位标签。
    private static let placeholderTags = ["StatusPlaceHolderImpl"]

    static func displayText(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard text.contains("<") else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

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
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}