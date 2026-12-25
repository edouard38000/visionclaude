import XCTest

/// The gateway can be locked with a key (GATEWAY_API_KEY on the computer): it
/// then answers only a phone that sends the key typed in Settings.
@MainActor
final class GatewayKeyTests: XCTestCase {
    private static let refused = "The computer refused the app: check the gateway key in Settings."

    override func setUp() async throws { FakeComputer.start(.gateway, secret: "gateway-key") }
    override func tearDown() async throws { FakeComputer.stop() }

    private func config(gatewayKey: String) -> ClaudeConfig {
        var config = ClaudeConfig()
        config.gatewayHost = "127.0.0.1"
        config.brain = .gateway("ollama")
        config.channelToken = "channel-token"
        config.gatewayKey = gatewayKey
        return config
    }

    // MARK: A session

    func testTheGatewayAnswersAPhoneWithItsKey() async {
        let session = makeSession(config: config(gatewayKey: "gateway-key")).session
        await session.connect()

        await session.sendText("What is this?")

        XCTAssertEqual(session.transcript.map(\.text), ["What is this?", "A red mug."])
        XCTAssertNil(session.errorMessage)
    }

    func testARefusedPhoneSaysWhatToFixOnConnect() async {
        for key in ["", "an old key"] {
            let session = makeSession(config: config(gatewayKey: key)).session

            await session.connect()

            XCTAssertEqual(session.errorMessage, Self.refused, "with the key \"\(key)\"")
        }
    }

    func testAKeyChangedDuringTheSessionSaysWhatToFix() async {
        let session = makeSession(config: config(gatewayKey: "gateway-key")).session
        await session.connect()
        FakeComputer.secret = "a new key"

        await session.sendText("What is this?")

        XCTAssertEqual(session.errorMessage, Self.refused)
    }

    // MARK: First-run onboarding, with either server on the computer

    func testOnboardingSendsTheGatewayItsKey() async throws {
        let computer = HTTPOnboardingComputer(config: config(gatewayKey: "gateway-key"))
        let server = try await computer.find()
        XCTAssertEqual(server, .gateway)

        try await computer.useModel("gemma4:e4b")  // throws when the computer refuses
    }

    func testOnboardingSendsTheChannelItsToken() async throws {
        FakeComputer.server = .channel
        FakeComputer.secret = "channel-token"
        let computer = HTTPOnboardingComputer(config: config(gatewayKey: "gateway-key"))
        let server = try await computer.find()
        XCTAssertEqual(server, .channel)

        try await computer.useModel("gemma4:e4b")
    }

    func testOnboardingNamesTheSecretToFix() async throws {
        for (server, message) in [
            (FakeComputer.Server.gateway, "The computer refused the app: check the gateway key."),
            (.channel, "The computer refused the app: set the channel token in Settings."),
        ] {
            FakeComputer.server = server
            FakeComputer.secret = "a new secret"
            let computer = HTTPOnboardingComputer(config: config(gatewayKey: "gateway-key"))
            _ = try await computer.find()
            do {
                try await computer.useModel("gemma4:e4b")
                XCTFail("\(server) should refuse")
            } catch {
                XCTAssertEqual(error.localizedDescription, message)
            }
        }
    }

    // MARK: Saved settings

    func testTheKeyIsSavedWithTheOtherSettings() throws {
        let saved = try JSONEncoder().encode(config(gatewayKey: "gateway-key"))
        XCTAssertEqual(try JSONDecoder().decode(ClaudeConfig.self, from: saved).gatewayKey, "gateway-key")
    }

    /// The app reads settings it can't decode as no settings at all.
    func testSettingsSavedBeforeTheKeyExistedStillLoad() throws {
        let saved = """
            {"gatewayHost":"mac.local","gatewayPort":8790,"videoFrameInterval":1,"videoJPEGQuality":0.85,
             "speechPauseThreshold":1.5,"elevenLabsAPIKey":"","elevenLabsVoiceId":"21m00Tcm4TlvDq8ikWAM","channelToken":"abc"}
            """
        let config = try JSONDecoder().decode(ClaudeConfig.self, from: Data(saved.utf8))
        XCTAssertEqual(config.channelToken, "abc")
        XCTAssertEqual(config.gatewayKey, "")
    }
}
