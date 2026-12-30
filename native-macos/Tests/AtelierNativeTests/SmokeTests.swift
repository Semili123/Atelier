import XCTest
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

    func testRegexStickyAnchorsAtStart() {
        let rule = TextRule(id: "r", name: "sticky", pattern: "a", flags: "y", replacement: "X", enabled: true, scope: "global", runOnPrompt: true, runOnDisplay: true)
        let out = RegexTextEngine.applyDetailed("baaa", rules: [rule], placement: 2, depth: 0, isMarkdown: false).text
        // sticky 从下标 0 锚定：首字符不是 a，因此不匹配、不替换。
        XCTAssertEqual(out, "baaa")
    }
}
