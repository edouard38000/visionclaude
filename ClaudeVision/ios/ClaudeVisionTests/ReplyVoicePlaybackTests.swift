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
    private let url = URL(string: "https://mac.tailnet.ts.net/voice/1d2c3b4a-0000-4000-8000-000000000001?token=t")!
    /// About 8 s of Reply voice at ReplyFallback.charactersPerSecond.
    private let text = "Receiving you again. That's four tests through the glasses now. Everything sounds right."

    /// Kept alive for the test: StreamedReply holds itself weakly in its callbacks.
    private var replies: [StreamedReply] = []

    private func play(_ reply: StreamedReply) -> () -> [StreamedReply.Outcome] {
        replies.append(reply)
        var outcomes: [StreamedReply.Outcome] = []
        reply.play(url: url, headers: ["Authorization": "Bearer t"], text: text) { outcomes.append($0) }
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
        XCTAssertEqual(outcomes(), [.speakInOwnVoice(text)])
    }

    func testAnErrorBeforeTheFirstAudioFallsBack() {
        // ATS refusing http, a 401, 404 or 502 from the server: no audio ever came.
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream))
        stream.send(.failed(heard: 0))
        XCTAssertEqual(outcomes(), [.speakInOwnVoice(text)])
    }

    func testAStreamThatEndsWithoutAudioFallsBack() {
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream))
        stream.send(.ended)
        XCTAssertEqual(outcomes(), [.speakInOwnVoice(text)])
    }

    func testFirstAudioThenAnErrorIsNotHeard() {
        // The device log of issue #51: "First audio playing", then a
        // NetworkError, and silence. The phone's voice must say it all.
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream))
        stream.send(.started)
        stream.send(.failed(heard: 0))
        XCTAssertEqual(outcomes(), [.speakInOwnVoice(text)])
        XCTAssertGreaterThanOrEqual(stream.stops, 1)
    }

    func testABreakHalfwaySpeaksTheRestFromItsSentence() {
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream))
        stream.send(.started)
        stream.send(.failed(heard: 3)) // ~39 characters: inside the second sentence
        XCTAssertEqual(outcomes(), [.speakInOwnVoice("That's four tests through the glasses now. Everything sounds right.")])
    }

    func testABreakNearTheEndCountsAsPlayed() {
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream))
        stream.send(.started)
        stream.send(.failed(heard: 7))
        XCTAssertEqual(outcomes(), [.played])
    }

    func testSilenceUntilTheTimeoutFallsBackAndStopsTheStream() {
        let stream = FakeVoiceStream()
        let outcomes = play(StreamedReply(stream: stream, startTimeout: 0.05))
        let fellBack = expectation(description: "fell back")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { fellBack.fulfill() }
        wait(for: [fellBack], timeout: 2)
        XCTAssertEqual(outcomes(), [.speakInOwnVoice(text)])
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
        stream.send(.failed(heard: 0)) // late, from the stopped stream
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
        stream.send(.failed(heard: 0))
        stream.send(.ended)
        stream.send(.failed(heard: 0))
        XCTAssertEqual(outcomes(), [.speakInOwnVoice(text)])
    }
}

final class ReplyFallbackTests: XCTestCase {
    private let text = "One two three. Four five six! Seven eight nine?"

    func testNothingHeardSpeaksEverything() {
        XCTAssertEqual(ReplyFallback.remainingText(of: text, heard: 0), text)
        XCTAssertEqual(ReplyFallback.remainingText(of: text, heard: -1), text)
    }

    func testMostlyHeardSpeaksNothing() {
        XCTAssertNil(ReplyFallback.remainingText(of: text, heard: 100))
        let nearlyAll = Double(text.count) * ReplyFallback.heardShare / ReplyFallback.charactersPerSecond + 0.01
        XCTAssertNil(ReplyFallback.remainingText(of: text, heard: nearlyAll))
    }

    func testTheRestStartsAtTheSentenceTheCutFallsIn() {
        // 20 characters in: inside "Four five six!".
        XCTAssertEqual(ReplyFallback.remainingText(of: text, heard: 20, charactersPerSecond: 1),
                       "Four five six! Seven eight nine?")
        // 32 characters in: inside "Seven eight nine?".
        XCTAssertEqual(ReplyFallback.remainingText(of: text, heard: 32, charactersPerSecond: 1),
                       "Seven eight nine?")
    }

    func testACutInTheFirstSentenceSpeaksEverything() {
        XCTAssertEqual(ReplyFallback.remainingText(of: text, heard: 5, charactersPerSecond: 1), text)
    }

    func testADecimalPointIsNotASentenceEnd() {
        let t = "Version 1.4.6 plays mp3 fine and streams it well enough."
        XCTAssertEqual(ReplyFallback.remainingText(of: t, heard: 12, charactersPerSecond: 1), t)
    }

    func testEmptyTextSpeaksNothing() {
        XCTAssertNil(ReplyFallback.remainingText(of: "  ", heard: 0))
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

    func testPlainHttpStaysLimitedToTheLocalNetwork() throws {
        // The phone reaches the Mac over https (`tailscale serve`); plain http
        // stays allowed only on the local network.
        let ats = try XCTUnwrap(appInfo()["NSAppTransportSecurity"] as? [String: Any])
        XCTAssertEqual(ats["NSAllowsLocalNetworking"] as? Bool, true)
        XCTAssertNil(ats["NSAllowsArbitraryLoads"])
    }

    func testBackgroundAudioIsDeclared() throws {
        let modes = try XCTUnwrap(appInfo()["UIBackgroundModes"] as? [String])
        XCTAssertTrue(modes.contains("audio"))
    }
}

final class ReplyVoiceURLTests: XCTestCase {
    func testTheReplyVoiceURLOnTheTailscaleServeAddress() {
        var config = ClaudeConfig()
        config.gatewayHost = "https://mac.tailnet.ts.net"
        config.channelToken = "abc"
        XCTAssertEqual(
            config.fileURL("/voice/1d2c3b4a-0000-4000-8000-000000000001")?.absoluteString,
            "https://mac.tailnet.ts.net/voice/1d2c3b4a-0000-4000-8000-000000000001?token=abc"
        )
        XCTAssertNil(config.plainHTTPBlockedMessage)
    }

    func testPlainHttpToATailscaleIPIsFlagged() throws {
        var config = ClaudeConfig()
        config.gatewayHost = "100.94.178.28"
        let message = try XCTUnwrap(config.plainHTTPBlockedMessage)
        XCTAssertTrue(message.contains("100.94.178.28"))
        XCTAssertTrue(message.contains("https"))
        XCTAssertTrue(message.contains("tailscale serve"))
    }

    func testPlainHttpToTheLocalNetworkIsFine() {
        for host in ["mac.local", "MR-DULA-SOLUTIONS.local", "macbook", "192.168.1.20", "10.0.0.5",
                     "172.20.1.1", "169.254.3.4", "127.0.0.1", "localhost", "mac.local:8790"] {
            var config = ClaudeConfig()
            config.gatewayHost = host
            XCTAssertNil(config.plainHTTPBlockedMessage, host)
        }
    }

    func testPlainHttpToOtherNamesAndIPsIsFlagged() {
        for host in ["100.64.0.1", "mac.tailnet.ts.net", "http://mac.tailnet.ts.net", "172.32.0.1", "8.8.8.8"] {
            var config = ClaudeConfig()
            config.gatewayHost = host
            XCTAssertNotNil(config.plainHTTPBlockedMessage, host)
        }
    }
}
