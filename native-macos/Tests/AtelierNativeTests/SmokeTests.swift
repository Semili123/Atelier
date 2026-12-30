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
}
