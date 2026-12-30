#if ATELIER_SELF_TEST
import Foundation

// MARK: - 0.8.45（P0/P1）酒馆兼容自检：模板引擎 / 宿主桥 / TavernHelper / 正则 / 脚本沙盒编解码

@MainActor
enum STCompatSelfTests {
    static func run(check: (Bool, String) -> Void) {
        testPromptTemplateEngine(check)
        testHelperScriptCodec(check)
        guard let iso = makeIsolatedStore() else {
            check(false, "STCompat 自检：无法创建隔离 Store")
            return
        }
        iso.personaName = "玩家"
        let card = CharacterCard(
            id: "char-stcompat", name: "星尘", description: "{{char}}住在钟楼里。", personality: "安静", scenario: "雨夜",
            firstMessage: "欢迎来到钟楼。", alternateGreetings: [], tags: ["测试"], avatarURL: nil, portraitURL: nil,
            loreEntries: [], creatorNotes: ""
        )
        _ = iso.saveCharacterCard(card)
        _ = iso.startWithGreeting(nil, for: card)
        testHostBridge(iso, card: card, check: check)
        testSlashAndRegex(iso, check: check)
        testSTExtensionRuntime(iso, card: card, check: check)
    }

    private static func makeIsolatedStore() -> Store? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-stcompat-selftest-\(UUID().uuidString)")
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

    private static func json(_ s: String) -> [String: Any] {
        guard let data = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }

    // MARK: P0-1 提示词模板引擎（JS/EJS 全语法）

    private static func testPromptTemplateEngine(_ check: (Bool, String) -> Void) {
        let loop = PromptTemplateEngine.render("<% for (let i = 0; i < 3; i++) { %>[<%= i %>]<% } %>", statData: [:], variables: [:])
        check(loop == "[0][1][2]", "STCompat 模板：for 循环与 <%= %> 输出（结果 \(loop ?? "nil")）")
        let js = PromptTemplateEngine.render(
            "<% const a = [1,2,3].map(x => x * 2); %>" +
            "<%= a.join('-') %>|<%= stat_data['好感'] > 50 ? '高' : '低' %>|<%= `你好${char}` %>|<%# 注释不应输出 %><%- _.get(stat_data, '角色.名字', '无名') %>",
            statData: ["好感": 80, "角色": ["名字": "星尘"]],
            variables: [:], charName: "星尘", userName: "玩家"
        )
        check(js == "2-4-6|高|你好星尘|星尘", "STCompat 模板：箭头函数/数组方法/三元/模板字符串/注释/_.get（结果 \(js ?? "nil")）")
        let getvar = PromptTemplateEngine.render("<%= getvar('stat_data.角色.名字', '无名') %>-<%= variables.hp %>", statData: ["角色": ["名字": "星尘"]], variables: ["hp": "12"])
        check(getvar == "星尘-12", "STCompat 模板：getvar 路径读取 + variables 顶层可用（结果 \(getvar ?? "nil")）")
        let bad = PromptTemplateEngine.render("<% for (for { %>xxx", statData: [:], variables: [:])
        let fb = PromptTemplateEngine.renderWithFallback("A<% if (stat_data.x) { %>B", statData: ["x": true], variables: [:])
        check(bad == nil && !fb.isEmpty, "STCompat 模板：语法错误返回 nil，renderWithFallback 回退手写解析器不崩溃")
        let plain = PromptTemplateEngine.render("没有模板标记 {{char}}", statData: [:], variables: [:])
        check(plain == "没有模板标记 {{char}}", "STCompat 模板：无 <% 的文本原样返回")
    }

    // MARK: P0-5 酒馆助手脚本库编解码

    private static func testHelperScriptCodec(_ check: (Bool, String) -> Void) {
        let importJSON = """
        [{"type":"script","name":"状态同步","content":"TavernHelper.eventEmit('x');","enabled":true,"id":"s1"},
         {"type":"global","name":"设置项","content":"{}"},
         {"type":"script","name":"空脚本","content":""}]
        """
        let parsed = STHelperScriptCodec.parseImport(Data(importJSON.utf8))
        check(parsed?.count == 1 && parsed?.first?.name == "状态同步" && parsed?.first?.id == "s1",
              "STCompat 脚本库：解析酒馆助手导出 JSON，仅保留 type=script 且 content 非空的条目")
        let wrapped = STHelperScriptCodec.parseImport(Data("{\"scripts\":[{\"name\":\"A\",\"content\":\"1+1\"}]}".utf8))
        check(wrapped?.count == 1 && wrapped?.first?.name == "A", "STCompat 脚本库：兼容 {scripts:[...]} 结构")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("atelier-stcompat-scripts-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scripts = [STHelperScript(id: "a", name: "甲", content: "console.log(1)", enabled: false)]
        STHelperScriptCodec.save(scripts, to: dir)
        let loaded = STHelperScriptCodec.load(from: dir)
        check(loaded == scripts, "STCompat 脚本库：保存与读回一致（含 enabled 状态）")
        check(STHelperScriptCodec.parseImport(Data("不是JSON".utf8)) == nil, "STCompat 脚本库：非法 JSON 返回 nil")
    }

    // MARK: P0-2/3/4 宿主桥 + MVU 变量桥

    private static func testHostBridge(_ iso: Store, card: CharacterCard, check: (Bool, String) -> Void) {
        let varsGet0 = json(iso.handleSTHostOp("vars.get", argsJSON: "{}"))
        check((varsGet0["ok"] as? Bool) == true, "STCompat 宿主桥：vars.get 返回 ok")
        let setRes = json(iso.handleSTHostOp("vars.set", argsJSON: "{\"variables\":{\"hp\":\"10\",\"stat_data\":{\"时间\":\"黄昏\",\"好感\":60}}}"))
        let sessionAfter = iso.currentSession
        check((setRes["ok"] as? Bool) == true
              && sessionAfter?.macroVariables["hp"] == "10"
              && (sessionAfter?.mvuStatData["时间"] as? String) == "黄昏",
              "STCompat 宿主桥：vars.set 同时写回会话 macroVariables 与 MVU stat_data")
        let varsGet = json(iso.handleSTHostOp("vars.get", argsJSON: "{}"))
        let vars = varsGet["variables"] as? [String: Any]
        check((vars?["hp"] as? String) == "10" && ((vars?["stat_data"] as? [String: Any])?["时间"] as? String) == "黄昏",
              "STCompat 宿主桥：vars.get 读回 macro 变量与 stat_data")
        let mvuGet = json(iso.handleSTHostOp("mvu.get", argsJSON: "{}"))
        check((mvuGet["statData"] as? [String: Any])?["时间"] as? String == "黄昏", "STCompat 宿主桥：mvu.get 读取 MVU 变量")
        let mvuSet = json(iso.handleSTHostOp("mvu.set", argsJSON: "{\"statData\":{\"时间\":\"深夜\",\"好感\":70}}"))
        check((mvuSet["ok"] as? Bool) == true && iso.currentSession?.mvuStatData["时间"] as? String == "深夜",
              "STCompat 宿主桥：mvu.set 写回 stat_data 并落盘")

        // 聊天消息
        let before = (iso.currentSession?.messages.count ?? 0)
        let created = json(iso.handleSTHostOp("chat.createMessages", argsJSON: "{\"messages\":[{\"role\":\"user\",\"message\":\"宿主桥测试消息\"},{\"role\":\"assistant\",\"message\":\"收到\",\"name\":\"星尘\"}]}"))
        let afterCreate = iso.currentSession?.messages.count ?? 0
        check(afterCreate == before + 2 && (created["created"] as? [Any])?.count == 2,
              "STCompat 宿主桥：chat.createMessages 追加两条消息")
        let msgsGet = json(iso.handleSTHostOp("chat.getMessages", argsJSON: "{}"))
        let msgDicts = msgsGet["messages"] as? [[String: Any]] ?? []
        let lastIdx = msgDicts.count - 1
        let firstIdx = msgDicts.count - 2
        check(msgDicts.count == afterCreate && msgDicts[lastIdx]["message"] as? String == "收到" && msgDicts[lastIdx]["role"] as? String == "assistant",
              "STCompat 宿主桥：chat.getMessages 返回 message_id / role / message")
        let setMsgs = json(iso.handleSTHostOp("chat.setMessages", argsJSON: "{\"messages\":[{\"message_id\":\(firstIdx),\"message\":\"已被改写\"}]}"))
        check((setMsgs["changed"] as? Int) == 1 && iso.currentSession?.messages[firstIdx].content == "已被改写",
              "STCompat 宿主桥：chat.setMessages 改写指定消息")
        let del = json(iso.handleSTHostOp("chat.deleteMessages", argsJSON: "{\"ids\":[\(lastIdx)]}"))
        check((del["deleted"] as? Int) == 1 && (iso.currentSession?.messages.count ?? -1) == afterCreate - 1,
              "STCompat 宿主桥：chat.deleteMessages 删除指定消息")

        // 世界书
        let entry = LoreEntry(id: "lore-host-1", title: "钟楼规则", keys: ["钟楼"], content: "原始内容", enabled: true)
        let wb = iso.addWorldBook(name: "宿主桥测试书", entries: [entry])
        let wbGet = json(iso.handleSTHostOp("worldbook.get", argsJSON: "{}"))
        let entries = wbGet["entries"] as? [[String: Any]] ?? []
        check(entries.contains(where: { ($0["id"] as? String) == "lore-host-1" && ($0["book"] as? String) == "宿主桥测试书" }),
              "STCompat 宿主桥：worldbook.get 返回世界书条目（含 book/id）")
        let wbReplace = json(iso.handleSTHostOp("worldbook.replace", argsJSON: "{\"entries\":[{\"id\":\"lore-host-1\",\"content\":\"改写后的规则\"}]}"))
        let updatedBook = iso.worldBooks.first(where: { $0.id == wb.id })?.entries.first(where: { $0.id == "lore-host-1" })
        check((wbReplace["updated"] as? Int ?? 0) >= 1 && updatedBook?.content == "改写后的规则",
              "STCompat 宿主桥：worldbook.replace 按 id 改写世界书条目")

        // 宏与 char.data
        let macro = json(iso.handleSTHostOp("macros.resolve", argsJSON: "{\"text\":\"{{char}}看着{{user}}\"}"))
        check((macro["text"] as? String) == "星尘看着玩家", "STCompat 宿主桥：macros.resolve 解析 {{char}}/{{user}}")
        let charData = json(iso.handleSTHostOp("char.data", argsJSON: "{}"))
        check((charData["charName"] as? String) == "星尘" && (charData["userName"] as? String) == "玩家"
              && (charData["char"] as? [String: Any])?["name"] as? String == "星尘",
              "STCompat 宿主桥：char.data 返回当前角色与用户名")
        let unknown = json(iso.handleSTHostOp("no.such.op", argsJSON: "{}"))
        check((unknown["ok"] as? Bool) == false, "STCompat 宿主桥：未知 op 返回 ok=false 错误信息")
    }

    // MARK: P0-2 正则格式化 + 斜杠触发

    private static func testSlashAndRegex(_ iso: Store, check: (Bool, String) -> Void) {
        let rule = TextRule(id: "stcompat-rx-1", name: "foo转bar", pattern: "foo", flags: "g", replacement: "bar",
                            enabled: true, scope: "assistant", runOnPrompt: true, runOnDisplay: true,
                            minDepth: nil, maxDepth: nil, placements: [2])
        iso.textRules = [rule]
        let display = iso.formatAsTavernRegexedString("foo foo", placement: 2, depth: 0, isMarkdown: true)
        let userPlacement = iso.formatAsTavernRegexedString("foo foo", placement: 1, depth: 0, isMarkdown: true)
        check(display == "bar bar", "STCompat 正则：formatAsTavernRegexedString 对 placement=2 的 Markdown 显示应用规则（结果 \(display)）")
        check(userPlacement == "foo foo", "STCompat 正则：placement=1 的规则不会作用于 placement=2 的规则（按 placement 过滤）")
        let manualRule = TextRule(id: "stcompat-rx-2", name: "仅手动", pattern: "foo", flags: "g", replacement: "bar",
                                  enabled: true, scope: "assistant", runOnPrompt: false, runOnDisplay: false,
                                  minDepth: nil, maxDepth: nil, placements: [2])
        iso.textRules = [rule, manualRule]
        let hostRegex = json(iso.handleSTHostOp("regex.format", argsJSON: "{\"text\":\"foo!\",\"placement\":2,\"depth\":0,\"isMarkdown\":true}"))
        check((hostRegex["text"] as? String) == "bar!", "STCompat 宿主桥：regex.format 与 formatAsTavernRegexedString 一致")

        // 斜杠命令：/setvar 写回会话变量，/echo 输出，生成类命令只记 deferred 不触发
        let slash = json(iso.handleSTHostOp("slash.run", argsJSON: "{\"command\":\"/setvar 等级 7 | /echo 完成\"}"))
        check((slash["ok"] as? Bool) == true && (slash["output"] as? String)?.contains("完成") == true
              && iso.currentSession?.macroVariables["等级"] == "7",
              "STCompat 宿主桥：slash.run 执行 /setvar 与 /echo，并写回会话 macro 变量")
        let sendSlash = json(iso.handleSTHostOp("slash.run", argsJSON: "{\"command\":\"/send 你好\"}"))
        check((sendSlash["triggered"] as? Bool) == true,
              "STCompat 宿主桥：slash.run /send 真正触发生成动作（不再只返回 deferredActions）")
        iso.stopGenerating()
    }

    // MARK: P0-4 TavernHelper JS API 在真实扩展运行时里调用

    private static func testSTExtensionRuntime(_ iso: Store, card: CharacterCard, check: (Bool, String) -> Void) {
        let folder = iso.dataDirectory.appendingPathComponent("stcompat-ext-src-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let manifest: [String: Any] = ["display_name": "自检酒馆扩展", "js": "index.js", "author": "selftest", "version": "1.0.0"]
            try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
            let js = #"""
            let injectedText = '';
            eventSource.on(event_types.GENERATION_STARTED, function(type, options, dryRun) {
              const before = TavernHelper.getVariables();
              TavernHelper.updateVariablesWith(function(v) { v.extFlag = 'set-from-ext'; return v; });
              const msgs = TavernHelper.getChatMessages(5);
              const wb = TavernHelper.getWorldbook();
              const macro = TavernHelper.substitudeMacros('{{char}}/{{user}}');
              const rx = TavernHelper.formatAsTavernRegexedString('foo', 2, { depth: 0, isMarkdown: true });
              const slashOut = TavernHelper.triggerSlash('/echo 来自扩展');
              injectedText = [before.extFlag || 'none', msgs.length, wb.length, macro, rx, slashOut].join('|');
              setExtensionPrompt('helper-key', 'EXT_INJECT:' + injectedText, 2, 1, false, 0);
            });
            """#
            try Data(js.utf8).write(to: folder.appendingPathComponent("index.js"))
        } catch {
            check(false, "STCompat 扩展运行时：无法准备临时扩展目录（\(error.localizedDescription)）")
            return
        }
        let imported = iso.importSillyTavernExtension(from: folder)
        let ext = iso.extensions.first(where: { $0.source == "sillytavern" })
        let stats = STExtensionRuntime.shared.currentListenerStats(ext?.id ?? "")
        check(imported && ext != nil && (ext?.isSillyTavern ?? false) && iso.extensionErrors[ext?.id ?? ""] == nil && (stats?.total ?? 0) >= 1,
              "STCompat 扩展运行时：导入 SillyTavern 扩展目录，注册事件监听（total=\(stats?.total ?? 0)）")

        let base = PromptBuilder.Result(
            messages: [ChatTurnMessage(role: "system", content: "BASE_SYSTEM"), ChatTurnMessage(role: "user", content: "你好")],
            matchedLoreTitles: [], droppedHistoryCount: 0, systemPromptChars: 11, diagnostics: nil
        )
        let hooked = iso.applyExtensionBeforePrompt(base, characterName: card.name, userName: "玩家")
        let joined = hooked.messages.map { "\($0.role):\($0.content)" }.joined(separator: "\n")
        check(joined.contains("EXT_INJECT:none|"), "STCompat TavernHelper：getVariables 在首轮为空（before.extFlag=none）")
        check(joined.contains("星尘/玩家") && joined.contains("|bar|来自扩展"),
              "STCompat TavernHelper：substitudeMacros / formatAsTavernRegexedString / triggerSlash 均经宿主桥生效")
        check(iso.currentSession?.macroVariables["extFlag"] == "set-from-ext",
              "STCompat TavernHelper：updateVariablesWith 写回会话变量")
        let injectedRole = hooked.messages.last(where: { $0.content.contains("EXT_INJECT:") })
        check(injectedRole != nil && injectedRole?.role == "system" && injectedRole?.content.hasPrefix("【扩展：自检酒馆扩展·helper-key】") == true,
              "STCompat 扩展注入：position=2 深度注入写入聊天消息流并带来源标题（role 0 → system）")
        check(hooked.messages.first?.content == "BASE_SYSTEM",
              "STCompat 扩展注入：深度注入不会污染首条 system 基础提示词")
    }
}
#endif
