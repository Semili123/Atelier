import Foundation

/// B3：SillyTavern 预设 `post_processing` 后处理（纯 Swift 实现）。
/// 支持 ST 的 merge / semi / strict / single 及其 *_tools 变体。
enum PromptPostProcessor {
    static let placeholder = "……"

    static func normalizeMode(_ raw: String) -> String {
        let m = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if m.hasSuffix("_tools") { return String(m.dropLast("_tools".count)) }
        return m
    }

    static func apply(_ turns: [ChatTurnMessage], mode rawMode: String, charName: String, userName: String) -> [ChatTurnMessage] {
        let mode = normalizeMode(rawMode)
        guard !mode.isEmpty, !turns.isEmpty else { return turns }
        guard ["merge", "semi", "strict", "single"].contains(mode) else { return turns }
        var out = turns

        if mode == "single" {
            var parts: [String] = []
            for t in out where !t.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let prefix: String
                switch t.role {
                case "assistant": prefix = charName.isEmpty ? "" : "\(charName): "
                case "user": prefix = userName.isEmpty ? "" : "\(userName): "
                default: prefix = ""
                }
                parts.append(prefix + t.content)
            }
            return [ChatTurnMessage(role: "user", content: parts.joined(separator: "\n\n"))]
        }

        out = mergeSameRole(out)
        if mode == "semi" || mode == "strict" {
            // 中段 system 强制转为 user，保证角色交替
            for i in 1..<max(1, out.count) where out[i].role == "system" {
                out[i] = ChatTurnMessage(role: "user", content: out[i].content)
            }
            if mode == "strict" {
                if let first = out.first, first.role == "system", out.count == 1 || out[1].role != "user" {
                    out.insert(ChatTurnMessage(role: "user", content: placeholder), at: 1)
                } else if let first = out.first, first.role != "system", first.role != "user" {
                    out.insert(ChatTurnMessage(role: "user", content: placeholder), at: 0)
                }
            }
            out = mergeSameRole(out)
        }
        // 合并后保证非空
        if out.isEmpty { out = [ChatTurnMessage(role: "user", content: placeholder)] }
        return out
    }

    private static func mergeSameRole(_ turns: [ChatTurnMessage]) -> [ChatTurnMessage] {
        var out: [ChatTurnMessage] = []
        for t in turns {
            if t.content.isEmpty { continue }
            if let last = out.last, last.role == t.role {
                out[out.count - 1] = ChatTurnMessage(role: last.role, content: last.content + "\n\n" + t.content)
            } else {
                out.append(t)
            }
        }
        return out
    }
}
