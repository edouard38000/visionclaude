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

// Remote use through Tailscale (ticket #9): every URL the app builds follows the
// address field's scheme, so an https:// address from `tailscale serve` gives
// https and wss everywhere, while a bare host keeps today's http/ws on Port.
final class ServerAddressTests: XCTestCase {
    private func config(_ address: String, port: Int = 18790, token: String = "") -> ClaudeConfig {
        var config = ClaudeConfig()
        config.gatewayHost = address
        config.gatewayPort = port
        config.channelToken = token
        return config
    }

    func testABareHostUsesHttpAndWsOnThePort() {
        let c = config("mac.local", token: "abc")
        XCTAssertEqual(c.baseURL.absoluteString, "http://mac.local:18790")
        XCTAssertEqual(c.wsURL.absoluteString, "ws://mac.local:18790/ws?token=abc")
        XCTAssertEqual(c.uploadURL.absoluteString, "http://mac.local:18790/upload")
        XCTAssertFalse(c.addressHasScheme)
    }

    func testAnIPAddressUsesThePort() {
        XCTAssertEqual(config("100.101.102.103").baseURL.absoluteString, "http://100.101.102.103:18790")
    }

    func testABareHostWithItsOwnPortKeepsIt() {
        XCTAssertEqual(config("mac.local:8790").baseURL.absoluteString, "http://mac.local:8790")
    }

    func testAnHttpsTailscaleAddressMakesEveryURLSecure() {
        let c = config("https://mac.tail1234.ts.net", token: "abc")
        XCTAssertEqual(c.endpoint, .init(secure: true, host: "mac.tail1234.ts.net", port: nil))
        XCTAssertEqual(c.baseURL.absoluteString, "https://mac.tail1234.ts.net")
        XCTAssertEqual(c.wsURL.absoluteString, "wss://mac.tail1234.ts.net/ws?token=abc")
        XCTAssertEqual(c.uploadURL.absoluteString, "https://mac.tail1234.ts.net/upload")
        XCTAssertEqual(c.chatURL.absoluteString, "https://mac.tail1234.ts.net/chat")
        XCTAssertEqual(c.healthURL.absoluteString, "https://mac.tail1234.ts.net/health")
        XCTAssertEqual(c.toolsURL.absoluteString, "https://mac.tail1234.ts.net/tools")
        XCTAssertTrue(c.addressHasScheme)
    }

    func testAWssAddressGivesHttpsForHttpCalls() {
        let c = config("wss://mac.tail1234.ts.net")
        XCTAssertEqual(c.baseURL.absoluteString, "https://mac.tail1234.ts.net")
        XCTAssertEqual(c.wsURL.absoluteString, "wss://mac.tail1234.ts.net/ws")
    }

    func testAnHttpsAddressKeepsItsOwnPortAndIgnoresPort() {
        let c = config("https://mac.tail1234.ts.net:8443", port: 18790)
        XCTAssertEqual(c.baseURL.absoluteString, "https://mac.tail1234.ts.net:8443")
        XCTAssertEqual(c.wsURL.absoluteString, "wss://mac.tail1234.ts.net:8443/ws")
    }

    func testAnHttpAddressWithoutAPortUsesThePort() {
        XCTAssertEqual(config("http://mac.local", port: 8790).wsURL.absoluteString, "ws://mac.local:8790/ws")
    }

    func testPastedAddressesAreTidied() {
        let c = config("  HTTPS://mac.tail1234.ts.net/ \n")
        XCTAssertEqual(c.baseURL.absoluteString, "https://mac.tail1234.ts.net")
        XCTAssertEqual(c.wsURL.absoluteString, "wss://mac.tail1234.ts.net/ws")
    }

    func testFilesAndReplyVoiceFollowTheScheme() {
        let c = config("https://mac.tail1234.ts.net", token: "a+b")
        XCTAssertEqual(
            c.fileURL("/files/a.mp3")?.absoluteString,
            "https://mac.tail1234.ts.net/files/a.mp3?token=a%2Bb"
        )
        XCTAssertEqual(
            c.fileURL("/voice/42")?.absoluteString,
            "https://mac.tail1234.ts.net/voice/42?token=a%2Bb"
        )
    }
}
