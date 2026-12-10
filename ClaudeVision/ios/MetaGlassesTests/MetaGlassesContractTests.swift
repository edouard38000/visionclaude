import Combine
import MWDATCamera
import MWDATCore
import MWDATMockDevice
import UIKit
import XCTest

/// The Glasses contract (ticket #16) run against the Meta adapter on Meta's
/// MockDeviceKit (ticket #17): a simulated Ray-Ban Meta whose camera plays
/// meta-feed.mp4 (H.265, the only format the mock camera plays). The checks
/// that need the real glasses are on the manual checklist in the PR.
///
/// The kit is enabled and the glasses paired once for the whole class:
/// disabling and re-enabling it between tests sometimes leaves the next test
/// with no device at all (seen on CI and locally).
@MainActor
final class MetaGlassesContractTests: XCTestCase {
    private var meta: MetaGlasses?

    private static var mockGlasses: (any MockGlasses)?
    private var mockGlasses: (any MockGlasses)? { Self.mockGlasses }

    /// Ray-Ban Meta, powered on, unfolded and worn, its camera playing the
    /// fixture video. `registered: false` hides the registration from the adapter.
    private func pairedGlasses(registered: Bool = true) async throws -> MetaGlasses {
        let glasses = try Self.sharedGlasses()
        let feed = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "meta-feed", withExtension: "mp4"))
        glasses.powerOn()
        glasses.unfold()
        glasses.don()
        glasses.services.camera.setCameraFeed(fileURL: feed)
        try await waitUntilWorn(glasses.deviceIdentifier)

        let meta = registered
            ? MetaGlasses(retryDelay: .milliseconds(100))
            : MetaGlasses(wearables: { NotRegisteredWearables(base: Wearables.shared) }, retryDelay: .milliseconds(100))
        self.meta = meta
        return meta
    }

    private static func sharedGlasses() throws -> any MockGlasses {
        if let mockGlasses { return mockGlasses }
        // Configure first: enabling MockDeviceKit reaches for Wearables.shared.
        do { try Wearables.configure() } catch WearablesError.alreadyConfigured {}
        let kit = MockDeviceKit.shared
        kit.enable(config: MockDeviceKitConfig(initiallyRegistered: true, initialPermissionsGranted: true))
        let glasses = try kit.pairGlasses(model: .rayBanMeta)
        mockGlasses = glasses
        return glasses
    }

    /// Waits for the simulated glasses to show up linked, open and worn. Skips
    /// when the mock never brings them up: that is the simulator, not the adapter.
    private func waitUntilWorn(_ id: DeviceIdentifier) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if let device = Wearables.shared.deviceForIdentifier(id),
               device.linkState == .connected, device.hingeState == .open, device.donState == .donned {
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw XCTSkip("MockDeviceKit did not bring up the simulated glasses within 15 s on this simulator, so there is nothing to test against. The real-glasses checklist covers this.")
    }

    override func tearDown() async throws {
        meta?.cleanup()
        meta = nil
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

    func testDeclaresLiveVideoAndTheIOSAudioRoute() async throws {
        let caps = try await pairedGlasses().capabilities
        XCTAssertEqual(caps.camera, .liveVideo)
        XCTAssertEqual(caps.mic, .iosAudioRoute)
        XCTAssertEqual(caps.speaker, .iosAudioRoute)
        XCTAssertTrue(caps.isWearable)
    }

    func testStartConnectsAndStopDisconnects() async throws {
        let glasses = try await pairedGlasses()
        XCTAssertEqual(glasses.status, .disconnected)
        try glasses.start()
        try await waitForStatus(glasses, "connected") { $0 == .connected }
        glasses.stop()
        XCTAssertEqual(glasses.status, .disconnected)
    }

    func testStartWhileNotRegisteredTellsTheWearerHowToConnect() async throws {
        let glasses = try await pairedGlasses(registered: false)
        try glasses.start()
        XCTAssertEqual(glasses.status, .error(MetaGlasses.notRegisteredMessage))
    }

    // MARK: Camera

    func testLookReturnsAFrameFromTheMockFeed() async throws {
        let glasses = try await pairedGlasses()
        try glasses.start()
        try await waitForStatus(glasses, "connected") { $0 == .connected }
        try await waitForFrame(glasses)

        let frame = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)

        let image = try XCTUnwrap(UIImage(data: frame.jpeg))
        XCTAssertEqual(max(image.size.width, image.size.height) * image.scale, 512)
        XCTAssertEqual(frame.source, glasses.channelSource)
    }

    func testLookWhileDisconnectedThrows() async throws {
        let glasses = try await pairedGlasses()
        do {
            _ = try await Look.frame(from: glasses, longEdge: 512, jpegQuality: 0.6)
            XCTFail("Look should fail before the glasses connect")
        } catch {
            XCTAssertEqual(error as? GlassesError, .notConnected)
        }
    }

    // MARK: Pause and resume

    func testFoldingTheGlassesPausesWithAWearerMessageAndWearingThemResumes() async throws {
        let glasses = try await pairedGlasses()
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

    func testMicAndSpeakerGoThroughTheIOSAudioRoute() async throws {
        let glasses = try await pairedGlasses()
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
        XCTAssertTrue(MetaGlasses.message(for: RegistrationError.unauthorized).contains("Developer Center"))
        let update = MetaGlasses.message(for: DeviceSessionError.datAppOnTheGlassesUpdateRequired)
        XCTAssertTrue(update.contains("glasses' own software"), "says the glasses need the update, not the app")
        XCTAssertTrue(update.contains("Devices → your glasses → Settings → software update"))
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
    func speakInOwnVoice(_ text: String) { spoken.append(text) }
    func playOnGlasses(fallbackText: String, _ play: @escaping @MainActor () async throws -> Void) {
        glassesPlayback = Task { @MainActor in try? await play() }
    }
}

/// Wearables.shared, but never registered: for the "not connected to Meta AI" path.
private struct NotRegisteredWearables: WearablesInterface {
    let base: any WearablesInterface

    var registrationState: RegistrationState { .available }
    func addRegistrationStateListener(_ listener: @escaping @Sendable (RegistrationState) -> Void) -> any AnyListenerToken {
        listener(.available)
        return base.addRegistrationStateListener { _ in }
    }
    func registrationStateStream() -> AsyncStream<RegistrationState> {
        AsyncStream { $0.yield(.available) }
    }
    func startRegistration() async throws(RegistrationError) {}
    func handleUrl(_ url: URL) async throws(WearablesHandleURLError) -> Bool { false }
    func handleUrl(_ url: URL, onRegistrationRequest callback: @escaping @Sendable (RegistrationRequest) -> Void) async throws(WearablesHandleURLError) -> Bool { false }
    func startUnregistration() async throws(UnregistrationError) {}
    func openFirmwareUpdate() async throws(NavigationError) {}
    func openDATGlassesAppUpdate() async throws(NavigationError) {}
    var devices: [DeviceIdentifier] { base.devices }
    func addDevicesListener(_ listener: @escaping @Sendable ([DeviceIdentifier]) -> Void) -> any AnyListenerToken {
        base.addDevicesListener(listener)
    }
    func devicesStream() -> AsyncStream<[DeviceIdentifier]> { base.devicesStream() }
    func deviceForIdentifier(_ identifier: DeviceIdentifier) -> Device? { base.deviceForIdentifier(identifier) }
    func checkPermissionStatus(_ permission: Permission) async throws(PermissionError) -> PermissionStatus {
        try await base.checkPermissionStatus(permission)
    }
    func requestPermission(_ permission: Permission) async throws(PermissionError) -> PermissionStatus {
        try await base.requestPermission(permission)
    }
    func createSession(deviceSelector: any DeviceSelector) throws(DeviceSessionError) -> DeviceSession {
        try base.createSession(deviceSelector: deviceSelector)
    }
}
