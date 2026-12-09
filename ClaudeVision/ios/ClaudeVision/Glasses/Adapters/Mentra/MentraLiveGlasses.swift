import AVFoundation
import Combine
import SwiftUI
import UIKit

/// Mentra Live on Mentra's Bluetooth SDK (ticket #18): a fresh 1280x960 photo
/// for each Look, a slow low-size photo for the preview, the glasses' PCM mic
/// over BLE, and the iOS Bluetooth route for the Reply voice.
@MainActor
final class MentraLiveGlasses: ObservableObject, Glasses {
    let id = "mentra-live"
    let displayName = "Mentra Live"
    let icon = "eyeglasses"
    /// The channel server treats `rayban` as "glasses".
    let channelSource = "rayban"
    let capabilities = GlassesCapabilities(
        camera: .photoPerLook, mic: .pcmStream, speaker: .iosAudioRoute,
        maxPhotoSize: CGSize(width: 1280, height: 960), isWearable: true
    )

    @Published private(set) var connectionStatus: GlassesStatus = .disconnected
    @Published private(set) var latestImage: UIImage?
    /// Connected, but iOS has no Bluetooth audio route to the glasses: the
    /// Reply voice would play on the phone. Settings shows `MentraAudioPairing.instruction`.
    @Published private(set) var needsAudioPairing = false

    private let transport: MentraTransport
    /// Seconds between preview photos; nil: no preview photos.
    private let previewInterval: TimeInterval?
    private var previewTask: Task<Void, Never>?
    private var looksInFlight = 0
    private var mic: AsyncStream<AVAudioPCMBuffer>.Continuation?
    /// Counts mic streams, so an old stream's end doesn't turn off a newer one.
    private var micGeneration = 0
    private var routeObserver: NSObjectProtocol?

    /// `transport`: `MentraSDKTransport` in the app, a fake in tests.
    init(transport: MentraTransport, previewInterval: TimeInterval? = 10) {
        self.transport = transport
        self.previewInterval = previewInterval
        transport.onConnection = { [weak self] in self?.handle($0) }
        transport.onMicPcm = { [weak self] in self?.handleMic($0) }
    }

    // MARK: State

    var status: GlassesStatus { connectionStatus }
    var statusPublisher: AnyPublisher<GlassesStatus, Never> { $connectionStatus.eraseToAnyPublisher() }

    func start() throws {
        if connectionStatus.isConnected { return }
        connectionStatus = .connecting
        do {
            try transport.connect()
        } catch {
            connectionStatus = .error(error.localizedDescription)
            throw error
        }
    }

    func stop() {
        transport.disconnect()
        handle(.disconnected)
    }

    private func handle(_ connection: MentraConnection) {
        switch connection {
        case .connected:
            connectionStatus = .connected
            refreshAudioPairing()
            watchAudioRoute()
            startPreview()
            if mic != nil { transport.setMic(enabled: true) }
        case .connecting:
            connectionStatus = .connecting
        case .disconnected, .failed:
            connectionStatus = {
                if case .failed(let message) = connection { return .error(message) }
                return .disconnected
            }()
            previewTask?.cancel()
            previewTask = nil
            latestImage = nil
            needsAudioPairing = false
            // Ends the mic stream, so the app falls back to the iPhone mic.
            endMic()
        }
    }

    // MARK: Camera

    var preview: GlassesPreview { .images }
    var latestPreviewImage: UIImage? { latestImage }
    var previewImagePublisher: AnyPublisher<UIImage?, Never> { $latestImage.eraseToAnyPublisher() }

    /// A new photo, asked for now: never the preview's photo nor one taken before this Look.
    func look() async throws -> UIImage {
        guard connectionStatus.isConnected else { throw GlassesError.notConnected }
        let requestId = "look-\(UUID().uuidString)"
        looksInFlight += 1
        defer { looksInFlight -= 1 }
        let photo = try await transport.takePhoto(requestId: requestId, size: .medium, waitForCamera: true)
        guard photo.requestId == requestId, let image = UIImage(data: photo.jpeg) else {
            throw GlassesError.noFrame
        }
        latestImage = image
        return image
    }

    private func startPreview() {
        guard let interval = previewInterval, previewTask == nil else { return }
        previewTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.takePreviewPhoto()
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    /// One low-size photo for the screen; skipped while a Look is taking its own.
    private func takePreviewPhoto() async {
        guard connectionStatus.isConnected, looksInFlight == 0 else { return }
        let requestId = "preview-\(UUID().uuidString)"
        guard let photo = try? await transport.takePhoto(requestId: requestId, size: .low, waitForCamera: false),
              photo.requestId == requestId,
              connectionStatus.isConnected, looksInFlight == 0,
              let image = UIImage(data: photo.jpeg)
        else { return }
        latestImage = image
    }

    // MARK: Mic

    /// The glasses' mic until they stop or disconnect. A new stream ends the previous one.
    func micBuffers() -> AsyncStream<AVAudioPCMBuffer>? {
        endMic()
        let (stream, continuation) = AsyncStream<AVAudioPCMBuffer>.makeStream()
        micGeneration += 1
        let generation = micGeneration
        mic = continuation
        // The reader stopped, or the glasses went away: turn the mic off,
        // unless a newer stream has taken over.
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.micGeneration == generation else { return }
                self.mic = nil
                self.transport.setMic(enabled: false)
            }
        }
        if connectionStatus.isConnected {
            transport.setMic(enabled: true)
        } else {
            endMic()
        }
        return stream
    }

    private func handleMic(_ pcm: Data) {
        guard let mic, let buffer = MentraPCM.buffer(from: pcm) else { return }
        mic.yield(buffer)
    }

    private func endMic() {
        guard let mic else { return }
        self.mic = nil
        mic.finish()
    }

    // MARK: Speaker (the iOS Bluetooth route; the app's audio session reaches it)

    private func refreshAudioPairing() {
        needsAudioPairing = connectionStatus.isConnected && !transport.isAudioPaired
    }

    private func watchAudioRoute() {
        guard routeObserver == nil else { return }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshAudioPairing() }
        }
    }

    // MARK: Settings

    func settingsSection(accent: Color) -> AnyView? {
        AnyView(MentraLiveSettingsSection(glasses: self))
    }
}

/// Mentra Live rows in Settings: the link, and the one step to pair audio when it is missing.
struct MentraLiveSettingsSection: View {
    @ObservedObject var glasses: MentraLiveGlasses

    var body: some View {
        Section("Mentra Live") {
            LabeledContent("Glasses", value: glasses.connectionStatus.label)
            if glasses.needsAudioPairing {
                Label(MentraAudioPairing.instruction, systemImage: "speaker.wave.2.bubble")
                    .font(.footnote)
            }
        }
    }
}
