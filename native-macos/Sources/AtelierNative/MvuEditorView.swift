import SwiftUI

/// 状态变量手动编辑器：只列出可编辑的叶子字段；隐藏字段按可见性规则显示遮罩且不可修改。
struct MvuVariableEditorSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let sessionKey: String

    @State private var drafts: [String: String] = [:]
    @State private var original: [String: String] = [:]
    @State private var errorText = ""

    private struct Row: Identifiable {
        let id: String
        let path: String
        let editable: Bool
        let display: String
    }

    private var rows: [Row] {
        guard let session = store.sessions.first(where: { $0.key == sessionKey }) else { return [] }
        let stat = session.mvuStatData
        let mvuExt = store.characters.first(where: { $0.id == session.characterId })?.parsedDshTavernExtension()
        let masked = MvuRules.maskForDisplay(stat, external: mvuExt)
        var out: [Row] = []
        func walk(_ value: MvuValue, _ segs: [String]) {
            switch value {
            case .object(let dict):
                let keys = dict.keys.filter { !$0.hasPrefix("$") && !$0.hasPrefix("_") }.sorted()
                if keys.isEmpty { return }
                for key in keys { walk(dict[key] ?? .null, segs + [key]) }
            default:
                guard !segs.isEmpty else { return }
                let pointer = MvuRules.pointerString(segs, rooted: true)
                let locked = MvuRules.isLockedForManualEdit(statData: stat, path: pointer, external: mvuExt)
                if locked {
                    let shown = MvuRules.lookupInDisplay(masked, segments: segs)
                    out.append(Row(id: pointer, path: pointer, editable: false, display: shown ?? "（已隐藏）"))
                } else {
                    let text = MvuValue.editorText(value)
                    out.append(Row(id: pointer, path: pointer, editable: true, display: text))
                }
            }
        }
        walk(MvuValue(any: stat), [])
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("编辑状态变量").font(.headline)
                Spacer()
                Button("关闭") { dismiss() }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Text("直接修改后会记录一条“手动编辑”回执；隐藏字段（masked / trend / tiered / unlisted）与只读字段不可编辑；超出 $meta.limits 的写入会被拒绝或按 clamp 收回。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !errorText.isEmpty {
                Text(errorText).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            if rows.isEmpty {
                Text("当前会话没有可编辑的状态变量。").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows) { row in
                            HStack(alignment: .center, spacing: 8) {
                                Text(row.path.replacingOccurrences(of: "/stat_data/", with: ""))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(row.editable ? .primary : .secondary)
                                    .frame(width: 200, alignment: .leading)
                                if row.editable {
                                    TextField("值", text: Binding(
                                        get: { drafts[row.path] ?? original[row.path] ?? "" },
                                        set: { drafts[row.path] = $0 }
                                    ))
                                    .textFieldStyle(.plain)
                                    .font(.caption.monospaced())
                                    .padding(5)
                                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                } else {
                                    HStack(spacing: 4) {
                                        Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.secondary)
                                        Text(row.display).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存修改") { save() }
                    .disabled(rows.filter { $0.editable }.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 560, height: 460)
        .onAppear { load() }
    }

    private func load() {
        var orig: [String: String] = [:]
        for row in rows where row.editable { orig[row.path] = row.display }
        original = orig
        drafts = orig
    }

    private func save() {
        var edits: [String: MvuValue] = [:]
        for (path, text) in drafts where text != (original[path] ?? "") {
            edits[path] = MvuValue.parseEditorInput(text)
        }
        guard !edits.isEmpty else { dismiss(); return }
        switch store.applyMvuManualEdits(sessionKey: sessionKey, edits: edits) {
        case .success:
            dismiss()
        case .failure(let error):
            errorText = error.localizedDescription
        }
    }
}

extension MvuRules {
    static func lookupInDisplay(_ masked: [String: Any], segments: [String]) -> String? {
        guard case .object(let root) = MvuValue(any: masked) else { return nil }
        var cur: MvuValue? = .object(root)
        for seg in segments {
            guard let node = cur else { return nil }
            switch node {
            case .object(let d): cur = d[seg]
            case .array(let a):
                if let i = Int(seg), i >= 0, i < a.count { cur = a[i] } else { return nil }
            default: return nil
            }
        }
        guard let value = cur else { return nil }
        switch value {
        case .string(let s): return s
        case .number(let d): return d == d.rounded() ? String(Int(d)) : String(d)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        default: return MvuValue.editorText(value)
        }
    }
}

extension MvuValue {
    static func editorText(_ value: MvuValue) -> String {
        switch value {
        case .string(let s): return s
        case .number(let d): return d == d.rounded() && abs(d) < 9_000_000_000_000_000 ? String(Int(d)) : String(d)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .array, .object:
            if let data = try? JSONSerialization.data(withJSONObject: value.anyValue, options: [.sortedKeys]),
               let s = String(data: data, encoding: .utf8) { return s }
            return ""
        }
    }

    /// 解析编辑器输入：支持 JSON 数字/布尔/对象/数组/带引号字符串，其余按纯文本处理。
    static func parseEditorInput(_ raw: String) -> MvuValue {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .string("") }
        if let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            return MvuValue(any: obj)
        }
        return .string(raw)
    }
}