import AVFoundation
import UIKit
import XCTest

/// The Glasses contract suite run against the Halo adapter, with the
/// Bluetooth transport replaced by a fake Halo (ticket #19). What still
/// needs the real glasses is the manual checklist in the PR.
@MainActor
final class HaloGlassesContractTests: XCTestCase {
    private var bundle: Bundle { Bundle(for: HaloGlassesContractTests.self) }

    private func fixturePCM() throws -> (samples: Int, pcm: Data) {
        let url = try XCTUnwrap(bundle.url(forResource: "utterance", withExtension: "wav"))
        let buffer = try SimulatedGlasses.readPCM(url)
        XCTAssertEqual(buffer.format.sampleRate, 16_000)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        return (samples.count, HaloPCM.pcm16LE(from: samples))
    }

    private func halo(_ fake: FakeHaloTransport) -> HaloGlasses {
        HaloGlasses(transport: fake, realTime: false, replyTimeout: 2)
    }

    private func connected() async throws -> (HaloGlasses, FakeHaloTransport) {
        let fake = FakeHaloTransport()
        fake.photo = try HaloProtocolTests.photoJPEG()
        fake.micPCM = try fixturePCM().pcm
        let glasses = halo(fake)
        try glasses.start()
        try await waitFor { glasses.status.isConnected }
        return (glasses, fake)
    }

    private func waitFor(_ condition: () -> Bool, timeout: TimeInterval = 3) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < end else { return XCTFail("timed out") }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: State

    func testStartUploadsTheLuaAppAndConnects() async throws {
        let (glasses, fake) = try await connected()
        XCTAssertEqual(fake.luaWrites.first, HaloControl.interrupt, "stops whatever runs on Halo first")
        XCTAssertEqual(fake.statements.last, HaloLuaApp.runStatement)
        XCTAssertTrue(fake.statements.allSatisfy { $0.utf8.count <= fake.maxLength })
        glasses.stop()
        XCTAssertEqual(glasses.status, .disconnected)
        XCTAssertTrue(fake.disconnected)
    }

    func testDeclaresPhotoPerLookPCMMicAndOwnSpeaker() {
        let caps = halo(FakeHaloTransport()).capabilities
        XCTAssertEqual(caps.camera, .photoPerLook)
        XCTAssertEqual(caps.mic, .pcmStream)
        XCTAssertEqual(caps.speaker, .device)
        XCTAssertEqual(caps.maxPhotoSize, CGSize(width: 640, height: 480))
        XCTAssertTrue(caps.isWearable)
    }

    func testNoHaloFoundIsAnError() async throws {
        let fake = FakeHaloTransport()
        fake.connectError = HaloLinkError.notFound
        let glasses = halo(fake)
        try glasses.start()
        try await waitFor { if case .error = glasses.status { return true } else { return false } }
        XCTAssertEqual(glasses.status, .error(HaloLinkError.notFound.localizedDescription))
    }

    func testAHaloThatNeverAnswersTimesOut() async throws {
        let fake = FakeHaloTransport()
        fake.silent = true
        let glasses = HaloGlasses(transport: fake, realTime: false, replyTimeout: 0.2)
        try glasses.start()
        try await waitFor { if case .error = glasses.status { return true } else { return false } }
        XCTAssertTrue(fake.disconnected)
    }

    // MARK: Camera

    func testLookReturnsAFrameThroughFramePrep() async throws {
        let (glasses, fake) = try await connected()

        let frame = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)

        let image = try XCTUnwrap(UIImage(data: frame.jpeg))
        XCTAssertEqual(image.size.width * image.scale, 512)
        XCTAssertEqual(image.size.height * image.scale, 384)
        XCTAssertEqual(frame.source, glasses.channelSource)
        XCTAssertEqual(fake.commands, [HaloCommand.capture(quality: 3).packet])
        XCTAssertNotNil(glasses.latestPreviewImage)
    }

    func testEachLookTakesAFreshPhoto() async throws {
        let (glasses, fake) = try await connected()
        _ = try await glasses.look()
        _ = try await glasses.look()
        XCTAssertEqual(fake.commands.count, 2)
    }

    func testLookWhileDisconnectedThrows() async throws {
        let glasses = halo(FakeHaloTransport())
        do {
            _ = try await glasses.look()
            XCTFail("Look should fail before the glasses connect")
        } catch {
            XCTAssertEqual(error as? GlassesError, .notConnected)
        }
    }

    func testAMalformedPhotoFailsTheLookWithoutACrash() async throws {
        let (glasses, fake) = try await connected()
        fake.photoPackets = [Data([0x01, 0x07, 0x00, 0x01]), Data([0x01, 0x08])]
        do {
            _ = try await glasses.look()
            XCTFail("a broken photo should fail the Look")
        } catch {
            XCTAssertEqual(error as? HaloProtocolError, .notAJPEG)
        }
        fake.photoPackets = [Data([0x01, 0x07])]
        do {
            _ = try await glasses.look()
            XCTFail("a truncated packet should fail the Look")
        } catch {
            XCTAssertEqual(error as? HaloProtocolError, .truncated)
        }
        fake.photoPackets = nil
        _ = try await glasses.look()  // and the next Look works
    }

    // MARK: Mic

    func testHaloMicAudioBecomesAnUtterance() async throws {
        let (glasses, fake) = try await connected()
        let recognizer = FakeRecognizer(finalText: "What am I looking at?")
        let speechToText = SpeechToText(recognizer: recognizer)
        speechToText.collectsUtteranceAudio = true

        let heard = expectation(description: "Utterance")
        var utterance: (text: String, audio: UtteranceAudio?)?
        speechToText.onUtterance = { text, audio in
            utterance = (text, audio)
            heard.fulfill()
        }
        try speechToText.startListening(from: .pcm(try XCTUnwrap(glasses.micBuffers())))
        await fulfillment(of: [heard], timeout: 10)

        let frames = try fixturePCM().samples
        XCTAssertEqual(utterance?.text, "What am I looking at?")
        XCTAssertEqual(recognizer.framesHeard, frames)
        let audio = try XCTUnwrap(utterance?.audio)
        XCTAssertEqual(audio.sampleRate, 16_000)
        XCTAssertEqual(audio.samples.count, frames)
        XCTAssertEqual(fake.commands.first, HaloCommand.micStart(sampleRateKHz: 16).packet)
        try await waitFor { fake.commands.contains(HaloCommand.micStop.packet) }
    }

    func testNoHaloMicWhileDisconnected() {
        XCTAssertNil(halo(FakeHaloTransport()).micBuffers(), "the app falls back to the iPhone mic")
    }

    func testDisconnectMidSessionEndsTheMicAndTheLook() async throws {
        let (glasses, fake) = try await connected()
        fake.micPCM = nil  // the mic streams forever, as on the glasses
        let stream = try XCTUnwrap(glasses.micBuffers())
        let reader = Task { () -> Int in
            var count = 0
            for await _ in stream { count += 1 }
            return count
        }
        try await waitFor { !fake.commands.isEmpty }

        fake.dropLink()

        _ = await reader.value  // the stream ended
        XCTAssertEqual(glasses.status, .disconnected)
        XCTAssertNil(glasses.micBuffers(), "the app falls back to the iPhone mic")
        do {
            _ = try await glasses.look()
            XCTFail("no Look after the link drops")
        } catch {
            XCTAssertEqual(error as? GlassesError, .notConnected)
        }
        // And it reconnects on the next start.
        try glasses.start()
        try await waitFor { glasses.status.isConnected }
    }

    // MARK: Speaker

    func testReplyVoiceReachesTheHaloSpeaker() async throws {
        let (glasses, fake) = try await connected()
        let wav = try Data(contentsOf: try XCTUnwrap(bundle.url(forResource: "utterance", withExtension: "wav")))
        let phone = FakePhone()
        let voice = ReplyVoice(phone: phone) { _ in wav }

        voice.play(text: "A red mug", audioURL: URL(string: "http://mac.local:8790/voice/r1")!,
                   headers: [:], on: glasses)
        await phone.glassesPlayback?.value

        XCTAssertFalse(phone.glassesPlaybackFailed)
        XCTAssertNil(phone.streamedURL, "nothing played on the phone")
        XCTAssertEqual(fake.commands.first, HaloCommand.speakerStart(sampleRateKHz: 16, volume: 80).packet)
        XCTAssertEqual(fake.commands.last, HaloCommand.speakerStop.packet)
        XCTAssertEqual(fake.audioWrites.reduce(Data(), +), try HaloPCM.speakerPCM(from: wav))
        XCTAssertTrue(fake.audioWrites.allSatisfy { $0.count <= 240 && $0.count % 2 == 0 })
    }

    func testReplyVoiceRoutesToTheHaloSpeaker() {
        XCTAssertEqual(ReplyVoice.route(for: halo(FakeHaloTransport()).capabilities.speaker), .glassesSpeaker)
    }
}

// MARK: - Fake Halo

/// Stands in for the Bluetooth link and the Lua app on Halo: answers each
/// upload statement, sends a photo for a capture and the fixture recording
/// for a mic start, and records the speaker audio.
@MainActor
final class FakeHaloTransport: HaloTransport {
    var onPacket: ((Data) -> Void)?
    var onDisconnect: (() -> Void)?

    var maxLength = 182
    var connectError: Error?
    /// Answers nothing (a Halo that doesn't run our Lua).
    var silent = false
    var photo = Data()
    /// Overrides the packets sent for a capture.
    var photoPackets: [Data]?
    /// What the mic says, then the end of the stream. Nil: it never ends.
    var micPCM: Data?

    private(set) var luaWrites: [Data] = []
    private(set) var audioWrites: [Data] = []
    private(set) var disconnected = false
    private var linked = false

    var statements: [String] {
        luaWrites.filter { $0.first != 0x01 && $0.count > 1 }.map { String(decoding: $0, as: UTF8.self) }
    }

    /// Data commands, in order.
    var commands: [Data] { luaWrites.filter { $0.first == 0x01 } }

    func connect() async throws -> Int {
        if let connectError { throw connectError }
        linked = true
        disconnected = false
        return maxLength
    }

    func disconnect() {
        linked = false
        disconnected = true
    }

    func dropLink() {
        linked = false
        onDisconnect?()
    }

    func writeLua(_ data: Data) async throws {
        guard linked else { throw HaloLinkError.disconnected }
        luaWrites.append(data)
        guard !silent else { return }
        guard data.first == 0x01 else {
            if data.count > 1 {
                let statement = String(decoding: data, as: UTF8.self)
                send(Data((statement == HaloLuaApp.runStatement ? HaloLuaApp.readyLine : "1").utf8))
            }
            return
        }
        switch data.dropFirst().first {
        case HaloMessageCode.capture:
            (photoPackets ?? HaloProtocolTests.photoPackets(photo)).forEach(send)
        case HaloMessageCode.micStart:
            guard let micPCM else { return }
            HaloPCM.speakerPackets(micPCM, maxLength: 240).forEach { send(Data([0x01, 0x05]) + $0) }
            send(Data([0x01, 0x06]))
        default:
            break
        }
    }

    func writeAudio(_ data: Data) async throws {
        guard linked else { throw HaloLinkError.disconnected }
        audioWrites.append(data)
    }

    private func send(_ packet: Data) {
        onPacket?(packet)
    }
}
