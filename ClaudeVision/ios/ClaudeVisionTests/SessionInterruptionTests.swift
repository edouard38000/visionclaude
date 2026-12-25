import XCTest

/// A phone call (or Siri, or an alarm) takes the audio while the app listens.
/// iOS says when that begins and, not always, when it is over and the app may
/// go on: AudioSessionManager passes both on as notifications.
@MainActor
final class SessionInterruptionTests: XCTestCase {
    private func callBegins() { NotificationCenter.default.post(name: .audioInterruptionBegan, object: nil) }
    private func callEnds() { NotificationCenter.default.post(name: .audioInterruptionEnded, object: nil) }

    func testTheAppListensAgainAfterACall() async {
        let (session, _) = await makeConnectedSession()
        session.startListening()

        callBegins()
        XCTAssertFalse(session.speechManager.isListening)
        callEnds()

        XCTAssertTrue(session.speechManager.isListening)
        XCTAssertEqual(session.state, .listening)
    }

    func testTheAppStaysMutedAfterACall() async {
        let (session, mic) = await makeConnectedSession()
        session.startListening()
        session.toggleListening()

        callBegins()
        callEnds()

        XCTAssertFalse(session.speechManager.isListening)
        XCTAssertFalse(mic.isOn)
    }

    func testMutingByHandDuringTheCallCounts() async {
        let (session, mic) = await makeConnectedSession()
        session.startListening()
        callBegins()
        session.toggleListening()
        XCTAssertTrue(session.speechManager.isListening)
        session.toggleListening()

        callEnds()

        XCTAssertFalse(session.speechManager.isListening)
        XCTAssertFalse(mic.isOn)
    }

    func testTheAppDoesNotListenAfterACallThatEndedTheConnection() async {
        let (session, _) = await makeConnectedSession()
        session.startListening()
        callBegins()
        session.bridge.isConnected = false
        await waitUntil("the session knows the connection is lost") { !session.isConnected }

        callEnds()

        XCTAssertFalse(session.speechManager.isListening)
    }
}
