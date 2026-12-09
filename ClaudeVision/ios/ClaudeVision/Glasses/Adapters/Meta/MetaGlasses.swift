import Foundation
import AVFoundation
import Combine
import SwiftUI
import UIKit
import MWDATCore
import MWDATCamera

/// Meta glasses (Ray-Ban Meta, Oakley Meta, Meta Ray-Ban Display) on Meta's
/// Wearables Device Access Toolkit (DAT): live video from the glasses, mic
/// (HFP) and speaker through the iOS Bluetooth audio route.
@MainActor
final class MetaGlasses: NSObject, ObservableObject, Glasses {

    // MARK: - Glasses

    let id = "meta"
    let displayName = "Meta (Ray-Ban / Oakley)"
    let icon = "eyeglasses"
    /// The channel server's name for glasses Frames.
    let channelSource = "rayban"
    let capabilities = GlassesCapabilities(
        camera: .liveVideo, mic: .iosAudioRoute, speaker: .iosAudioRoute,
        maxPhotoSize: CGSize(width: 1280, height: 720), isWearable: true
    )

    @Published var latestImage: UIImage?
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var connectionStatus: GlassesStatus = .disconnected
    @Published var frameCount: Int = 0

    var status: GlassesStatus { connectionStatus }
    var statusPublisher: AnyPublisher<GlassesStatus, Never> { $connectionStatus.eraseToAnyPublisher() }
    var preview: GlassesPreview { .images }
    var latestPreviewImage: UIImage? { latestImage }
    var previewImagePublisher: AnyPublisher<UIImage?, Never> { $latestImage.eraseToAnyPublisher() }

    /// The newest stream frame, full size.
    func look() async throws -> UIImage {
        guard let latestImage else { throw GlassesError.noFrame }
        return latestImage
    }

    /// The mic is the glasses' HFP headset: route iOS input to it, and again
    /// after DAT has set up streaming, which may reset the audio route.
    func didBecomeActive(settings: GlassesSettings) {
        try? AudioSessionManager.shared.configureForVoiceChat()
        for delay in [0.5, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                AudioSessionManager.shared.routeToBluetoothMicIfAvailable()
            }
        }
    }

    func settingsSection(accent: Color) -> AnyView? {
        AnyView(MetaGlassesSettingsSection(meta: self, accentColor: accent))
    }

    // MARK: - SDK setup (called by the registry at launch)

    static func configureSDK() {
        do {
            try Wearables.configure()
            print("[App] DAT SDK configured")
        } catch {
            print("[App] DAT SDK configuration failed: \(error)")
        }
    }

    /// Handles the Meta AI app's callback after registration or a permission
    /// prompt. False when the URL isn't a DAT callback.
    static func handleOpenURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.queryItems?.contains(where: { $0.name == "metaWearablesAction" }) == true
        else { return false }
        print("[App] Received DAT SDK callback: \(url)")
        Task {
            do {
                _ = try await Wearables.shared.handleUrl(url)
                print("[App] DAT SDK URL handled successfully")
            } catch {
                print("[App] DAT SDK URL error: \(error)")
            }
        }
        return true
    }

    // MARK: - State

    @Published var glassesName: String = "Not Connected"
    @Published var hasActiveDevice: Bool = false
    @Published var registrationState: String = "unregistered"
    @Published var isRegistered: Bool = false

    // DAT SDK
    private var streamSession: StreamSession?
    private var deviceSelector: AutoDeviceSelector?
    private var stateToken: AnyListenerToken?
    private var frameToken: AnyListenerToken?
    private var errorToken: AnyListenerToken?
    private var deviceMonitorTask: Task<Void, Never>?
    private var registrationTask: Task<Void, Never>?

    override init() {
        super.init()
        startMonitoringRegistration()
    }

    // MARK: - Registration (MUST complete before streaming)

    func startMonitoringRegistration() {
        let wearables = Wearables.shared
        registrationTask = Task { @MainActor in
            for await state in wearables.registrationStateStream() {
                switch state {
                case .registered:
                    self.registrationState = "registered"
                    self.isRegistered = true
                    print("[Meta] Registration complete")
                case .registering:
                    self.registrationState = "registering"
                    print("[Meta] Registration in progress...")
                case .available, .unavailable:
                    self.registrationState = "unregistered"
                    self.isRegistered = false
                    print("[Meta] Not registered")
                @unknown default:
                    break
                }
            }
        }

        // Check current state
        let currentState = wearables.registrationState
        switch currentState {
        case .registered:
            isRegistered = true
            registrationState = "registered"
        case .registering:
            registrationState = "registering"
        case .available, .unavailable:
            registrationState = "unregistered"
        @unknown default:
            break
        }
    }

    func register() async {
        guard !isRegistered else {
            print("[Meta] Already registered")
            return
        }

        do {
            print("[Meta] Starting registration with Meta AI...")
            connectionStatus = .connecting
            try await Wearables.shared.startRegistration()
        } catch {
            print("[Meta] Registration error: \(error)")
            connectionStatus = .error("Registration failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Stream

    func start() throws {
        guard !isRunning else { return }

        // Re-check registration state directly from SDK
        let currentState = Wearables.shared.registrationState
        if currentState == .registered {
            isRegistered = true
            registrationState = "registered"
        }

        guard isRegistered else {
            print("[Meta] Not registered (state: \(currentState)) — starting registration first")
            connectionStatus = .error("Tap 'Connect Glasses' in Settings to register with Meta AI first")
            Task { await register() }
            return
        }

        connectionStatus = .connecting
        print("[Meta] Starting stream session...")

        let wearables = Wearables.shared
        let selector = AutoDeviceSelector(wearables: wearables)
        self.deviceSelector = selector

        // Stream at 30fps, high resolution (720x1280)
        let config = StreamSessionConfig(
            videoCodec: .raw,
            resolution: .high,
            frameRate: 30
        )
        let session = StreamSession(streamSessionConfig: config, deviceSelector: selector)
        self.streamSession = session

        // Monitor device availability
        deviceMonitorTask = Task { @MainActor in
            for await device in selector.activeDeviceStream() {
                self.hasActiveDevice = device != nil
                if device != nil {
                    self.glassesName = "Ray-Ban Meta"
                    print("[Meta] Device active")
                } else {
                    self.glassesName = "No Device"
                    print("[Meta] No active device")
                }
            }
        }

        // State changes
        stateToken = session.statePublisher.listen { [weak self] (state: StreamSessionState) in
            Task { @MainActor [weak self] in
                guard let self else { return }
                print("[Meta] State: \(state)")
                switch state {
                case .streaming:
                    self.isRunning = true
                    self.connectionStatus = .connected
                case .stopped:
                    self.isRunning = false
                    self.connectionStatus = .disconnected
                case .waitingForDevice:
                    self.connectionStatus = .connecting
                case .starting:
                    self.connectionStatus = .connecting
                case .stopping:
                    self.connectionStatus = .connecting
                case .paused:
                    self.connectionStatus = .connecting
                @unknown default:
                    break
                }
            }
        }

        // Video frames
        frameToken = session.videoFramePublisher.listen { [weak self] (videoFrame: VideoFrame) in
            Task { @MainActor [weak self] in
                guard let self else { return }

                guard let uiImage = videoFrame.makeUIImage() else { return }

                // Preview, and the newest frame for a Look (prepped then).
                self.latestImage = uiImage
                self.frameCount += 1
            }
        }

        // Errors
        errorToken = session.errorPublisher.listen { [weak self] (error: StreamSessionError) in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let msg = self.formatError(error)
                print("[Meta] Error: \(msg)")
                self.connectionStatus = .error(msg)
            }
        }

        // Request camera permission THEN start (matches VisionClaw pattern)
        Task {
            do {
                let wearables = Wearables.shared
                print("[Meta] Checking camera permission...")
                let status = try await wearables.checkPermissionStatus(.camera)
                print("[Meta] Camera permission status: \(status)")
                if status == .granted {
                    print("[Meta] Camera permission already granted — starting session")
                    await session.start()
                    print("[Meta] Session start() returned, state: \(session.state)")
                    return
                }

                print("[Meta] Requesting camera permission (will open Meta AI)...")
                let result = try await wearables.requestPermission(.camera)
                print("[Meta] Permission result: \(result)")
                if result == .granted {
                    print("[Meta] Camera permission granted — starting session")
                    await session.start()
                    print("[Meta] Session start() returned, state: \(session.state)")
                } else {
                    print("[Meta] Camera permission denied by user")
                    self.connectionStatus = .error("Camera permission denied. Grant in Meta AI app.")
                }
            } catch {
                print("[Meta] Permission error: \(error)")
                // Try starting anyway — Developer Mode may bypass permissions
                print("[Meta] Attempting session start despite permission error...")
                await session.start()
                print("[Meta] Fallback session start() returned, state: \(session.state)")
            }
        }
    }

    func stop() {
        Task { await streamSession?.stop() }
        stateToken = nil
        frameToken = nil
        errorToken = nil
        deviceMonitorTask?.cancel()
        deviceMonitorTask = nil
        streamSession = nil
        deviceSelector = nil
        isRunning = false
        connectionStatus = .disconnected
        latestImage = nil
        glassesName = "Not Connected"
        hasActiveDevice = false
    }

    func cleanup() {
        stop()
        registrationTask?.cancel()
        registrationTask = nil
    }

    // MARK: - Error Formatting

    private func formatError(_ error: StreamSessionError) -> String {
        switch error {
        case .deviceNotFound: return "Glasses not found. Power on and open hinges."
        case .deviceNotConnected: return "Glasses disconnected. Check Bluetooth."
        case .permissionDenied: return "Camera permission denied. Grant in Meta AI app Settings."
        case .hingesClosed: return "Open the glasses hinges to stream."
        case .thermalCritical: return "Glasses overheating. Streaming paused."
        case .timeout: return "Connection timed out. Try again."
        case .videoStreamingError: return "Video stream failed. Restart app."
        case .internalError: return "Internal SDK error. Restart app."
        @unknown default: return "Unknown glasses error."
        }
    }
}
