import Foundation
import JavaScriptCore

// MARK: - 插件权限声明与沙盒

struct PluginPermissions: Equatable {
    /// 允许访问的网络域名白名单（支持精确域名与 *.example.com / .example.com）。为空表示禁止全部网络请求。
    var network: [String] = []
    // P1-14：未声明即视为无权限（最小权限原则）。
    var storage: Bool = false
    var readLibrary: Bool = false
    var writeData: Bool = false
    var promptInject: Bool = false
    var modelCall: Bool = false

    static func parse(_ raw: Any?) -> PluginPermissions {
        var p = PluginPermissions()
        guard let dict = raw as? [String: Any] else { return p }
        if let net = dict["network"] as? [Any] {
            p.network = net.map { JSONField.string($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } else if let net = dict["network"] as? [String] {
            p.network = net
        }
        if dict["storage"] != nil { p.storage = JSONField.bool(dict["storage"], default: false) }
        if dict["readLibrary"] != nil { p.readLibrary = JSONField.bool(dict["readLibrary"], default: false) }
        if dict["writeData"] != nil { p.writeData = JSONField.bool(dict["writeData"], default: false) }
        if dict["promptInject"] != nil { p.promptInject = JSONField.bool(dict["promptInject"], default: false) }
        if dict["modelCall"] != nil { p.modelCall = JSONField.bool(dict["modelCall"], default: false) }
        return p
    }

    func toDict() -> [String: Any] {
        ["network": network, "storage": storage, "readLibrary": readLibrary, "writeData": writeData, "promptInject": promptInject, "modelCall": modelCall]
    }

    var summaryChips: [String] {
        var out: [String] = []
        out.append(storage ? "存储" : "禁存储")
        out.append(promptInject ? "提示词注入" : "禁注入")
        if writeData { out.append("写入指引") }
        out.append(network.isEmpty ? "禁网络" : "网络: " + network.joined(separator: ","))
        return out
    }
}

enum PluginSandbox {
    static func isHostAllowed(_ host: String, patterns: [String]) -> Bool {
        let h = host.lowercased()
        guard !h.isEmpty else { return false }
        for raw in patterns {
            let pat = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if pat.isEmpty { continue }
            if pat == "*" { return true }
            if pat.hasPrefix("*.") {
                let suffix = String(pat.dropFirst(1)) // ".example.com"
                if h.hasSuffix(suffix) && h.count > suffix.count { return true }
            } else if pat.hasPrefix(".") {
                if h.hasSuffix(pat) || h == String(pat.dropFirst()) { return true }
            } else if h == pat {
                return true
            }
        }
        return false
    }

    static func networkAllowed(url: String, permissions: PluginPermissions) -> Bool {
        guard let comps = URLComponents(string: url),
              let scheme = comps.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = comps.host else { return false }
        return isHostAllowed(host, patterns: permissions.network)
    }

    /// 比较语义化版本号：a > b 返回 1，相等 0，小于 -1。
    static func compareVersions(_ a: String, _ b: String) -> Int {
        func parts(_ s: String) -> [Int] {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
            let head = trimmed.split(whereSeparator: { $0 == "-" || $0 == "+" || $0 == " " }).first.map(String.init) ?? trimmed
            return head.split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        }
        let pa = parts(a), pb = parts(b)
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x > y { return 1 }
            if x < y { return -1 }
        }
        return 0
    }
}

// MARK: - 插件清单（manifest v2）

struct PluginManifest: Equatable {
    var id: String
    var name: String
    var version: String
    var detail: String = ""
    var author: String = ""
    var entry: String = "index.js"
    var builtin: Bool = false
    var permissions: PluginPermissions = PluginPermissions()
    var icon: String = "puzzlepiece.extension"
    var group: String = "插件"
    var homepage: String = ""

    static func isValidId(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 64 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        return id.unicodeScalars.allSatisfy { allowed.contains($0) } && !id.hasPrefix(".")
    }

    /// 识别 SillyTavern 扩展清单（display_name / js），用于给出跨格式安装指引。
    static func looksLikeSillyTavernManifest(_ dict: [String: Any]) -> Bool {
        dict["id"] == nil && (dict["display_name"] != nil || dict["js"] != nil)
    }

    static func parse(_ raw: Any?) -> PluginManifest? {
        guard let dict = raw as? [String: Any] else { return nil }
        let id = JSONField.string(dict["id"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let name = JSONField.string(dict["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let version = JSONField.string(dict["version"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidId(id), !name.isEmpty, !version.isEmpty else { return nil }
        var m = PluginManifest(id: id, name: name, version: version)
        m.detail = JSONField.string(dict["description"])
        m.author = JSONField.string(dict["author"])
        let entry = JSONField.string(dict["entry"])
        if !entry.isEmpty {
            guard !entry.hasPrefix("/"), !entry.contains("..") else { return nil }
            m.entry = entry
        }
        m.builtin = JSONField.bool(dict["builtin"], default: false)
        m.permissions = PluginPermissions.parse(dict["permissions"])
        let icon = JSONField.string(dict["icon"])
        if !icon.isEmpty { m.icon = icon }
        let group = JSONField.string(dict["group"])
        if !group.isEmpty { m.group = group }
        m.homepage = JSONField.string(dict["homepage"])
        return m
    }

    func toDict() -> [String: Any] {
        [
            "manifestVersion": 2,
            "id": id, "name": name, "version": version,
            "description": detail, "author": author, "entry": entry,
            "builtin": builtin, "permissions": permissions.toDict(),
            "icon": icon, "group": group, "homepage": homepage
        ]
    }
}

struct PluginAuditEntry: Identifiable, Equatable {
    let id = UUID()
    let at: String
    let pluginId: String
    let op: String
    let allowed: Bool
    let detail: String

    var line: String { "\(at) [\(pluginId)] \(op) → \(allowed ? "允许" : "拒绝")｜\(detail)" }
}

// MARK: - 声明式面板

struct PluginPanelControl: Equatable, Identifiable {
    enum Kind: Equatable {
        case picker(options: [String])
        case stepper(min: Double, max: Double, step: Double)
        case text
        case textarea
        case toggle
    }
    var id: String
    var label: String
    var kind: Kind
    var defaultValue: String

    static func parse(_ raw: Any?) -> PluginPanelControl? {
        guard let d = raw as? [String: Any] else { return nil }
        let id = JSONField.string(d["id"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        let label = JSONField.string(d["label"]).isEmpty ? id : JSONField.string(d["label"])
        let type = JSONField.string(d["type"]).lowercased()
        var def = ""
        if let dval = d["default"] { def = "\(dval)" }
        switch type {
        case "picker", "select":
            let opts = (d["options"] as? [Any])?.map { "\($0)" } ?? []
            guard !opts.isEmpty else { return nil }
            if def.isEmpty || !opts.contains(def) { def = opts[0] }
            return PluginPanelControl(id: id, label: label, kind: .picker(options: opts), defaultValue: def)
        case "stepper", "number":
            let mn = (d["min"] as? NSNumber)?.doubleValue ?? 0
            let mx = (d["max"] as? NSNumber)?.doubleValue ?? 100
            let st = (d["step"] as? NSNumber)?.doubleValue ?? 1
            if def.isEmpty { def = String(Int(mn)) }
            return PluginPanelControl(id: id, label: label, kind: .stepper(min: mn, max: max(mn, mx), step: st <= 0 ? 1 : st), defaultValue: def)
        case "toggle", "bool":
            let on = JSONField.bool(d["default"], default: false)
            return PluginPanelControl(id: id, label: label, kind: .toggle, defaultValue: on ? "true" : "false")
        case "textarea", "multiline":
            return PluginPanelControl(id: id, label: label, kind: .textarea, defaultValue: def)
        default:
            return PluginPanelControl(id: id, label: label, kind: .text, defaultValue: def)
        }
    }
}

struct PluginPanelAction: Equatable, Identifiable {
    var id: String
    var label: String
    var primary: Bool
    static func parse(_ raw: Any?) -> PluginPanelAction? {
        guard let d = raw as? [String: Any] else { return nil }
        let id = JSONField.string(d["id"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        let label = JSONField.string(d["label"]).isEmpty ? id : JSONField.string(d["label"])
        return PluginPanelAction(id: id, label: label, primary: JSONField.bool(d["primary"], default: false))
    }
}

struct PluginPanelField: Equatable, Identifiable {
    var id: String
    var label: String
    var multiline: Bool
    static func parse(_ raw: Any?) -> PluginPanelField? {
        guard let d = raw as? [String: Any] else { return nil }
        let id = JSONField.string(d["id"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        let label = JSONField.string(d["label"]).isEmpty ? id : JSONField.string(d["label"])
        return PluginPanelField(id: id, label: label, multiline: JSONField.bool(d["multiline"], default: false))
    }
}

struct PluginPanelSpec: Equatable {
    var title: String
    var icon: String
    var detail: String
    var controls: [PluginPanelControl]
    var actions: [PluginPanelAction]
    var fields: [PluginPanelField]

    static func parse(_ raw: Any?) -> PluginPanelSpec? {
        guard let d = raw as? [String: Any] else { return nil }
        let title = JSONField.string(d["title"])
        guard !title.isEmpty else { return nil }
        let icon = JSONField.string(d["icon"]).isEmpty ? "puzzlepiece.extension" : JSONField.string(d["icon"])
        let controls = (d["controls"] as? [Any])?.compactMap { PluginPanelControl.parse($0) } ?? []
        let actions = (d["actions"] as? [Any])?.compactMap { PluginPanelAction.parse($0) } ?? []
        let fields = (d["fields"] as? [Any])?.compactMap { PluginPanelField.parse($0) } ?? []
        return PluginPanelSpec(title: title, icon: icon, detail: JSONField.string(d["description"]), controls: controls, actions: actions, fields: fields)
    }
}

struct InstalledPlugin: Identifiable, Equatable {
    var id: String { manifest.id }
    var manifest: PluginManifest
    var enabled: Bool
    var builtin: Bool
    var sourceURL: String
    var installedAt: String
    var loadError: String? = nil
    var panel: PluginPanelSpec? = nil
}

enum PluginInstallError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

// MARK: - 插件运行时（JSContext + Atelier SDK 桥接）

final class PluginInstance {
    let pluginId: String
    let folderURL: URL
    let js: JSContext
    var logs: [String] = []
    weak var manager: PluginManager?

    init?(manifest: PluginManifest, folderURL: URL, dataDirectory: URL, manager: PluginManager) {
        guard let ctx = JSContext() else { return nil }
        self.pluginId = manifest.id
        self.folderURL = folderURL
        self.manager = manager
        self.js = ctx
        let entryURL = folderURL.appendingPathComponent(manifest.entry)
        guard let source = try? String(contentsOf: entryURL, encoding: .utf8) else { return nil }
        let storageURL = dataDirectory.appendingPathComponent("plugins", isDirectory: true)
            .appendingPathComponent(manifest.id, isDirectory: true)
            .appendingPathComponent("storage.json")
        var storage: [String: Any] = [:]
        if let d = try? Data(contentsOf: storageURL), let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { storage = dict }

        let hostBlock: @convention(block) (String, String) -> String = { [weak manager] op, args in
            guard let manager else { return "{\"error\":\"宿主已释放\"}" }
            return MainActor.assumeIsolated { manager.handleHostOp(pluginId: manifest.id, op: op, argsJSON: args) }
        }
        let blockObj = unsafeBitCast(hostBlock, to: AnyObject.self)
        ctx.setObject(blockObj, forKeyedSubscript: "__atelierHost" as NSString)
        // P1-13：异步宿主调用通道（用于 http.get），native 立即返回并在响应完成后回主线程 resolve Promise。
        let asyncHostBlock: @convention(block) (String, String, String) -> Void = { [weak self] reqId, op, args in
            guard let self, let manager = self.manager else { return }
            MainActor.assumeIsolated {
                manager.handleHostOpAsync(pluginId: manifest.id, op: op, argsJSON: args) { [weak self] resultJSON in
                    self?.resolveHostAsync(requestId: reqId, resultJSON: resultJSON)
                }
            }
        }
        ctx.setObject(unsafeBitCast(asyncHostBlock, to: AnyObject.self), forKeyedSubscript: "__atelierHostAsync" as NSString)

        let boot = PluginJSRuntime.bootstrap.replacingOccurrences(of: "__PLUGIN_ID__", with: manifest.id)
            .replacingOccurrences(of: "__PLUGIN_VERSION__", with: manifest.version)
        ctx.atelierEvaluate(boot)
        if let storageData = try? JSONSerialization.data(withJSONObject: storage),
           let storageJSON = String(data: storageData, encoding: .utf8) {
            ctx.atelierEvaluate("Atelier.__setStore(\(storageJSON));")
        }
        ctx.atelierEvaluate(source)
        if let ex = ctx.exception {
            logs.append("脚本异常：\(ex.toString() ?? "未知")")
            ctx.exception = nil
        }
        ctx.atelierEvaluate("globalThis.__atelierExports = (typeof exports !== 'undefined' && exports) ? exports : {};")
    }

    /// 必须在主线程调用：把异步宿主结果交回 JS Promise。
    func resolveHostAsync(requestId: String, resultJSON: String) {
        let idLit = PluginManager.jsLiteral(requestId)
        let resLit = PluginManager.jsLiteral(resultJSON)
        js.atelierEvaluate("global.__atelierResolveHost(\(idLit), \(resLit));")
        if let ex = js.exception {
            logs.append("异步宿主回调异常：\(ex.toString() ?? "未知")")
            js.exception = nil
        }
    }

    func dispatch(event: String, payloadJSON: String) -> [String: Any] {
        let ev = PluginManager.jsLiteral(event)
        let pl = PluginManager.jsLiteral(payloadJSON)
        guard let raw = js.atelierEvaluate("__atelierDispatch(\(ev), \(pl));")?.toString(),
              let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ["ok": false, "error": "插件脚本返回了无法解析的结果"]
        }
        if let err = js.exception { js.exception = nil; return ["ok": false, "error": err.toString() ?? "脚本异常"] }
        return dict
    }

    func runAction(_ actionId: String, stateJSON: String) -> [String: Any] {
        let a = PluginManager.jsLiteral(actionId)
        let s = PluginManager.jsLiteral(stateJSON)
        guard let raw = js.atelierEvaluate("__atelierRunAction(\(a), \(s));")?.toString(),
              let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ["ok": false, "error": "插件动作返回了无法解析的结果"]
        }
        if let err = js.exception { js.exception = nil; return ["ok": false, "error": err.toString() ?? "脚本异常"] }
        return dict
    }

    func runCommand(_ name: String, args: String) -> [String: Any] {
        let n = PluginManager.jsLiteral(name)
        let a = PluginManager.jsLiteral(args)
        guard let raw = js.atelierEvaluate("__atelierRunCommand(\(n), \(a));")?.toString(),
              let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ["ok": false, "error": "插件命令返回了无法解析的结果"]
        }
        if let err = js.exception { js.exception = nil; return ["ok": false, "error": err.toString() ?? "脚本异常"] }
        return dict
    }

    func panelSpec() -> PluginPanelSpec? {
        guard let raw = js.atelierEvaluate("JSON.stringify((globalThis.__atelierExports && globalThis.__atelierExports.panel) || null);")?.toString(),
              raw != "null", let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return PluginPanelSpec.parse(obj)
    }
}

enum PluginJSRuntime {
    static let bootstrap: String = #"""
    (function(global) {
      if (global.__atelierReady) return;
      global.__atelierReady = true;
      const logs = [];
      const handlers = {};
      const actions = {};
      const commands = {};
      const store = {};
      const Atelier = {
        pluginId: '__PLUGIN_ID__',
        version: '__PLUGIN_VERSION__',
        __payload: {},
        __setStore: function(s) { for (const k in store) delete store[k]; if (s) { for (const k in s) store[k] = s[k]; } },
        log: function() {
          try {
            const text = Array.prototype.slice.call(arguments).map(function(x) { return typeof x === 'string' ? x : JSON.stringify(x); }).join(' ');
            logs.push(text); if (logs.length > 60) logs.shift();
          } catch (e) {}
        },
        on: function(event, fn) { if (typeof fn === 'function') handlers[String(event)] = fn; },
        action: function(id, fn) { if (typeof fn === 'function') actions[String(id)] = fn; },
        storage: {
          get: function(key, fallback) { return Object.prototype.hasOwnProperty.call(store, key) ? store[key] : fallback; },
          set: function(key, value) { store[String(key)] = value; Atelier.host('storage.set', { key: String(key), value: value }); },
          remove: function(key) { delete store[String(key)]; Atelier.host('storage.set', { key: String(key), value: null }); },
          all: function() { try { return JSON.parse(JSON.stringify(store)); } catch (e) { return {}; } }
        },
        host: function(op, args) {
          try {
            global.__atelierHostError = null;
            const r = global.__atelierHost(String(op), JSON.stringify(args || {}));
            return r ? JSON.parse(r) : {};
          } catch (e) { return { error: String(e && e.message ? e.message : e) }; }
        },
        http: {
          // P1-13：HTTP 请求完全异步，不阻塞主线程；返回 Promise<{status, body}|{error}>。
          get: function(url, options) {
            return new Promise(function(resolve, reject) {
              const id = String(++global.__atelierHostSeq) + '_' + Date.now();
              global.__atelierHostPending[id] = { resolve: resolve, reject: reject };
              try {
                const payload = Object.assign({ url: String(url == null ? '' : url) }, options || {});
                if (typeof global.__atelierHostAsync === 'function') {
                  global.__atelierHostAsync(id, 'http.get', JSON.stringify(payload));
                } else {
                  delete global.__atelierHostPending[id];
                  reject(new Error('异步宿主通道不可用'));
                }
              } catch (e) { delete global.__atelierHostPending[id]; reject(e); }
            });
          }
        },
        randomInt: function(sides) {
          const r = this.host('random', { sides: Number(sides) || 6 });
          return (r && typeof r.value === 'number') ? r.value : 1;
        },
        addGuide: function(text, turns) { return this.host('guide.add', { text: String(text || ''), turns: Number(turns) || 1 }); },
        note: function(message) { return this.host('audit', { message: String(message || '') }); },
        command: function(name, fn) {
          const n = String(name || '').replace(/^\//, '').toLowerCase();
          if (!n || !/^[a-z0-9_-]{1,32}$/.test(n) || typeof fn !== 'function') return false;
          commands[n] = fn;
          Atelier.host('command.register', { name: n });
          return true;
        },
        commands: function() { return Object.keys(commands); },
        chat: {
          getMessages: function(limit) { return Atelier.host('chat.getMessages', { limit: Number(limit) || 0 }); },
          appendMessage: function(role, content, speaker) { return Atelier.host('chat.appendMessage', { role: String(role || 'assistant'), content: String(content || ''), speaker: speaker == null ? '' : String(speaker) }); },
          setContent: function(messageId, content) { return Atelier.host('chat.setMessages', { messages: [{ id: String(messageId || ''), content: String(content || '') }] }); }
        },
        vars: {
          get: function() { return Atelier.host('vars.get', {}); },
          set: function(variables) { return Atelier.host('vars.set', { variables: variables || {} }); }
        },
        worldbook: {
          get: function() { return Atelier.host('worldbook.get', {}); }
        },
        character: {
          get: function() { return Atelier.host('character.get', {}); }
        }
      };
      global.Atelier = Atelier;
      global.__atelierHostSeq = 0;
      global.__atelierHostPending = {};
      global.__atelierResolveHost = function(id, resultJSON) {
        const p = global.__atelierHostPending[id];
        if (!p) return;
        delete global.__atelierHostPending[id];
        try { p.resolve(JSON.parse(resultJSON || '{}')); }
        catch (e) { p.reject(e); }
      };
      global.exports = global.exports || {};
      global.module = { exports: global.exports };
      global.__atelierDispatch = function(event, payloadJSON) {
        let payload = {};
        try { payload = JSON.parse(payloadJSON || '{}'); } catch (e) {}
        Atelier.__payload = payload;
        try {
          let fn = (global.__atelierExports && typeof global.__atelierExports[event] === 'function' ? global.__atelierExports[event] : null) || handlers[event];
          if (typeof fn !== 'function') return JSON.stringify({ ok: true, result: null, logs: logs.slice(-12) });
          const ret = fn(payload);
          return JSON.stringify({ ok: true, result: ret === undefined ? null : ret, logs: logs.slice(-12) });
        } catch (e) {
          return JSON.stringify({ ok: false, error: String(e && e.message ? e.message : e), logs: logs.slice(-12) });
        }
      };
      global.__atelierRunCommand = function(name, argsJSON) {
        let args = '';
        try { args = JSON.parse(argsJSON || '""'); } catch (e) { args = String(argsJSON || ''); }
        try {
          let fn = (global.__atelierExports && global.__atelierExports.commands && typeof global.__atelierExports.commands[name] === 'function' ? global.__atelierExports.commands[name] : null) || commands[name];
          if (typeof fn !== 'function') return JSON.stringify({ ok: false, error: '未知命令：' + name });
          const ret = fn(args);
          return JSON.stringify({ ok: true, output: ret === undefined || ret === null ? '' : String(ret) });
        } catch (e) {
          return JSON.stringify({ ok: false, error: String(e && e.message ? e.message : e) });
        }
      };
      global.__atelierRunAction = function(actionId, stateJSON) {
        let state = {};
        try { state = JSON.parse(stateJSON || '{}'); } catch (e) {}
        Atelier.__payload = state;
        try {
          let fn = (global.__atelierExports && global.__atelierExports.actions && typeof global.__atelierExports.actions[actionId] === 'function' ? global.__atelierExports.actions[actionId] : null) || actions[actionId];
          if (typeof fn !== 'function') return JSON.stringify({ ok: false, error: '未知动作：' + actionId });
          const ret = fn(state) || {};
          return JSON.stringify({ ok: true, state: ret.state || state, fields: ret.fields || {}, toast: ret.toast || '', logs: logs.slice(-12) });
        } catch (e) {
          return JSON.stringify({ ok: false, error: String(e && e.message ? e.message : e), logs: logs.slice(-12) });
        }
      };
    })(typeof globalThis !== 'undefined' ? globalThis : this);
    """#
}

// MARK: - 插件管理器（清单、生命周期、安装、更新、审计）

@MainActor
final class PluginManager {
    weak var store: Store?
    private var instances: [String: PluginInstance] = [:]
    /// 已注册的插件斜杠命令：小写命令名（不含 /）→ 插件 id
    private(set) var pluginCommands: [String: String] = [:]
    private let fm = FileManager.default

    nonisolated static func jsLiteral(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s]), let str = String(data: data, encoding: .utf8) {
            return String(str.dropFirst().dropLast())
        }
        return "\"\""
    }

    private var pluginsRoot: URL? { store?.dataDirectory.appendingPathComponent("plugins", isDirectory: true) }
    private var registryURL: URL? { pluginsRoot?.appendingPathComponent("registry.json") }

    // MARK: 生命周期

    func configure(store: Store) {
        self.store = store
        materializeBuiltins()
        loadRegistryIntoStore()
        loadAllEnabled()
    }

    func reloadAll() {
        instances.removeAll()
        pluginCommands.removeAll()
        guard let store else { return }
        materializeBuiltins()
        loadRegistryIntoStore()
        loadAllEnabled()
        store.pluginNotice = "已重新加载插件：\(store.plugins.count) 个，其中启用 \(store.plugins.filter { $0.enabled }.count) 个。"
    }

    private func loadRegistryIntoStore() {
        guard let store, let root = pluginsRoot else { return }
        var registry: [String: [String: Any]] = [:]
        if let url = registryURL, let data = try? Data(contentsOf: url),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = dict["plugins"] as? [[String: Any]] {
            for item in list where !JSONField.string(item["id"]).isEmpty {
                registry[JSONField.string(item["id"])] = item
            }
        }
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var loaded: [InstalledPlugin] = []
        for dir in dirs where dir.hasDirectoryPath || (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let manifestURL = dir.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let manifest = PluginManifest.parse(dict) else { continue }
            let reg = registry[manifest.id] ?? [:]
            let builtin = manifest.builtin
            let enabled = reg["enabled"] != nil ? JSONField.bool(reg["enabled"], default: true) : true
            let source = JSONField.string(reg["sourceURL"])
            let installedAt = JSONField.string(reg["installedAt"])
            var p = InstalledPlugin(manifest: manifest, enabled: enabled, builtin: builtin, sourceURL: source.isEmpty ? (builtin ? "builtin" : "") : source, installedAt: installedAt.isEmpty ? isoNowString() : installedAt)
            if builtin && registry[manifest.id] == nil {
                p.enabled = true
            }
            loaded.append(p)
        }
        loaded.sort { a, b in
            if a.builtin != b.builtin { return a.builtin && !b.builtin }
            return a.manifest.name.localizedCompare(b.manifest.name) == .orderedAscending
        }
        store.plugins = loaded
        writeRegistry()
    }

    private func writeRegistry() {
        guard let store, let root = pluginsRoot else { return }
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        let list: [[String: Any]] = store.plugins.map { p in
            ["id": p.id, "enabled": p.enabled, "sourceURL": p.sourceURL, "installedAt": p.installedAt, "builtin": p.builtin]
        }
        guard let url = registryURL,
              let data = try? JSONSerialization.data(withJSONObject: ["version": 1, "plugins": list], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func materializeBuiltins() {
        guard let root = pluginsRoot else { return }
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        for builtin in PluginBuiltins.all {
            let dir = root.appendingPathComponent(builtin.manifest.id, isDirectory: true)
            let manifestURL = dir.appendingPathComponent("manifest.json")
            let entryURL = dir.appendingPathComponent(builtin.manifest.entry)
            var currentVersion = ""
            if let data = try? Data(contentsOf: manifestURL),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                currentVersion = JSONField.string(dict["version"])
            }
            if currentVersion != builtin.manifest.version || !fm.fileExists(atPath: entryURL.path) {
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                if let data = try? JSONSerialization.data(withJSONObject: builtin.manifest.toDict(), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
                    try? data.write(to: manifestURL, options: .atomic)
                }
                try? builtin.js.write(to: entryURL, atomically: true, encoding: .utf8)
            }
        }
    }

    private func loadAllEnabled() {
        guard let store else { return }
        for i in store.plugins.indices {
            guard store.plugins[i].enabled else { store.plugins[i].loadError = nil; store.plugins[i].panel = nil; continue }
            loadPluginIntoStore(at: i)
        }
    }

    private func folder(for id: String) -> URL? {
        pluginsRoot?.appendingPathComponent(id, isDirectory: true)
    }

    private func loadPluginIntoStore(at index: Int) {
        guard let store, let folder = folder(for: store.plugins[index].id) else { return }
        let manifest = store.plugins[index].manifest
        let entryURL = folder.appendingPathComponent(manifest.entry)
        guard fm.fileExists(atPath: entryURL.path) else {
            store.plugins[index].loadError = "入口脚本不存在：\(manifest.entry)"
            store.plugins[index].panel = nil
            instances.removeValue(forKey: manifest.id)
            return
        }
        guard let inst = PluginInstance(manifest: manifest, folderURL: folder, dataDirectory: store.dataDirectory, manager: self) else {
            store.plugins[index].loadError = "无法创建 JavaScript 运行环境"
            store.plugins[index].panel = nil
            return
        }
        instances[manifest.id] = inst
        store.plugins[index].panel = inst.panelSpec()
        store.plugins[index].loadError = inst.logs.isEmpty ? nil : inst.logs.joined(separator: "；")
        if store.plugins[index].panel != nil {
            ensurePanelState(pluginId: manifest.id, autoRefresh: true)
        }
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        guard let store, let i = store.plugins.firstIndex(where: { $0.id == id }) else { return }
        store.plugins[i].enabled = enabled
        if enabled {
            pluginCommands = pluginCommands.filter { $0.value != id }
            loadPluginIntoStore(at: i)
            if let err = store.plugins[i].loadError { store.pluginNotice = "已启用「\(store.plugins[i].manifest.name)」，但加载出现错误：\(err)" }
            else { store.pluginNotice = "已启用「\(store.plugins[i].manifest.name)」。" }
        } else {
            instances.removeValue(forKey: id)
            pluginCommands = pluginCommands.filter { $0.value != id }
            store.plugins[i].loadError = nil
            store.plugins[i].panel = nil
            store.pluginNotice = "已停用「\(store.plugins[i].manifest.name)」。"
        }
        writeRegistry()
    }

    func reload(_ id: String) {
        guard let store, let i = store.plugins.firstIndex(where: { $0.id == id }) else { return }
        instances.removeValue(forKey: id)
        pluginCommands = pluginCommands.filter { $0.value != id }
        if store.plugins[i].enabled {
            loadPluginIntoStore(at: i)
            store.pluginNotice = store.plugins[i].loadError == nil ? "已重载「\(store.plugins[i].manifest.name)」。" : "重载「\(store.plugins[i].manifest.name)」出现错误：\(store.plugins[i].loadError ?? "")"
        } else {
            store.pluginNotice = "插件已停用，启用后才会运行。"
        }
    }

    func uninstall(_ id: String) {
        guard let store, let i = store.plugins.firstIndex(where: { $0.id == id }) else { return }
        guard !store.plugins[i].builtin else {
            store.pluginNotice = "内置插件随应用更新，不可删除。"
            return
        }
        instances.removeValue(forKey: id)
        pluginCommands = pluginCommands.filter { $0.value != id }
        if let folder = folder(for: id) {
            let root = pluginsRoot?.standardizedFileURL.path ?? ""
            if folder.standardizedFileURL.path.hasPrefix(root + "/") { try? fm.removeItem(at: folder) }
        }
        store.plugins.remove(at: i)
        store.pluginUpdates.removeValue(forKey: id)
        writeRegistry()
        store.pluginNotice = "已卸载灯下插件「\(id)」。"
    }

    // MARK: 宿主操作与沙盒审计

    func recordAudit(pluginId: String, op: String, allowed: Bool, detail: String) {
        guard let store else { return }
        let entry = PluginAuditEntry(at: isoNowString(), pluginId: pluginId, op: op, allowed: allowed, detail: detail)
        store.pluginAudit.insert(entry, at: 0)
        if store.pluginAudit.count > 120 { store.pluginAudit.removeLast(store.pluginAudit.count - 120) }
    }

    private func manifest(for id: String) -> PluginManifest? {
        store?.plugins.first(where: { $0.id == id })?.manifest
    }

    private enum HTTPGetCheck { case success(URL), failure(String) }

    private func validateHTTPGet(pluginId: String, manifest: PluginManifest, args: [String: Any]) -> HTTPGetCheck {
        let url = JSONField.string(args["url"])
        guard manifest.permissions.network.contains(where: { _ in true }), PluginSandbox.networkAllowed(url: url, permissions: manifest.permissions) else {
            recordAudit(pluginId: pluginId, op: "http.get", allowed: false, detail: "域名不在白名单：\(url.prefix(120))")
            let obj: [String: Any] = ["error": "权限不足：目标地址不在插件网络白名单内"]
            return .failure((try? JSONSerialization.data(withJSONObject: obj)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}")
        }
        guard let realURL = URL(string: url) else {
            let obj: [String: Any] = ["error": "URL 无效"]
            return .failure((try? JSONSerialization.data(withJSONObject: obj)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}")
        }
        return .success(realURL)
    }

    /// P1-13：异步宿主入口；目前仅 http.get 走 URLSession 异步回调，其余操作复用同步实现。
    func handleHostOpAsync(pluginId: String, op: String, argsJSON: String, completion: @escaping (String) -> Void) {
        guard op == "http.get" else {
            completion(handleHostOp(pluginId: pluginId, op: op, argsJSON: argsJSON))
            return
        }
        guard let manifest = manifest(for: pluginId) else {
            completion("{\"error\":\"插件未加载\"}")
            return
        }
        let args: [String: Any] = {
            guard let data = argsJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            return obj
        }()
        let realURL: URL
        switch validateHTTPGet(pluginId: pluginId, manifest: manifest, args: args) {
        case .failure(let err): completion(err); return
        case .success(let url): realURL = url
        }
        recordAudit(pluginId: pluginId, op: "http.get", allowed: true, detail: String(realURL.absoluteString.prefix(160)))
        let guardDelegate = PluginHTTPGuard(permissions: manifest.permissions)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 6
        let session = URLSession(configuration: cfg, delegate: guardDelegate, delegateQueue: nil)
        var req = URLRequest(url: realURL, timeoutInterval: 6)
        req.httpMethod = "GET"
        req.setValue("Atelier-Plugin/\(manifest.id)", forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: req)
        guardDelegate.task = task
        guardDelegate.onFinish = { result in
            session.invalidateAndCancel()
            DispatchQueue.main.async {
                if let d = try? JSONSerialization.data(withJSONObject: result), let str = String(data: d, encoding: .utf8) {
                    completion(str)
                } else {
                    completion("{\"error\":\"响应序列化失败\"}")
                }
            }
        }
        let timeout = DispatchWorkItem { [weak guardDelegate] in guardDelegate?.timeoutFired() }
        guardDelegate.timeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: timeout)
        task.resume()
    }

    func handleHostOp(pluginId: String, op: String, argsJSON: String) -> String {
        guard let manifest = manifest(for: pluginId), let store else { return "{\"error\":\"插件未加载\"}" }
        let args = (argsJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? [:]
        func reply(_ obj: [String: Any]) -> String {
            (try? JSONSerialization.data(withJSONObject: obj)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        }
        switch op {
        case "command.register":
            let rawName = JSONField.string(args["name"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let cleaned = rawName.hasPrefix("/") ? String(rawName.dropFirst()) : rawName
            guard !cleaned.isEmpty, cleaned.count <= 32,
                  cleaned.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }) else {
                return reply(["error": "命令名只能包含字母数字与 - _"])
            }
            pluginCommands[cleaned] = pluginId
            return reply(["ok": true, "name": cleaned])
        case "character.get":
            guard manifest.permissions.readLibrary else {
                recordAudit(pluginId: pluginId, op: "character.get", allowed: false, detail: "清单未声明 readLibrary 权限")
                return reply(["error": "权限不足：未声明 readLibrary 权限"])
            }
            var out: [String: Any] = ["ok": true, "chatId": store.currentSession?.id ?? "", "userName": store.personaName]
            if let c = store.currentCharacter {
                out["character"] = [
                    "id": c.id, "name": c.name, "description": c.description, "personality": c.personality,
                    "scenario": c.scenario, "firstMessage": c.firstMessage, "tags": c.tags,
                    "creatorNotes": c.creatorNotes, "systemPrompt": c.systemPrompt,
                    "loreCount": c.loreEntries.count
                ]
            } else if let g = store.currentGroup {
                out["character"] = ["id": "group:\(g.id)", "name": g.name, "description": "", "tags": [] as [String]]
            } else {
                out["character"] = [String: Any]()
            }
            recordAudit(pluginId: pluginId, op: "character.get", allowed: true, detail: "读取当前角色信息")
            return reply(out)
        case "chat.getMessages":
            guard manifest.permissions.readLibrary else {
                recordAudit(pluginId: pluginId, op: "chat.getMessages", allowed: false, detail: "清单未声明 readLibrary 权限")
                return reply(["error": "权限不足：未声明 readLibrary 权限"])
            }
            let all = store.currentSession?.messages ?? []
            let limit = max(0, JSONField.int(args["limit"], default: 0))
            let slice = limit > 0 ? Array(all.suffix(limit)) : all
            let offset = all.count - slice.count
            let items: [[String: Any]] = slice.enumerated().map { i, m in
                ["index": offset + i, "id": m.id, "role": m.role, "speaker": m.speakerName, "content": m.content, "createdAt": m.createdAt]
            }
            recordAudit(pluginId: pluginId, op: "chat.getMessages", allowed: true, detail: "读取 \(items.count) 条消息")
            return reply(["ok": true, "messages": items, "total": all.count])
        case "chat.appendMessage":
            guard manifest.permissions.writeData else {
                recordAudit(pluginId: pluginId, op: "chat.appendMessage", allowed: false, detail: "清单未声明 writeData 权限")
                return reply(["error": "权限不足：写入消息需要 writeData 权限"])
            }
            guard let session = store.currentSession, !session.isArchived else { return reply(["error": "当前没有可写入的会话或会话已归档"]) }
            let content = JSONField.string(args["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty, content.count <= 20_000 else { return reply(["error": "消息内容为空或超过 20000 字"]) }
            let roleRaw = JSONField.string(args["role"]).lowercased()
            let role = ["user", "assistant", "system"].contains(roleRaw) ? roleRaw : "assistant"
            let speaker = role == "assistant" ? JSONField.string(args["speaker"]) : ""
            let now = FormattingHelpers.nowISO()
            let msg = ChatMessage(id: "msg-\(UUID().uuidString.lowercased())", role: role, content: content, createdAt: now, speakerName: speaker)
            store.mutateSession(key: session.key) { s in s.messages.append(msg); s.updatedAt = now }
            _ = store.persistSession(key: session.key)
            recordAudit(pluginId: pluginId, op: "chat.appendMessage", allowed: true, detail: "追加 \(role) 消息 \(msg.id)")
            return reply(["ok": true, "id": msg.id, "index": max(0, (store.currentSession?.messages.count ?? 1) - 1)])
        case "chat.setMessages":
            guard manifest.permissions.writeData else {
                recordAudit(pluginId: pluginId, op: "chat.setMessages", allowed: false, detail: "清单未声明 writeData 权限")
                return reply(["error": "权限不足：改写消息需要 writeData 权限"])
            }
            guard let session = store.currentSession, !session.isArchived else { return reply(["error": "当前没有可写入的会话或会话已归档"]) }
            let list = args["messages"] as? [[String: Any]] ?? []
            guard !list.isEmpty else { return reply(["ok": true, "changed": 0]) }
            var changed = 0
            store.mutateSession(key: session.key) { s in
                for item in list {
                    // content 键必须显式给出字符串，且不能为空：缺键时绝不把原消息清空。
                    guard let newContent = item["content"] as? String,
                          !newContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          newContent.count <= 20_000 else { continue }
                    var idx: Int?
                    if let i = (item["index"] as? NSNumber)?.intValue, s.messages.indices.contains(i) { idx = i }
                    else if let id = item["id"] as? String, let found = s.messages.firstIndex(where: { $0.id == id }) { idx = found }
                    guard let i = idx, s.messages.indices.contains(i) else { continue }
                    guard s.messages[i].content != newContent else { continue }
                    s.messages[i].content = newContent
                    let aidx = s.messages[i].alternativeIndex
                    if s.messages[i].alternatives.indices.contains(aidx) { s.messages[i].alternatives[aidx] = newContent }
                    changed += 1
                }
            }
            if changed > 0 { _ = store.persistSession(key: session.key) }
            recordAudit(pluginId: pluginId, op: "chat.setMessages", allowed: true, detail: "改写 \(changed) 条消息")
            return reply(["ok": true, "changed": changed])
        case "vars.get":
            guard manifest.permissions.readLibrary else {
                recordAudit(pluginId: pluginId, op: "vars.get", allowed: false, detail: "清单未声明 readLibrary 权限")
                return reply(["error": "权限不足：未声明 readLibrary 权限"])
            }
            var vars: [String: Any] = [:]
            for (k, v) in (store.currentSession?.macroVariables ?? [:]) { vars[k] = v }
            vars["stat_data"] = store.currentSession?.mvuStatData ?? [:]
            recordAudit(pluginId: pluginId, op: "vars.get", allowed: true, detail: "读取会话变量")
            return reply(["ok": true, "variables": vars])
        case "vars.set":
            guard manifest.permissions.writeData else {
                recordAudit(pluginId: pluginId, op: "vars.set", allowed: false, detail: "清单未声明 writeData 权限")
                return reply(["error": "权限不足：写入变量需要 writeData 权限"])
            }
            guard store.currentSession != nil else { return reply(["error": "当前没有会话"]) }
            guard let vars = args["variables"] as? [String: Any] else { return reply(["error": "variables 必须是对象"]) }
            // 合并写入：先把当前会话变量读出来，再覆盖/追加本次给出的键，避免部分写入把其他变量清空。
            var merged: [String: Any] = [:]
            if let curData = store.handleSTHostOp("vars.get", argsJSON: "{}").data(using: .utf8),
               let curObj = try? JSONSerialization.jsonObject(with: curData) as? [String: Any],
               let curVars = curObj["variables"] as? [String: Any] {
                merged = curVars
            }
            for (k, v) in vars {
                if k == "stat_data", let oldStat = merged[k] as? [String: Any], let newStat = v as? [String: Any] {
                    var stat = oldStat
                    for (sk, sv) in newStat { stat[sk] = sv }
                    merged[k] = stat
                } else {
                    merged[k] = v
                }
            }
            let setArgs: [String: Any] = ["variables": merged]
            guard JSONSerialization.isValidJSONObject(setArgs),
                  let setData = try? JSONSerialization.data(withJSONObject: setArgs),
                  let setJSON = String(data: setData, encoding: .utf8) else { return reply(["error": "参数无效"]) }
            let outRaw = store.handleSTHostOp("vars.set", argsJSON: setJSON)
            if let outData = outRaw.data(using: .utf8),
               let outObj = try? JSONSerialization.jsonObject(with: outData) as? [String: Any],
               let err = outObj["error"] as? String, !err.isEmpty {
                recordAudit(pluginId: pluginId, op: "vars.set", allowed: false, detail: "写入失败：\(err.prefix(60))")
                return reply(["error": err])
            }
            recordAudit(pluginId: pluginId, op: "vars.set", allowed: true, detail: "写入变量 \(vars.keys.count) 项（合并）")
            return reply(["ok": true])
        case "worldbook.get":
            guard manifest.permissions.readLibrary else {
                recordAudit(pluginId: pluginId, op: "worldbook.get", allowed: false, detail: "清单未声明 readLibrary 权限")
                return reply(["error": "权限不足：未声明 readLibrary 权限"])
            }
            let entries = store.stWorldbookEntryDicts()
            recordAudit(pluginId: pluginId, op: "worldbook.get", allowed: true, detail: "读取 \(entries.count) 条世界书条目")
            return reply(["ok": true, "entries": entries])
        case "random":
            let sides = max(2, min(1000, JSONField.int(args["sides"], default: 6)))
            return reply(["value": AutoCheckEngine.secureRandomInt(upper: sides) + 1])
        case "audit":
            let msg = JSONField.string(args["message"]).prefix(200)
            recordAudit(pluginId: pluginId, op: "note", allowed: true, detail: String(msg))
            return reply(["ok": true])
        case "storage.set":
            guard manifest.permissions.storage else {
                recordAudit(pluginId: pluginId, op: "storage.set", allowed: false, detail: "清单未声明 storage 权限")
                return reply(["error": "权限不足：未声明 storage 权限"])
            }
            let key = JSONField.string(args["key"])
            guard !key.isEmpty, key.count <= 120 else { return reply(["error": "storage key 无效"]) }
            let url = folder(for: pluginId)?.appendingPathComponent("storage.json")
            var dict: [String: Any] = [:]
            if let url, let data = try? Data(contentsOf: url), let cur = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { dict = cur }
            if let v = args["value"], !(v is NSNull) { dict[key] = v } else { dict.removeValue(forKey: key) }
            if let url, let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
                try? data.write(to: url, options: .atomic)
            }
            return reply(["ok": true])
        case "memory.list":
            guard manifest.permissions.readLibrary else {
                recordAudit(pluginId: pluginId, op: "memory.list", allowed: false, detail: "清单未声明 readLibrary 权限")
                return reply(["error": "权限不足：未声明 readLibrary 权限"])
            }
            let session = store.currentSession
            let facts = (session?.memoryBook ?? []).map { ["id": $0.id, "content": $0.content, "sourceMessageId": $0.sourceMessageId] as [String: Any] }
            let summary = session?.memorySummary ?? ""
            recordAudit(pluginId: pluginId, op: "memory.list", allowed: true, detail: "读取 \(facts.count) 条记忆")
            return reply(["ok": true, "items": facts, "summary": summary])
        case "memory.add":
            guard manifest.permissions.writeData else {
                recordAudit(pluginId: pluginId, op: "memory.add", allowed: false, detail: "清单未声明 writeData 权限")
                return reply(["error": "权限不足：未声明 writeData 权限"])
            }
            let text = JSONField.string(args["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 500 else { return reply(["error": "记忆内容为空或超过 500 字"]) }
            let ok = store.addMemoryFactFromPlugin(text)
            recordAudit(pluginId: pluginId, op: "memory.add", allowed: ok, detail: "写入记忆：\(text.prefix(40))")
            return reply(ok ? ["ok": true] : ["error": "当前没有进行中的会话或写入失败"])
        case "guide.add":
            guard manifest.permissions.writeData && manifest.permissions.promptInject else {
                recordAudit(pluginId: pluginId, op: "guide.add", allowed: false, detail: "清单未声明 writeData + promptInject 权限")
                return reply(["error": "权限不足：写入剧情指引需要 writeData 与 promptInject 权限"])
            }
            let text = JSONField.string(args["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return reply(["error": "指引内容为空"]) }
            let turns = max(1, min(10, JSONField.int(args["turns"], default: 1)))
            let ok = store.addGuide(text, turns: turns)
            recordAudit(pluginId: pluginId, op: "guide.add", allowed: ok, detail: "turns=\(turns) text=\(text.prefix(40))")
            return reply(ok ? ["ok": true] : ["error": "当前没有可写入指引的进行中会话"])
        case "http.get":
            // P1-13：同步宿主入口不再阻塞等待网络；校验失败仍立即返回权限错误，合法请求提示改用异步 API。
            switch validateHTTPGet(pluginId: pluginId, manifest: manifest, args: args) {
            case .failure(let err): return err
            case .success(let realURL):
                recordAudit(pluginId: pluginId, op: "http.get", allowed: true, detail: String(realURL.absoluteString.prefix(160)))
                return reply(["error": "http.get 为异步操作，请在 JS 中使用 await Atelier.http.get(url)"])
            }
        case "fate.roll":
            let rule = JSONField.string(args["rule"], default: "2d6")
            let difficulty = JSONField.string(args["difficulty"], default: "moderate")
            let rawName = JSONField.string(args["checkName"]).isEmpty ? JSONField.string(args["skillName"]) : JSONField.string(args["checkName"])
            let skillBonus = (args["skillBonus"] as? NSNumber)?.doubleValue ?? 0
            let modifier = (args["modifier"] as? NSNumber)?.doubleValue ?? 0
            let customTarget: Double? = (args["customTarget"] is NSNull) ? nil : (args["customTarget"] as? NSNumber)?.doubleValue
            let rivalBonus: Double? = (args["rivalBonus"] is NSNull) ? nil : (args["rivalBonus"] as? NSNumber)?.doubleValue
            let checkType = JSONField.string(args["checkType"], default: "normal")
            let forceRoll = JSONField.bool(args["forceRoll"], default: false)
            let hidden = JSONField.bool(args["hidden"], default: false)
            let allowAuto = JSONField.bool(args["allowAutoSuccess"], default: true)
            let reason = JSONField.string(args["reason"])
            let res = FateDiceEngine.rollCheck(rule: rule, difficulty: difficulty, checkName: rawName, skillBonus: skillBonus, modifier: modifier, customTarget: customTarget, checkType: checkType, rivalBonus: rivalBonus, allowAutoSuccess: allowAuto, forceRoll: forceRoll, hidden: hidden, reason: reason)
            return reply(res.toDict())
        case "fate.expression":
            let expr = JSONField.string(args["expression"])
            guard let res = FateDiceEngine.rollExpression(expr) else { return reply(["ok": false, "error": "骰子表达式无效，请写成如 2d6+1、1d20、d100 的形式"]) }
            let modText = res.bonus == 0 ? "" : (res.bonus > 0 ? "+\(res.bonus)" : "\(res.bonus)")
            return reply(["ok": true, "expression": res.expression, "dice": res.dice, "bonus": res.bonus, "total": res.total, "detail": "\(res.expression)：[\(res.dice.map(String.init).joined(separator: ", "))]\(modText) = \(res.total)"])
        case "fate.tape":
            let rule = JSONField.string(args["rule"], default: "2d6")
            let count = JSONField.int(args["count"], default: 6)
            let start = JSONField.int(args["startIndex"], default: 1)
            let tape = FateDiceEngine.generateFateTape(rule: rule, count: count, startIndex: start)
            return reply(["ok": true, "rule": tape.rule, "sides": tape.sides, "startIndex": tape.startIndex, "slots": tape.slots.map { ["index": $0.index, "symbol": $0.symbol, "dice": $0.dice, "rawTotal": $0.rawTotal] }])
        default:
            recordAudit(pluginId: pluginId, op: op, allowed: false, detail: "未知宿主操作")
            return reply(["error": "未知宿主操作：\(op)"])
        }
    }

    // MARK: 生命周期事件与插件斜杠命令

    /// 向所有已启用插件广播生命周期事件（Atelier.on(event, fn) 接收）。
    /// 已知事件：chat_changed / message_sent / message_received / message_edited / message_deleted / message_swiped / generation_started / generation_stopped。
    func emit(_ event: String, payload: [String: Any] = [:]) {
        guard let store, !store.plugins.isEmpty else { return }
        var base: [String: Any] = [
            "event": event,
            "chatId": store.currentSession?.id ?? "",
            "sessionKey": store.currentSession?.key ?? "",
            "characterName": store.currentCharacter?.name ?? store.currentGroup?.name ?? "",
            "userName": store.personaName
        ]
        for (k, v) in payload where k != "event" { base[k] = v }
        guard JSONSerialization.isValidJSONObject(base),
              let data = try? JSONSerialization.data(withJSONObject: base),
              let json = String(data: data, encoding: .utf8) else { return }
        for p in store.plugins where p.enabled {
            guard let inst = instances[p.id] else { continue }
            let res = inst.dispatch(event: event, payloadJSON: json)
            let err = JSONField.string(res["error"])
            if JSONField.bool(res["ok"], default: true) == false, !err.isEmpty {
                inst.logs.append("\(event)：\(err)")
                if inst.logs.count > 30 { inst.logs.removeFirst(inst.logs.count - 30) }
            }
        }
    }

    /// 执行已注册的插件斜杠命令；未注册时返回 nil（交由 STScript 引擎报错）。
    func runPluginCommand(_ rawName: String, rawArgs: String) -> String? {
        let key = rawName.lowercased().replacingOccurrences(of: "/", with: "")
        guard let pid = pluginCommands[key], let inst = instances[pid] else { return nil }
        let res = inst.runCommand(key, args: rawArgs)
        let ok = JSONField.bool(res["ok"], default: false)
        let output = JSONField.string(res["output"])
        let err = JSONField.string(res["error"])
        recordAudit(pluginId: pid, op: "slash.\(key)", allowed: ok, detail: ok ? "输出：\(output.prefix(80))" : "错误：\(err.prefix(80))")
        return ok ? output : "插件命令错误：\(err)"
    }

    func registeredSlashCommands() -> Set<String> {
        Set(pluginCommands.keys.map { "/" + $0 })
    }

    // MARK: 提示词与回复钩子

    func beforePromptInjections() -> [PromptInjection] {
        guard let store else { return [] }
        let enabled = store.plugins.filter { $0.enabled && $0.manifest.permissions.promptInject }
        guard !enabled.isEmpty else { return [] }
        let session = store.currentSession
        let recent: [[String: Any]] = (session?.messages ?? []).suffix(10).map { m in
            ["role": m.role, "speaker": m.speakerName, "content": String(MessageTextSanitizer.displayText(m.content).prefix(600))]
        }
        var variables: [String: Any] = [:]
        if let mvu = session?.mvuStatData as? [String: Any] { variables = mvu }
        let payload: [String: Any] = [
            "trigger": "prompt",
            "pluginId": "hook",
            "sessionId": session?.id ?? "",
            "characterName": store.currentCharacter?.name ?? store.currentGroup?.name ?? "",
            "userName": store.personaName,
            "recentMessages": recent,
            "variables": variables,
            "guideCount": session?.guideQueue.count ?? 0
        ]
        guard let payloadData = try? JSONSerialization.data(withJSONObject: payload),
              let payloadJSON = String(data: payloadData, encoding: .utf8) else { return [] }
        var out: [PromptInjection] = []
        for p in enabled {
            guard let inst = instances[p.id] else { continue }
            let res = inst.dispatch(event: "beforePrompt", payloadJSON: payloadJSON)
            guard JSONField.bool(res["ok"], default: false), let result = res["result"] as? [String: Any] else { continue }
            let items = result["injections"] as? [[String: Any]] ?? []
            for (idx, item) in items.enumerated() {
                let content = JSONField.string(item["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !content.isEmpty else { continue }
                let title = JSONField.string(item["title"]).isEmpty ? p.manifest.name : JSONField.string(item["title"])
                let pos = ["system", "depth"].contains(JSONField.string(item["position"])) ? JSONField.string(item["position"]) : "system"
                let role = ["system", "user", "assistant"].contains(JSONField.string(item["role"])) ? JSONField.string(item["role"]) : "system"
                out.append(PromptInjection(
                    id: "plugin-\(p.id)-\(idx)",
                    title: "插件 · \(title)",
                    content: content,
                    priority: max(10, min(90, JSONField.int(item["priority"], default: 55))),
                    position: pos,
                    depth: max(0, min(8, JSONField.int(item["depth"], default: 0))),
                    role: role,
                    maxTokens: max(40, min(800, JSONField.int(item["maxTokens"], default: 300)))
                ))
            }
        }
        return out
    }

    func afterReply(_ text: String, speakerName: String) -> String {
        guard let store, !text.isEmpty else { return text }
        let enabled = store.plugins.filter { $0.enabled && $0.manifest.permissions.promptInject }
        guard !enabled.isEmpty else { return text }
        let payload: [String: Any] = ["trigger": "afterReply", "text": text, "speakerName": speakerName, "userName": store.personaName]
        guard let data = try? JSONSerialization.data(withJSONObject: payload), let json = String(data: data, encoding: .utf8) else { return text }
        var out = text
        for p in enabled {
            guard let inst = instances[p.id] else { continue }
            let res = inst.dispatch(event: "afterReply", payloadJSON: json)
            guard JSONField.bool(res["ok"], default: false), let result = res["result"] as? [String: Any] else { continue }
            if let t = result["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out = t
            }
        }
        return out
    }

    // MARK: 插件面板

    func defaultsFor(pluginId: String) -> [String: String] {
        guard let plugin = store?.plugins.first(where: { $0.id == pluginId }), let spec = plugin.panel else { return [:] }
        var out: [String: String] = [:]
        for c in spec.controls { out[c.id] = c.defaultValue }
        return out
    }

    func ensurePanelState(pluginId: String, autoRefresh: Bool = false) {
        guard let store, let plugin = store.plugins.first(where: { $0.id == pluginId }), let spec = plugin.panel else { return }
        var state = store.pluginPanelState[pluginId] ?? [:]
        for c in spec.controls where state[c.id] == nil { state[c.id] = c.defaultValue }
        store.pluginPanelState[pluginId] = state
        if autoRefresh, spec.actions.contains(where: { $0.id == "refresh" }) || true {
            if let inst = instances[pluginId], let stData = try? JSONSerialization.data(withJSONObject: state), let stJSON = String(data: stData, encoding: .utf8) {
                let res = inst.runAction("refresh", stateJSON: stJSON)
                if JSONField.bool(res["ok"], default: false) {
                    applyActionResult(pluginId: pluginId, res: res, fallbackState: state)
                }
            }
        }
    }

    func runPanelAction(pluginId: String, actionId: String) {
        guard let store else { return }
        ensurePanelState(pluginId: pluginId)
        let state = store.pluginPanelState[pluginId] ?? defaultsFor(pluginId: pluginId)
        guard let inst = instances[pluginId] else {
            store.pluginNotice = "插件未加载，无法执行动作。"
            return
        }
        guard let stData = try? JSONSerialization.data(withJSONObject: state), let stJSON = String(data: stData, encoding: .utf8) else { return }
        let res = inst.runAction(actionId, stateJSON: stJSON)
        if !JSONField.bool(res["ok"], default: false) {
            let err = JSONField.string(res["error"])
            store.pluginNotice = "插件动作失败：\(err.isEmpty ? "未知错误" : err)"
            return
        }
        applyActionResult(pluginId: pluginId, res: res, fallbackState: state)
    }

    private func applyActionResult(pluginId: String, res: [String: Any], fallbackState: [String: String]) {
        guard let store else { return }
        var newState: [String: String] = [:]
        if let rawState = res["state"] as? [String: Any] {
            for (k, v) in rawState {
                if let s = v as? String { newState[k] = s }
                else if let n = v as? NSNumber {
                    if CFGetTypeID(n) == CFBooleanGetTypeID() { newState[k] = n.boolValue ? "true" : "false" }
                    else { newState[k] = n.doubleValue == n.doubleValue.rounded() ? String(n.intValue) : String(n.doubleValue) }
                } else if let arr = v as? [Any]? { if let arr { newState[k] = (try? JSONSerialization.data(withJSONObject: arr)).flatMap { String(data: $0, encoding: .utf8) } ?? "" } }
            }
        }
        store.pluginPanelState[pluginId] = newState.isEmpty ? fallbackState : newState
        if let rawFields = res["fields"] as? [String: Any] {
            var fields: [String: String] = [:]
            for (k, v) in rawFields {
                if let s = v as? String { fields[k] = s }
                else if let arr = v as? [String] { fields[k] = arr.joined(separator: "\n") }
                else if let arr = v as? [Any] { fields[k] = arr.map { "\($0)" }.joined(separator: "\n") }
                else if let n = v as? NSNumber { fields[k] = n.stringValue }
                else if !(v is NSNull) { fields[k] = "\(v)" }
            }
            store.pluginPanelFields[pluginId] = fields
        }
        let toast = JSONField.string(res["toast"])
        if !toast.isEmpty { store.pluginPanelToast[pluginId] = toast }
    }

    // MARK: 安装器（ZIP / GitHub）与更新检查

    private func unzip(_ zip: URL, to destination: URL) throws {
        do { try SafeArchive.unzip(zip: zip, to: destination) }
        catch { throw PluginInstallError.message(error.localizedDescription) }
    }

    func findPluginRoot(_ dir: URL, depth: Int = 0) -> URL? {
        if fm.fileExists(atPath: dir.appendingPathComponent("manifest.json").path) { return dir }
        guard depth < 3, let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return nil }
        for child in children {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if !isDir || child.lastPathComponent == "__MACOSX" { continue }
            if let found = findPluginRoot(child, depth: depth + 1) { return found }
        }
        return nil
    }

    @discardableResult
    func installFromExtractedFolder(_ root: URL, sourceURL: String, replaceBuiltin: Bool = false) throws -> InstalledPlugin {
        guard let store, let pluginsRoot else { throw PluginInstallError.message("数据目录不可用") }
        let manifestURL = root.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PluginInstallError.message("无法读取 manifest.json")
        }
        guard let manifest = PluginManifest.parse(dict) else {
            if PluginManifest.looksLikeSillyTavernManifest(dict) {
                throw PluginInstallError.message("这是 SillyTavern 扩展清单（display_name / js），不是灯下插件清单（id / name / version / entry），无法安装到灯下插件沙盒。请在「设置 → 插件 → 酒馆扩展」导入酒馆扩展（JavaScriptCore 兼容层，接入变量、消息、世界书、斜杠、正则、宏等宿主能力；依赖真实 DOM 的界面扩展不会渲染），或在「设置 → 插件 → 灯下插件」安装灯下原生插件。")
            }
            throw PluginInstallError.message("manifest.json 无效：需要 id、name、version（以及 entry 脚本）")
        }
        let entryURL = root.appendingPathComponent(manifest.entry)
        guard fm.fileExists(atPath: entryURL.path) else {
            throw PluginInstallError.message("清单里的入口脚本不存在：\(manifest.entry)")
        }
        let dest = pluginsRoot.appendingPathComponent(manifest.id, isDirectory: true)
        let existing = store.plugins.first(where: { $0.id == manifest.id })
        if let existing, existing.builtin && !replaceBuiltin {
            throw PluginInstallError.message("「\(manifest.name)」与内置插件同名，不能覆盖；如要自用请修改 manifest.json 的 id。")
        }
        if manifest.builtin {
            throw PluginInstallError.message("安装包不能声明 builtin: true，内置标识只保留给随酒馆分发的插件。")
        }
        // P1-14：先完整复制到临时目录并校验清单写入，成功后再原子换入，失败保留旧版本。
        let staging = pluginsRoot.appendingPathComponent(".\(manifest.id).staging-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let backup = pluginsRoot.appendingPathComponent(".\(manifest.id).old-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            let items = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            for item in items where item.lastPathComponent != "manifest.json" && !item.lastPathComponent.hasPrefix(".") {
                let target = staging.appendingPathComponent(item.lastPathComponent)
                if item.lastPathComponent == "index.js", let fresh = try? String(contentsOf: item, encoding: .utf8) {
                    try fresh.write(to: staging.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)
                } else {
                    try fm.copyItem(at: item, to: target)
                }
            }
            // 重新写入已清洗的清单（防止 builtin / entry 路径注入）
            let clean = try JSONSerialization.data(withJSONObject: manifest.toDict(), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try clean.write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
            guard fm.fileExists(atPath: staging.appendingPathComponent(manifest.entry).path) else {
                throw PluginInstallError.message("入口脚本复制失败：\(manifest.entry)")
            }
            if fm.fileExists(atPath: dest.path) {
                try? fm.removeItem(at: backup)
                try fm.moveItem(at: dest, to: backup)
            }
            do {
                try fm.moveItem(at: staging, to: dest)
            } catch {
                try? fm.moveItem(at: backup, to: dest)
                throw error
            }
            try? fm.removeItem(at: backup)
        } catch {
            try? fm.removeItem(at: staging)
            if let err = error as? PluginInstallError { throw err }
            throw PluginInstallError.message("安装失败（已保留旧版本）：\(error.localizedDescription)")
        }
        let now = isoNowString()
        var p = InstalledPlugin(manifest: manifest, enabled: true, builtin: false, sourceURL: sourceURL, installedAt: now)
        if let idx = store.plugins.firstIndex(where: { $0.id == manifest.id }) {
            store.plugins[idx] = p
            let wasEnabled = existing?.enabled ?? true
            store.plugins[idx].enabled = wasEnabled
            p = store.plugins[idx]
        } else {
            store.plugins.append(p)
        }
        instances.removeValue(forKey: manifest.id)
        if let idx = store.plugins.firstIndex(where: { $0.id == manifest.id }) {
            writeRegistry()
            loadPluginIntoStore(at: idx)
            store.pluginUpdates.removeValue(forKey: manifest.id)
            if let err = store.plugins[idx].loadError {
                store.pluginNotice = "已安装灯下插件「\(manifest.name)」v\(manifest.version)，但加载出现错误：\(err)"
            } else {
                store.pluginNotice = "已安装灯下插件「\(manifest.name)」v\(manifest.version)。"
            }
            return store.plugins[idx]
        }
        writeRegistry()
        return p
    }

    /// P1-15：UI 入口把 SafeArchive 解压（含 20 秒超时等待）放到后台线程，主线程只做清单校验与注册。
    @discardableResult
    func installFromZipAsync(_ zipURL: URL) async -> Result<InstalledPlugin, PluginInstallError> {
        let tmp = fm.temporaryDirectory.appendingPathComponent("atelier-plugin-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        do {
            let extractResult: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try SafeArchive.unzip(zip: zipURL, to: tmp); return .success(()) }
                catch { return .failure(error) }
            }.value
            try extractResult.get()
            guard let root = findPluginRoot(tmp) else { throw PluginInstallError.message("压缩包里没有找到 manifest.json") }
            let plugin = try installFromExtractedFolder(root, sourceURL: "zip:\(zipURL.lastPathComponent)")
            return .success(plugin)
        } catch let e as PluginInstallError {
            store?.pluginNotice = "安装失败：\(e.localizedDescription)"
            return .failure(e)
        } catch {
            let e = PluginInstallError.message(error.localizedDescription)
            store?.pluginNotice = "安装失败：\(error.localizedDescription)"
            return .failure(e)
        }
    }

    @discardableResult
    func installFromZip(_ zipURL: URL) -> Result<InstalledPlugin, PluginInstallError> {
        let tmp = fm.temporaryDirectory.appendingPathComponent("atelier-plugin-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        do {
            try unzip(zipURL, to: tmp)
            guard let root = findPluginRoot(tmp) else { throw PluginInstallError.message("压缩包里没有找到 manifest.json") }
            let plugin = try installFromExtractedFolder(root, sourceURL: "zip:\(zipURL.lastPathComponent)")
            return .success(plugin)
        } catch let e as PluginInstallError {
            store?.pluginNotice = "安装失败：\(e.localizedDescription)"
            return .failure(e)
        } catch {
            let e = PluginInstallError.message(error.localizedDescription)
            store?.pluginNotice = "安装失败：\(error.localizedDescription)"
            return .failure(e)
        }
    }

    /// 解析 GitHub 仓库地址，例如 https://github.com/owner/repo（可带 /tree/... 或 .git 后缀）。
    static func parseGitHubRepo(_ raw: String) -> (owner: String, repo: String)? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("github.com/") { s = "https://" + s }
        guard let comps = URLComponents(string: s), let host = comps.host?.lowercased(), host == "github.com" || host == "www.github.com" else { return nil }
        let parts = comps.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        var repo = parts[1]
        if repo.hasSuffix(".git") { repo = String(repo.dropLast(4)) }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        guard !owner.isEmpty, !repo.isEmpty, owner.unicodeScalars.allSatisfy({ allowed.contains($0) }), repo.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return (owner, repo)
    }

    @discardableResult
    func installFromGitHub(_ urlString: String) async -> Result<InstalledPlugin, PluginInstallError> {
        guard let (owner, repo) = PluginManager.parseGitHubRepo(urlString) else {
            let e = PluginInstallError.message("请输入 GitHub 仓库地址，例如 https://github.com/作者/仓库")
            store?.pluginNotice = e.localizedDescription
            return .failure(e)
        }
        guard let store else { return .failure(PluginInstallError.message("宿主不可用")) }
        let normalized = "https://github.com/\(owner)/\(repo)"
        store.pluginNotice = "正在从 GitHub 获取 \(owner)/\(repo)…"
        let tmp = fm.temporaryDirectory.appendingPathComponent("atelier-plugin-dl-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        var attempts: [String] = []
        var formatErrors: [String] = []
        // 1) 最新 Release（zipball_url）
        if let releaseZip = await PluginManager.fetchLatestReleaseZip(owner: owner, repo: repo) {
            let r = await downloadAndInstall(zipURL: releaseZip, to: tmp, sourceURL: normalized)
            if let plugin = r.plugin { return .success(plugin) }
            let err = r.error ?? "未知错误"
            attempts.append("Release 包：\(err)")
            if !err.hasPrefix("HTTP ") && !err.hasPrefix("网络请求失败") { formatErrors.append(err) }
        } else {
            attempts.append("无 Release")
        }
        // 2) 分支 main / master
        for branch in ["main", "master"] {
            guard let url = URL(string: "https://codeload.github.com/\(owner)/\(repo)/zip/refs/heads/\(branch)") else { continue }
            let r = await downloadAndInstall(zipURL: url, to: tmp, sourceURL: normalized)
            if let plugin = r.plugin { return .success(plugin) }
            let err = r.error ?? "下载失败"
            attempts.append("分支 \(branch)：\(err)")
            if !err.hasPrefix("HTTP ") && !err.hasPrefix("网络请求失败") { formatErrors.append(err) }
        }
        if !formatErrors.isEmpty {
            let e = PluginInstallError.message("GitHub 安装失败：\(formatErrors.first!)")
            store.pluginNotice = e.localizedDescription
            return .failure(e)
        }
        let e = PluginInstallError.message("GitHub 下载失败（\(attempts.joined(separator: "；"))）。可能网络无法访问 GitHub、仓库默认分支不是 main/master，或仓库为空。")
        store.pluginNotice = e.localizedDescription
        return .failure(e)
    }

    private static func fetchLatestReleaseZip(owner: String, repo: String) async -> URL? {
        guard let api = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest") else { return nil }
        var req = URLRequest(url: api, timeoutInterval: 12)
        req.setValue("Atelier", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let zip = obj["zipball_url"] as? String, let u = URL(string: zip) { return u }
        if let assets = obj["assets"] as? [[String: Any]], let first = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".zip") == true }), let s = first["browser_download_url"] as? String {
            return URL(string: s)
        }
        return nil
    }

    private func downloadAndInstall(zipURL: URL, to tmp: URL, sourceURL: String) async -> (plugin: InstalledPlugin?, error: String?) {
        var req = URLRequest(url: zipURL, timeoutInterval: 25)
        req.setValue("Atelier", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else {
            return (nil, "网络请求失败（无法连接 GitHub 下载服务器）")
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { return (nil, "HTTP \(code)") }
        guard !data.isEmpty else { return (nil, "下载内容为空") }
        let zipFile = tmp.appendingPathComponent("pkg-\(UUID().uuidString).zip")
        do { try fm.createDirectory(at: tmp, withIntermediateDirectories: true) } catch { return (nil, error.localizedDescription) }
        guard (try? data.write(to: zipFile)) != nil else { return (nil, "写入临时文件失败") }
        let extractDir = tmp.appendingPathComponent("x-\(UUID().uuidString)", isDirectory: true)
        do {
            try unzip(zipFile, to: extractDir)
            guard let root = findPluginRoot(extractDir) else { return (nil, "压缩包内找不到 manifest.json") }
            let plugin = try installFromExtractedFolder(root, sourceURL: sourceURL, replaceBuiltin: false)
            return (plugin, nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    /// 检查全部已安装插件的更新（GitHub 来源查询最新 Release tag）。
    func checkForUpdates() async {
        guard let store else { return }
        let candidates = store.plugins.filter { PluginManager.parseGitHubRepo($0.sourceURL) != nil }
        if candidates.isEmpty {
            store.pluginNotice = "没有可从 GitHub 检查更新的第三方灯下插件（内置插件随应用更新）。"
            return
        }
        var found = 0
        var failed = 0
        for p in candidates {
            guard let (owner, repo) = PluginManager.parseGitHubRepo(p.sourceURL) else { continue }
            guard let api = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest") else { continue }
            var req = URLRequest(url: api, timeoutInterval: 12)
            req.setValue("Atelier", forHTTPHeaderField: "User-Agent")
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = obj["tag_name"] as? String else { failed += 1; continue }
            if PluginSandbox.compareVersions(tag, p.manifest.version) > 0 {
                store.pluginUpdates[p.id] = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                found += 1
            } else {
                store.pluginUpdates.removeValue(forKey: p.id)
            }
        }
        store.pluginNotice = "更新检查完成：\(found) 个插件有新版本" + (failed > 0 ? "，\(failed) 个仓库无法访问 Releases" : "") + "。"
    }

    func update(_ id: String) async {
        guard let store, let p = store.plugins.first(where: { $0.id == id }), let newVersion = store.pluginUpdates[id] else { return }
        guard p.sourceURL.hasPrefix("https://github.com/") else {
            store.pluginNotice = "该插件不是 GitHub 仓库来源，请下载新版 ZIP 后重新安装。"
            return
        }
        let prev = p
        let result = await installFromGitHub(p.sourceURL)
        switch result {
        case .success(let installed):
            if PluginSandbox.compareVersions(installed.manifest.version, prev.manifest.version) > 0 {
                store.pluginUpdates.removeValue(forKey: id)
                store.pluginNotice = "已将「\(installed.manifest.name)」从 v\(prev.manifest.version) 更新到 v\(installed.manifest.version)。"
            } else {
                store.pluginUpdates.removeValue(forKey: id)
                store.pluginNotice = "已重新安装「\(installed.manifest.name)」v\(installed.manifest.version)（目标版本 v\(newVersion)）。"
            }
        case .failure(let e):
            store.pluginNotice = "更新失败：\(e.localizedDescription)"
        }
    }
}

/// P1-13：插件 http.get 的受限 URLSession delegate（重定向白名单校验 + 大小上限 + 超时 + 异步回调，不在任何线程阻塞等待）。
final class PluginHTTPGuard: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let permissions: PluginPermissions
    private let lock = NSLock()
    private var finished = false
    private var data = Data()
    private var status = 0
    private var errorText: String?
    private var redirectBlocked = false
    private let maxBytes = 262_144
    weak var task: URLSessionTask?
    var timeoutWorkItem: DispatchWorkItem?
    var onFinish: (([String: Any]) -> Void)?

    init(permissions: PluginPermissions) { self.permissions = permissions }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let target = request.url?.absoluteString ?? ""
        if PluginSandbox.networkAllowed(url: target, permissions: permissions) {
            completionHandler(request)
        } else {
            lock.lock(); redirectBlocked = true; lock.unlock()
            completionHandler(nil)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let expected = response.expectedContentLength
        lock.unlock()
        if expected > Int64(maxBytes * 4) {
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        lock.lock()
        if data.count < maxBytes {
            let room = maxBytes - data.count
            data.append(chunk.prefix(room))
        }
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(error: error)
    }

    /// 超时由外部 DispatchWorkItem 触发；取消请求并返回明确错误。
    func timeoutFired() {
        task?.cancel()
        finish(error: nil, forcedError: "请求超时")
    }

    private func finish(error: Error?, forcedError: String? = nil) {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        timeoutWorkItem?.cancel()
        if let forcedError { errorText = forcedError }
        else if let error {
            if redirectBlocked { errorText = "重定向目标不在网络白名单内，已阻止" }
            else { errorText = error.localizedDescription }
        }
        let result: [String: Any]
        if let errorText { result = ["error": errorText] }
        else if redirectBlocked { result = ["error": "重定向目标不在网络白名单内，已阻止"] }
        else {
            let text = String(data: data, encoding: .utf8) ?? ""
            result = ["status": status, "body": text]
        }
        let cb = onFinish
        onFinish = nil
        lock.unlock()
        cb?(result)
    }
}
