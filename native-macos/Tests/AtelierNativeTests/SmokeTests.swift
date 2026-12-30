import XCTest
import JavaScriptCore
@testable import AtelierNative

final class SmokeTests: XCTestCase {
    func testOpenAIChatURLAcceptsFullEndpoint() throws {
        let url = try ProviderAdapters.openAIChatURL(base: "https://example.com/v1/chat/completions", proto: "openai", model: "gpt-4o-mini")
        XCTAssertEqual(url.absoluteString, "https://example.com/v1/chat/completions")
    }

    func testOpenAIChatURLAppendsPath() throws {
        let url = try ProviderAdapters.openAIChatURL(base: "https://example.com/v1/", proto: "openai", model: "gpt-4o-mini")
        XCTAssertEqual(url.absoluteString, "https://example.com/v1/chat/completions")
    }

    func testChatTurnMessageCarriesImages() {
        let msg = ChatTurnMessage(role: "user", content: "看图", images: ["https://example.com/a.png"])
        XCTAssertEqual(msg.images.count, 1)
        let data = try! JSONEncoder().encode(msg)
        let back = try! JSONDecoder().decode(ChatTurnMessage.self, from: data)
        XCTAssertEqual(back, msg)
    }

    func testModelContextWindowHeuristic() {
        XCTAssertEqual(ConnectionProfileEngine.recommendedContextWindow(for: "gemini-2.5-pro"), 1_048_576)
        XCTAssertEqual(ConnectionProfileEngine.recommendedContextWindow(for: "claude-sonnet-4"), 200_000)
        XCTAssertEqual(ConnectionProfileEngine.recommendedContextWindow(for: "deepseek-chat"), 64_000)
        XCTAssertEqual(ConnectionProfileEngine.recommendedContextWindow(for: "unknown-local-model"), 8_192)
    }

    func testVersionCompare() {
        XCTAssertEqual(UpdateChecker.compare("0.9.0", "0.8.54"), 1)
        XCTAssertEqual(UpdateChecker.compare("0.8.54", "0.8.54"), 0)
        XCTAssertEqual(UpdateChecker.compare("0.8.9", "0.8.10"), -1)
    }

    func testJSExecutionTimeoutStopsInfiniteLoop() throws {
        guard JSExecutionTimeout.isAvailable else { throw XCTSkip("当前系统未导出 JavaScriptCore 执行时限符号") }
        let ctx = JSContext()!
        let start = Date()
        _ = ctx.atelierEvaluate("while(true){}", timeout: 0.15)
        let err = ctx.exception?.toString() ?? ""
        XCTAssertTrue(err.contains("terminated") || err.contains("terminate"), "exception=\(err)")
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.0)
    }

    func testRegexStickyAnchorsAtStart() {
        let rule = TextRule(id: "r", name: "sticky", pattern: "a", flags: "y", replacement: "X", enabled: true, scope: "global", runOnPrompt: true, runOnDisplay: true)
        let out = RegexTextEngine.applyDetailed("baaa", rules: [rule], placement: 2, depth: 0, isMarkdown: false).text
        // sticky 从下标 0 锚定：首字符不是 a，因此不匹配、不替换。
        XCTAssertEqual(out, "baaa")
    }

    // P1-09：STScript 文本/逻辑/触发命令回归测试。
    func testSTScriptTextLogicAndTriggerCommands() {
        let ctx = StScriptContext()
        let r1 = StScriptEngine.run("/setvar x hello | /uppercase | /setvar up {{pipe}}", context: ctx)
        XCTAssertTrue(r1.ok, "errors=\(r1.errors)")
        XCTAssertEqual(r1.chatVariables["up"], "HELLO")

        let r2 = StScriptEngine.run("/if 2 > 1 { /send yes } /else { /send no }", context: ctx)
        XCTAssertTrue(r2.ok, "errors=\(r2.errors)")
        XCTAssertEqual(r2.actions, [.send("yes")])

        let r3 = StScriptEngine.run("/trigger", context: ctx)
        XCTAssertTrue(r3.ok)
        XCTAssertEqual(r3.actions, [.trigger])

        let r4 = StScriptEngine.run("/setvar n abc | /length | /reverse | /concat {{pipe}}x", context: ctx)
        XCTAssertTrue(r4.ok, "errors=\(r4.errors)")
        XCTAssertEqual(r4.pipe, "3x")

        let r5 = StScriptEngine.run("/not true", context: ctx)
        XCTAssertTrue(r5.ok)
        XCTAssertEqual(r5.pipe, "false")

        let r6 = StScriptEngine.run("/choose alpha beta gamma", context: ctx)
        XCTAssertTrue(r6.ok)
        XCTAssertTrue(["alpha", "beta", "gamma"].contains(r6.pipe))

        let r7 = StScriptEngine.run("/totallyunknowncmd", context: ctx)
        XCTAssertFalse(r7.ok)
        XCTAssertTrue(r7.errors.first?.contains("暂不支持") == true)
    }

    // P2-01：非流式响应 Token 用量解析（OpenAI / Anthropic / Ollama / Gemini）。
    func testUsageTokenExtraction() throws {
        func parse(_ json: String) -> (input: Int, output: Int)? {
            ChatEngine.extractUsageTokens(from: Data(json.utf8))
        }
        let openai = parse(#"{"usage":{"prompt_tokens":12,"completion_tokens":7}}"#)
        XCTAssertEqual(openai?.input, 12)
        XCTAssertEqual(openai?.output, 7)
        let anthropic = parse(#"{"usage":{"input_tokens":5,"output_tokens":3}}"#)
        XCTAssertEqual(anthropic?.input, 5)
        XCTAssertEqual(anthropic?.output, 3)
        let gemini = parse(#"{"usageMetadata":{"promptTokenCount":9,"candidatesTokenCount":4}}"#)
        XCTAssertEqual(gemini?.input, 9)
        XCTAssertEqual(gemini?.output, 4)
        XCTAssertNil(parse(#"{"content":"no usage"}"#))
    }

    // P0-08：导出保留原扩展字段，同时产出 V2 与真正的 V3（chara_card_v3）数据。
    func testCardExportPreservesExtensionsAndV3Spec() throws {
        let card = CharacterCard(
            id: "card-export-test", name: "阿雨", description: "desc", personality: "沉静", scenario: "雨夜",
            firstMessage: "你好", alternateGreetings: [], tags: [], avatarURL: nil, portraitURL: nil,
            loreEntries: [], creatorNotes: "", externalCreator: "原作者",
            externalExtensionsJSON: #"{"expressions":{"happy":"a.png"},"depth_prompt":{"prompt":"旧提示","depth":9}}"#
        )
        let v2 = CardTools.exportDict(for: card)
        let v2Data = try XCTUnwrap(v2["data"] as? [String: Any])
        let v2Ext = try XCTUnwrap(v2Data["extensions"] as? [String: Any])
        XCTAssertNotNil(v2Ext["expressions"])
        XCTAssertEqual(v2Data["creator"] as? String, "原作者")
        let v3 = CardTools.exportV3Dict(for: card)
        XCTAssertEqual(v3["spec"] as? String, "chara_card_v3")
        XCTAssertEqual(v3["spec_version"] as? String, "3.0")
        let v3Data = try XCTUnwrap(v3["data"] as? [String: Any])
        XCTAssertEqual(v3Data["name"] as? String, "阿雨")
    }

    // P1-04：世界书递归扫描默认关闭、显式开启时递归命中。
    func testWorldEngineRecursionFlag() {
        let base = LoreEntry(id: "b", title: "基础", keys: [], content: "BASE_ENTRY", constant: true)
        let recursive = LoreEntry(id: "r", title: "递归条目", keys: ["BASE_ENTRY"], content: "RECURSED_ENTRY")
        let off = WorldEngine.resolve(entries: [base, recursive], scanText: "user: 你好", vectorQuery: "", vectorEnabled: false, tokenBudget: 4000, messageCount: 1, recursive: false)
        let on = WorldEngine.resolve(entries: [base, recursive], scanText: "user: 你好", vectorQuery: "", vectorEnabled: false, tokenBudget: 4000, messageCount: 1, recursive: true)
        XCTAssertFalse(off.selected.contains(where: { $0.content.contains("RECURSED_ENTRY") }))
        XCTAssertTrue(on.selected.contains(where: { $0.content.contains("RECURSED_ENTRY") }))
    }

    // P1-19：正则改为 JavaScriptCore RegExp，验证 lookbehind、命名组与 v 集合运算。
    func testJSRegexSemantics() {
        let look = TextRule(id: "js-look", name: "look", pattern: #"(?<=foo)(?<num>\d+)"#, flags: "g", replacement: "$<num>!", enabled: true, scope: "global", runOnPrompt: true, runOnDisplay: true)
        let out = RegexTextEngine.applyDetailed("foo12 bar foo34", rules: [look], placement: 2, depth: 0, isMarkdown: false)
        XCTAssertEqual(out.text, "foo12! bar foo34!")
        XCTAssertTrue(out.warnings.isEmpty, "warnings=\(out.warnings)")

        let set = TextRule(id: "js-v", name: "vset", pattern: #"[\p{L}--[a-z]]+"#, flags: "gv", replacement: "X", enabled: true, scope: "global", runOnPrompt: true, runOnDisplay: true)
        let outV = RegexTextEngine.applyDetailed("abcÄÖß", rules: [set], placement: 2, depth: 0, isMarkdown: false)
        XCTAssertEqual(outV.text, "abcX")
        XCTAssertTrue(outV.warnings.isEmpty, "warnings=\(outV.warnings)")
    }

    // P1-09：数学/字符串/聊天上下文/输入框/uuid 命令。
    func testSTScriptExtendedCommands() {
        var input = "原输入"
        var ctx = StScriptContext()
        ctx.messageCount = 4
        ctx.inputGetter = { input }
        ctx.inputSetter = { input = $0 }

        let r1 = StScriptEngine.run("/add 2 3", context: ctx)
        XCTAssertEqual(r1.pipe, "5")
        let r2 = StScriptEngine.run("/setvar x 5 | /mul {{pipe}} 3", context: ctx)
        XCTAssertEqual(r2.pipe, "15")
        let r3 = StScriptEngine.run("/round 2.6", context: ctx)
        XCTAssertEqual(r3.pipe, "3")
        let r4 = StScriptEngine.run("/setvar s hello | /contains he {{pipe}}", context: ctx)
        XCTAssertEqual(r4.pipe, "true")
        let r5 = StScriptEngine.run("/messages", context: ctx)
        XCTAssertEqual(r5.pipe, "4")
        let r6 = StScriptEngine.run("/getinput | /setinput 新输入 | /getinput", context: ctx)
        XCTAssertTrue(r6.ok, "errors=\(r6.errors)")
        XCTAssertEqual(input, "新输入")
        XCTAssertEqual(r6.pipe, "新输入")
        let r7 = StScriptEngine.run("/uuid", context: ctx)
        XCTAssertEqual(r7.pipe.count, 36)
        let r8 = StScriptEngine.run("/div 1 0", context: ctx)
        XCTAssertFalse(r8.ok)
    }

    // P1-11：ST getContext 顶层键覆盖 SillyTavern 1.20.1 的 152 个键。
    func testSTContextCoversAllStandardKeys() {
        let ctx = JSContext()!
        ctx.atelierEvaluate(STExtensionJSRuntime.bootstrap)
        let required = """
        customProviders providerRequests accountStorage chat characters groups name1 name2 characterId groupId chatId getCurrentChatId getRequestHeaders reloadCurrentChat renameChat saveSettingsDebounced onlineStatus maxContext chatMetadata saveMetadataDebounced streamingProcessor eventSource eventTypes addOneMessage deleteLastMessage deleteMessage generate isGenerating sendStreamingRequest sendGenerationRequest stopGeneration tokenizers getTextTokens getTokenCount getTokenCountAsync extensionPrompts setExtensionPrompt updateChatMetadata saveChat openCharacterChat openGroupChat saveMetadata sendSystemMessage activateSendButtons deactivateSendButtons saveReply substituteParams substituteParamsExtended SlashCommandParser SlashCommand SlashCommandArgument SlashCommandNamedArgument SlashCommandEnumValue ARGUMENT_TYPE executeSlashCommandsWithOptions registerSlashCommand executeSlashCommands timestampToMoment registerHelper registerMacro unregisterMacro registerFunctionTool unregisterFunctionTool isToolCallingSupported canPerformToolCalls ToolManager registerDebugFunction renderExtensionTemplate renderExtensionTemplateAsync registerDataBankScraper callPopup callGenericPopup showLoader hideLoader mainApi extensionSettings ModuleWorkerWrapper getTokenizerModel generateQuietPrompt generateRaw generateRawData writeExtensionField writeExtensionFieldBulk getThumbnailUrl selectCharacterById messageFormatting shouldSendOnEnter isMobile t translate getCurrentLocale addLocaleData tags tagMap menuType createCharacterData event_types Popup POPUP_TYPE POPUP_RESULT chatCompletionSettings textCompletionSettings powerUserSettings getCharacters getOneCharacter getCharacterCardFields getCharacterSource importFromExternalUrl importTags uuidv4 humanizedDateTime updateMessageBlock appendMediaToMessage ensureMessageMediaIsArray getMediaDisplay getMediaIndex scrollChatToBottom scrollOnMediaLoad macros messageFormatter loader chatInput characterCards actions swipe variables loadWorldInfo saveWorldInfo reloadWorldInfoEditor updateWorldInfoList convertCharacterBook getWorldInfoPrompt getWorldInfoNames CONNECT_API_MAP getTextGenServer extractMessageFromData getPresetManager getChatCompletionModel printMessages clearChat ChatCompletionService TextCompletionService ConnectionManagerRequestService updateReasoningUI parseReasoningFromString getReasoningTemplateByName unshallowCharacter unshallowGroupMembers getExtensionManifest openThirdPartyExtensionMenu symbols constants
        """.split(separator: " ").map(String.init)
        let js = "JSON.stringify((function(){ var c = getContext(); var missing = " + "\(jsArray(required))" + ".filter(function(k){ return !(k in c); }); return { total: Object.keys(c).length, missing: missing }; })())"
        let raw = ctx.atelierEvaluate(js)?.toString() ?? "{}"
        let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
        let missing = obj?["missing"] as? [String] ?? ["解析失败"]
        XCTAssertTrue(missing.isEmpty, "missing=\(missing)")
        XCTAssertGreaterThanOrEqual(obj?["total"] as? Int ?? 0, 152)
    }

    private func jsArray(_ items: [String]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: items)
        return String(data: data, encoding: .utf8)!
    }
}
