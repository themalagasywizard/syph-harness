import XCTest
@testable import SyphKit

/// The generated tokens match the desktop's palette (contracts/tokens/tokens.json).
final class TokenTests: XCTestCase {
    struct File: Decodable { var color: [String: TokenJSON] }
    struct TokenJSON: Decodable { var dark: String; var light: String }

    func testSwiftTokensMatchTheJSON() throws {
        let url = FixtureTests.contracts.appendingPathComponent("tokens/tokens.json")
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        XCTAssertEqual(file.color["bg"]?.dark, Tokens.Color.bg.dark)
        XCTAssertEqual(file.color["accent"]?.light, Tokens.Color.accent.light)
        XCTAssertEqual(file.color["surface-2"]?.dark, Tokens.Color.surface2.dark)
        XCTAssertEqual(Tokens.sidebarWidth, 268)
    }

    func testFormatting() {
        XCTAssertEqual(Fmt.model("openrouter:deepseek/deepseek-chat-v3.1"), "DeepSeek Chat V3.1")
        XCTAssertEqual(Cron.describe("0 8 * * 1-5"), "Weekdays at 08:00")
        XCTAssertEqual(Fmt.duration(4.2), "4.2 s")
    }
}
