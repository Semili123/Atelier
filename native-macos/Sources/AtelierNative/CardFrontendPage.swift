import AppKit
import Foundation
import SwiftUI
import WebKit

// MARK: - 角色卡前端互动页面（隔离 WKWebView 渲染）

/// 一条消息里的角色卡前端区块（开场页/选项页/状态栏）对应的可打开互动页面。
struct CardFrontendPage: Identifiable {
    let id = UUID()
    let title: String
    let hosts: [String]
    let html: String
    let messageId: String
    let messageIndex: Int

    /// 形如 `$('body').load('https://.../开场页.html')` 的远程页面地址。
    var loadURL: URL? {
        let pattern = #"\$\s*\(\s*['"]body['"]\s*\)\s*\.load\s*\(\s*['"]([^'"]+)['"]"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = html as NSString
        guard let match = re.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else { return nil }
        let raw = ns.substring(with: match.range(at: 1))
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    var externalURL: URL? {
        if let loadURL { return loadURL }
        guard let host = hosts.first else { return nil }
        return URL(string: "https://\(host)/")
    }
}

/// 供 SwiftUI 打开的隔离互动页面：不继承主窗口 DOM、不持久化 Cookie/缓存，只提供最小对话桥。
struct CardFrontendPageSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let page: CardFrontendPage

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.on.rectangle.angled")
                    .foregroundStyle(Brand.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(page.title)
                        .font(.headline)
                    if let host = page.hosts.first {
                        Text(host)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let url = page.externalURL {
                    Button("在浏览器中打开") {
                        NSWorkspace.shared.open(url)
                    }
                    .lmButton(.ghost, size: .small)
                    .help("在系统默认浏览器里打开这个页面（页面本体需要联网）")
                }
                Button("关闭") { dismiss() }
                    .lmButton(.secondary, size: .small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial)

            Divider()

            CardFrontendWebView(page: page, store: store) {
                dismiss()
            }
        }
        .frame(width: 860, height: 760)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - WKWebView 容器与宿主桥

struct CardFrontendWebView: NSViewRepresentable {
    let page: CardFrontendPage
    let store: Store
    let onApplied: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(page: page, store: store, onApplied: onApplied)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false

        let ucc = WKUserContentController()
        ucc.add(context.coordinator, name: "atelierCard")
        let lastIndex = max(0, (store.currentSession?.messages.count ?? 1) - 1)
        let script = CardFrontendPageBridge.bootstrapJS(messageIndex: page.messageIndex, lastMessageIndex: lastIndex)
        ucc.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsBackForwardNavigationGestures = false
        context.coordinator.webView = webView
        context.coordinator.load()
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.onApplied = onApplied
        // P2-05：会话消息增减后同步最新消息下标，避免注入值长期陈旧。
        let lastIndex = max(0, (store.currentSession?.messages.count ?? 1) - 1)
        context.coordinator.webView?.evaluateJavaScript("window.__atelierCardLastMessageId = \(lastIndex);", completionHandler: nil)
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "atelierCard")
        nsView.navigationDelegate = nil
        nsView.uiDelegate = nil
        coordinator.cancelLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        let page: CardFrontendPage
        let store: Store
        var onApplied: (() -> Void)?
        weak var webView: WKWebView?
        private var fetchTask: URLSessionDataTask?
        private var didApply = false
        private var trustedHost: String {
            (page.externalURL?.host ?? page.hosts.first ?? "").lowercased()
        }

        init(page: CardFrontendPage, store: Store, onApplied: @escaping () -> Void) {
            self.page = page
            self.store = store
            self.onApplied = onApplied
        }

        func cancelLoading() {
            fetchTask?.cancel()
            fetchTask = nil
        }

        func load() {
            guard let webView else { return }
            if let url = page.loadURL {
                loadRemotePage(url, in: webView)
            } else {
                let html = CardFrontendPageBridge.preparedInlineHTML(for: page)
                webView.loadHTMLString(html, baseURL: page.externalURL)
            }
        }

        private func loadRemotePage(_ url: URL, in webView: WKWebView) {
            webView.loadHTMLString(CardFrontendPageBridge.loadingHTML(urlString: url.absoluteString), baseURL: nil)
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 25
            config.timeoutIntervalForResource = 35
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            let session = URLSession(configuration: config)
            fetchTask = session.dataTask(with: url) { [weak self, weak webView] data, response, error in
                DispatchQueue.main.async {
                    guard let self, let webView else { return }
                    self.fetchTask = nil
                    if let error {
                        webView.loadHTMLString(
                            CardFrontendPageBridge.errorHTML(urlString: url.absoluteString, message: error.localizedDescription),
                            baseURL: nil
                        )
                        return
                    }
                    guard let data, let html = CardFrontendPageBridge.decodeHTML(data) else {
                        webView.loadHTMLString(
                            CardFrontendPageBridge.errorHTML(urlString: url.absoluteString, message: "页面内容为空或编码无法识别"),
                            baseURL: nil
                        )
                        return
                    }
                    let prepared = CardFrontendPageBridge.preparedFetchedHTML(html)
                    webView.loadHTMLString(prepared, baseURL: url)
                }
            }
            fetchTask?.resume()
        }

        // MARK: JS -> 原生

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            // P0-01：只接受主 frame、且来自当前卡页面可信来源的桥消息；第三方 iframe / 跳转后的外域页面一律拒绝。
            guard message.name == "atelierCard",
                  let webView, message.webView === webView,
                  message.frameInfo.isMainFrame else { return }
            let origin = message.frameInfo.securityOrigin
            let originHost = origin.host.lowercased()
            let originScheme = origin.protocol.lowercased()
            let hostOK = trustedHost.isEmpty ? (originHost.isEmpty || originHost == "localhost") : originHost == trustedHost
            let schemeOK = originScheme.isEmpty || originScheme == "https" || originScheme == "about" || (originScheme == "http" && trustedHost == "localhost")
            guard hostOK, schemeOK else { return }
            guard let body = message.body as? [String: Any],
                  let op = body["op"] as? String else { return }
            let requestId = String(describing: body["id"] ?? "")
            let args = body["args"] as? [String: Any] ?? [:]
            let payload = handle(op: op, args: args)
            // payload 已是 JSON 文本：直接作为 JS 对象字面量传入，不能当字符串传，否则页面收到的是字符串而非对象。
            let script = CardFrontendPageBridge.resolveScript(requestId: requestId, payload: payload)
            webView.evaluateJavaScript(script, completionHandler: nil)
        }

        private func handle(op: String, args: [String: Any]) -> String {
            switch op {
            case "getChatMessages":
                let messages = store.cardFrontendMessages(focusMessageId: page.messageId)
                return CardFrontendPageBridge.jsonString(["ok": true, "messages": messages])
            case "setChatMessage":
                let content = args["content"] as? String
                let options = args["options"] as? [String: Any] ?? [:]
                let swipeId = (options["swipe_id"] as? NSNumber)?.intValue
                // P2-05：支持前端显式指定的目标消息（消息 id 或下标），缺省才落到当前卡片所在消息。
                let targetId = resolveTargetMessageId(args["id"])
                let result = store.applyCardFrontendSetMessage(
                    messageId: targetId,
                    content: content,
                    swipeId: swipeId
                )
                if result.ok, swipeId != nil, !didApply {
                    didApply = true
                    // 不自动收起页面：让用户能在互动页里连续查看结果和多点分支。
                }
                return CardFrontendPageBridge.jsonString([
                    "ok": result.ok,
                    "error": result.error ?? "",
                    "message": result.message ?? ""
                ])
            case "getVariables":
                return store.handleSTHostOp("vars.get", argsJSON: "{}")
            case "replaceVariables":
                let vars = args["variables"] ?? [:]
                let argsJSON = CardFrontendPageBridge.jsonString(["variables": vars])
                return store.handleSTHostOp("vars.set", argsJSON: argsJSON)
            case "triggerSlash":
                let command = String(describing: args["command"] ?? "")
                let argsJSON = CardFrontendPageBridge.jsonString(["command": command])
                return store.handleSTHostOp("slash.run", argsJSON: argsJSON)
            case "openURL":
                let raw = String(describing: args["url"] ?? "")
                guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https" else {
                    return CardFrontendPageBridge.jsonString(["ok": false, "error": "仅支持打开 http/https 链接"])
                }
                NSWorkspace.shared.open(url)
                return CardFrontendPageBridge.jsonString(["ok": true])
            default:
                return CardFrontendPageBridge.jsonString(["ok": false, "error": "未知页面操作：\(op)"])
            }
        }

        /// 将前端传入的消息 id（字符串消息 id 或数字下标）解析为真实消息 id；越界/非法时回落到当前卡片消息。
        private func resolveTargetMessageId(_ raw: Any?) -> String {
            guard let session = store.currentSession else { return page.messageId }
            if let n = raw as? NSNumber {
                let idx = n.intValue
                if session.messages.indices.contains(idx) { return session.messages[idx].id }
            }
            if let s = raw as? String {
                if session.messages.contains(where: { $0.id == s }) { return s }
                if let idx = Int(s), session.messages.indices.contains(idx) { return session.messages[idx].id }
            }
            return page.messageId
        }

        // MARK: 导航策略（P0-01）

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
                return
            }
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "about" || scheme == "data" || scheme == "blob" {
                decisionHandler(.allow)
                return
            }
            if url.isFileURL {
                decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
                return
            }
            let host = (url.host ?? "").lowercased()
            let sameHost = !trustedHost.isEmpty && host == trustedHost
            if navigationAction.navigationType == .other && sameHost {
                decisionHandler(.allow)
                return
            }
            // 其余导航（点击链接、JS 跳转、表单提交等）不在内嵌页面打开；外链交给系统浏览器。
            if navigationAction.navigationType == .linkActivated && (scheme == "http" || scheme == "https") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            decisionHandler(.allow)
        }

        // MARK: JS 弹窗与窗口

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = NSAlert()
            alert.messageText = page.title
            alert.informativeText = message
            alert.addButton(withTitle: "好")
            alert.runModal()
            completionHandler()
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = NSAlert()
            alert.messageText = page.title
            alert.informativeText = message
            alert.addButton(withTitle: "确定")
            alert.addButton(withTitle: "取消")
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                NSWorkspace.shared.open(url)
            }
            return nil
        }
    }
}

// MARK: - 页面桥脚本与页面包装

enum CardFrontendPageBridge {
    static func jsonString(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let string = String(data: data, encoding: .utf8) else { return "{}" }
        return string
    }

    /// 构造把宿主 JSON 结果回传给页面 Promise 的脚本：payload 必须是对象/数组字面量，不能编码成字符串。
    static func resolveScript(requestId: String, payload: String) -> String {
        "window.__atelierCardResolve(\(jsLiteral(requestId)), \(payload));"
    }

    static func jsLiteral(_ string: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [string]),
           let wrapped = String(data: data, encoding: .utf8) {
            return String(wrapped.dropFirst().dropLast())
        }
        return "\"\""
    }

    static func decodeHTML(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        return String(data: data, encoding: .isoLatin1)
    }

    static func bootstrapJS(messageIndex: Int, lastMessageIndex: Int) -> String {
        """
        window.__atelierCardMessageId = \(messageIndex);
        window.__atelierCardLastMessageId = \(lastMessageIndex);
        (function() {
          if (window.__atelierCardBridgeInstalled) return;
          window.__atelierCardBridgeInstalled = true;
          var seq = 0;
          var pending = {};
          window.__atelierCardResolve = function(id, payload) {
            var cb = pending[id];
            if (!cb) return;
            delete pending[id];
            if (payload && payload.ok === false) {
              cb.reject(new Error(payload.error || '操作失败'));
            } else {
              cb.resolve(payload || {});
            }
          };
          function call(op, args) {
            return new Promise(function(resolve, reject) {
              var id = 'r' + (++seq);
              pending[id] = { resolve: resolve, reject: reject };
              try {
                window.webkit.messageHandlers.atelierCard.postMessage({ op: op, id: id, args: args || {} });
              } catch (e) {
                delete pending[id];
                reject(e);
              }
            });
          }
          window.__atelierCardCall = call;
          window.getChatMessages = function(id, options) {
            return call('getChatMessages', { id: id, options: options || {} }).then(function(r) { return r.messages || []; });
          };
          window.setChatMessage = function(content, id, options) {
            return call('setChatMessage', { content: content, id: id, options: options || {} });
          };
          window.getCurrentMessageId = function() { return window.__atelierCardMessageId; };
          window.getLastMessageId = function() { return window.__atelierCardLastMessageId; };
          window.getVariables = function(options) {
            return call('getVariables', {}).then(function(r) { return r.variables || {}; });
          };
          window.replaceVariables = function(variables, options) {
            return call('replaceVariables', { variables: variables || {}, options: options || {} });
          };
          window.triggerSlash = function(command) {
            return call('triggerSlash', { command: String(command) }).then(function(r) {
              return r.result != null ? r.result : (r.output != null ? r.output : '');
            });
          };
          window.open = function(url) {
            if (url) call('openURL', { url: String(url) });
            return null;
          };
        })();
        """
    }

    static let cspMeta = #"<meta http-equiv="Content-Security-Policy" content="default-src 'self' https: data: blob:; script-src 'self' 'unsafe-inline' 'unsafe-eval' https://cdn.jsdelivr.net; style-src 'self' 'unsafe-inline' https:; img-src 'self' https: data: blob:; connect-src 'self' https:; frame-src 'none'; object-src 'none'; base-uri 'self'">"#
    // 固定版本并附带 SRI，避免 CDN 内容被替换后在内嵌页面执行。
    static let jqueryTag = #"<script src="https://cdn.jsdelivr.net/npm/jquery@3.7.1/dist/jquery.min.js" integrity="sha256-/JqT3SQfawRcv/BIHPThkBvs0OEvtFFmqPF/lYI/Cxo=" crossorigin="anonymous"></script>"#

    static func injectingCSP(_ html: String) -> String {
        if html.range(of: "Content-Security-Policy", options: .caseInsensitive) != nil { return html }
        if let range = html.range(of: "<head>", options: [.caseInsensitive]) {
            var out = html
            out.insert(contentsOf: cspMeta, at: range.upperBound)
            return out
        }
        if let range = html.range(of: "<html", options: [.caseInsensitive]) {
            var out = html
            let tail = out[range.upperBound...]
            if let close = tail.firstIndex(of: ">") {
                out.insert(contentsOf: "<head>\(cspMeta)</head>", at: out.index(after: close))
                return out
            }
        }
        return cspMeta + html
    }

    static func preparedFetchedHTML(_ html: String) -> String {
        var out = injectingCSP(html)
        if !out.contains("jquery") && out.contains("$(") {
            if let range = out.range(of: "<head>", options: [.caseInsensitive]) {
                out.insert(contentsOf: jqueryTag, at: range.upperBound)
            } else {
                out = jqueryTag + out
            }
        }
        return out
    }

    static func preparedInlineHTML(for page: CardFrontendPage) -> String {
        var body = page.html
        if let re = try? NSRegularExpression(pattern: #"<body[^>]*>([\s\S]*?)</body>"#, options: [.caseInsensitive]) {
            let ns = body as NSString
            if let match = re.firstMatch(in: body, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges >= 2 {
                body = ns.substring(with: match.range(at: 1))
            }
        }
        let baseHref: String
        if let host = page.hosts.first {
            baseHref = "<base href=\"https://\(host)/\">"
        } else {
            baseHref = ""
        }
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        \(cspMeta)
        \(baseHref)
        \(jqueryTag)
        <style>html,body{margin:0;padding:0;background:transparent;} body{font-family:-apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;}</style>
        </head>
        <body>
        \(body)
        </body>
        </html>
        """
    }

    static func loadingHTML(urlString: String) -> String {
        let escaped = escapeHTML(urlString)
        return """
        <!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><style>
        body{margin:0;height:100vh;display:flex;align-items:center;justify-content:center;font-family:-apple-system,"PingFang SC",sans-serif;background:#f7f5f2;color:#5c5650;}
        .box{text-align:center;padding:24px;}.spinner{width:22px;height:22px;border:2px solid #d9d2c8;border-top-color:#b8652e;border-radius:50%;margin:0 auto 12px;animation:spin .9s linear infinite;}
        @keyframes spin{to{transform:rotate(360deg);}} .url{font-size:11px;color:#8d857b;margin-top:6px;word-break:break-all;}
        </style></head><body><div class="box"><div class="spinner"></div><div>正在加载角色卡互动页面…</div><div class="url">\(escaped)</div></div></body></html>
        """
    }

    static func errorHTML(urlString: String, message: String) -> String {
        let escapedURL = escapeHTML(urlString)
        let escapedMsg = escapeHTML(message)
        return """
        <!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><style>
        body{margin:0;height:100vh;display:flex;align-items:center;justify-content:center;font-family:-apple-system,"PingFang SC",sans-serif;background:#f7f5f2;color:#4e4740;}
        .box{max-width:560px;text-align:center;padding:28px;line-height:1.6;}.title{font-size:15px;font-weight:600;margin-bottom:8px;}
        .msg{font-size:12px;color:#7d746a;margin-bottom:10px;}.url{font-size:11px;color:#9b9186;word-break:break-all;}
        </style></head><body><div class="box"><div class="title">角色卡页面加载失败</div><div class="msg">\(escapedMsg)</div><div class="url">\(escapedURL)</div></div></body></html>
        """
    }

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - 角色卡互动页面的会话桥（Store 侧）

extension Store {
    /// 给互动页面读取的聊天消息：保留焦点消息的原始正文，并在首个角色开场消息上暴露角色卡全部开场白 swipes。
    func cardFrontendMessages(focusMessageId: String) -> [[String: Any]] {
        guard let session = currentSession else { return [] }
        let base = stChatMessageDicts()
        let greetings = currentCharacter?.allGreetings ?? []
        let greetingChar = currentCharacter?.name ?? ""
        let greetingUser = resolvedPersonaName(for: session)
        let resolvedGreetings = greetings.map { MacroEngine.resolveIdentity($0, charName: greetingChar, userName: greetingUser) }
        var out: [[String: Any]] = []
        for (idx, msg) in session.messages.enumerated() {
            var item = idx < base.count ? base[idx] : [:]
            item["message_id"] = idx
            item["data"] = ["id": msg.id]
            if msg.id == focusMessageId {
                item["message"] = msg.content
            }
            var swipes = msg.alternatives
            var swipeId = msg.alternativeIndex
            if swipes.isEmpty {
                if idx == 0, msg.role == "assistant", resolvedGreetings.count > 1 {
                    swipes = resolvedGreetings
                    swipeId = resolvedGreetings.firstIndex(of: msg.content) ?? 0
                } else {
                    swipes = [msg.content]
                    swipeId = 0
                }
            }
            if swipes.isEmpty { swipes = [msg.content] }
            swipeId = min(max(swipeId, 0), max(0, swipes.count - 1))
            item["swipes"] = swipes
            item["swipe_id"] = swipeId
            out.append(item)
        }
        return out
    }

    /// 处理页面里的 setChatMessage：优先支持开场白页面的 swipe_id 切换。
    func applyCardFrontendSetMessage(messageId: String, content: String?, swipeId: Int?) -> (ok: Bool, error: String?, message: String?) {
        guard let session = currentSession else { return (false, "当前没有会话", nil) }
        guard !session.isArchived else { return (false, "归档会话只读", nil) }
        guard let idx = session.messages.firstIndex(where: { $0.id == messageId }) else {
            return (false, "找不到目标消息", nil)
        }
        var msg = session.messages[idx]
        var nextContent: String
        if let swipeId {
            var swipes = msg.alternatives
            if swipes.isEmpty {
                if idx == 0, msg.role == "assistant", let greetings = currentCharacter?.allGreetings, greetings.count > 1 {
                    let greetingChar = currentCharacter?.name ?? ""
                    let greetingUser = resolvedPersonaName(for: session)
                    swipes = greetings.map { MacroEngine.resolveIdentity($0, charName: greetingChar, userName: greetingUser) }
                } else {
                    swipes = [msg.content]
                }
            }
            guard swipes.indices.contains(swipeId) else {
                return (false, "找不到第 \(swipeId + 1) 个版本", nil)
            }
            nextContent = (content?.isEmpty == false) ? content! : swipes[swipeId]
            swipes[swipeId] = nextContent
            msg.alternatives = swipes
            msg.alternativeIndex = swipeId
            msg.content = nextContent
        } else if let content {
            nextContent = content
            let aidx = msg.alternativeIndex
            if msg.alternatives.indices.contains(aidx) { msg.alternatives[aidx] = content }
            msg.content = content
        } else {
            return (false, "缺少消息内容", nil)
        }
        let now = FormattingHelpers.nowISO()
        mutateSession(key: session.key) { s in
            s.messages[idx] = msg
            s.updatedAt = now
        }
        _ = persistSession(key: session.key)
        pluginManager.emit("message_swiped", payload: ["messageId": msg.id, "content": msg.content])
        emitSTEvent("message_swiped", text: msg.content, extra: ["messageId": msg.id])
        let versionNote = msg.versionCount > 1 ? "（版本 \(msg.versionIndex + 1)/\(msg.versionCount)）" : ""
        statusBanner = "已更新开场白\(versionNote)"
        return (true, nil, nextContent)
    }
}