import XCTest

// Brain picker and automatic fallback (ticket #30).
final class BrainRouterTests: XCTestCase {
    private let ollama = OfferedBrain(name: "ollama", vision: false, tools: true, local: true)
    private let lmstudio = OfferedBrain(name: "lmstudio", vision: true, tools: true, local: true)
    private let gemini = OfferedBrain(name: "gemini", vision: true, tools: true, local: false)

    func testDefaultOrderIsChosenThenLocalModelsThenPhone() {
        let order = BrainRouter.defaultOrder(chosen: .claudeCode, offered: [gemini, ollama, lmstudio])
        XCTAssertEqual(order, [.claudeCode, .gateway("ollama"), .gateway("lmstudio"), .phone])
    }

    func testDefaultOrderDoesNotRepeatAChosenLocalModel() {
        let order = BrainRouter.defaultOrder(chosen: .gateway("ollama"), offered: [ollama, gemini])
        XCTAssertEqual(order, [.gateway("ollama"), .phone])
    }

    func testNothingOfferedFallsStraightToPhone() {
        XCTAssertEqual(BrainRouter.defaultOrder(chosen: .claudeCode, offered: []), [.claudeCode, .phone])
    }

    func testNextSkipsUnreachableBrains() {
        let order: [BrainChoice] = [.gateway("gemini"), .gateway("ollama"), .gateway("lmstudio"), .phone]
        let next = BrainRouter.next(
            in: order, after: .gateway("gemini"),
            unreachable: [.gateway("gemini"), .gateway("ollama")],
            offered: [gemini, ollama, lmstudio]
        )
        XCTAssertEqual(next, .gateway("lmstudio"))
    }

    func testNextSkipsBrainsTheGatewayNoLongerOffers() {
        let order: [BrainChoice] = [.gateway("gemini"), .gateway("ollama"), .phone]
        let next = BrainRouter.next(in: order, after: .gateway("gemini"), unreachable: [], offered: [gemini])
        XCTAssertEqual(next, .phone)
    }

    func testFromTheStartTheChosenBrainAnswersFirst() {
        let order = BrainRouter.defaultOrder(chosen: .gateway("gemini"), offered: [gemini, ollama])
        XCTAssertEqual(BrainRouter.next(in: order, after: nil, unreachable: [], offered: [gemini, ollama]), .gateway("gemini"))
    }

    func testPhoneIsTheLastResort() {
        let order: [BrainChoice] = [.gateway("ollama"), .phone]
        let next = BrainRouter.next(in: order, after: .phone, unreachable: [.gateway("ollama"), .phone], offered: [ollama])
        XCTAssertEqual(next, .phone)
    }

    func testSavedOrderKeepsTheUsersOrderWithChosenFirstAndPhoneLast() {
        let saved: [BrainChoice] = [.phone, .gateway("lmstudio"), .gateway("ollama"), .claudeCode]
        let order = BrainRouter.order(chosen: .gateway("gemini"), saved: saved, offered: [gemini, ollama, lmstudio])
        XCTAssertEqual(order, [.gateway("gemini"), .gateway("lmstudio"), .gateway("ollama"), .claudeCode, .phone])
    }

    func testSavedOrderGainsANewlyOfferedLocalModel() {
        let order = BrainRouter.order(chosen: .claudeCode, saved: [.claudeCode, .phone], offered: [ollama])
        XCTAssertEqual(order, [.claudeCode, .gateway("ollama"), .phone])
    }

    func testChoicesSurviveASaveAndLoad() throws {
        let order: [BrainChoice] = [.claudeCode, .gateway("ollama"), .phone]
        let data = try JSONEncoder().encode(order)
        XCTAssertEqual(try JSONDecoder().decode([BrainChoice].self, from: data), order)
    }

    func testConfigDefaultsToClaudeCode() throws {
        XCTAssertEqual(ClaudeConfig().brain, .claudeCode)
        // A config saved before #30 has no Brain fields and still loads, on Claude Code.
        let old = #"{"gatewayHost":"mac.local","gatewayPort":18790,"videoFrameInterval":1,"videoJPEGQuality":0.85,"speechPauseThreshold":1.5,"elevenLabsAPIKey":"","elevenLabsVoiceId":"x","channelToken":""}"#
        let config = try JSONDecoder().decode(ClaudeConfig.self, from: Data(old.utf8))
        XCTAssertEqual(config.brain, .claudeCode)
        XCTAssertNil(config.brainOrder)
    }
}
