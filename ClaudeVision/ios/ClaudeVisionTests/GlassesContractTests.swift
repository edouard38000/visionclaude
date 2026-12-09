import AVFoundation
import UIKit
import XCTest

/// Contract suite for the Glasses interface (ticket #16, Seam 1), run against
/// the simulated glasses: Look returns a Frame through Frame prep, the
/// glasses' mic audio becomes an Utterance, and the Reply voice reaches the
/// glasses' speaker, or the phone when they have none. A real adapter reuses
/// these checks where it can run without hardware.
@MainActor
final class GlassesContractTests: XCTestCase {
    private var bundle: Bundle { Bundle(for: GlassesContractTests.self) }

    private func simulated(speaker: GlassesCapabilities.Speaker = .device) throws -> SimulatedGlasses {
        try XCTUnwrap(SimulatedGlasses(bundle: bundle, speaker: speaker), "fixtures missing from the test bundle")
    }

    private func fixtureFrames() throws -> Int {
        let url = try XCTUnwrap(bundle.url(forResource: "utterance", withExtension: "wav"))
        return Int(try SimulatedGlasses.readPCM(url).frameLength)
    }

    // MARK: State

    func testStartConnectsAndStopDisconnects() throws {
        let glasses = try simulated()
        XCTAssertEqual(glasses.status, .disconnected)
        try glasses.start()
        XCTAssertEqual(glasses.status, .connected)
        glasses.stop()
        XCTAssertEqual(glasses.status, .disconnected)
    }

    func testDeclaresPhotoPerLookAndAPCMMic() throws {
        let caps = try simulated().capabilities
        XCTAssertEqual(caps.camera, .photoPerLook)
        XCTAssertEqual(caps.mic, .pcmStream)
        XCTAssertTrue(caps.isWearable)
        XCTAssertEqual(caps.maxPhotoSize, CGSize(width: 1280, height: 960))
    }

    // MARK: Camera

    func testLookReturnsAFrameThroughFramePrep() async throws {
        let glasses = try simulated()
        try glasses.start()

        let frame = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)

        let image = try XCTUnwrap(UIImage(data: frame.jpeg))
        // The 1280x960 fixture photo, sized by Frame prep to a 512 px long edge.
        XCTAssertEqual(image.size.width * image.scale, 512)
        XCTAssertEqual(image.size.height * image.scale, 384)
        XCTAssertEqual(frame.source, glasses.channelSource)
        XCTAssertEqual(glasses.lookCount, 1)
    }

    func testEachLookTakesAFreshPhoto() async throws {
        let glasses = try simulated()
        try glasses.start()
        _ = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)
        _ = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)
        XCTAssertEqual(glasses.lookCount, 2)
    }

    func testLookWhileDisconnectedThrows() async throws {
        let glasses = try simulated()
        do {
            _ = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)
            XCTFail("Look should fail before the glasses connect")
        } catch {
            XCTAssertEqual(error as? GlassesError, .notConnected)
        }
    }

    // MARK: Mic

    func testFixtureAudioBecomesAnUtterance() async throws {
        let glasses = try simulated()
        try glasses.start()
        let recognizer = FakeRecognizer(finalText: "What am I looking at?")
        let speechToText = SpeechToText(recognizer: recognizer)
        speechToText.collectsUtteranceAudio = true  // Owner-only listening keeps the audio

        let heard = expectation(description: "Utterance")
        var utterance: (text: String, audio: UtteranceAudio?)?
        speechToText.onUtterance = { text, audio in
            utterance = (text, audio)
            heard.fulfill()
        }
        let stream = try XCTUnwrap(glasses.micBuffers())
        try speechToText.startListening(from: .pcm(stream))
        XCTAssertTrue(speechToText.isListening)

        await fulfillment(of: [heard], timeout: 10)

        let frames = try fixtureFrames()
        XCTAssertEqual(utterance?.text, "What am I looking at?")
        XCTAssertEqual(recognizer.framesHeard, frames, "speech-to-text got the whole recording")
        let audio = try XCTUnwrap(utterance?.audio, "Owner-only listening gets the glasses' audio")
        XCTAssertEqual(audio.sampleRate, 16_000)
        XCTAssertEqual(audio.samples.count, frames)
        XCTAssertEqual(audio.speech, FakeRecognizer.spans)
        XCTAssertFalse(speechToText.isListening)
    }

    func testVoiceprintRecordsFromTheGlassesMic() async throws {
        let glasses = try simulated()
        try glasses.start()
        let speechToText = SpeechToText(recognizer: FakeRecognizer(finalText: ""))
        try speechToText.startVoiceprintRecording(from: .pcm(try XCTUnwrap(glasses.micBuffers())))
        XCTAssertTrue(speechToText.isRecordingVoiceprint)
        try await Task.sleep(nanoseconds: 1_000_000_000)

        let audio = speechToText.stopVoiceprintRecording()

        XCTAssertEqual(audio.sampleRate, 16_000)
        XCTAssertEqual(audio.samples.count, try fixtureFrames())
        XCTAssertFalse(speechToText.isRecordingVoiceprint)
    }

    func testSecondVoiceprintStartKeepsTheFirstRecording() async throws {
        let glasses = try simulated()
        try glasses.start()
        let speechToText = SpeechToText(recognizer: FakeRecognizer(finalText: ""))
        try speechToText.startVoiceprintRecording(from: .pcm(try XCTUnwrap(glasses.micBuffers())))
        try await Task.sleep(nanoseconds: 1_000_000_000)

        // Would install a second tap on the iOS input node if it ran.
        try speechToText.startVoiceprintRecording(from: .audioRoute)

        XCTAssertTrue(speechToText.isRecordingVoiceprint)
        let audio = speechToText.stopVoiceprintRecording()
        XCTAssertEqual(audio.samples.count, try fixtureFrames(), "the first recording was not reset")
    }

    func testMicSaysTheFixtureOnlyAsOftenAsAsked() async throws {
        let glasses = try XCTUnwrap(SimulatedGlasses(bundle: bundle, utterances: 1))
        var first = 0
        for await _ in try XCTUnwrap(glasses.micBuffers()) { first += 1 }
        XCTAssertEqual(first, 12, "1.15 s in 100 ms buffers")

        let silent = Task { () -> Int in
            var count = 0
            for await _ in glasses.micBuffers()! { count += 1 }
            return count
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        silent.cancel()
        let second = await silent.value
        XCTAssertEqual(second, 0)
    }

    // MARK: Speaker

    func testReplyVoiceReachesTheGlassesSpeaker() async throws {
        let glasses = try simulated(speaker: .device)
        try glasses.start()
        let phone = FakePhone()
        var fetched: URLRequest?
        let audio = Data("mp3 bytes".utf8)
        let voice = ReplyVoice(phone: phone) { request in
            fetched = request
            return audio
        }
        let url = URL(string: "http://mac.local:8790/voice/r1")!

        voice.play(text: "A red mug", audioURL: url, headers: ["Authorization": "Bearer t"], on: glasses)
        await phone.glassesPlayback?.value

        XCTAssertEqual(glasses.playedAudio, [audio])
        XCTAssertEqual(fetched?.url, url)
        XCTAssertEqual(fetched?.value(forHTTPHeaderField: "Authorization"), "Bearer t")
        XCTAssertEqual(phone.glassesFallbackText, "A red mug")
        XCTAssertNil(phone.streamedURL, "nothing played on the phone")
        XCTAssertFalse(phone.glassesPlaybackFailed)
    }

    func testReplyVoicePlaysOnThePhoneWhenTheGlassesHaveNoSpeaker() throws {
        let glasses = try simulated(speaker: .none)
        try glasses.start()
        let phone = FakePhone()
        let voice = ReplyVoice(phone: phone) { _ in
            XCTFail("nothing to fetch for the glasses")
            return Data()
        }
        let url = URL(string: "http://mac.local:8790/voice/r2")!

        voice.play(text: "A red mug", audioURL: url, headers: [:], on: glasses)

        XCTAssertEqual(phone.streamedURL, url)
        XCTAssertEqual(phone.streamedFallback, "A red mug")
        XCTAssertNil(phone.glassesPlayback)
        XCTAssertTrue(glasses.playedAudio.isEmpty)
    }

    func testReplyWithoutAudioSpeaksOnThePhone() throws {
        let glasses = try simulated(speaker: .device)
        let phone = FakePhone()
        ReplyVoice(phone: phone).play(text: "Hello", audioURL: nil, headers: [:], on: glasses)
        XCTAssertEqual(phone.spoken, ["Hello"])
        XCTAssertTrue(glasses.playedAudio.isEmpty)
    }

    func testSpeakerRoutes() {
        XCTAssertEqual(ReplyVoice.route(for: .device), .glassesSpeaker)
        XCTAssertEqual(ReplyVoice.route(for: .iosAudioRoute), .phone)
        XCTAssertEqual(ReplyVoice.route(for: .none), .phone)
    }
}

// MARK: - Fakes

/// Stands in for Apple Speech: counts the audio it hears and gives one final
/// result when the audio ends.
final class FakeRecognizer: SpeechRecognizer, @unchecked Sendable {
    static let spans = [SpeechSpan(start: 0.1, duration: 0.9)]
    let finalText: String
    private let lock = NSLock()
    private var frames = 0
    var framesHeard: Int { lock.lock(); defer { lock.unlock() }; return frames }

    init(finalText: String) { self.finalText = finalText }

    func start(onResult: @escaping @Sendable (RecognizedSpeech) -> Void,
               onError: @escaping @Sendable () -> Void) -> SpeechRecognition? {
        Recognition(owner: self, onResult: onResult)
    }

    private final class Recognition: SpeechRecognition, @unchecked Sendable {
        let owner: FakeRecognizer
        let onResult: @Sendable (RecognizedSpeech) -> Void
        private var ended = false

        init(owner: FakeRecognizer, onResult: @escaping @Sendable (RecognizedSpeech) -> Void) {
            self.owner = owner
            self.onResult = onResult
        }

        func append(_ buffer: AVAudioPCMBuffer) {
            owner.lock.lock()
            owner.frames += Int(buffer.frameLength)
            owner.lock.unlock()
        }

        func endAudio() {
            guard !ended else { return }
            ended = true
            onResult(RecognizedSpeech(text: owner.finalText, spans: FakeRecognizer.spans, isFinal: true))
        }

        func cancel() { ended = true }
    }
}

@MainActor
final class FakePhone: PhoneVoice {
    var streamedURL: URL?
    var streamedFallback: String?
    var spoken: [String] = []
    var glassesFallbackText: String?
    var glassesPlayback: Task<Void, Never>?
    var glassesPlaybackFailed = false

    func playStreamedVoice(url: URL, headers: [String: String], fallbackText: String) {
        streamedURL = url
        streamedFallback = fallbackText
    }

    func speak(_ text: String) { spoken.append(text) }
    var spokenInOwnVoice: [String] = []
    func speakInOwnVoice(_ text: String) { spokenInOwnVoice.append(text) }

    func playOnGlasses(fallbackText: String, _ play: @escaping @MainActor () async throws -> Void) {
        glassesFallbackText = fallbackText
        glassesPlayback = Task { @MainActor in
            do { try await play() } catch { self.glassesPlaybackFailed = true }
        }
    }
}
