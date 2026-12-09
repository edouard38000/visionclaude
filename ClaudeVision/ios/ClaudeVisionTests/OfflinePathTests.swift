import XCTest

/// Offline path (ticket #31): with no internet, speech-to-text must run on the
/// phone and the Reply voice is the phone's own voice.
@MainActor
final class OfflinePathTests: XCTestCase {
    private var bundle: Bundle { Bundle(for: OfflinePathTests.self) }

    private func glasses(speaker: GlassesCapabilities.Speaker) throws -> SimulatedGlasses {
        let glasses = try XCTUnwrap(SimulatedGlasses(bundle: bundle, speaker: speaker), "fixtures missing from the test bundle")
        try glasses.start()
        return glasses
    }

    private let voiceURL = URL(string: "http://172.20.10.2:18790/voice/r1")!

    // MARK: Speech-to-text

    func testOfflineRequiresOnDeviceRecognition() {
        let plan = SpeechRecognitionPlan.choose(online: false, supportsOnDevice: true)
        XCTAssertEqual(plan, .onDevice)
        XCTAssertTrue(plan.requiresOnDeviceRecognition)
    }

    func testOfflineWithoutOnDeviceModelHasNoRecognition() {
        // A server recognition would only fail with no internet.
        XCTAssertEqual(SpeechRecognitionPlan.choose(online: false, supportsOnDevice: false), .unavailable)
    }

    func testOnlineStaysOnDeviceWhenThePhoneSupportsIt() {
        XCTAssertEqual(SpeechRecognitionPlan.choose(online: true, supportsOnDevice: true), .onDevice)
    }

    func testOnlineWithoutOnDeviceModelUsesTheServer() {
        let plan = SpeechRecognitionPlan.choose(online: true, supportsOnDevice: false)
        XCTAssertEqual(plan, .server)
        XCTAssertFalse(plan.requiresOnDeviceRecognition)
    }

    // MARK: Reply voice

    func testOfflineReplyIsThePhonesOwnVoiceOnThePhoneRoute() throws {
        let glasses = try glasses(speaker: .iosAudioRoute)
        let phone = FakePhone()
        let voice = ReplyVoice(phone: phone, fetch: { _ in
            XCTFail("nothing fetched offline")
            return Data()
        }, isOnline: { false })

        voice.play(text: "A red mug", audioURL: voiceURL, headers: [:], on: glasses)

        XCTAssertEqual(phone.spokenInOwnVoice, ["A red mug"])
        XCTAssertNil(phone.streamedURL, "no ElevenLabs stream offline")
        XCTAssertTrue(phone.spoken.isEmpty, "not the phone's ElevenLabs client either")
    }

    func testOfflineReplyIsThePhonesOwnVoiceEvenWithAGlassesSpeaker() throws {
        let glasses = try glasses(speaker: .device)
        let phone = FakePhone()
        let voice = ReplyVoice(phone: phone, fetch: { _ in
            XCTFail("nothing fetched offline")
            return Data()
        }, isOnline: { false })

        voice.play(text: "A red mug", audioURL: voiceURL, headers: [:], on: glasses)

        XCTAssertEqual(phone.spokenInOwnVoice, ["A red mug"])
        XCTAssertNil(phone.glassesPlayback)
        XCTAssertTrue(glasses.playedAudio.isEmpty)
    }

    func testOfflineReplyWithoutAudioIsThePhonesOwnVoice() throws {
        let glasses = try glasses(speaker: .none)
        let phone = FakePhone()
        ReplyVoice(phone: phone, isOnline: { false })
            .play(text: "Hello", audioURL: nil, headers: [:], on: glasses)
        XCTAssertEqual(phone.spokenInOwnVoice, ["Hello"])
        XCTAssertTrue(phone.spoken.isEmpty)
    }

    func testOnlineReplyStillStreamsTheReplyVoice() throws {
        let glasses = try glasses(speaker: .iosAudioRoute)
        let phone = FakePhone()
        ReplyVoice(phone: phone, isOnline: { true })
            .play(text: "A red mug", audioURL: voiceURL, headers: [:], on: glasses)
        XCTAssertEqual(phone.streamedURL, voiceURL)
        XCTAssertEqual(phone.streamedFallback, "A red mug", "the phone's voice still covers a failed stream")
        XCTAssertTrue(phone.spokenInOwnVoice.isEmpty)
    }

    func testReachabilityIsReadForEachReply() throws {
        let glasses = try glasses(speaker: .iosAudioRoute)
        let phone = FakePhone()
        var online = true
        let voice = ReplyVoice(phone: phone, isOnline: { online })

        voice.play(text: "First", audioURL: voiceURL, headers: [:], on: glasses)
        online = false
        voice.play(text: "Second", audioURL: voiceURL, headers: [:], on: glasses)

        XCTAssertEqual(phone.streamedFallback, "First")
        XCTAssertEqual(phone.spokenInOwnVoice, ["Second"])
    }
}
