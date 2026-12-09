import AVFoundation
import UIKit
import XCTest

/// The Glasses contract suite (ticket #16) run against the Mentra Live adapter
/// (ticket #18) on a host-less fake transport: connection, photo per Look,
/// the glasses' PCM mic and the iOS-route speaker. Camera, audio pairing and
/// the real Bluetooth link are covered by the manual check on the glasses.
@MainActor
final class MentraLiveGlassesTests: XCTestCase {
    private var bundle: Bundle { Bundle(for: MentraLiveGlassesTests.self) }

    private func fixtureJPEG() throws -> Data {
        try Data(contentsOf: try XCTUnwrap(bundle.url(forResource: "look", withExtension: "jpg")))
    }

    private func make(autoConnect: Bool = true, paired: Bool = true,
                      previewInterval: TimeInterval? = nil) throws -> (MentraLiveGlasses, FakeMentraTransport) {
        let transport = FakeMentraTransport(jpeg: try fixtureJPEG())
        transport.autoConnect = autoConnect
        transport.isAudioPaired = paired
        return (MentraLiveGlasses(transport: transport, previewInterval: previewInterval), transport)
    }

    // MARK: State

    func testStartConnectsAndStopDisconnects() throws {
        let (glasses, transport) = try make()
        XCTAssertEqual(glasses.status, .disconnected)
        try glasses.start()
        XCTAssertEqual(glasses.status, .connected)
        glasses.stop()
        XCTAssertEqual(glasses.status, .disconnected)
        XCTAssertEqual(transport.disconnects, 1)
    }

    func testStaysConnectingUntilTheGlassesAreReady() throws {
        let (glasses, transport) = try make(autoConnect: false)
        try glasses.start()
        XCTAssertEqual(glasses.status, .connecting)
        transport.onConnection?(.connected)
        XCTAssertEqual(glasses.status, .connected)
    }

    func testAFailedLinkShowsItsError() throws {
        let (glasses, transport) = try make(autoConnect: false)
        try glasses.start()
        transport.onConnection?(.failed("No Mentra Live found nearby"))
        XCTAssertEqual(glasses.status, .error("No Mentra Live found nearby"))
    }

    func testDeclaresPhotoPerLookPCMMicAndIOSRouteSpeaker() throws {
        let caps = try make().0.capabilities
        XCTAssertEqual(caps.camera, .photoPerLook)
        XCTAssertEqual(caps.mic, .pcmStream)
        XCTAssertEqual(caps.speaker, .iosAudioRoute)
        XCTAssertTrue(caps.isWearable)
        XCTAssertEqual(caps.maxPhotoSize, CGSize(width: 1280, height: 960))
        XCTAssertEqual(ReplyVoice.route(for: caps.speaker), .phone, "the iOS route: the glasses once paired")
    }

    // MARK: Camera

    func testLookReturnsAFrameThroughFramePrep() async throws {
        let (glasses, transport) = try make()
        try glasses.start()

        let frame = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)

        let image = try XCTUnwrap(UIImage(data: frame.jpeg))
        XCTAssertEqual(image.size.width * image.scale, 512)
        XCTAssertEqual(image.size.height * image.scale, 384)
        XCTAssertEqual(frame.source, glasses.channelSource)
        XCTAssertEqual(transport.photoRequests.map(\.size), [.medium], "1280x960 per Look")
        XCTAssertEqual(transport.photoRequests.first?.waitForCamera, true)
    }

    func testEachLookTakesAFreshPhoto() async throws {
        let (glasses, transport) = try make()
        try glasses.start()
        _ = try await glasses.look()
        _ = try await glasses.look()
        XCTAssertEqual(transport.photoRequests.count, 2)
        XCTAssertEqual(Set(transport.photoRequests.map(\.requestId)).count, 2, "one new request per Look")
    }

    func testLookWhileDisconnectedThrows() async throws {
        let (glasses, transport) = try make()
        do {
            _ = try await glasses.look()
            XCTFail("Look should fail before the glasses connect")
        } catch {
            XCTAssertEqual(error as? GlassesError, .notConnected)
        }
        XCTAssertTrue(transport.photoRequests.isEmpty)
    }

    func testLookRefusesAPhotoTakenForAnotherRequest() async throws {
        let (glasses, transport) = try make()
        try glasses.start()
        transport.answerWithRequestId = "look-taken-earlier"
        do {
            _ = try await glasses.look()
            XCTFail("a photo from an earlier request must not answer this Look")
        } catch {
            XCTAssertEqual(error as? GlassesError, .noFrame)
        }
    }

    func testLookNeverReturnsThePreviewPhotoAlreadyInFlight() async throws {
        let (glasses, transport) = try make(previewInterval: 60)
        transport.holdPhotos = true
        try glasses.start()
        // The preview photo was asked before the Look and is still on its way.
        try await waitUntil { !transport.photoRequests.isEmpty }
        let previewId = transport.photoRequests[0].requestId

        let lookTask = Task { try await glasses.look() }
        try await waitUntil { transport.photoRequests.count >= 2 }
        let lookId = transport.photoRequests[1].requestId
        transport.release(previewId)  // the older photo arrives first
        try await waitUntil { !transport.answered.isEmpty }
        transport.release(lookId)
        let image = try await lookTask.value

        XCTAssertTrue(lookId.hasPrefix("look-"))
        XCTAssertEqual(transport.photoRequests[1].size, .medium, "the Look asked for its own photo")
        XCTAssertEqual(image.size.width * image.scale, 1280, "the Look's photo, not the 64 px preview")
        XCTAssertEqual(transport.answered, [previewId, lookId])
        XCTAssertEqual(glasses.latestPreviewImage.map { $0.size.width * $0.scale }, 1280,
                       "a preview that lands during a Look doesn't replace its photo")
    }

    func testPreviewPhotosAreLowSizeAndStopOnDisconnect() async throws {
        let (glasses, transport) = try make(previewInterval: 0.05)
        try glasses.start()
        try await waitUntil { !transport.photoRequests.isEmpty }
        XCTAssertEqual(transport.photoRequests.first?.size, .low)
        XCTAssertEqual(transport.photoRequests.first?.waitForCamera, false)
        await Task.yield()
        XCTAssertNotNil(glasses.latestPreviewImage)

        glasses.stop()
        let count = transport.photoRequests.count
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(transport.photoRequests.count, count, "no preview photos once disconnected")
        XCTAssertNil(glasses.latestPreviewImage)
    }

    // MARK: Mic

    func testGlassesPCMBecomesAnUtterance() async throws {
        let (glasses, transport) = try make()
        try glasses.start()
        let speechToText = SpeechToText(recognizer: CountingRecognizer(finalText: "What am I looking at?"))
        speechToText.collectsUtteranceAudio = true
        let heard = expectation(description: "Utterance")
        var utterance: (text: String, audio: UtteranceAudio?)?
        speechToText.onUtterance = { text, audio in
            utterance = (text, audio)
            heard.fulfill()
        }

        try speechToText.startListening(from: .pcm(try XCTUnwrap(glasses.micBuffers())))
        XCTAssertEqual(transport.micEnabled, true)
        let chunks = try Self.fixturePCMChunks()
        for chunk in chunks { transport.onMicPcm?(chunk) }
        // The glasses drop mid-session: the stream ends and the app goes back to the iPhone mic.
        transport.onConnection?(.disconnected)

        await fulfillment(of: [heard], timeout: 10)
        let frames = chunks.reduce(0) { $0 + $1.count / 2 }
        XCTAssertEqual(utterance?.text, "What am I looking at?")
        let audio = try XCTUnwrap(utterance?.audio)
        XCTAssertEqual(audio.sampleRate, 16_000)
        XCTAssertEqual(audio.samples.count, frames)
        XCTAssertEqual(glasses.status, .disconnected)
    }

    func testMicStreamEndsWhenTheGlassesDisconnect() async throws {
        let (glasses, transport) = try make()
        try glasses.start()
        let stream = try XCTUnwrap(glasses.micBuffers())
        let reader = Task { () -> Int in
            var count = 0
            for await _ in stream { count += 1 }
            return count
        }
        transport.onMicPcm?(Data(repeating: 0, count: 3_200))
        await Task.yield()
        transport.onConnection?(.disconnected)
        let count = await reader.value
        XCTAssertEqual(count, 1)
    }

    func testMicTurnsOffWhenTheReaderStops() async throws {
        let (glasses, transport) = try make()
        try glasses.start()
        let reader = Task { for await _ in glasses.micBuffers()! {} }
        await Task.yield()
        XCTAssertEqual(transport.micEnabled, true)
        reader.cancel()
        _ = await reader.value
        let deadline = Date().addingTimeInterval(5)
        while transport.micEnabled != false, Date() < deadline { await Task.yield() }
        XCTAssertEqual(transport.micEnabled, false, "the mic turns off when nobody listens")
    }

    func testANewMicStreamKeepsTheMicOn() async throws {
        let (glasses, transport) = try make()
        try glasses.start()
        _ = glasses.micBuffers()
        let second = try XCTUnwrap(glasses.micBuffers())
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(transport.micEnabled, true, "the first stream's end doesn't turn off the second")
        let reader = Task { () -> Int in
            var count = 0
            for await _ in second { count += 1 }
            return count
        }
        transport.onMicPcm?(Data(repeating: 0, count: 320))
        await Task.yield()
        glasses.stop()
        let count = await reader.value
        XCTAssertEqual(count, 1)
    }

    func testMicBeforeConnectingIsAnEndedStream() async throws {
        let (glasses, transport) = try make()
        var count = 0
        for await _ in try XCTUnwrap(glasses.micBuffers()) { count += 1 }
        XCTAssertEqual(count, 0)
        XCTAssertNotEqual(transport.micEnabled, true)
    }

    func testPCMBytesBecomeFloatSamples() throws {
        var data = Data()
        for sample: Int16 in [0, 16_384, -32_768, 32_767] {
            withUnsafeBytes(of: sample.littleEndian) { data.append(contentsOf: $0) }
        }
        let buffer = try XCTUnwrap(MentraPCM.buffer(from: data))
        XCTAssertEqual(buffer.format.sampleRate, 16_000)
        XCTAssertEqual(buffer.format.channelCount, 1)
        XCTAssertEqual(buffer.frameLength, 4)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: 4))
        XCTAssertEqual(samples[0], 0)
        XCTAssertEqual(samples[1], 0.5)
        XCTAssertEqual(samples[2], -1)
        XCTAssertEqual(samples[3], 32_767 / 32_768, accuracy: 1e-6)
        XCTAssertNil(MentraPCM.buffer(from: Data([1])))
    }

    // MARK: Speaker and audio pairing

    func testMissingAudioPairingShowsTheOneStep() throws {
        let (glasses, _) = try make(paired: false)
        XCTAssertFalse(glasses.needsAudioPairing)
        try glasses.start()
        XCTAssertTrue(glasses.needsAudioPairing)
        XCTAssertTrue(MentraAudioPairing.instruction.contains("Settings › Bluetooth"))
        glasses.stop()
        XCTAssertFalse(glasses.needsAudioPairing)
    }

    func testPairedGlassesNeedNoStep() throws {
        let (glasses, _) = try make(paired: true)
        try glasses.start()
        XCTAssertFalse(glasses.needsAudioPairing)
    }

    func testAudioPairingReadsTheBluetoothRoute() {
        XCTAssertFalse(MentraAudioPairing.isPaired(outputs: [.builtInSpeaker], inputs: [.builtInMic]))
        XCTAssertTrue(MentraAudioPairing.isPaired(outputs: [.bluetoothA2DP], inputs: [.builtInMic]))
        XCTAssertTrue(MentraAudioPairing.isPaired(outputs: [.builtInReceiver], inputs: [.builtInMic, .bluetoothHFP]))
        XCTAssertTrue(MentraAudioPairing.isPaired(outputs: [.bluetoothLE], inputs: []))
    }

    // MARK: Fixtures

    /// Yields until `condition` holds; fails after 5 s instead of hanging the run.
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("condition never held")
                throw CancellationError()
            }
            await Task.yield()
        }
    }

    /// utterance.wav as the glasses send it: 16-bit little-endian PCM in 100 ms chunks.
    private static func fixturePCMChunks() throws -> [Data] {
        let bundle = Bundle(for: MentraLiveGlassesTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: "utterance", withExtension: "wav"))
        let buffer = try SimulatedGlasses.readPCM(url)
        XCTAssertEqual(buffer.format.sampleRate, 16_000)
        let samples = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
        var chunks: [Data] = []
        var chunk = Data()
        for sample in samples {
            let value = Int16(max(-1, min(1, sample)) * 32_767)
            withUnsafeBytes(of: value.littleEndian) { chunk.append(contentsOf: $0) }
            if chunk.count == 3_200 { chunks.append(chunk); chunk = Data() }
        }
        if !chunk.isEmpty { chunks.append(chunk) }
        return chunks
    }
}

// MARK: - Fakes

/// Stands in for Mentra's SDK: connects at once (or when told), answers each
/// photo request with the fixture photo, and records what it was asked.
@MainActor
private final class FakeMentraTransport: MentraTransport {
    struct PhotoRequest: Equatable {
        let requestId: String
        let size: MentraPhotoSize
        let waitForCamera: Bool
    }

    var onConnection: ((MentraConnection) -> Void)?
    var onMicPcm: ((Data) -> Void)?
    var isAudioPaired = true
    var autoConnect = true
    /// Photos wait for `release(_:)` instead of arriving at once.
    var holdPhotos = false
    /// Answer with this request id instead of the one asked (a stale photo).
    var answerWithRequestId: String?

    private(set) var photoRequests: [PhotoRequest] = []
    private(set) var answered: [String] = []
    private(set) var micEnabled: Bool?
    private(set) var disconnects = 0
    private let jpeg: Data
    private var held: [String: CheckedContinuation<Void, Never>] = [:]
    private var released: Set<String> = []

    init(jpeg: Data) { self.jpeg = jpeg }

    /// A 64x48 stand-in for the low-size preview photo.
    static let previewJPEG: Data = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48), format: format)
            .jpegData(withCompressionQuality: 0.5) { ctx in
                UIColor.gray.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
            }
    }()

    func connect() throws {
        onConnection?(.connecting)
        if autoConnect { onConnection?(.connected) }
    }

    func disconnect() {
        disconnects += 1
        onConnection?(.disconnected)
    }

    func takePhoto(requestId: String, size: MentraPhotoSize, waitForCamera: Bool) async throws -> MentraPhoto {
        photoRequests.append(PhotoRequest(requestId: requestId, size: size, waitForCamera: waitForCamera))
        if holdPhotos, !released.contains(requestId) {
            await withCheckedContinuation { held[requestId] = $0 }
        }
        answered.append(requestId)
        return MentraPhoto(requestId: answerWithRequestId ?? requestId, jpeg: size == .low ? Self.previewJPEG : jpeg)
    }

    func release(_ requestId: String) {
        released.insert(requestId)
        held.removeValue(forKey: requestId)?.resume()
    }

    func setMic(enabled: Bool) { micEnabled = enabled }
}

/// Stands in for Apple Speech: one final result when the audio ends.
private final class CountingRecognizer: SpeechRecognizer, @unchecked Sendable {
    let finalText: String
    init(finalText: String) { self.finalText = finalText }

    func start(onResult: @escaping @Sendable (RecognizedSpeech) -> Void,
               onError: @escaping @Sendable () -> Void) -> SpeechRecognition? {
        Recognition(finalText: finalText, onResult: onResult)
    }

    private final class Recognition: SpeechRecognition, @unchecked Sendable {
        let finalText: String
        let onResult: @Sendable (RecognizedSpeech) -> Void
        private var ended = false

        init(finalText: String, onResult: @escaping @Sendable (RecognizedSpeech) -> Void) {
            self.finalText = finalText
            self.onResult = onResult
        }

        func append(_ buffer: AVAudioPCMBuffer) {}

        func endAudio() {
            guard !ended else { return }
            ended = true
            onResult(RecognizedSpeech(text: finalText, spans: [SpeechSpan(start: 0.1, duration: 0.9)], isFinal: true))
        }

        func cancel() { ended = true }
    }
}
