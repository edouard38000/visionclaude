import AVFoundation
import Combine
import UIKit
import XCTest

// What the tests of a whole session (SessionViewModel) need: a session on a
// phone that has no real mic, camera, speaker or network.

/// A session that isn't connected, and the phone's mic it listens with.
@MainActor
func makeSession() -> (session: SessionViewModel, mic: FakeMic) {
    let mic = FakeMic()
    let speechToText = SpeechToText(recognizer: FakeRecognizer(finalText: ""), audioRouteMic: mic)
    let session = SessionViewModel(config: ClaudeConfig(), ownerVoice: OwnerVoiceConfig(),
                                   glasses: [FakePhoneGlasses()],
                                   speechManager: SpeechManager(speechToText: speechToText))
    return (session, mic)
}

/// The same with the channel up, as after Connect.
@MainActor
func makeConnectedSession() async -> (session: SessionViewModel, mic: FakeMic) {
    let (session, mic) = makeSession()
    session.bridge.isConnected = true
    await waitUntil("the session is connected") { session.isConnected }
    return (session, mic)
}

/// Waits until `condition` holds: published values and callbacks reach the
/// session through the main run loop, a moment later.
@MainActor
func waitUntil(_ what: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
               _ condition: () -> Bool) async {
    let end = Date().addingTimeInterval(timeout)
    while !condition(), Date() < end { try? await Task.sleep(nanoseconds: 10_000_000) }
    XCTAssertTrue(condition(), "never happened: \(what)", file: file, line: line)
}

// MARK: - Fakes

/// The phone's mic, without one. Like the real one (EngineMic) it is on from
/// `start` to `turnOff`, and a pause only stops its sound from being heard.
@MainActor
final class FakeMic: AudioRouteMic {
    private(set) var isOn = false
    private var onBuffer: ((AVAudioPCMBuffer) -> Void)?

    func start(_ onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
        isOn = true
        self.onBuffer = onBuffer
    }

    func pause() { onBuffer = nil }

    func turnOff() {
        isOn = false
        onBuffer = nil
    }

    /// `seconds` of sound reach the mic.
    func hear(seconds: Double) {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let frames = AVAudioFrameCount(seconds * format.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        onBuffer?(buffer)
    }
}

/// The phone as the active glasses: its mic is the iOS audio route, and its
/// camera never has a picture.
@MainActor
final class FakePhoneGlasses: Glasses {
    let id = "phone"
    let displayName = "Phone"
    let icon = "iphone"
    let channelSource = "iphone"
    let capabilities = GlassesCapabilities(
        camera: .liveVideo, mic: .iosAudioRoute, speaker: .iosAudioRoute,
        maxPhotoSize: CGSize(width: 1920, height: 1080), isWearable: false
    )
    @Published private(set) var status: GlassesStatus = .disconnected
    var statusPublisher: AnyPublisher<GlassesStatus, Never> { $status.eraseToAnyPublisher() }

    func start() throws { status = .connected }
    func stop() { status = .disconnected }

    func look() async throws -> UIImage { throw GlassesError.noFrame }
    let preview = GlassesPreview.images
    let latestPreviewImage: UIImage? = nil
    var previewImagePublisher: AnyPublisher<UIImage?, Never> { Just(nil).eraseToAnyPublisher() }
}

// MARK: - Stand-ins

// The session names these app types, whose own files need packages the test
// bundle doesn't have (FluidAudio, MLX, AudioStreaming, the glasses' SDKs), the
// network or the phone's audio session. Here they do nothing, under the same names.

@MainActor
final class PhoneBrainService: ObservableObject {
    @Published var isReady = false

    static func currentAppleModelState() -> AppleModelState { .deviceNotEligible }
    func refresh() async {}
    func answer(question: String, modeName: String, modeContext: String, jpeg: Data?) async throws -> String { "" }
    func resetConversation() {}
}

actor OwnerVoiceEmbedder {
    static let shared = OwnerVoiceEmbedder()

    func warmUp() async {}
    func embed(_ audio: UtteranceAudio) async throws -> [Float]? { nil }
    func enroll(_ audio: UtteranceAudio) async throws -> [Float]? { [1, 0, 0] }
}

enum VoiceprintStore {
    static func load() -> Voiceprint? { nil }
    static func save(_ voiceprint: Voiceprint) throws {}
}

@MainActor
final class StreamedVoicePlayer: VoiceStream {
    static let shared = StreamedVoicePlayer()

    func start(url: URL, headers: [String: String],
               events: @escaping @MainActor (VoiceStreamEvent) -> Void) throws {}
    func stop() {}
}

@MainActor
enum GlassesRegistry {
    static func makeAll() -> [any Glasses] { [FakePhoneGlasses()] }
}

enum GlassesChoice {
    static func load() -> (active: String?, lastWearable: String?) { (nil, nil) }
    static func save(active: String, lastWearable: String?) {}
}

final class InternetMonitor: Sendable {
    static let shared = InternetMonitor()
    let isOnline = true
}

final class AudioSessionManager {
    static let shared = AudioSessionManager()
    /// iOS says no to the voice session, as it does during a phone call.
    var refusal: Error?

    func configureForVoiceChat() throws {
        if let refusal { throw refusal }
    }
    func activateForPlayback() throws {}
    func startKeepAlive() {}
    func stopKeepAlive() {}
}

extension Notification.Name {
    static let audioInterruptionBegan = Notification.Name("audioInterruptionBegan")
    static let audioInterruptionEnded = Notification.Name("audioInterruptionEnded")
}
