import Foundation

/// P1-11：执行酒馆扩展注册的斜杠命令（/name arg1 arg2）。
@MainActor
func executeSTExtensionSlash(_ text: String, name: String, store: Store) {
    let extList = store.extensions.filter { $0.enabled && $0.isSillyTavern && !$0.entryJS.isEmpty }
    guard !extList.isEmpty else {
        store.statusBanner = "斜杠命令 /\(name) 所属扩展未启用。"
        return
    }
    // 拆分参数（支持单/双引号与反斜杠转义）。
    var args: [String] = []
    var current = ""
    var quote: Character? = nil
    var seenCommand = false
    var i = text.startIndex
    while i < text.endIndex {
        let ch = text[i]
        if !seenCommand {
            if ch == " " || ch == "\n" || ch == "\t" {
                if !current.isEmpty { seenCommand = true; current = "" }
            } else { current.append(ch) }
            i = text.index(after: i); continue
        }
        if let q = quote {
            if ch == "\\" {
                let next = text.index(after: i)
                if next < text.endIndex { current.append(text[next]); i = text.index(after: next); continue }
            }
            if ch == q { quote = nil } else { current.append(ch) }
            i = text.index(after: i); continue
        }
        if ch == "\"" || ch == "'" { quote = ch; i = text.index(after: i); continue }
        if ch == " " || ch == "\n" || ch == "\t" {
            if !current.isEmpty { args.append(current); current = "" }
            i = text.index(after: i); continue
        }
        current.append(ch); i = text.index(after: i)
    }
    if !current.isEmpty { args.append(current) }
    let argsJSON: String = {
        if let d = try? JSONSerialization.data(withJSONObject: args), let s = String(data: d, encoding: .utf8) { return s }
        return "[]"
    }()
    let previous = STExtensionRuntime.shared.hostHandler
    STExtensionRuntime.shared.hostHandler = store.makeSTHostHandler()
    defer { STExtensionRuntime.shared.hostHandler = previous }
    var outputs: [String] = []
    var errors: [String] = []
    for ext in extList {
        let r = STExtensionRuntime.shared.invokeSlash(ext, dataDirectory: store.dataDirectory, name: name, argsJSON: argsJSON)
        if r.ok {
            let out = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if !out.isEmpty { outputs.append(out) }
        } else {
            errors.append("\(ext.name)：\(r.error ?? "执行失败")")
        }
    }
    if !errors.isEmpty { store.statusBanner = "斜杠命令 /\(name) 出错：" + errors.joined(separator: "；") }
    else if !outputs.isEmpty { store.statusBanner = outputs.joined(separator: "\n") }
    else { store.statusBanner = "已执行 /\(name)" }
}
