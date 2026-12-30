import Foundation
import JavaScriptCore

/// 酒馆提示词模板（EJS 风格，JavaScriptCore 执行）：
/// 补齐 CardTemplateEngine 手写解析器不支持的完整 JavaScript 语法——
/// `for` / `while` 循环、箭头函数、数组方法、模板字符串、对象/数组字面量、三元表达式等。
///
/// 标签语义与 EJS 对齐：
/// - `<% code %>` 执行 JavaScript 语句
/// - `<%= expr %>` / `<%- expr %>` 把表达式结果写入输出（为了提示词可读性，两者都不做 HTML 转义）
/// - `<%# comment %>` 注释
/// - `<%_` / `_%>` / `-%>` 空白裁剪
/// 可用的上下文：`stat_data`（MVU 变量树）、顶层变量、`variables`、`char`、`user`，
/// 以及 `getvar(path, default)` / `get_message_variable` / `_.get(obj, path, def)`。
///
/// 只做模板渲染，不暴露网络、文件或宿主能力；任何异常都会返回 nil，由调用方回退到手写安全解析器。
enum PromptTemplateEngine {
    /// 渲染模板；模板不含 `<%` 时原样返回；JS 执行失败返回 nil（调用方应回退 CardTemplateEngine）。
    static func render(
        _ template: String,
        statData: [String: Any],
        variables: [String: String],
        charName: String = "",
        userName: String = ""
    ) -> String? {
        guard template.contains("<%") else { return template }
        let fnSource = compile(template)
        guard let context = JSContext() else { return nil }
        var exceptionText: String?
        context.exceptionHandler = { _, value in
            exceptionText = value?.toString() ?? "JavaScript 异常"
        }
        _ = context.atelierEvaluate("var console = { log: function(){}, info: function(){}, warn: function(){}, error: function(){}, debug: function(){} };")
        guard context.atelierEvaluate("var __atelierTpl = " + fnSource) != nil, exceptionText == nil else { return nil }
        var ctx: [String: Any] = [:]
        for (k, v) in statData where ctx[k] == nil { ctx[k] = v }
        for (k, v) in variables where ctx[k] == nil { ctx[k] = v }
        ctx["stat_data"] = sanitizeJSON(statData)
        ctx["variables"] = variables
        ctx["char"] = charName
        ctx["user"] = userName
        ctx["charName"] = charName
        ctx["userName"] = userName
        guard let data = try? JSONSerialization.data(withJSONObject: sanitizeJSON(ctx), options: []),
              let json = String(data: data, encoding: .utf8) else { return nil }
        guard let value = context.atelierEvaluate("__atelierTpl(\(json))") else { return nil }
        if let err = exceptionText, !err.isEmpty { return nil }
        guard !value.isUndefined, !value.isNull else { return nil }
        return value.toString()
    }

    /// 带兜底的渲染入口：JS 引擎失败时退回 CardTemplateEngine 的安全子集。
    static func renderWithFallback(
        _ text: String,
        statData: [String: Any],
        variables: [String: String],
        charName: String = "",
        userName: String = ""
    ) -> String {
        if text.contains("<%"), let rendered = render(text, statData: statData, variables: variables, charName: charName, userName: userName) {
            return rendered
        }
        return CardTemplateEngine.render(text, statData: statData, variables: variables)
    }

    /// 把模板编译成 `(function(__ctx){ ... return __o.join(''); })` 形式的 JS 函数源码。
    static func compile(_ template: String) -> String {
        let chars = Array(template)
        var body = ""
        var pending = ""
        var i = 0

        func flushText() {
            guard !pending.isEmpty else { return }
            body += "__o.push(\(jsString(pending)));\n"
            pending = ""
        }
        func trimPendingTrailingWhitespace() {
            while let last = pending.last, last.isWhitespace { pending.removeLast() }
        }

        while i < chars.count {
            if chars[i] == "<" && i + 1 < chars.count && chars[i + 1] == "%" {
                // `<%%` 是字面量 `<%`
                if i + 2 < chars.count && chars[i + 2] == "%" {
                    pending.append("<%")
                    i += 3
                    continue
                }
                i += 2
                var openTrim = false
                if i < chars.count, chars[i] == "_" { openTrim = true; i += 1 }
                var kind = "code"
                if i < chars.count, chars[i] == "=" { kind = "output"; i += 1 }
                else if i < chars.count, chars[i] == "-" { kind = "raw"; i += 1 }
                else if i < chars.count, chars[i] == "#" { kind = "comment"; i += 1 }
                let contentStart = i
                while i + 1 < chars.count, !(chars[i] == "%" && chars[i + 1] == ">") { i += 1 }
                guard i + 1 < chars.count else {
                    // 未闭合标签：余下内容按普通文本处理
                    pending.append("<%")
                    pending.append(String(chars[(i + 1 < chars.count ? contentStart : contentStart - 1)...]))
                    i = chars.count
                    break
                }
                var contentEnd = i
                var closeTrim = false
                var closeNewline = false
                if contentEnd > contentStart, chars[contentEnd - 1] == "_" { closeTrim = true; contentEnd -= 1 }
                else if contentEnd > contentStart, chars[contentEnd - 1] == "-" { closeNewline = true; contentEnd -= 1 }
                let content = String(chars[contentStart..<contentEnd])
                i += 2
                if openTrim { trimPendingTrailingWhitespace() }
                if closeTrim {
                    while i < chars.count, chars[i].isWhitespace { i += 1 }
                } else if closeNewline {
                    if i < chars.count, chars[i] == "\n" { i += 1 }
                    else if i < chars.count, chars[i] == "\r" {
                        i += 1
                        if i < chars.count, chars[i] == "\n" { i += 1 }
                    }
                }
                switch kind {
                case "comment":
                    continue
                case "output", "raw":
                    flushText()
                    let expr = content.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty { body += "__o.push(__s(\(expr)));\n" }
                default:
                    flushText()
                    if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        body += content + "\n"
                    }
                }
                continue
            }
            pending.append(chars[i])
            i += 1
        }
        flushText()

        return """
        (function(__ctx){
          var __o = [];
          var __hasOwn = Object.prototype.hasOwnProperty;
          function __s(v){
            if (v === undefined || v === null) return '';
            if (typeof v === 'object') { try { return JSON.stringify(v); } catch (e) { return String(v); } }
            return String(v);
          }
          function __pathGet(obj, path){
            if (obj === undefined || obj === null) return undefined;
            path = String(path == null ? '' : path);
            if (__hasOwn.call(obj, path)) return obj[path];
            var segs = path.replace(/\\[(\\d+)\\]/g, '.$1').split(/[./]/).filter(function(x){ return x !== ''; });
            var cur = obj;
            for (var i = 0; i < segs.length; i++) {
              if (cur === undefined || cur === null) return undefined;
              cur = cur[segs[i]];
            }
            return cur;
          }
          function getvar(path, def){
            path = String(path == null ? '' : path).trim();
            if (path === 'stat_data') return __ctx.stat_data;
            if (path.indexOf('stat_data.') === 0 || path.indexOf('stat_data/') === 0) return __pathGet(__ctx.stat_data, path.slice(10));
            if (path.indexOf('variables.') === 0) return __pathGet(__ctx.variables, path.slice(10));
            var a = __pathGet(__ctx.stat_data, path);
            if (a !== undefined) return a;
            var b = __pathGet(__ctx.variables, path);
            if (b !== undefined) return b;
            if (__hasOwn.call(__ctx, path)) return __ctx[path];
            return def !== undefined ? def : undefined;
          }
          var get_message_variable = getvar;
          var getglobalvar = getvar;
          var getlocalvar = getvar;
          var _ = {
            get: function(obj, path, def){ var v = __pathGet(obj, path); return v === undefined ? def : v; },
            has: function(obj, path){ return __pathGet(obj, path) !== undefined; },
            map: function(arr, fn){ try { return Array.isArray(arr) ? arr.map(fn) : []; } catch (e) { return []; } },
            filter: function(arr, fn){ try { return Array.isArray(arr) ? arr.filter(fn) : []; } catch (e) { return []; } },
            join: function(arr, sep){ try { return Array.isArray(arr) ? arr.join(sep) : ''; } catch (e) { return ''; } },
            keys: function(obj){ try { return obj && typeof obj === 'object' ? Object.keys(obj) : []; } catch (e) { return []; } },
            values: function(obj){ try { return obj && typeof obj === 'object' ? Object.values(obj) : []; } catch (e) { return []; } }
          };
          with (__ctx) {
        \(body)
          }
          return __o.join('');
        })
        """
    }

    private static func jsString(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s]),
           let str = String(data: data, encoding: .utf8) {
            return String(str.dropFirst().dropLast())
        }
        return "\"\""
    }

    /// 把 Swift 侧任意值转成 JSONSerialization 可稳定编码的对象。
    private static func sanitizeJSON(_ value: Any) -> Any {
        if value is NSNull { return value }
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n }
        if let b = value as? Bool { return b }
        if let d = value as? Double { return d }
        if let i = value as? Int { return i }
        if let arr = value as? [Any] { return arr.map { sanitizeJSON($0) } }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict { out[k] = sanitizeJSON(v) }
            return out
        }
        if let arr = value as? [MvuValue] { return arr.map { sanitizeJSON($0.anyValue) } }
        return String(describing: value)
    }
}
