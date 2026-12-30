import SwiftUI
import WebKit
import AppKit

// MARK: - 酒馆助手脚本库（酒馆助手 JS-Slash-Runner 的脚本 JSON 导入/持久化）

struct STHelperScript: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var content: String
    var enabled: Bool = true
    /// 若该脚本来自角色卡内嵌的酒馆助手脚本库（extensions.tavern_helper），记录来源角色卡 id。
    var sourceCardId: String? = nil
}

enum STHelperScriptCodec {
    static let fileName = "tavern_helper_scripts.json"

    static func fileURL(in dataDirectory: URL) -> URL {
        dataDirectory.appendingPathComponent(fileName)
    }

    static func load(from dataDirectory: URL) -> [STHelperScript] {
        guard let data = try? Data(contentsOf: fileURL(in: dataDirectory)),
              let list = parseStored(data) else { return [] }
        return list
    }

    static func save(_ scripts: [STHelperScript], to dataDirectory: URL) {
        let dicts: [[String: Any]] = scripts.map { item -> [String: Any] in
            var d: [String: Any] = ["id": item.id, "name": item.name, "content": item.content, "enabled": item.enabled]
            if let cid = item.sourceCardId, !cid.isEmpty { d["sourceCardId"] = cid }
            return d
        }
        guard let data = try? JSONSerialization.data(withJSONObject: dicts, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: fileURL(in: dataDirectory), options: .atomic)
    }

    private static func parseStored(_ data: Data) -> [STHelperScript]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var arr: [[String: Any]] = []
        if let list = obj as? [[String: Any]] { arr = list }
        else if let dict = obj as? [String: Any], let list = dict["scripts"] as? [[String: Any]] { arr = list }
        return arr.compactMap { item in
            guard let content = item["content"] as? String, !content.isEmpty else { return nil }
            let name = (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "未命名脚本"
            let id = (item["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "sths-\(abs((name + content).hashValue))"
            let enabled = (item["enabled"] as? Bool) ?? true
            let source = (item["sourceCardId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return STHelperScript(id: id, name: name, content: content, enabled: enabled, sourceCardId: source)
        }
    }

    /// 解析酒馆助手导出的脚本库 JSON：顶层数组，或 `{ scripts: [...] }`，或单个 `{ type:"script", content, name }`。
    /// 条目里的 `type` 如果不是 "script"（例如全局设置/变量条目）会被跳过。
    static func parseImport(_ data: Data) -> [STHelperScript]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var items: [[String: Any]] = []
        if let list = obj as? [[String: Any]] { items = list }
        else if let dict = obj as? [String: Any] {
            if let list = dict["scripts"] as? [[String: Any]] { items = list }
            else if dict["content"] != nil { items = [dict] }
            else { return nil }
        }
        var out: [STHelperScript] = []
        for (idx, item) in items.enumerated() {
            if let type = item["type"] as? String, type != "script" { continue }
            guard let content = item["content"] as? String, !content.isEmpty else { continue }
            let name = (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "脚本 \(idx + 1)"
            let enabled = (item["enabled"] as? Bool) ?? true
            let id = (item["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "sths-\(UUID().uuidString.lowercased().prefix(8))"
            out.append(STHelperScript(id: id, name: name, content: content, enabled: enabled))
        }
        return out.isEmpty ? nil : out
    }

    /// 解析角色卡 extensions.tavern_helper（酒馆助手 / JS-Slash-Runner 随卡脚本库）里的脚本。
    /// 兼容 `{ scripts: [...] }`、`{ scripts: { id: {...} } }` 与顶层数组；返回已去空的脚本列表（不含稳定 id，由调用方生成）。
    static func scripts(fromCardJSON json: String, cardId: String) -> [STHelperScript] {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var items: [[String: Any]] = []
        if let arr = obj as? [[String: Any]] { items = arr }
        else if let dict = obj as? [String: Any] {
            if let arr = dict["scripts"] as? [[String: Any]] { items = arr }
            else if let map = dict["scripts"] as? [String: [String: Any]] {
                for key in map.keys.sorted() { items.append(map[key] ?? [:]) }
            } else if dict["content"] != nil { items = [dict] }
        }
        var out: [STHelperScript] = []
        for (idx, item) in items.enumerated() {
            if let type = item["type"] as? String, type != "script" { continue }
            guard let content = item["content"] as? String, !content.isEmpty else { continue }
            let name = (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "角色卡脚本 \(idx + 1)"
            let enabled = (item["enabled"] as? Bool) ?? true
            out.append(STHelperScript(id: "sths-\(cardId)-\(idx)", name: name, content: content, enabled: enabled, sourceCardId: cardId))
        }
        return out
    }
}

extension Store {
    /// 把某张角色卡内嵌的酒馆助手脚本合并进本地脚本库（按稳定 id 去重，已存在则跳过）。返回新增数量。
    @discardableResult
    func importTavernHelperScriptsFromCard(_ card: CharacterCard, notice: Bool = true) -> Int {
        guard !card.externalTavernHelperJSON.isEmpty else { return 0 }
        let incoming = STHelperScriptCodec.scripts(fromCardJSON: card.externalTavernHelperJSON, cardId: card.id)
        guard !incoming.isEmpty else { return 0 }
        var existing = STHelperScriptCodec.load(from: dataDirectory)
        let haveIds = Set(existing.map(\.id))
        var added = 0
        for item in incoming where !haveIds.contains(item.id) {
            existing.append(item)
            added += 1
        }
        if added > 0 {
            STHelperScriptCodec.save(existing, to: dataDirectory)
            if notice {
                extensionRuntimeNotice = "已从角色卡「\(card.name)」导入 \(added) 个酒馆助手脚本（设置 → 扩展 → 酒馆扩展 里查看和运行）。"
            }
        }
        return added
    }

    /// 扫描本地全部角色卡，导入其中内嵌的酒馆助手脚本。返回新增数量。
    @discardableResult
    func importTavernHelperScriptsFromAllCards() -> Int {
        var total = 0
        for card in characters where !card.externalTavernHelperJSON.isEmpty {
            total += importTavernHelperScriptsFromCard(card, notice: false)
        }
        if total > 0 {
            extensionRuntimeNotice = "已从角色卡导入 \(total) 个酒馆助手脚本（设置 → 扩展 → 酒馆扩展 里查看和运行）。"
        } else {
            extensionRuntimeNotice = "没有发现新的酒馆助手脚本（已导入过的会跳过）。"
        }
        return total
    }
}

// MARK: - 沙盒模型（隔离 WKWebView + 原生 postMessage 桥）

@MainActor
final class STScriptSandboxModel: NSObject, ObservableObject, WKScriptMessageHandler {
    @Published var logs: [String] = []
    @Published var isReady = false
    @Published var runningName: String? = nil

    weak var webView: WKWebView?
    /// 由 Store 在载入时注入的宿主桥（同步返回 JSON 字符串）
    var host: ((String, String) -> String)?

    private var pendingSnapshot: String = "{}"

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // P2-06：仅接受主 frame、且来自本地 about:blank 文档的桥消息；脚本内嵌第三方 iframe 无法调宿主。
        guard let wv = webView, message.webView === wv, message.frameInfo.isMainFrame else { return }
        let origin = message.frameInfo.securityOrigin
        let originHost = origin.host.lowercased()
        let scheme = origin.protocol.lowercased()
        guard originHost.isEmpty || originHost == "localhost", scheme.isEmpty || scheme == "about" || scheme == "file" else { return }
        guard let body = message.body as? [String: Any], let op = body["op"] as? String else { return }
        switch op {
        case "log":
            let text = (body["payload"] as? String) ?? ""
            if !text.isEmpty { appendLog(text) }
        case "ready":
            isReady = true
            pushSnapshot()
        case "done":
            runningName = nil
        case "host":
            guard let payload = body["payload"] as? [String: Any] else { return }
            let reqId = (payload["reqId"] as? String) ?? ""
            let hostOp = (payload["op"] as? String) ?? ""
            let args = (payload["args"] as? String) ?? "{}"
            let result = host?(hostOp, args) ?? "{}"
            let lit = Self.jsLiteral(result)
            let idLit = Self.jsLiteral(reqId)
            DispatchQueue.main.async { [weak self] in
                self?.webView?.evaluateJavaScript("window.__atelierResolve(\(idLit), \(lit));", completionHandler: nil)
            }
        default:
            break
        }
    }

    func appendLog(_ text: String) {
        logs.append(text)
        if logs.count > 200 { logs.removeFirst(logs.count - 200) }
    }

    static func jsLiteral(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s]),
           let str = String(data: data, encoding: .utf8) {
            return String(str.dropFirst().dropLast())
        }
        return "\"\""
    }

    func prepare(store: Store) {
        host = store.makeSTHostHandler()
        let snapshot = buildSnapshot(store: store)
        if let data = try? JSONSerialization.data(withJSONObject: snapshot),
           let json = String(data: data, encoding: .utf8) {
            pendingSnapshot = json
        } else {
            pendingSnapshot = "{}"
        }
        logs.removeAll()
        isReady = false
        if let wv = webView {
            wv.loadHTMLString(STScriptSandboxHarness.html, baseURL: nil)
        }
    }

    private func pushSnapshot() {
        let lit = Self.jsLiteral(pendingSnapshot)
        webView?.evaluateJavaScript("window.__atelierSetSnapshot(\(lit));", completionHandler: nil)
    }

    private func buildSnapshot(store: Store) -> [String: Any] {
        let varsJSON = store.handleSTHostOp("vars.get", argsJSON: "{}")
        let vars = (varsJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["variables"] ?? [:]
        let msgsJSON = store.handleSTHostOp("chat.getMessages", argsJSON: "{}")
        let msgs = (msgsJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["messages"] ?? []
        let wbJSON = store.handleSTHostOp("worldbook.get", argsJSON: "{}")
        let wb = (wbJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["entries"] ?? []
        let charJSON = store.handleSTHostOp("char.data", argsJSON: "{}")
        let charData = (charJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        let rules: [[String: Any]] = store.resolvedRegexRules(for: store.currentSession).map { r in
            ["name": r.name, "pattern": r.pattern, "flags": r.flags, "replacement": r.replacement,
             "enabled": r.enabled, "scope": r.scope, "runOnPrompt": r.runOnPrompt, "runOnDisplay": r.runOnDisplay,
             "placements": r.placements, "minDepth": r.minDepth ?? -1, "maxDepth": r.maxDepth ?? -1]
        }
        return [
            "variables": vars, "messages": msgs, "worldbook": wb,
            "char": charData["char"] ?? [:], "userName": charData["userName"] ?? "",
            "charName": charData["charName"] ?? "", "regexRules": rules
        ]
    }

    func run(script: STHelperScript) {
        guard isReady else { appendLog("沙盒尚未就绪，请稍候。"); return }
        runningName = script.name
        logs.removeAll()
        let nameLit = Self.jsLiteral(script.name)
        let contentLit = Self.jsLiteral(script.content)
        webView?.evaluateJavaScript("window.__atelierRunScript(\(nameLit), \(contentLit));", completionHandler: nil)
    }
}

// MARK: - WKWebView 容器（非持久数据存储，独立进程）

struct STScriptWebView: NSViewRepresentable {
    @ObservedObject var model: STScriptSandboxModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let ucc = WKUserContentController()
        ucc.add(model, name: "atelier")
        config.userContentController = ucc
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.setValue(false, forKey: "drawsBackground")
        wv.navigationDelegate = context.coordinator
        model.webView = wv
        return wv
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let model: STScriptSandboxModel
        init(model: STScriptSandboxModel) { self.model = model }

        // P2-06：沙盒页面禁止任何页面级跳转/外部导航，只允许初始 about:blank 文档。
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            let scheme = url.scheme?.lowercased() ?? ""
            let host = url.host?.lowercased() ?? ""
            if scheme == "about" || (scheme == "data" && navigationAction.navigationType == .other) {
                decisionHandler(.allow)
            } else if navigationAction.navigationType == .other && host.isEmpty {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}

// MARK: - 沙盒页面（HTML + JS shim）

enum STScriptSandboxHarness {
    static let html: String = #"""
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'">
<style>
  :root { color-scheme: light dark; }
  body { font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; margin: 0; padding: 12px; background: transparent; color: CanvasText; font-size: 13px; }
  #atelier-stage { min-height: 20px; }
  .atelier-hint { opacity: .65; font-size: 12px; }
  .atelier-card { border: 1px solid rgba(128,128,128,.35); border-radius: 10px; padding: 10px 12px; margin-bottom: 8px; }
  .atelier-bar { height: 8px; border-radius: 4px; background: rgba(128,128,128,.25); overflow: hidden; }
  .atelier-bar > i { display: block; height: 100%; background: #3b82f6; }
</style>
</head>
<body>
<div id="atelier-stage"></div>
<script>
(function(){
  var __stSnapshot = { variables: {}, messages: [], worldbook: [], char: {}, userName: '', charName: '', regexRules: [] };
  var __localVariables = {};
  var __pending = {};
  var __seq = 0;
  var __emitter = {};

  function post(op, payload) {
    try { window.webkit.messageHandlers.atelier.postMessage({ op: op, payload: payload }); } catch (e) {}
  }
  function log(text) { post('log', String(text == null ? '' : text)); }
  function clone(x) { try { return JSON.parse(JSON.stringify(x)); } catch (e) { return x; } }

  window.__atelierSetSnapshot = function(json) {
    try { __stSnapshot = JSON.parse(json || '{}'); __localVariables = clone(__stSnapshot.variables || {}); }
    catch (e) { log('快照解析失败：' + e); }
    if (__localVariables.stat_data === undefined) __localVariables.stat_data = {};
    const stage = document.getElementById('atelier-stage');
    if (stage && !stage.getAttribute('data-ready')) {
      stage.setAttribute('data-ready', '1');
      stage.innerHTML = '<div class="atelier-hint">沙盒已就绪 · 可以在上方选择脚本后点击「运行」</div>';
    }
    post('ready', {});
  };

  window.__atelierResolve = function(reqId, resultJSON) {
    const fn = __pending[reqId];
    if (!fn) return;
    delete __pending[reqId];
    try { fn(JSON.parse(resultJSON || 'null')); } catch (e) { fn(null); }
  };
  function hostCall(op, args) {
    return new Promise(function(resolve) {
      const reqId = 'r' + (++__seq);
      __pending[reqId] = resolve;
      const argsStr = JSON.stringify(args == null ? {} : args);
      if (!(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.atelier)) {
        delete __pending[reqId]; resolve(null); return;
      }
      post('host', { reqId: reqId, op: op, args: argsStr });
    });
  }

  function pathGet(obj, path) {
    if (obj === undefined || obj === null) return undefined;
    path = String(path == null ? '' : path);
    if (Object.prototype.hasOwnProperty.call(obj, path)) return obj[path];
    const segs = path.replace(/\[(\d+)\]/g, '.$1').split(/[./]/).filter(function(x){ return x !== ''; });
    let cur = obj;
    for (let i = 0; i < segs.length; i++) { if (cur == null) return undefined; cur = cur[segs[i]]; }
    return cur;
  }
  function macroResolve(text) {
    return String(text == null ? '' : text)
      .replace(/\{\{char\}\}/gi, __stSnapshot.charName || '角色')
      .replace(/\{\{user\}\}/gi, __stSnapshot.userName || '玩家')
      .replace(/\{\{getvar::([^}]+)\}\}/gi, function(_, p) {
        const v = pathGet(__localVariables, String(p).trim());
        return v === undefined || v === null ? '' : String(v);
      });
  }
  function taRegex(text, placement, options) {
    let s = String(text == null ? '' : text);
    const pl = placement == null ? 2 : placement;
    const isMd = !options || options.isMarkdown !== false;
    (__stSnapshot.regexRules || []).forEach(function(r) {
      if (!r || !r.enabled || !r.pattern) return;
      const placements = (r.placements && r.placements.length) ? r.placements : null;
      if (placements && placements.indexOf(pl) < 0) return;
      if (isMd && r.runOnDisplay === false) return;
      if (!isMd && r.runOnPrompt === false) return;
      try {
        const re = new RegExp(r.pattern, r.flags || '');
        s = s.replace(re, r.replacement == null ? '' : r.replacement);
      } catch (e) {}
    });
    return s;
  }

  const TavernHelper = {
    getVariables: function() { return clone(__localVariables); },
    replaceVariables: function(vars) {
      if (vars && typeof vars === 'object') { __localVariables = clone(vars); hostCall('vars.set', { variables: vars }); }
      return true;
    },
    updateVariablesWith: function(updater) {
      const next = typeof updater === 'function' ? updater(TavernHelper.getVariables()) : TavernHelper.getVariables();
      TavernHelper.replaceVariables(next);
      return next;
    },
    getChatMessages: function(range) {
      let list = clone(__stSnapshot.messages || []);
      if (typeof range === 'number') list = list.slice(-Math.max(0, range));
      else if (typeof range === 'string' && /^\d+-\d+$/.test(range)) {
        const p = range.split('-').map(function(x){ return parseInt(x, 10); });
        list = list.filter(function(m){ return m.message_id >= p[0] && m.message_id <= p[1]; });
      }
      return list;
    },
    setChatMessages: function(msgs) { return hostCall('chat.setMessages', { messages: msgs || [] }); },
    createChatMessages: function(msgs) { return hostCall('chat.createMessages', { messages: msgs || [] }); },
    deleteChatMessages: function(ids) { return hostCall('chat.deleteMessages', { ids: ids || [] }); },
    getWorldbook: function(name) {
      let list = clone(__stSnapshot.worldbook || []);
      if (typeof name === 'string' && name) list = list.filter(function(e){ return e.book === name; });
      return list;
    },
    replaceWorldbook: function(entries) { return hostCall('worldbook.replace', { entries: entries || [] }); },
    triggerSlash: function(cmd) { return hostCall('slash.run', { command: String(cmd == null ? '' : cmd) }).then(function(r){ return r ? (r.output || r.error || '') : ''; }); },
    formatAsTavernRegexedString: function(text, placement, options) { return taRegex(text, placement, options); },
    substitudeMacros: function(text) { return macroResolve(text); },
    substituteMacros: function(text) { return macroResolve(text); },
    getCharData: function() { return clone(__stSnapshot.char || {}); },
    getCurrentCharName: function() { return __stSnapshot.charName || '角色'; },
    getUserName: function() { return __stSnapshot.userName || '玩家'; },
    getCharacterNames: function() { return __stSnapshot.char && __stSnapshot.char.name ? [__stSnapshot.char.name] : []; },
    eventOn: function(event, fn) { if (typeof fn === 'function') { (__emitter[event] = __emitter[event] || []).push(fn); } return { stop: function(){ TavernHelper.eventOff(event, fn); } }; },
    eventOnce: function(event, fn) { const w = function(){ TavernHelper.eventOff(event, w); return fn.apply(null, arguments); }; return TavernHelper.eventOn(event, w); },
    eventOff: function(event, fn) { if (!__emitter[event]) return; __emitter[event] = __emitter[event].filter(function(h){ return h !== fn; }); },
    eventEmit: function(event) {
      const args = Array.prototype.slice.call(arguments, 1);
      (__emitter[event] || []).slice().forEach(function(fn) { try { fn.apply(null, args); } catch (e) { log(String(e)); } });
    },
    getButtonEvent: function() { return {}; }
  };

  window.TavernHelper = TavernHelper;
  window.getVariables = TavernHelper.getVariables;
  window.replaceVariables = TavernHelper.replaceVariables;
  window.updateVariablesWith = TavernHelper.updateVariablesWith;
  window.getChatMessages = TavernHelper.getChatMessages;
  window.setChatMessages = TavernHelper.setChatMessages;
  window.createChatMessages = TavernHelper.createChatMessages;
  window.deleteChatMessages = TavernHelper.deleteChatMessages;
  window.getWorldbook = TavernHelper.getWorldbook;
  window.triggerSlash = TavernHelper.triggerSlash;
  window.formatAsTavernRegexedString = TavernHelper.formatAsTavernRegexedString;
  window.substitudeMacros = TavernHelper.substitudeMacros;
  window.substituteMacros = TavernHelper.substitudeMacros;
  window.getCharData = TavernHelper.getCharData;
  window.getCurrentCharName = TavernHelper.getCurrentCharName;
  window.getUserName = TavernHelper.getUserName;
  window.eventOn = TavernHelper.eventOn;
  window.eventEmit = TavernHelper.eventEmit;
  window.eventOff = TavernHelper.eventOff;
  window.__atelierHostCall = hostCall;

  window.__atelierRunScript = async function(name, content) {
    try {
      log('▶ 运行脚本：' + name);
      const runner = new Function('"use strict"; return (async function(){\n' + content + '\n})();');
      await runner();
      log('✔ 脚本执行完成：' + name);
    } catch (e) {
      log('✘ 脚本错误：' + (e && e.message ? e.message : String(e)));
    } finally {
      post('done', { name: name });
    }
  };
})();
</script>
</body>
</html>
"""#
}

// MARK: - 酒馆助手脚本无界面运行器（JavaScriptCore，事件自动运行，不创建 WebView）

/// 在 JavaScriptCore 里一次性执行一条酒馆助手脚本：复用酒馆扩展的兼容层 bootstrap（TavernHelper / document shim / eventSource），
/// 宿主桥直接接到 Store。适合「会话切换 / 回复完成时运行已启用脚本」这类不依赖真实 DOM 的自动化。
@MainActor
private final class STHelperScriptSession {
    let ctx: JSContext
    let signature: String
    var exceptionText: String?
    var initError: String
    var initLogs: [String]
    var deliveredInitLogs = false

    init(script: STHelperScript, store: Store, signature: String) {
        let context = JSContext()!
        self.ctx = context
        self.signature = signature
        var exc: String?
        context.exceptionHandler = { _, v in exc = v?.toString() ?? "JavaScript 异常" }
        let hostBlock: @convention(block) (String, String) -> String = { op, args in
            MainActor.assumeIsolated { store.handleSTHostOp(op, argsJSON: args) }
        }
        context.setObject(unsafeBitCast(hostBlock, to: AnyObject.self), forKeyedSubscript: "__stNativeHost" as NSString)
        _ = context.atelierEvaluate(STExtensionJSRuntime.bootstrap)
        if let evData = try? JSONSerialization.data(withJSONObject: STExtensionJSRuntime.eventTypes),
           let evJSON = String(data: evData, encoding: .utf8) {
            _ = context.atelierEvaluate("__stSetEvents(\(STHelperScriptJSRunner.jsLiteral(evJSON)));")
        }
        _ = context.atelierEvaluate("""
        globalThis.__atelierHelperLogs = [];
        globalThis.console = (function(){
          function mk(level){ return function(){ try { globalThis.__atelierHelperLogs.push(level + ': ' + Array.prototype.slice.call(arguments).map(function(x){ return typeof x === 'string' ? x : (function(){ try { return JSON.stringify(x); } catch(e) { return String(x); } })(); }).join(' ')); } catch(e) {} }; }
          return { log: mk('log'), info: mk('info'), warn: mk('warn'), error: mk('error'), debug: mk('debug') };
        })();
        """)
        let transformed = STExtensionJSRuntime.preprocess(source: script.content)
        let wrapped = "globalThis.__atelierScriptDone = false; globalThis.__atelierScriptError = '';\ntry {\n" + transformed + "\n;globalThis.__atelierScriptDone = true; } catch (__atelierScriptErr) { globalThis.__atelierScriptError = String(__atelierScriptErr && __atelierScriptErr.message ? (__atelierScriptErr.name ? __atelierScriptErr.name + ': ' : '') + __atelierScriptErr.message : __atelierScriptErr); globalThis.__atelierScriptDone = true; }"
        _ = context.atelierEvaluate(wrapped)
        let evalErr = (context.atelierEvaluate("globalThis.__atelierScriptError || ''")?.toString() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let done = context.atelierEvaluate("globalThis.__atelierScriptDone === true")?.toBool() ?? false
        if !evalErr.isEmpty {
            self.initError = evalErr
        } else if done {
            self.initError = ""
        } else {
            self.initError = exc ?? "脚本未能执行"
        }
        self.exceptionText = exc
        self.initLogs = Self.readLogs(from: context)
    }

    static func readLogs(from ctx: JSContext) -> [String] {
        let logsRaw = (ctx.atelierEvaluate("JSON.stringify(globalThis.__atelierHelperLogs || [])")?.toString() ?? "[]")
        if let d = logsRaw.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: d) as? [String] { return arr }
        return []
    }

    func dispatch(event: String?, payload: [String: Any]) -> (ok: Bool, logs: [String], error: String) {
        var err = initError
        var logs: [String] = []
        if err.isEmpty, let event {
            // P1-10：长期 JSContext 只派发事件，不再重复执行脚本顶层；先清空上次错误与日志。
            _ = ctx.atelierEvaluate("globalThis.__atelierScriptError = '';")
            var payloadJSON = "{}"
            if JSONSerialization.isValidJSONObject(payload),
               let pd = try? JSONSerialization.data(withJSONObject: payload),
               let ps = String(data: pd, encoding: .utf8) { payloadJSON = ps }
            let evLit = STHelperScriptJSRunner.jsLiteral(event)
            let pLit = STHelperScriptJSRunner.jsLiteral(payloadJSON)
            _ = ctx.atelierEvaluate("try { __stDispatch(\(evLit), \(pLit)); } catch (__evtErr) { globalThis.__atelierScriptError = String(__evtErr && __evtErr.message ? __evtErr.message : __evtErr); }")
            let evalErr = (ctx.atelierEvaluate("globalThis.__atelierScriptError || ''")?.toString() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !evalErr.isEmpty { err = "\(event) 事件处理出错：\(evalErr)" }
        }
        logs = Self.readLogs(from: ctx)
        if !deliveredInitLogs {
            deliveredInitLogs = true
            if !initLogs.isEmpty { logs = initLogs + logs }
        }
        // 清空日志，供下一次事件使用。
        _ = ctx.atelierEvaluate("globalThis.__atelierHelperLogs = [];")
        return (err.isEmpty, logs, err)
    }
}

@MainActor
enum STHelperScriptJSRunner {
    private static var sessions: [String: STHelperScriptSession] = [:]

    static func jsLiteral(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s]),
           let str = String(data: data, encoding: .utf8) {
            return String(str.dropFirst().dropLast())
        }
        return "\"\""
    }

    /// P1-10：脚本内容/名称/开关变化时重新创建 JSContext；否则复用长期上下文保留注册的监听器与脚本状态。
    static func signature(for script: STHelperScript) -> String {
        var h: UInt64 = 1469598103934665603
        for b in script.content.utf8 { h ^= UInt64(b); h = h &* 1099511628211 }
        for b in script.name.utf8 { h ^= UInt64(b); h = h &* 1099511628211 }
        return "\(script.content.utf8.count)-\(h)-\(script.enabled ? 1 : 0)"
    }

    static func pruneCache(keeping ids: Set<String>) {
        sessions = sessions.filter { ids.contains($0.key) }
    }

    static func run(_ script: STHelperScript, store: Store, event: String? = nil, payload: [String: Any] = [:]) -> (ok: Bool, logs: [String], error: String) {
        let sig = signature(for: script)
        if let cached = sessions[script.id], cached.signature == sig {
            return cached.dispatch(event: event, payload: payload)
        }
        let session = STHelperScriptSession(script: script, store: store, signature: sig)
        sessions[script.id] = session
        return session.dispatch(event: event, payload: payload)
    }
}

/// 会话切换 / 回复完成时的自动运行器（默认关闭，开关存 UserDefaults：atelier.stScriptAutoRun）。
@MainActor
final class STScriptAutoRunner: ObservableObject {
    static let shared = STScriptAutoRunner()
    static let enabledKey = "atelier.stScriptAutoRun"
    @Published var logs: [String] = []

    /// P1-10：默认开启（与酒馆助手预期一致）；用户仍可在设置中关闭。
    var isEnabled: Bool {
        let d = UserDefaults.standard
        if d.object(forKey: Self.enabledKey) == nil { return true }
        return d.bool(forKey: Self.enabledKey)
    }

    func append(_ line: String) {
        logs.append(line)
        if logs.count > 80 { logs.removeFirst(logs.count - 80) }
    }

    /// 只运行「已启用」的脚本；逐个在独立 JavaScriptCore 上下文中执行，互不影响。
    func run(event: String, store: Store) {
        guard isEnabled else {
            STHelperScriptJSRunner.pruneCache(keeping: [])
            return
        }
        let allScripts = STHelperScriptCodec.load(from: store.dataDirectory)
        let scripts = allScripts.filter { $0.enabled }
        // P1-10：脚本删除/禁用/改名换内容后清理缓存的长期 JSContext。
        STHelperScriptJSRunner.pruneCache(keeping: Set(scripts.map { $0.id }))
        guard !scripts.isEmpty else { return }
        let stamp: String = {
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: Date())
        }()
        let payload = store.stEventBasePayload()
        for script in scripts {
            let res = STHelperScriptJSRunner.run(script, store: store, event: event, payload: payload)
            let head = "\(stamp) [\(event)] \(script.name)：\(res.ok ? "完成" : "出错")"
            append(head)
            for line in res.logs.prefix(4) { append("    " + line) }
            if !res.ok, !res.error.isEmpty { append("    错误：" + String(res.error.prefix(300))) }
        }
    }
}

// MARK: - 设置页：酒馆扩展 + 酒馆助手脚本沙盒

struct STCompatCards: View {
    @EnvironmentObject var store: Store
    @AppStorage("atelier.stScriptSandboxEnabled") private var sandboxEnabled = false
    @AppStorage(STScriptAutoRunner.enabledKey) private var autoRunEnabled = true
    @StateObject private var sandbox = STScriptSandboxModel()
    @ObservedObject private var autoRunner = STScriptAutoRunner.shared
    @State private var scripts: [STHelperScript] = []
    @State private var importNotice = ""
    @State private var selectedId: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            installCard
            sandboxCard
            legacyListCard
        }
        .onAppear { scripts = STHelperScriptCodec.load(from: store.dataDirectory); if selectedId.isEmpty { selectedId = scripts.first?.id ?? "" } }
    }

    // MARK: 安装酒馆扩展（manifest.json / zip）

    private var installCard: some View {
        SettingsCard("SillyTavern 扩展兼容（manifest.json）", subtitle: "支持导入 SillyTavern 扩展目录 / zip：解析 manifest.json，在 JavaScriptCore 中运行并接入真实宿主能力（变量、消息、世界书、斜杠命令、正则、宏）。提示词注入按 position / depth / role 生效；依赖真实 DOM 的界面扩展仍不会渲染。", icon: "puzzlepiece.extension.fill") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        importSTExtension()
                    } label: {
                        Label("导入酒馆扩展（目录 / zip）…", systemImage: "square.and.arrow.down")
                    }
                    .lmButton(.primary, size: .small)
                    Button {
                        store.reloadExtensionsFromDisk()
                    } label: {
                        Label("重新扫描扩展目录", systemImage: "arrow.clockwise")
                    }
                    .lmButton(.secondary, size: .small)
                    Spacer()
                }
                if let notice = store.extensionRuntimeNotice, !notice.isEmpty {
                    SettingsNotice(text: notice, isError: notice.contains("失败") || notice.contains("无效"))
                }
                Text("已提供 TavernHelper 子集：getVariables / replaceVariables / updateVariablesWith / getChatMessages / setChatMessages / createChatMessages / deleteChatMessages / getWorldbook / replaceWorldbook / triggerSlash / formatAsTavernRegexedString / substitudeMacros / getCharData / eventOn 等。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func importSTExtension() {
        let panel = NSOpenPanel()
        panel.title = "导入 SillyTavern 扩展"
        panel.message = "选择包含 manifest.json 的扩展目录，或扩展 zip 压缩包"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { _ = await store.importSillyTavernExtensionAsync(from: url) }
    }

    // MARK: 酒馆助手前端脚本沙盒

    private var sandboxCard: some View {
        SettingsCard("酒馆助手前端脚本沙盒（隔离 WKWebView，默认关闭）", subtitle: "用于运行角色卡附带的酒馆助手（JS-Slash-Runner）脚本：在默认关闭的独立非持久 WKWebView 中执行，页面内提供 TavernHelper 兼容 API（变量 / 消息 / 世界书 / 斜杠 / 正则 / 宏），不加载任何远程网页，主界面保持纯原生。", icon: "shippingbox.and.arrow.backward.fill") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("启用酒馆助手脚本沙盒（仅在打开本页并手动运行时创建 Web 容器）", isOn: $sandboxEnabled)
                    .font(.system(size: 12.5, weight: .medium))
                if sandboxEnabled {
                    HStack(spacing: 8) {
                        Button {
                            importHelperScripts()
                        } label: {
                            Label("导入脚本库 JSON…", systemImage: "square.and.arrow.down")
                        }
                        .lmButton(.secondary, size: .small)
                        Button {
                            addHelperScript()
                        } label: {
                            Label("新建脚本", systemImage: "plus")
                        }
                        .lmButton(.secondary, size: .small)
                        Button {
                            sandbox.prepare(store: store)
                        } label: {
                            Label("重载沙盒与数据快照", systemImage: "arrow.clockwise")
                        }
                        .lmButton(.secondary, size: .small)
                        Button {
                            _ = store.importTavernHelperScriptsFromAllCards()
                            scripts = STHelperScriptCodec.load(from: store.dataDirectory)
                        } label: {
                            Label("从角色卡导入脚本", systemImage: "person.text.rectangle")
                        }
                        .lmButton(.secondary, size: .small)
                            .help("扫描本地角色卡的 extensions.tavern_helper（酒馆助手脚本库），把内嵌脚本并入这里（导入角色卡时会自动执行一次）")
                        Spacer()
                        Text("\(scripts.count) 个脚本")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    if !importNotice.isEmpty {
                        SettingsNotice(text: importNotice, isError: importNotice.contains("失败") || importNotice.contains("无效"))
                    }
                    if scripts.isEmpty {
                        Text("还没有脚本。可导入酒馆助手脚本库 JSON（数组或 {scripts:[...]}，条目需包含 content）。")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(scripts) { script in
                                HStack(spacing: 8) {
                                    Toggle("", isOn: Binding(
                                        get: { script.enabled },
                                        set: { newVal in
                                            if let idx = scripts.firstIndex(where: { $0.id == script.id }) {
                                                scripts[idx].enabled = newVal
                                                STHelperScriptCodec.save(scripts, to: store.dataDirectory)
                                            }
                                        }
                                    ))
                                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                                    Text(script.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                    if script.sourceCardId != nil {
                                        Text("角色卡").font(.system(size: 9.5)).foregroundStyle(.secondary)
                                            .padding(.horizontal, 4).padding(.vertical, 1)
                                            .background(Capsule().fill(Color.secondary.opacity(0.12)))
                                    }
                                    Spacer(minLength: 4)
                                    Button("运行") {
                                        selectedId = script.id
                                        sandbox.prepare(store: store)
                                        sandbox.run(script: script)
                                    }
                                    .lmButton(.soft, size: .mini)
                                    Button("删除", role: .destructive) {
                                        scripts.removeAll { $0.id == script.id }
                                        STHelperScriptCodec.save(scripts, to: store.dataDirectory)
                                    }
                                    .lmButton(.danger, size: .mini)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                            }
                        }
                    }
                    STScriptWebView(model: sandbox)
                        .frame(minHeight: 220, idealHeight: 260, maxHeight: 340)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.secondary.opacity(0.25)))
                    if !sandbox.logs.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("运行日志").font(.caption.bold())
                            ForEach(Array(sandbox.logs.suffix(8).enumerated()), id: \.offset) { _, line in
                                Text(line).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                    }
                    Text("说明：沙盒是可选增强，默认关闭时不会创建任何 WebView。界面脚本中直接操作 SillyTavern 原始 DOM（如 #chat、#send_but 等）的代码仍需适配；变量读写、消息读取、世界书读取、斜杠触发、正则格式化与宏替换可用。")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Toggle("事件自动运行：会话切换 / 回复完成时在 JavaScriptCore 中运行「已启用」脚本（不创建 WebView）", isOn: $autoRunEnabled)
                        .font(.system(size: 12.5, weight: .medium))
                    if autoRunEnabled && !autoRunner.logs.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动运行日志").font(.caption.bold())
                            ForEach(Array(autoRunner.logs.suffix(6).enumerated()), id: \.offset) { _, line in
                                Text(line).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: sandboxEnabled) { _, on in
            if on { sandbox.prepare(store: store) }
        }
    }

    private func importHelperScripts() {
        let panel = NSOpenPanel()
        panel.title = "导入酒馆助手脚本库 JSON"
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard let parsed = STHelperScriptCodec.parseImport(data), !parsed.isEmpty else {
                importNotice = "导入失败：没有找到包含 content 字段的脚本条目。"
                return
            }
            var merged = scripts
            var added = 0
            for item in parsed {
                if let idx = merged.firstIndex(where: { $0.name == item.name && $0.content == item.content }) {
                    merged[idx] = item
                } else {
                    merged.append(item); added += 1
                }
            }
            scripts = merged
            STHelperScriptCodec.save(scripts, to: store.dataDirectory)
            importNotice = "已导入 \(parsed.count) 个脚本（新增 \(added) 个）。"
        } catch {
            importNotice = "导入失败：\(error.localizedDescription)"
        }
    }

    private func addHelperScript() {
        let item = STHelperScript(id: "sths-\(UUID().uuidString.lowercased().prefix(8))", name: "新建脚本 \(scripts.count + 1)", content: "TavernHelper.eventEmit('demo');\nconsole.log('hello from Atelier sandbox');", enabled: true)
        scripts.append(item)
        STHelperScriptCodec.save(scripts, to: store.dataDirectory)
    }

    // MARK: 已安装扩展列表

    @ViewBuilder
    private var legacyListCard: some View {
        if !store.extensions.isEmpty {
            SettingsCard("已安装的酒馆扩展", subtitle: "可启停、重载或删除。", icon: "list.bullet.rectangle") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(store.extensions.sorted { a, b in a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending }) { ext in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Toggle("", isOn: Binding(
                                    get: { ext.enabled },
                                    set: { _ in store.toggleExtension(ext.id) }
                                ))
                                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                                Image(systemName: ext.isSillyTavern ? "puzzlepiece.extension.fill" : "shippingbox.fill")
                                    .font(.system(size: 11)).foregroundStyle(ext.isSillyTavern ? Brand.accent : .secondary)
                                Text(ext.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                SettingsTag(text: ext.isSillyTavern ? "SillyTavern" : "旧版 JSON 扩展", color: ext.isSillyTavern ? .teal : .secondary)
                                Spacer(minLength: 4)
                                if ext.isSillyTavern {
                                    Button("重载") { store.reloadExtensionRuntime(ext.id) }
                                        .lmButton(.soft, size: .mini)
                                }
                                Button("删除", role: .destructive) { store.deleteExtension(ext.id) }
                                    .lmButton(.danger, size: .mini)
                            }
                            if !ext.description.isEmpty {
                                Text(ext.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            if let err = store.extensionErrors[ext.id], !err.isEmpty {
                                SettingsNotice(text: err, isError: true)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.65)))
                        .opacity(ext.enabled ? 1 : 0.65)
                    }
                }
            }
        }
    }
}
