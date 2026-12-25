import AVFoundation
import Combine
import UIKit
import XCTest

// What the tests of a whole session (SessionViewModel) need: a session on a
// phone that has no real mic, camera, speaker or network.

/// A session that isn't connected, and the phone's mic it listens with.
@MainActor
func makeSession(config: ClaudeConfig = ClaudeConfig(),
                 recognizer: SpeechRecognizer = FakeRecognizer(finalText: ""),
                 glasses: [FakePhoneGlasses]? = nil) -> (session: SessionViewModel, mic: FakeMic) {
    let mic = FakeMic()
    let speechToText = SpeechToText(recognizer: recognizer, audioRouteMic: mic)
    let session = SessionViewModel(config: config, ownerVoice: OwnerVoiceConfig(),
                                   glasses: glasses ?? [FakePhoneGlasses()],
                                   speechManager: SilentVoice(speechToText: speechToText))
    return (session, mic)
}

/// The same with the channel up, as after Connect.
@MainActor
func makeConnectedSession(config: ClaudeConfig = ClaudeConfig(),
                          glasses: [FakePhoneGlasses]? = nil) async -> (session: SessionViewModel, mic: FakeMic) {
    let (session, mic) = makeSession(config: config, glasses: glasses)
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

/// Lets everything already on its way to the session through the main run loop
/// arrive first, for a test that checks that something does NOT happen.
@MainActor
func mainRunLoopTurn() async {
    await withCheckedContinuation { done in RunLoop.main.schedule { done.resume() } }
}

// MARK: - Fakes

/// The phone's mic, without one. Like the real one (EngineMic) it is on from
/// `start` to `turnOff`, and a pause only stops its sound from being heard.
@MainActor
final class FakeMic: AudioRouteMic {
    private(set) var isOn = false
    /// iOS refuses to record. The real mic is then set up already, but gives no sound.
    var refusal: Error?
    private var onBuffer: ((AVAudioPCMBuffer) -> Void)?

    func start(_ onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
        isOn = true
        if let refusal { throw refusal }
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

/// Stands in for Apple Speech: it understands what the test says.
final class ScriptedRecognizer: SpeechRecognizer, @unchecked Sendable {
    private var onResult: (@Sendable (RecognizedSpeech) -> Void)?

    func start(onResult: @escaping @Sendable (RecognizedSpeech) -> Void,
               onError: @escaping @Sendable () -> Void) -> SpeechRecognition? {
        self.onResult = onResult
        return Recognition()
    }

    /// One Utterance, spoken to its end. Not heard unless the app listens.
    func hear(_ utterance: String) {
        onResult?(RecognizedSpeech(text: utterance, spans: [], isFinal: true))
    }

    private final class Recognition: SpeechRecognition {
        func append(_ buffer: AVAudioPCMBuffer) {}
        func endAudio() {}
        func cancel() {}
    }
}

/// The voice that speaks replies on the phone, without a sound.
@MainActor
final class SilentVoice: SpeechManager {
    private(set) var said: [String] = []

    override func speak(_ text: String) {
        said.append(text)
        isSpeaking = true
    }

    /// The reply is spoken to its end.
    func finish() { isSpeaking = false }
}

/// The phone as the active glasses: its mic is the iOS audio route, and its
/// camera never has a picture, but it can see codes. With `isWearable`, glasses
/// that work as a Bluetooth headset.
@MainActor
final class FakePhoneGlasses: Glasses {
    let id: String
    let displayName = "Phone"
    let icon = "iphone"
    let channelSource = "iphone"
    let capabilities: GlassesCapabilities

    init(id: String = "phone", isWearable: Bool = false) {
        self.id = id
        capabilities = GlassesCapabilities(
            camera: .liveVideo, mic: .iosAudioRoute, speaker: .iosAudioRoute,
            maxPhotoSize: CGSize(width: 1920, height: 1080), isWearable: isWearable
        )
    }

    @Published private(set) var status: GlassesStatus = .disconnected
    var statusPublisher: AnyPublisher<GlassesStatus, Never> { $status.eraseToAnyPublisher() }

    func start() throws { status = .connected }
    func stop() { status = .disconnected }

    func look() async throws -> UIImage { throw GlassesError.noFrame }
    let preview = GlassesPreview.images
    let latestPreviewImage: UIImage? = nil
    var previewImagePublisher: AnyPublisher<UIImage?, Never> { Just(nil).eraseToAnyPublisher() }

    private let codes = PassthroughSubject<DetectedCode, Never>()
    var detectedCodes: AnyPublisher<DetectedCode, Never>? { codes.eraseToAnyPublisher() }

    /// The camera sees a QR code.
    func see(code value: String) { codes.send(DetectedCode(type: "QR", value: value, timestamp: Date())) }
}

/// The computer, for the app's http requests, inside the test process. Like the
/// real channel and the real gateway it answers /health to anyone, and the rest
/// only to a request that carries its secret (the channel token, or the gateway key).
final class FakeComputer: URLProtocol {
    enum Server { case channel, gateway }
    static var server = Server.channel
    static var secret = ""
    /// Switched off, or on another network.
    static var isGone = false

    static func start(_ server: Server, secret: String = "") {
        self.server = server
        self.secret = secret
        isGone = false
        URLProtocol.registerClass(self)
    }

    static func stop() { URLProtocol.unregisterClass(self) }

    private func answer() -> (status: Int, json: String) {
        let path = request.url?.path
        if path == "/health" {
            return (200, Self.server == .channel
                ? #"{"status":"ok","mode":"channel","clients":0,"tts":false,"auth":"required"}"#
                : #"{"status":"ok","uptime":12.5}"#)
        }
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.secret)" else {
            return (401, #"{"error":"Unauthorized"}"#)
        }
        switch path {
        case "/config" where request.httpMethod == "POST":
            return (200, #"{"updated":["brain"]}"#)
        case "/config":
            return (200, #"{"brain":"ollama","brains":[{"name":"ollama","vision":true,"tools":true,"local":true}]}"#)
        case "/chat":
            return (200, #"{"text":"A red mug.","tool_calls":[],"conversation_id":"c1","brain":"ollama"}"#)
        case "/onboarding/use":
            return (200, #"{"ok":true,"brain":"ollama","model":"gemma4:e4b"}"#)
        default:
            return (404, #"{"error":"Not found"}"#)
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.scheme == "http" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard !Self.isGone else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let (status, json) = answer()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Stand-ins

// The session names these app types, whose own files need packages the test
// bundle doesn't have (FluidAudio, MLX, AudioStreaming, the glasses' SDKs), the
// network or the phone's audio session. Here they do nothing, under the same names.

@MainActor
final class PhoneBrainService: ObservableObject {
    @Published var isReady = false
    private(set) var questions: [String] = []
    private var thinking: [CheckedContinuation<Void, Never>] = []

    static func currentAppleModelState() -> AppleModelState { .deviceNotEligible }
    func refresh() async {}
    func resetConversation() {}

    /// Thinks until `finishThinking`.
    func answer(question: String, modeName: String, modeContext: String, jpeg: Data?) async throws -> String {
        questions.append(question)
        await withCheckedContinuation { thinking.append($0) }
        return "An answer from the phone."
    }

    func finishThinking() {
        for question in thinking { question.resume() }
        thinking = []
    }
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

    func configureForVoiceChat() throws {}
    func activateForPlayback() throws {}
    func startKeepAlive() {}
    func stopKeepAlive() {}
}

extension Notification.Name {
    static let audioInterruptionBegan = Notification.Name("audioInterruptionBegan")
    static let audioInterruptionEnded = Notification.Name("audioInterruptionEnded")
}
