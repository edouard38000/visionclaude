import XCTest

// /files/ needs the channel token (ticket #5): the app sends it on every file URL.
final class ClaudeConfigTests: XCTestCase {
    func testFileURLCarriesTheToken() {
        var config = ClaudeConfig()
        config.gatewayHost = "mac.local"
        config.gatewayPort = 8790
        config.channelToken = "abc123"
        XCTAssertEqual(
            config.fileURL("/files/1700-x1y2.mp3")?.absoluteString,
            "http://mac.local:8790/files/1700-x1y2.mp3?token=abc123"
        )
    }

    func testFileURLEscapesPlusInTheToken() {
        var config = ClaudeConfig()
        config.gatewayHost = "mac.local"
        config.gatewayPort = 8790
        config.channelToken = "a+b"
        XCTAssertEqual(config.fileURL("/files/a.mp3")?.absoluteString, "http://mac.local:8790/files/a.mp3?token=a%2Bb")
    }

    func testFileURLWithoutATokenHasNoQuery() {
        var config = ClaudeConfig()
        config.gatewayHost = "mac.local"
        config.gatewayPort = 8790
        XCTAssertEqual(config.fileURL("/files/a.mp3")?.absoluteString, "http://mac.local:8790/files/a.mp3")
    }
}
