#if ATELIER_SELF_TEST
import Foundation

// MARK: - 0.8.46（#21）插件 SDK 与酒馆扩展兼容增强自检
// 覆盖：21-1 插件宿主 op（chat/vars/worldbook/character）、21-2 插件生命周期事件、21-3 酒馆扩展事件派发、
// 21-4 角色卡内嵌酒馆助手脚本解析与导入、21-6 扩展依赖缺失提示、21-7 无 WebView 自动运行器、21-8 插件斜杠命令。

@MainActor
enum PluginCompatSelfTests {
    static func run(check: (Bool, String) -> Void) {
        guard let iso = makeIsolatedStore() else {
            check(false, "#21 自检：无法创建隔离 Store")
            return
        }
        iso.personaName = "玩家"
        let card = CharacterCard(
            id: "char-plugincompat", name: "星尘", description: "{{char}}住在钟楼里。", personality: "安静", scenario: "雨夜",
            firstMessage: "欢迎来到钟楼。", alternateGreetings: [], tags: ["测试"], avatarURL: nil, portraitURL: nil,
            loreEntries: [], creatorNotes: ""
        )
        _ = iso.saveCharacterCard(card)
        _ = iso.startWithGreeting(nil, for: card)

        testPluginHostOpsAndCommands(iso, check: check)
        testPluginPermissions(iso, check: check)
        testSTEventDispatch(iso, check: check)
        testCardHelperScripts(iso, card: card, check: check)
        testSTDependencyCheck(iso, check: check)
        testAutoRunner(iso, check: check)
    }

    private static func makeIsolatedStore() -> Store? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-plugincompat-selftest-\(UUID().uuidString)")
        let shards = dir.appendingPathComponent("shards")
        do {
            try FileManager.default.createDirectory(at: shards.appendingPathComponent("characters"), withIntermediateDirectories: true)
            try "{}".data(using: .utf8)?.write(to: shards.appendingPathComponent("meta.json"))
            try "{}".data(using: .utf8)?.write(to: shards.appendingPathComponent("library.json"))
        } catch { return nil }
        setenv("ATELIER_DATA_DIR", dir.path, 1)
        let store = Store()
        unsetenv("ATELIER_DATA_DIR")
        return store
    }

    /// 在隔离 Store 的 plugins 目录写入一个第三方插件并重新加载。
    private static func writePlugin(_ iso: Store, id: String, permissions: [String: Any], js: String) {
        let fm = FileManager.default
        let dir = iso.dataDirectory.appendingPathComponent("plugins", isDirectory: true).appendingPathComponent(id, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifest: [String: Any] = [
            "id": id, "name": "自检插件-\(id)", "version": "1.0.0", "detail": "自检用", "author": "selftest",
            "entry": "index.js", "permissions": permissions
        ]
        if let d = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted]) {
            try? d.write(to: dir.appendingPathComponent("manifest.json"))
        }
        try? js.write(to: dir.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)
    }

    // MARK: 21-1 / 21-2 / 21-8：插件宿主 op、生命周期事件、斜杠命令

    private static func testPluginHostOpsAndCommands(_ iso: Store, check: (Bool, String) -> Void) {
        let js = #"""
        Atelier.on('message_sent', function(p) {
          Atelier.vars.set({ lastSent: String(p.content || ''), lastEvt: String(p.event || '') });
          Atelier.chat.appendMessage('assistant', 'echo:' + String(p.content || ''), '插件回声');
        });
        Atelier.command('greet', function(args) { return 'hello ' + (args && args.name ? args.name : String(args || '')); });
        """#
        writePlugin(iso, id: "tc-agent", permissions: ["readLibrary": true, "writeData": true], js: js)
        let pm = iso.pluginManager
        pm.reloadAll()
        let loaded = iso.plugins.first(where: { $0.id == "tc-agent" && $0.enabled && $0.loadError == nil })
        check(loaded != nil, "#21 插件加载：写入第三方插件后 reloadAll 能加载（loadError=\(iso.plugins.first(where: { $0.id == "tc-agent" })?.loadError ?? "nil")）")

        let beforeCount = iso.currentSession?.messages.count ?? 0
        pm.emit("message_sent", payload: ["content": "你好", "messageId": "m-test"])
        let appended = iso.currentSession?.messages.last
        check(appended?.role == "assistant" && appended?.content == "echo:你好" && (iso.currentSession?.messages.count ?? 0) == beforeCount + 1,
              "#21 插件宿主 op：chat.appendMessage 写入当前会话（last=\(appended?.content ?? "nil")）")
        check(iso.currentSession?.macroVariables["lastSent"] == "你好" && iso.currentSession?.macroVariables["lastEvt"] == "message_sent",
              "#21 插件生命周期事件：message_sent 广播到 Atelier.on 处理器，并可经 vars.set 写回会话变量")

        // 宿主 op：chat.getMessages / vars.get / worldbook.get / character.get
        let getMsgs = pm.handleHostOp(pluginId: "tc-agent", op: "chat.getMessages", argsJSON: "{\"limit\":2}")
        let getMsgsObj = (try? JSONSerialization.jsonObject(with: Data(getMsgs.utf8))) as? [String: Any] ?? [:]
        let msgsArr = getMsgsObj["messages"] as? [[String: Any]] ?? []
        check(JSONField.bool(getMsgsObj["ok"], default: false) && msgsArr.count == 2,
              "#21 插件宿主 op：chat.getMessages 支持 limit 限制（返回 \(msgsArr.count) 条）")
        let varsRaw = pm.handleHostOp(pluginId: "tc-agent", op: "vars.get", argsJSON: "{}")
        check(varsRaw.contains("lastSent") && varsRaw.contains("你好"), "#21 插件宿主 op：vars.get 返回会话 macroVariables")
        let charRaw = pm.handleHostOp(pluginId: "tc-agent", op: "character.get", argsJSON: "{}")
        check(charRaw.contains("星尘"), "#21 插件宿主 op：character.get 返回当前角色信息")
        let wbRaw = pm.handleHostOp(pluginId: "tc-agent", op: "worldbook.get", argsJSON: "{}")
        check(wbRaw.contains("\"ok\":true"), "#21 插件宿主 op：worldbook.get 正常返回")

        // 21-8 斜杠命令
        check(pm.registeredSlashCommands().contains("/greet"), "#21 插件斜杠命令：Atelier.command 注册后出现在 registeredSlashCommands")
        let out = pm.runPluginCommand("/greet", rawArgs: "\"Ada\"")
        check(out == "hello Ada", "#21 插件斜杠命令：runPluginCommand 执行并返回插件输出（结果 \(out ?? "nil")）")
        check(pm.runPluginCommand("nope", rawArgs: "\"x\"") == nil, "#21 插件斜杠命令：未注册命令返回 nil 交由 STScript 报错")
        check(StScriptEngine.isStScriptInput("/greet Ada", extraCommands: pm.registeredSlashCommands()),
              "#21 插件斜杠命令：isStScriptInput 识别插件命令为 STScript 输入")

        // 走 STScript 解释器默认分支 → 插件命令回调
        var ctx = iso.makeStScriptContext()
        ctx.pluginCommandHandler = { name, raw in pm.runPluginCommand(name, rawArgs: raw) }
        let run = StScriptEngine.run("/greet \"Stella\" | /echo {{pipe}}", context: ctx)
        let result = StScriptEngine.run("/greet \"Stella\"", context: ctx)
        check(result.ok && result.output == "hello Stella",
              "#21 插件斜杠命令：经 STScript 引擎默认分支调用插件命令（ok=\(result.ok)，output=\(result.output)，errors=\(result.errors)）")
        _ = run

        // 审计
        check(iso.pluginAudit.contains(where: { $0.pluginId == "tc-agent" && $0.op == "slash.greet" && $0.allowed }),
              "#21 插件斜杠命令：执行后写入插件审计日志")

        // 回归：插件 vars.set 必须合并写入，不能把其他会话变量清空
        _ = iso.handleSTHostOp("vars.set", argsJSON: "{\"variables\":{\"keepVar\":\"yes\",\"lastSent\":\"你好\",\"lastEvt\":\"message_sent\"}}")
        let mergeRaw = pm.handleHostOp(pluginId: "tc-agent", op: "vars.set", argsJSON: "{\"variables\":{\"partial\":\"1\"}}")
        let mv = iso.currentSession?.macroVariables ?? [:]
        check(mergeRaw.contains("\"ok\":true") && mv["keepVar"] == "yes" && mv["partial"] == "1" && mv["lastSent"] == "你好",
              "#21 插件 vars.set：合并写入保留原有变量（keepVar=\(mv["keepVar"] ?? "nil")，partial=\(mv["partial"] ?? "nil")）")

        // 回归：chat.setMessages 缺 content / 空内容不得清空消息；有效内容或按 id 回退可改写
        let lastMsg = iso.currentSession?.messages.last
        let msgId = lastMsg?.id ?? ""
        let beforeText = lastMsg?.content ?? ""
        let missingRaw = pm.handleHostOp(pluginId: "tc-agent", op: "chat.setMessages", argsJSON: "{\"messages\":[{\"id\":\"\(msgId)\"}]}")
        check(iso.currentSession?.messages.last?.content == beforeText && missingRaw.contains("\"changed\":0"),
              "#21 插件 chat.setMessages：缺少 content 字段时跳过，不清空原消息")
        _ = pm.handleHostOp(pluginId: "tc-agent", op: "chat.setMessages", argsJSON: "{\"messages\":[{\"id\":\"\(msgId)\",\"content\":\"   \"}]}")
        check(iso.currentSession?.messages.last?.content == beforeText, "#21 插件 chat.setMessages：空内容被拒绝，原消息保留")
        let fallbackRaw = pm.handleHostOp(pluginId: "tc-agent", op: "chat.setMessages", argsJSON: "{\"messages\":[{\"index\":999,\"id\":\"\(msgId)\",\"content\":\"改写后的回声\"}]}")
        check(fallbackRaw.contains("\"changed\":1") && iso.currentSession?.messages.last?.content == "改写后的回声",
              "#21 插件 chat.setMessages：index 越界时回退按 id 查找并改写（\(fallbackRaw)）")

        // 回归：插件重载后旧斜杠命令必须清除
        writePlugin(iso, id: "tc-cmd", permissions: ["readLibrary": true], js: "Atelier.command('onlynow', function(){ return 'x'; });")
        pm.reloadAll()
        let hadCmd = pm.registeredSlashCommands().contains("/onlynow")
        let cmdDir = iso.dataDirectory.appendingPathComponent("plugins", isDirectory: true).appendingPathComponent("tc-cmd", isDirectory: true)
        try? "// 重载后不再注册任何命令\n".write(to: cmdDir.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)
        pm.reload("tc-cmd")
        let stillHasCmd = pm.registeredSlashCommands().contains("/onlynow")
        check(hadCmd && !stillHasCmd, "#21 插件重载：重载后旧斜杠命令被清除（before=\(hadCmd)，after=\(stillHasCmd)）")
        pm.uninstall("tc-cmd")
    }

    // MARK: 21-1 权限闸门

    private static func testPluginPermissions(_ iso: Store, check: (Bool, String) -> Void) {
        writePlugin(iso, id: "tc-readonly", permissions: ["readLibrary": true], js: "// 只读插件\n")
        iso.pluginManager.reloadAll()
        let setRaw = iso.pluginManager.handleHostOp(pluginId: "tc-readonly", op: "vars.set", argsJSON: "{\"variables\":{\"x\":\"1\"}}")
        check(setRaw.contains("权限不足"), "#21 插件权限：未声明 writeData 的插件调用 vars.set 被拒绝（\(setRaw.prefix(60))）")
        let appendRaw = iso.pluginManager.handleHostOp(pluginId: "tc-readonly", op: "chat.appendMessage", argsJSON: "{\"role\":\"assistant\",\"content\":\"x\"}")
        check(appendRaw.contains("权限不足"), "#21 插件权限：未声明 writeData 的插件调用 chat.appendMessage 被拒绝")
    }

    // MARK: 21-3 酒馆扩展事件派发

    private static func testSTEventDispatch(_ iso: Store, check: (Bool, String) -> Void) {
        let folder = iso.dataDirectory.appendingPathComponent("stcompat-evt-src-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let manifest: [String: Any] = ["display_name": "自检事件扩展", "js": "index.js", "author": "selftest", "version": "1.0.0"]
            try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
            let js = #"""
            let seen = [];
            eventSource.on(event_types.MESSAGE_EDITED, function() {
              seen.push('edited');
              TavernHelper.updateVariablesWith(function(v) {
                v.stEditedCount = String(seen.length);
                v.stChatLen = String(getContext().chat.length);
                return v;
              });
            });
            eventSource.on(event_types.MESSAGE_DELETED, function() {
              TavernHelper.updateVariablesWith(function(v) { v.stDeleted = 'yes'; return v; });
            });
            """#
            try Data(js.utf8).write(to: folder.appendingPathComponent("index.js"))
        } catch {
            check(false, "#21 酒馆扩展事件：无法准备临时扩展目录（\(error.localizedDescription)）")
            return
        }
        let imported = iso.importSillyTavernExtension(from: folder)
        let ext = iso.extensions.first(where: { $0.source == "sillytavern" && $0.name == "自检事件扩展" })
        check(imported && ext != nil, "#21 酒馆扩展事件：导入带事件监听的扩展")

        let realCount = iso.currentSession?.messages.count ?? -1
        iso.emitSTEvent("message_edited", text: "改后的文本", extra: ["messageId": "m1"])
        check(iso.currentSession?.macroVariables["stEditedCount"] == "1",
              "#21 酒馆扩展事件：emitSTEvent(message_edited) 派发到 eventSource 监听并写回变量（值 \(iso.currentSession?.macroVariables["stEditedCount"] ?? "nil")）")
        check(iso.currentSession?.macroVariables["stChatLen"] == String(realCount),
              "#21 酒馆扩展事件：emitSTEvent 的 chat 载荷与会话真实消息数一致，不重复追加合成消息（payload=\(iso.currentSession?.macroVariables["stChatLen"] ?? "nil")，real=\(realCount)）")
        iso.emitSTEvent("message_deleted", extra: ["messageId": "m1"])
        check(iso.currentSession?.macroVariables["stDeleted"] == "yes", "#21 酒馆扩展事件：emitSTEvent(message_deleted) 派发生效")
    }

    // MARK: 21-4 角色卡内嵌酒馆助手脚本

    private static func testCardHelperScripts(_ iso: Store, card: CharacterCard, check: (Bool, String) -> Void) {
        let raw: [String: Any] = [
            "spec": "chara_card_v2",
            "data": [
                "name": "脚本卡", "description": "带酒馆助手脚本", "first_mes": "你好",
                "extensions": [
                    "tavern_helper": [
                        "scripts": [
                            ["type": "script", "name": "自动状态栏", "content": "console.log('hi');", "enabled": true],
                            ["type": "script", "name": "关闭的脚本", "content": "console.log('off');", "enabled": false],
                            ["type": "global", "name": "设置", "content": "{}"]
                        ]
                    ],
                    "dsh_tavern": ["mvuClassification": "keep"]
                ]
            ]
        ]
        let parsed = CardTools.parseCardDict(raw, fallbackId: "char-script")
        check(parsed?.externalTavernHelperJSON.contains("自动状态栏") == true,
              "#21 角色卡脚本：parseCardDict 解析 extensions.tavern_helper 并保留原始 JSON")
        check(parsed?.externalDshTavernJSON.contains("mvuClassification") == true,
              "#21 角色卡脚本：dsh_tavern 扩展解析不受影响")

        let scripts = STHelperScriptCodec.scripts(fromCardJSON: parsed?.externalTavernHelperJSON ?? "", cardId: "char-script")
        check(scripts.count == 2 && scripts[0].sourceCardId == "char-script" && scripts[0].id == "sths-char-script-0"
              && scripts[1].enabled == false && scripts[0].name == "自动状态栏",
              "#21 角色卡脚本：scripts(fromCardJSON:) 过滤全局设置项并生成稳定 id / 来源卡 id（count=\(scripts.count)）")

        // 写入隔离 Store 的脚本库（通过 store 扫描导入）
        let saved = CharacterCard(id: "char-script", name: "脚本卡", description: "带酒馆助手脚本", personality: card.personality, scenario: card.scenario, firstMessage: card.firstMessage, alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil, loreEntries: [], creatorNotes: "", externalTavernHelperJSON: parsed?.externalTavernHelperJSON ?? "")
        let added = iso.importTavernHelperScriptsFromCard(saved, notice: false)
        let addedAgain = iso.importTavernHelperScriptsFromCard(saved, notice: false)
        let stored = STHelperScriptCodec.load(from: iso.dataDirectory)
        check(added == 2 && addedAgain == 0 && stored.contains(where: { $0.id == "sths-char-script-0" && $0.sourceCardId == "char-script" }),
              "#21 角色卡脚本：importTavernHelperScriptsFromCard 去重导入（首次 \(added)，再次 \(addedAgain)，库内 \(stored.map { $0.id + ":" + ($0.sourceCardId ?? "-") })）")

        // 导出往返：exportDict 带 extensions.tavern_helper
        let exported = CardTools.exportDict(for: saved)
        let exportedData = exported["data"] as? [String: Any]
        let ext = exportedData?["extensions"] as? [String: Any]
        check(ext?["tavern_helper"] != nil, "#21 角色卡脚本：导出 JSON 时保留 extensions.tavern_helper")
    }

    // MARK: 21-6 扩展依赖检查

    private static func testSTDependencyCheck(_ iso: Store, check: (Bool, String) -> Void) {
        let folder = iso.dataDirectory.appendingPathComponent("stcompat-dep-src-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let manifest: [String: Any] = [
                "display_name": "依赖缺失扩展", "js": "index.js", "author": "selftest", "version": "1.0.0",
                "requires": ["酒馆助手核心扩展"], "dependencies": ["world-info"]
            ]
            try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
            try "console.log('dep');".write(to: folder.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)
        } catch {
            check(false, "#21 扩展依赖检查：无法准备临时扩展目录")
            return
        }
        _ = iso.importSillyTavernExtension(from: folder)
        let notice = iso.extensionRuntimeNotice ?? ""
        check(notice.contains("缺少依赖扩展") && notice.contains("酒馆助手核心扩展") && notice.contains("world-info"),
              "#21 扩展依赖检查：导入带 requires/dependencies 的扩展时提示缺失依赖（notice=\(notice.prefix(90))）")
    }

    // MARK: 21-7 JavaScriptCore 自动运行器

    private static func testAutoRunner(_ iso: Store, check: (Bool, String) -> Void) {
        // 不在用户真实偏好里开启全局开关：直接调用 JSRunner 验证执行能力
        let script = STHelperScript(id: "sths-runner-test", name: "变量写入", content: "TavernHelper.updateVariablesWith(function(v){ v.runnerFlag = 'ok'; return v; }); console.log('runner-done');", enabled: true)
        let res = STHelperScriptJSRunner.run(script, store: iso)
        check(res.ok && iso.currentSession?.macroVariables["runnerFlag"] == "ok",
              "#21 自动运行器：JavaScriptCore 执行酒馆助手脚本并写回变量（ok=\(res.ok)，err=\(res.error.prefix(80))）")
        check(res.logs.contains(where: { $0.contains("runner-done") }), "#21 自动运行器：捕获 console.log 输出（logs=\(res.logs)）")

        // 回归：事件型脚本（只注册 eventSource.on / eventOn 监听）在自动运行时必须收到触发事件
        let listenerScript = STHelperScript(
            id: "sths-runner-evt", name: "事件监听",
            content: "eventSource.on(event_types.MESSAGE_RECEIVED, function(idx, type){ TavernHelper.updateVariablesWith(function(v){ v.autoEvtHit = 'yes'; v.autoEvtArg = String(idx); return v; }); });",
            enabled: true
        )
        let evRes = STHelperScriptJSRunner.run(listenerScript, store: iso, event: "message_received", payload: iso.stEventBasePayload())
        check(evRes.ok && iso.currentSession?.macroVariables["autoEvtHit"] == "yes",
              "#21 自动运行器：eventSource 监听脚本收到 message_received 事件并写回变量（ok=\(evRes.ok)，err=\(evRes.error.prefix(80))）")
        let helperScript = STHelperScript(
            id: "sths-runner-evt2", name: "eventOn 监听",
            content: "eventOn('chat_changed', function(){ TavernHelper.updateVariablesWith(function(v){ v.autoHelperHit = 'yes'; return v; }); });",
            enabled: true
        )
        let hRes = STHelperScriptJSRunner.run(helperScript, store: iso, event: "chat_changed", payload: iso.stEventBasePayload())
        check(hRes.ok && iso.currentSession?.macroVariables["autoHelperHit"] == "yes",
              "#21 自动运行器：eventOn 监听脚本收到 chat_changed 事件并写回变量（ok=\(hRes.ok)，err=\(hRes.error.prefix(80))）")

        let throwing = STHelperScript(id: "sths-runner-err", name: "抛错", content: "throw new Error('boom');", enabled: true)
        let bad = STHelperScriptJSRunner.run(throwing, store: iso)
        check(!bad.ok && bad.error.contains("boom"), "#21 自动运行器：脚本抛错不崩溃并返回错误信息（\(bad.error.prefix(60))）")

        // 自动运行器只在开关打开时运行
        let old = UserDefaults.standard.object(forKey: STScriptAutoRunner.enabledKey)
        UserDefaults.standard.set(false, forKey: STScriptAutoRunner.enabledKey)
        let beforeLogs = STScriptAutoRunner.shared.logs.count
        STScriptAutoRunner.shared.run(event: "message_received", store: iso)
        check(STScriptAutoRunner.shared.logs.count == beforeLogs, "#21 自动运行器：开关关闭时不执行任何脚本")
        if let old { UserDefaults.standard.set(old, forKey: STScriptAutoRunner.enabledKey) }
        else { UserDefaults.standard.removeObject(forKey: STScriptAutoRunner.enabledKey) }
    }
}
#endif
