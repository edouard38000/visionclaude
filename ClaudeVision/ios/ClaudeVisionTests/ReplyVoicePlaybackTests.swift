import AVFoundation
import XCTest

// Issue #51: the Reply voice was never heard with Meta glasses, and the app
// stopped with the screen locked.

/// A voice stream driven by the test: it records calls and sends the events
/// the test asks for.
@MainActor
private final class FakeVoiceStream: VoiceStream {
    var startError: Error?
    private(set) var started: [URL] = []
    private(set) var stops = 0
    private var events: (@MainActor (VoiceStreamEvent) -> Void)?

    func start(url: URL, headers: [String: String],
               events: @escaping @MainActor (VoiceStreamEvent) -> Void) throws {
        if let startError { throw startError }
        started.append(url)
        self.events = events
    }

    func stop() { stops += 1 }

    /// Sends an event as the stream now playing would.
    func send(_ event: VoiceStreamEvent) { events?(event) }
}

@MainActor
final class StreamedReplyTests: XCTestCase {
    private let url = URL(string: "http://100.94.178.28:18790/voice/1d2c3b4a-0000-4000-8000-000000000001?token=t")!

    /// Kept alive for the test: StreamedReply holds itself weakly in its callbacks.
    private var replies: [StreamedReply] = []

    private func play(_ reply: StreamedReply) -> () -> [StreamedReply.Outcome] {
        replies.append(reply)
        var outcomes: [StreamedReply.Outcome] = []
        reply.play(url: url, headers: ["Authorization": "Bearer t"]) { outcomes.append($0) }
        return { outcomes }
    }

    func testAudioThatStartedAndEndedPlayed() {
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream))
        XCTAssertEqual(stream.started, [url])
        stream.send(.started)
        stream.send(.ended)
        XCTAssertEqual(outcomes(), [.played])
    }

    func testAStreamThatCannotStartFallsBack() {
        let stream = FakeVoiceStream()
        stream.startError = URLError(.appTransportSecurityRequiresSecureConnection)
        let outcomes = play(StreamedReply(stream: stream))
        XCTAssertEqual(outcomes(), [.failed])
    }

    func testAnErrorBeforeTheFirstAudioFallsBack() {
        // ATS refusing http, a 401 or a 502 from the server: no audio ever came.
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream))
        stream.send(.failed)
        XCTAssertEqual(outcomes(), [.failed])
    }

    func testAStreamThatEndsWithoutAudioFallsBack() {
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream))
        stream.send(.ended)
        XCTAssertEqual(outcomes(), [.failed])
    }

    func testABreakAfterTheFirstAudioCountsAsPlayed() {
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream))
        stream.send(.started)
        stream.send(.failed)
        XCTAssertEqual(outcomes(), [.played])
    }

    func testSilenceUntilTheTimeoutFallsBackAndStopsTheStream() {
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream, startTimeout: 0.05))
        let fellBack = expectation(description: "fell back")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { fellBack.fulfill() }
        wait(for: [fellBack], timeout: 2)
        XCTAssertEqual(outcomes(), [.failed])
        XCTAssertGreaterThanOrEqual(stream.stops, 1)
    }

    func testAudioBeforeTheTimeoutCancelsIt() {
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream, startTimeout: 0.05))
        stream.send(.started)
        let waited = expectation(description: "waited past the timeout")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { waited.fulfill() }
        wait(for: [waited], timeout: 2)
        XCTAssertEqual(outcomes(), [])
        stream.send(.ended)
        XCTAssertEqual(outcomes(), [.played])
    }

    func testStopEndsItWithoutAFallback() {
        let stream = FakeVoiceStream()
        let reply = StreamedReply(stream: stream)
        let outcomes = play(reply)
        reply.stop()
        stream.send(.failed) // late, from the stopped stream
        XCTAssertEqual(outcomes(), [.stopped])
    }

    func testANewerReplyReplacesTheOldOneAndIgnoresItsLateEvents() {
        let stream = FakeVoiceStream()
        let reply = StreamedReply(stream: stream)
        let first = play(reply)
        let second = play(reply)
        XCTAssertEqual(first(), [.stopped])
        stream.send(.started)
        stream.send(.ended)
        XCTAssertEqual(second(), [.played])
        XCTAssertEqual(first(), [.stopped])
    }

    func testEveryOutcomeIsReportedOnce() {
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream))
        stream.send(.failed)
        stream.send(.ended)
        stream.send(.failed)
        XCTAssertEqual(outcomes(), [.failed])
    }
}

final class AudioSessionPolicyTests: XCTestCase {
    func testTheVoiceSessionRecordsAndPlaysOverBluetooth() {
        let policy = AudioSessionPolicy.voiceSession
        XCTAssertEqual(policy.category, .playAndRecord)
        XCTAssertTrue(policy.options.contains(.allowBluetooth), "HFP: the glasses' mic and speaker")
        XCTAssertTrue(policy.options.contains(.allowBluetoothA2DP))
        XCTAssertTrue(policy.options.contains(.defaultToSpeaker), "no glasses: loudspeaker, not earpiece")
    }

    func testAReplyPlaysOnTheVoiceSessionNotPlayback() {
        // Switching to .playback rerouted HFP glasses mid-reply and ended the
        // recording session that keeps the app running in the background.
        XCTAssertEqual(AudioSessionPolicy.replyPlayback, .voiceSession)
        XCTAssertNotEqual(AudioSessionPolicy.replyPlayback.category, .playback)
    }

    func testMatchesSkipsSettingTheSameCategoryAgain() {
        let policy = AudioSessionPolicy.voiceSession
        XCTAssertTrue(policy.matches(category: .playAndRecord, mode: .voiceChat, options: policy.options))
        XCTAssertTrue(policy.matches(category: .playAndRecord, mode: .voiceChat,
                                     options: policy.options.union(.mixWithOthers)))
        XCTAssertFalse(policy.matches(category: .playback, mode: .spokenAudio, options: [.duckOthers]))
        XCTAssertFalse(policy.matches(category: .playAndRecord, mode: .default, options: policy.options))
        XCTAssertFalse(policy.matches(category: .playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker]))
    }
}

/// The app's Info.plist, read from the source tree (the host-less test bundle
/// has no app around it).
final class AppInfoPlistTests: XCTestCase {
    private func appInfo() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ClaudeVision/Info.plist")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func testPlainHttpToATailscaleIPIsAllowed() throws {
        // ATS refused http to 100.x (Tailscale) under NSAllowsLocalNetworking:
        // the Reply voice's GET never left the phone.
        let ats = try XCTUnwrap(appInfo()["NSAppTransportSecurity"] as? [String: Any])
        XCTAssertEqual(ats["NSAllowsArbitraryLoads"] as? Bool, true)
        XCTAssertNil(ats["NSAllowsLocalNetworking"], "its presence makes iOS ignore NSAllowsArbitraryLoads")
    }

    func testBackgroundAudioIsDeclared() throws {
        let modes = try XCTUnwrap(appInfo()["UIBackgroundModes"] as? [String])
        XCTAssertTrue(modes.contains("audio"))
    }
}

final class ReplyVoiceURLTests: XCTestCase {
    func testTheReplyVoiceURLOnATailscaleIP() {
        var config = ClaudeConfig()
        config.gatewayHost = "100.94.178.28"
        config.gatewayPort = 18790
        config.channelToken = "abc"
        XCTAssertEqual(
            config.fileURL("/voice/1d2c3b4a-0000-4000-8000-000000000001")?.absoluteString,
            "http://100.94.178.28:18790/voice/1d2c3b4a-0000-4000-8000-000000000001?token=abc"
        )
    }
}
