import Foundation
import JavaScriptCore

/// P1-19：与 SillyTavern 一致的 JavaScript RegExp 语义匹配引擎。
/// 使用独立 JSContext 执行 `new RegExp(pattern, flags)`，并通过 JSExecutionTimeout 提供 1.5 秒回溯中止。
struct JSRegexMatch {
    let range: NSRange
    let value: String
    /// 捕获组 1...n 的字符串；未参与匹配/不存在为 nil。
    let groups: [String?]
    /// 命名捕获组。
    let named: [String: String]
}

struct JSRegexError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class JSRegexEngine {
    static let shared = JSRegexEngine()
    private let lock = NSLock()
    private var ctx: JSContext?
    private let maxMatchesLimit = 10_000

    private static let runtimeScript = #"""
    function __atelierJSRegexFind(text, pattern, flags, maxMatches) {
      try {
        if (pattern === undefined || pattern === null || String(pattern) === '') {
          return JSON.stringify({ error: '空表达式' });
        }
        text = String(text == null ? '' : text);
        let clean = '';
        const allowed = 'dgimsuvy';
        const rawFlags = String(flags == null ? '' : flags);
        for (let i = 0; i < rawFlags.length; i++) {
          const c = rawFlags[i];
          if (allowed.indexOf(c) >= 0 && clean.indexOf(c) < 0) clean += c;
        }
        if (clean.indexOf('u') >= 0 && clean.indexOf('v') >= 0) clean = clean.replace('v', '');
        let re;
        try {
          re = new RegExp(String(pattern), clean);
        } catch (e) {
          return JSON.stringify({ error: '正则无效：' + String(e && e.message ? e.message : e) });
        }
        const out = [];
        let guard = 0;
        while (out.length < maxMatches && guard++ < 200000) {
          const m = re.exec(text);
          if (!m) break;
          const groups = [];
          for (let i = 1; i < m.length; i++) groups.push(m[i] === undefined ? null : String(m[i]));
          const named = {};
          if (m.groups) {
            for (const k in m.groups) named[k] = m.groups[k] === undefined ? null : String(m.groups[k]);
          }
          out.push({ index: m.index, length: m[0].length, value: String(m[0]), groups: groups, named: named });
          if (!re.global) break;
          if (m[0].length === 0) {
            let next = re.lastIndex + 1;
            if (re.unicode || re.unicodeSets) {
              const hi = text.charCodeAt(re.lastIndex);
              const lo = text.charCodeAt(re.lastIndex + 1);
              if (hi >= 0xD800 && hi <= 0xDBFF && lo >= 0xDC00 && lo <= 0xDFFF) next = re.lastIndex + 2;
            }
            re.lastIndex = next;
          }
        }
        return JSON.stringify({ matches: out });
      } catch (e) {
        return JSON.stringify({ error: String(e && e.message ? e.message : e) });
      }
    }
    """#

    private init() {
        resetContext()
    }

    private func resetContext() {
        let c = JSContext()
        c?.exceptionHandler = { _, _ in }
        _ = c?.atelierEvaluate(Self.runtimeScript, timeout: 3.0)
        ctx = c
    }

    /// 用 JS RegExp 在 text 中查找匹配（UTF-16 NSRange 与 NSString 对齐）。
    func find(text: String, pattern: String, flags: String, maxMatches: Int) throws -> [JSRegexMatch] {
        lock.lock()
        defer { lock.unlock() }
        if ctx == nil { resetContext() }
        guard let c = ctx else { throw JSRegexError(message: "无法创建 JS 正则上下文") }
        c.setObject(text as NSString, forKeyedSubscript: "__atelierReText" as NSString)
        c.setObject(pattern as NSString, forKeyedSubscript: "__atelierRePattern" as NSString)
        c.setObject(flags as NSString, forKeyedSubscript: "__atelierReFlags" as NSString)
        c.setObject(NSNumber(value: max(1, min(maxMatches, maxMatchesLimit))), forKeyedSubscript: "__atelierReMax" as NSString)
        let raw = c.atelierEvaluate("__atelierJSRegexFind(__atelierReText, __atelierRePattern, __atelierReFlags, __atelierReMax)", timeout: 1.5)
        if let ex = c.exception {
            let msg = ex.toString() ?? "正则执行异常"
            c.exception = nil
            // 超时被 JSCore 终止后上下文可能处于不可复用状态，重建上下文。
            if msg.localizedCaseInsensitiveContains("timed out") || msg.localizedCaseInsensitiveContains("terminated") || raw == nil {
                resetContext()
                throw JSRegexError(message: "正则匹配超过 1.5 秒上限，已中止（请简化嵌套量词或缩短文本）")
            }
            throw JSRegexError(message: msg)
        }
        guard let str = raw?.toString(), let data = str.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            resetContext()
            throw JSRegexError(message: "正则匹配超过 1.5 秒上限或返回异常，已中止")
        }
        if let err = obj["error"] as? String, !err.isEmpty {
            throw JSRegexError(message: err)
        }
        let ns = text as NSString
        let items = obj["matches"] as? [[String: Any]] ?? []
        var out: [JSRegexMatch] = []
        out.reserveCapacity(items.count)
        for item in items {
            let loc = max(0, (item["index"] as? NSNumber)?.intValue ?? 0)
            let len = max(0, (item["length"] as? NSNumber)?.intValue ?? 0)
            guard loc <= ns.length, loc + len <= ns.length else { continue }
            let value = item["value"] as? String ?? ns.substring(with: NSRange(location: loc, length: len))
            let rawGroups = item["groups"] as? [Any] ?? []
            let groups: [String?] = rawGroups.map { v in
                if v is NSNull { return nil }
                return (v as? String) ?? String(describing: v)
            }
            var named: [String: String] = [:]
            if let rawNamed = item["named"] as? [String: Any] {
                for (k, v) in rawNamed {
                    if v is NSNull { continue }
                    if let s = v as? String { named[k] = s }
                }
            }
            out.append(JSRegexMatch(range: NSRange(location: loc, length: len), value: value, groups: groups, named: named))
        }
        return out
    }
}
