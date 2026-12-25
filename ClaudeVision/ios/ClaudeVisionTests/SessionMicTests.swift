import XCTest

/// When the phone's mic is on (PR #65). It stays on between the turns of a
/// session, because iOS refuses to turn it on while the phone is locked. The
/// rest of the time it is really off: iOS shows its orange dot while it's on.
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

    /// The connection was lost while listening, so the mic is still on, and iOS
    /// refuses the reading that comes next.
    func testMicIsOffAfterAReadingThatCannotStartWithoutASession() async {
        let (session, mic) = await makeConnectedSession()
        session.startListening()
        session.bridge.isConnected = false
        await waitUntil("the session knows the connection is lost") { !session.isConnected }
        XCTAssertTrue(mic.isOn)
        AudioSessionManager.shared.refusal = CocoaError(.featureUnsupported)
        defer { AudioSessionManager.shared.refusal = nil }

        session.startVoiceprintRecording()

        guard case .failed = session.voiceprintStatus else {
            return XCTFail("the reading should not start, got \(session.voiceprintStatus)")
        }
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

    func testMicStaysOnBetweenTurnsUntilTheSessionEnds() async {
        let (session, mic) = await makeConnectedSession()
        session.startListening()

        session.speechManager.stopListening()  // as at the end of each Utterance
        XCTAssertTrue(mic.isOn, "the next turn can listen with the phone locked")

        session.disconnect()
        XCTAssertFalse(mic.isOn)
    }

    func testMicStaysOnAfterAReadingDuringASession() async {
        let (session, mic) = await makeConnectedSession()
        session.startVoiceprintRecording()
        mic.hear(seconds: 3)

        await session.finishVoiceprintRecording()

        XCTAssertTrue(mic.isOn)
    }
}
