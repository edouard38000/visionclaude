import Combine
import MWDATCamera
import MWDATCore
import MWDATMockDevice
import UIKit
import XCTest

/// The Glasses contract (ticket #16) run against the Meta adapter on Meta's
/// MockDeviceKit (ticket #17): a simulated Ray-Ban Meta whose camera plays
/// Fixtures/meta-feed.mp4. Host-less, no glasses needed. The checks that need
/// the real glasses are on the manual checklist in the PR.
@MainActor
final class MetaGlassesContractTests: XCTestCase {
    private var mockGlasses: (any MockGlasses)?
    private var meta: MetaGlasses?

    private static var configured = false

    /// Pairs a powered-on, worn Ray-Ban Meta whose camera plays the fixture video.
    private func pairedGlasses(registered: Bool = true) throws -> MetaGlasses {
        // Configure first: enabling MockDeviceKit reaches for Wearables.shared.
        if !Self.configured {
            do { try Wearables.configure() } catch WearablesError.alreadyConfigured {}
            Self.configured = true
        }
        let kit = MockDeviceKit.shared
        kit.enable(config: MockDeviceKitConfig(initiallyRegistered: registered, initialPermissionsGranted: true))
        let glasses = try kit.pairGlasses(model: .rayBanMeta)
        let feed = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "meta-feed", withExtension: "mp4"))
        glasses.powerOn()
        glasses.unfold()
        glasses.don()
        glasses.services.camera.setCameraFeed(fileURL: feed)
        mockGlasses = glasses

        let meta = MetaGlasses(retryDelay: .milliseconds(100))
        self.meta = meta
        return meta
    }

    override func tearDown() async throws {
        meta?.cleanup()
        meta = nil
        if let mockGlasses { await MockDeviceKit.shared.unpairDevice(mockGlasses) }
        mockGlasses = nil
        await MockDeviceKit.shared.disable()
    }

    /// Waits until the glasses report a status matching `match`.
    @discardableResult
    private func waitForStatus(
        _ glasses: MetaGlasses, timeout: TimeInterval = 20,
        _ what: String, _ match: @escaping (GlassesStatus) -> Bool
    ) async throws -> GlassesStatus {
        let reached = expectation(description: what)
        var seen: GlassesStatus?
        let sub = glasses.statusPublisher.sink { status in
            if seen == nil, match(status) {
                seen = status
                reached.fulfill()
            }
        }
        await fulfillment(of: [reached], timeout: timeout)
        sub.cancel()
        return try XCTUnwrap(seen, "status never became \(what); last: \(glasses.status)")
    }

    /// Waits until the stream has delivered a frame after the first `after`.
    private func waitForFrame(_ glasses: MetaGlasses, after count: Int = 0) async throws {
        let framed = expectation(description: "a frame from the mock feed")
        framed.assertForOverFulfill = false
        let sub = glasses.$frameCount.sink { if $0 > count { framed.fulfill() } }
        await fulfillment(of: [framed], timeout: 20)
        sub.cancel()
    }

    // MARK: State

    func testDeclaresLiveVideoAndTheIOSAudioRoute() throws {
        let caps = try pairedGlasses().capabilities
        XCTAssertEqual(caps.camera, .liveVideo)
        XCTAssertEqual(caps.mic, .iosAudioRoute)
        XCTAssertEqual(caps.speaker, .iosAudioRoute)
        XCTAssertTrue(caps.isWearable)
    }

    func testStartConnectsAndStopDisconnects() async throws {
        let glasses = try pairedGlasses()
        XCTAssertEqual(glasses.status, .disconnected)
        try glasses.start()
        try await waitForStatus(glasses, "connected") { $0 == .connected }
        glasses.stop()
        XCTAssertEqual(glasses.status, .disconnected)
    }

    func testStartWhileNotRegisteredTellsTheWearerHowToConnect() async throws {
        let glasses = try pairedGlasses(registered: false)
        try glasses.start()
        XCTAssertEqual(glasses.status, .error(MetaGlasses.notRegisteredMessage))
    }

    // MARK: Camera

    func testLookReturnsAFrameFromTheMockFeed() async throws {
        let glasses = try pairedGlasses()
        try glasses.start()
        try await waitForStatus(glasses, "connected") { $0 == .connected }
        try await waitForFrame(glasses)

        let frame = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)

        let image = try XCTUnwrap(UIImage(data: frame.jpeg))
        XCTAssertEqual(max(image.size.width, image.size.height) * image.scale, 512)
        XCTAssertEqual(frame.source, glasses.channelSource)
    }

    func testLookWhileDisconnectedThrows() async throws {
        let glasses = try pairedGlasses()
        do {
            _ = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)
            XCTFail("Look should fail before the glasses connect")
        } catch {
            XCTAssertEqual(error as? GlassesError, .notConnected)
        }
    }

    // MARK: Pause and resume

    func testFoldingTheGlassesPausesWithAWearerMessageAndWearingThemResumes() async throws {
        let glasses = try pairedGlasses()
        try glasses.start()
        try await waitForStatus(glasses, "connected") { $0 == .connected }

        mockGlasses?.fold()
        let paused = try await waitForStatus(glasses, "paused") {
            if case .paused = $0 { return true } else { return false }
        }
        XCTAssertTrue(paused.label.hasPrefix("Paused: "), paused.label)
        do {
            _ = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)
            XCTFail("a paused stream has no current frame")
        } catch {
            XCTAssertEqual(error as? GlassesError, .notConnected)
        }

        // Unfolded, the mock glasses come back off the face; putting them on resumes.
        let framesBefore = glasses.frameCount
        mockGlasses?.unfold()
        mockGlasses?.don()
        try await waitForStatus(glasses, "connected again") { $0 == .connected }
        try await waitForFrame(glasses, after: framesBefore)
        _ = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)
    }

    // MARK: Mic and speaker

    func testMicAndSpeakerGoThroughTheIOSAudioRoute() throws {
        let glasses = try pairedGlasses()
        XCTAssertNil(glasses.micBuffers(), "HFP mic: iOS routes it, no PCM stream")

        let phone = FakePhone()
        let url = URL(string: "http://mac.local:8790/voice/m1")!
        ReplyVoice(phone: phone) { _ in
            XCTFail("nothing to fetch for the glasses")
            return Data()
        }.play(text: "A red mug", audioURL: url, headers: [:], on: glasses)

        XCTAssertEqual(phone.streamedURL, url, "the Reply voice plays through the iOS route")
        XCTAssertNil(phone.glassesPlayback)
    }

    // MARK: Wearer messages for DAT 1.1's new states

    func testNewDAT11ErrorsHaveWearerMessages() {
        XCTAssertEqual(MetaGlasses.message(for: DeviceSessionError.notRegistered), MetaGlasses.notRegisteredMessage)
        XCTAssertTrue(MetaGlasses.message(for: RegistrationError.unauthorized).contains("Developer Mode"))
        XCTAssertTrue(MetaGlasses.message(for: StreamError.thermalHot).contains("too hot"))
        XCTAssertTrue(MetaGlasses.message(for: StreamError.batteryLow).contains("battery"))
        XCTAssertTrue(MetaGlasses.message(for: StreamError.peakPowerLimit).contains("power limit"))
        XCTAssertEqual(GlassesStatus.paused("Put them on.").label, "Paused: Put them on.")
    }
}

// MARK: - Fakes

/// The phone's audio, as ReplyVoice sees it.
@MainActor
private final class FakePhone: PhoneVoice {
    var streamedURL: URL?
    var spoken: [String] = []
    var glassesPlayback: Task<Void, Never>?

    func playStreamedVoice(url: URL, headers: [String: String], fallbackText: String) { streamedURL = url }
    func speak(_ text: String) { spoken.append(text) }
    func playOnGlasses(fallbackText: String, _ play: @escaping @MainActor () async throws -> Void) {
        glassesPlayback = Task { @MainActor in try? await play() }
    }
}
