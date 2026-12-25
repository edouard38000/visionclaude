import XCTest

/// When the phone's mic is on (PR #65). It stays on between the turns of a
/// session, because iOS refuses to turn it on while the phone is locked. The
/// rest of the time it is really off: iOS shows its orange dot while it's on.
/// Only the person's tap on the mic button turns it on, and Mute lasts until the next one.
@MainActor
final class SessionMicTests: XCTestCase {

    // MARK: Voiceprint reading without a session

    func testMicIsOffAfterAVoiceprintReadingWithoutASession() async {
        let (session, mic) = makeSession()
        session.startVoiceprintRecording()
        XCTAssertTrue(mic.isOn)
        mic.hear(seconds: 30)

        await session.finishVoiceprintRecording()

        XCTAssertNotNil(session.voiceprint, "the reading became a Voiceprint")
        XCTAssertFalse(mic.isOn)
    }

    func testMicIsOffAfterATooShortReadingWithoutASession() async {
        let (session, mic) = makeSession()
        session.startVoiceprintRecording()
        mic.hear(seconds: 3)

        await session.finishVoiceprintRecording()

        guard case .failed = session.voiceprintStatus else {
            return XCTFail("3 s should be too short, got \(session.voiceprintStatus)")
        }
        XCTAssertFalse(mic.isOn)
    }

    func testMicIsOffAfterACancelledReadingWithoutASession() {
        let (session, mic) = makeSession()
        session.startVoiceprintRecording()
        XCTAssertTrue(mic.isOn)

        session.cancelVoiceprintRecording()

        XCTAssertFalse(mic.isOn)
    }

    func testMicIsOffAfterAReadingThatCannotStartWithoutASession() {
        let (session, mic) = makeSession()
        mic.refusal = CocoaError(.featureUnsupported)

        session.startVoiceprintRecording()

        guard case .failed = session.voiceprintStatus else {
            return XCTFail("the reading should not start, got \(session.voiceprintStatus)")
        }
        XCTAssertFalse(mic.isOn)
    }

    // MARK: Voiceprint reading during a session

    func testTheAppListensAgainAfterAReading() async {
        let (session, mic) = await makeConnectedSession()
        session.toggleListening()

        for seconds in [30.0, 3] {
            session.startVoiceprintRecording()
            XCTAssertFalse(session.speechManager.isListening)
            mic.hear(seconds: seconds)
            await session.finishVoiceprintRecording()
            XCTAssertTrue(session.speechManager.isListening, "after a reading of \(seconds) s")
        }
    }

    func testAReadingWhileMutedLeavesTheMicOff() async {
        let (session, mic) = await makeConnectedSession()
        session.toggleListening()
        session.toggleListening()

        for seconds in [30.0, 3] {
            session.startVoiceprintRecording()
            mic.hear(seconds: seconds)
            await session.finishVoiceprintRecording()
            XCTAssertFalse(mic.isOn, "after a reading of \(seconds) s")
        }
        session.startVoiceprintRecording()
        session.cancelVoiceprintRecording()
        XCTAssertFalse(mic.isOn, "after Cancel")
    }

    func testTheScreenDoesNotSayListeningAfterAReadingThatCannotStart() async {
        let (session, mic) = await makeConnectedSession()
        session.toggleListening()
        mic.refusal = CocoaError(.featureUnsupported)

        session.startVoiceprintRecording()

        XCTAssertFalse(session.speechManager.isListening)
        XCTAssertEqual(session.state, .idle)
    }

    /// A reading needs no computer: it keeps the mic to its end.
    func testAReadingGoesOnWhenTheAppGivesUpOnTheComputer() async {
        let (session, mic) = await makeConnectedSession()
        session.toggleListening()
        session.startVoiceprintRecording()

        session.bridge.onConnectionLost?(false)
        await waitUntil("the app says so") { !session.transcript.isEmpty }
        mic.hear(seconds: 30)
        await session.finishVoiceprintRecording()

        XCTAssertNotNil(session.voiceprint, "the reading became a Voiceprint")
        XCTAssertFalse(mic.isOn)
    }

    // MARK: During a session

    func testMicIsOffAfterMutingByHand() async {
        let (session, mic) = await makeConnectedSession()
        session.toggleListening()
        XCTAssertEqual(session.state, .listening)
        XCTAssertTrue(mic.isOn)

        session.toggleListening()

        XCTAssertEqual(session.state, .idle)
        XCTAssertFalse(mic.isOn)
    }

    func testMicIsOffAfterATapThatCannotStartListening() async {
        let (session, mic) = await makeConnectedSession()
        mic.refusal = CocoaError(.featureUnsupported)

        session.toggleListening()

        XCTAssertNotNil(session.errorMessage, "the app says why it doesn't listen")
        XCTAssertFalse(mic.isOn)
    }

    func testMicStaysOnBetweenTurnsUntilTheSessionEnds() async {
        let (session, mic) = await makeConnectedSession()
        session.toggleListening()

        session.speechManager.stopListening()  // as at the end of each Utterance
        XCTAssertTrue(mic.isOn, "the next turn can listen with the phone locked")

        session.disconnect()
        XCTAssertFalse(mic.isOn)
    }

    /// The app listens again by itself 2 s after a switch to glasses, once their sound has settled.
    func testSwitchingToGlassesWhileMutedLeavesTheMicOff() async throws {
        let (session, mic) = await makeConnectedSession(
            glasses: [FakePhoneGlasses(), FakePhoneGlasses(id: "glasses", isWearable: true)]
        )
        session.toggleListening()
        session.toggleListening()

        session.selectGlasses("glasses")
        try await Task.sleep(nanoseconds: 2_500_000_000)

        XCTAssertEqual(session.glasses.id, "glasses")
        XCTAssertFalse(mic.isOn)
    }

    // MARK: No computer: the phone answers alone, and only what is typed

    func testMicIsOffOncePhoneOnlyIsPicked() async {
        var config = ClaudeConfig()
        config.brain = .phone
        let (session, mic) = await makeConnectedSession(config: config)
        session.toggleListening()
        XCTAssertTrue(mic.isOn)

        await session.connect()

        XCTAssertFalse(mic.isOn)
    }

    func testMicIsOffOnceNoComputerAnswers() async {
        FakeComputer.start(.gateway, secret: "gateway-key")
        defer { FakeComputer.stop() }
        var config = ClaudeConfig()
        config.gatewayHost = "127.0.0.1"
        config.gatewayKey = "gateway-key"
        config.brain = .gateway("ollama")
        let (session, mic) = makeSession(config: config)
        await session.connect()
        session.toggleListening()
        XCTAssertTrue(mic.isOn)

        FakeComputer.isGone = true
        await session.sendText("What is this?")

        XCTAssertEqual(session.activeBrain, .phone)
        XCTAssertFalse(mic.isOn)
    }
}
