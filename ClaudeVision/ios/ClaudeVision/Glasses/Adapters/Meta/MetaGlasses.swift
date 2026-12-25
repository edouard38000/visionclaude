import Foundation
import Combine
import UIKit
import MWDATCore
import MWDATCamera

/// Meta glasses (Ray-Ban Meta, Oakley Meta, Meta Ray-Ban Display) on Meta's
/// Wearables Device Access Toolkit (DAT) 1.1: live video from the glasses
/// (DeviceSession -> Camera -> Stream), mic (HFP) and speaker through the iOS
/// Bluetooth audio route. App-only parts (SDK setup, audio route, Settings
/// rows) are in MetaGlasses+App.swift, so the tests can build this file alone
/// and run it on MockDeviceKit.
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
    /// When `latestImage` came.
    private var latestImageAt: ContinuousClock.Instant?
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var connectionStatus: GlassesStatus = .disconnected
    @Published var frameCount: Int = 0

    var status: GlassesStatus { connectionStatus }
    var statusPublisher: AnyPublisher<GlassesStatus, Never> { $connectionStatus.eraseToAnyPublisher() }
    var preview: GlassesPreview { .images }
    var latestPreviewImage: UIImage? { latestImage }
    var previewImagePublisher: AnyPublisher<UIImage?, Never> { $latestImage.eraseToAnyPublisher() }

    /// The newest stream frame, full size. A paused stream gives none, nor does
    /// one whose frames stopped coming or can't be decoded: its last frame is no
    /// longer what the wearer sees.
    func look() async throws -> UIImage {
        guard connectionStatus.isConnected else { throw GlassesError.notConnected }
        guard let latestImage, let latestImageAt, ContinuousClock.now - latestImageAt < .seconds(2) else {
            throw GlassesError.noFrame
        }
        return latestImage
    }

    /// A still photo from the glasses camera, taken while the stream runs
    /// (`Stream.capturePhoto`). It is a full-size still, so it stays
    /// sharp where a stream frame is compressed to fit the link: what Claude
    /// needs to read a screen or a label. Falls back to the newest stream
    /// frame when the photo fails or takes longer than `photoTimeout`.
    func lookSharp() async throws -> UIImage {
        guard connectionStatus.isConnected else { throw GlassesError.notConnected }
        guard isRunning, let stream = camera?.stream, pendingPhoto == nil else { return try await look() }
        let photo: UIImage? = await withCheckedContinuation { continuation in
            pendingPhoto = continuation
            guard stream.capturePhoto(format: .jpeg) else {
                finishPhoto(nil)
                return
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: self?.photoTimeout ?? .seconds(4))
                self?.finishPhoto(nil)
            }
        }
        if let photo { return photo }
        return try await look()
    }

    /// Settles the photo `lookSharp()` waits for (nil: use a stream frame).
    private func finishPhoto(_ image: UIImage?) {
        guard let pending = pendingPhoto else { return }
        pendingPhoto = nil
        pending.resume(returning: image)
    }

    // MARK: - State

    @Published var glassesName: String = "Not Connected"
    @Published var hasActiveDevice: Bool = false
    @Published var registrationState: String = "unregistered"
    @Published var isRegistered: Bool = false

    /// `Wearables.shared`, read when used: it is only valid once the SDK is configured.
    private let wearables: () -> any WearablesInterface
    private let streamConfiguration: StreamConfiguration
    /// How long `lookSharp()` waits for a still photo before using a stream frame.
    private let photoTimeout: Duration
    private var pendingPhoto: CheckedContinuation<UIImage?, Never>?
    /// Pause before retrying a session that stopped on its own.
    private let retryDelay: Duration

    private var deviceSession: DeviceSession?
    private var camera: Camera?
    private var deviceSelector: AutoDeviceSelector?
    private let sessionTokens = ListenerTokenBag()
    private let streamTokens = ListenerTokenBag()
    private let deviceTokens = ListenerTokenBag()
    /// The device whose fold and wear state is being watched.
    private var watchedDevice: DeviceIdentifier?
    private var deviceMonitorTask: Task<Void, Never>?
    private var registrationTask: Task<Void, Never>?
    /// start() came before registration finished: start once registered.
    private var startAfterRegistration = false
    private var sessionAttempts = 0
    /// Why the stream paused, when the glasses said (hinges closed, taken off).
    private var pauseReason: String?

    init(
        wearables: @escaping () -> any WearablesInterface = { Wearables.shared },
        streamConfiguration: StreamConfiguration = StreamConfiguration(videoCodec: .hvc1, resolution: .high, frameRate: 15),
        retryDelay: Duration = .seconds(3),
        photoTimeout: Duration = .seconds(4)
    ) {
        self.photoTimeout = photoTimeout
        self.wearables = wearables
        self.streamConfiguration = streamConfiguration
        self.retryDelay = retryDelay
        super.init()
        startMonitoringRegistration()
    }

    // MARK: - Registration (must complete before streaming)

    func startMonitoringRegistration() {
        let wearables = wearables()
        registrationTask = Task { @MainActor [weak self] in
            for await state in wearables.registrationStateStream() {
                guard let self else { return }
                self.apply(registration: state)
                if state == .registered, self.startAfterRegistration {
                    self.startAfterRegistration = false
                    try? self.start()
                }
            }
        }
        apply(registration: wearables.registrationState)
    }

    private func apply(registration state: RegistrationState) {
        switch state {
        case .registered:
            registrationState = "registered"
            isRegistered = true
        case .registering:
            registrationState = "registering"
        case .available, .unavailable:
            registrationState = "unregistered"
            isRegistered = false
        @unknown default:
            break
        }
    }

    func register() async {
        guard !isRegistered else { return }
        do {
            connectionStatus = .connecting
            try await wearables().startRegistration()
        } catch {
            print("[Meta] Registration error: \(error)")
            connectionStatus = .error(Self.message(for: error))
        }
    }

    // MARK: - Stream

    func start() throws {
        guard !isRunning, deviceSelector == nil else { return }

        let wearables = wearables()
        apply(registration: wearables.registrationState)
        guard isRegistered else {
            connectionStatus = .error(Self.notRegisteredMessage)
            startAfterRegistration = true
            Task { await register() }
            return
        }

        connectionStatus = .connecting
        let selector = AutoDeviceSelector(wearables: wearables)
        deviceSelector = selector

        // A session can only be made once the selector has a device
        // (earlier it fails with noEligibleDevice).
        deviceMonitorTask = Task { @MainActor [weak self] in
            for await device in selector.activeDeviceStream() {
                guard let self else { return }
                self.hasActiveDevice = device != nil
                guard let device else {
                    self.glassesName = "No Device"
                    continue
                }
                self.describe(device)
                self.watch(device)
                self.startSessionIfReady(with: selector)
            }
        }
    }

    func stop() {
        sessionAttempts = 0
        startAfterRegistration = false
        pauseReason = nil
        streamTokens.clear()
        camera?.stop()
        camera = nil
        sessionTokens.clear()
        let session = deviceSession
        deviceSession = nil
        session?.stop()
        deviceMonitorTask?.cancel()
        deviceMonitorTask = nil
        deviceTokens.clear()
        watchedDevice = nil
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

    private func describe(_ id: DeviceIdentifier) {
        guard let device = wearables().deviceForIdentifier(id) else {
            glassesName = "Meta glasses"
            return
        }
        glassesName = device.nameOrId()
        switch device.compatibility() {
        case .deviceUpdateRequired:
            connectionStatus = .error("The glasses' own software needs an update, not the Meta AI app. In Meta AI, go to Devices → your glasses → Settings → software update.")
        case .sdkUpdateRequired:
            connectionStatus = .error("These glasses need a newer VisionClaude. Update the app.")
        default:
            break
        }
    }

    // MARK: - Fold and wear

    /// Follow the glasses' hinge and wear state, so a session paused by
    /// folding or taking them off starts again once they are back on.
    private func watch(_ id: DeviceIdentifier) {
        guard watchedDevice != id, let device = wearables().deviceForIdentifier(id) else { return }
        deviceTokens.clear()
        watchedDevice = id
        device.addDeviceStateListener { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let selector = self.deviceSelector else { return }
                self.startSessionIfReady(with: selector)
            }
        }.store(in: deviceTokens)
    }

    /// Folded or off the face: the glasses won't stream. Unknown counts as ready.
    private func isReady(_ id: DeviceIdentifier?) -> Bool {
        guard let id, let device = wearables().deviceForIdentifier(id) else { return false }
        return device.hingeState != .closed && device.donState != .doffed
    }

    private func startSessionIfReady(with selector: AutoDeviceSelector) {
        guard deviceSession == nil, deviceSelector === selector else { return }
        guard isReady(selector.activeDevice) else {
            if selector.activeDevice != nil { showFoldedPause() }
            return
        }
        startSession(with: selector)
    }

    private func showFoldedPause() {
        isRunning = false
        latestImage = nil
        connectionStatus = .paused(Self.message(for: StreamError.hingesClosed))
    }

    // MARK: - Session

    private func startSession(with selector: AutoDeviceSelector) {
        sessionAttempts += 1
        do {
            let session = try wearables().createSession(deviceSelector: selector)
            deviceSession = session
            session.statePublisher.listen { [weak self] (state: DeviceSessionState) in
                Task { @MainActor [weak self] in self?.handle(sessionState: state) }
            }.store(in: sessionTokens)
            session.errorPublisher.listen { [weak self] (error: DeviceSessionError) in
                Task { @MainActor [weak self] in self?.handle(sessionError: error) }
            }.store(in: sessionTokens)
            try session.start()
        } catch {
            print("[Meta] Could not start the session: \(error)")
            sessionTokens.clear()
            deviceSession = nil
            handle(sessionError: error)
        }
    }

    private func handle(sessionState state: DeviceSessionState) {
        print("[Meta] Session: \(state)")
        switch state {
        case .started:
            if camera == nil {
                Task { await self.startCamera() }
            } else if camera?.stream.state == .streaming {
                streamResumed()
            }
        case .paused:
            isRunning = false
            connectionStatus = .paused(pauseReason ?? Self.pausedMessage)
        case .stopped:
            sessionStopped()
        case .idle, .starting, .stopping:
            break
        @unknown default:
            break
        }
    }

    private func handle(sessionError error: Error) {
        print("[Meta] Session error: \(error)")
        if (error as? DeviceSessionError) == .datAppOnTheGlassesUpdateRequired {
            Task { try? await wearables().openDATGlassesAppUpdate() }
        }
        if (error as? DeviceSessionError) == .dwaOutOfStuRange {
            return  // A non-blocking compatibility warning: the session carries on.
        }
        connectionStatus = .error(Self.message(for: error))
    }

    /// The session ended on its own (glasses off, out of range, app
    /// unregistered): try again a few times while the wearer still wants it.
    private func sessionStopped() {
        streamTokens.clear()
        camera = nil
        sessionTokens.clear()
        deviceSession = nil
        isRunning = false
        latestImage = nil
        guard let selector = deviceSelector else { return }

        apply(registration: wearables().registrationState)
        guard isRegistered else {
            connectionStatus = .error(Self.notRegisteredMessage)
            return
        }
        // Folded or taken off: wait for the glasses to come back, no retry.
        guard isReady(selector.activeDevice) else {
            sessionAttempts = 0
            showFoldedPause()
            return
        }
        guard sessionAttempts < 4 else {
            connectionStatus = .error("The glasses keep disconnecting. Turn them off and on, check Developer Mode in the Meta AI app, then pick Meta again.")
            return
        }
        connectionStatus = .connecting
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.retryDelay)
            self.startSessionIfReady(with: selector)
        }
    }

    // MARK: - Camera

    private func startCamera() async {
        guard let session = deviceSession, session.state == .started, camera == nil else { return }
        let wearables = wearables()
        do {
            if try await wearables.checkPermissionStatus(.camera) != .granted,
               try await wearables.requestPermission(.camera) != .granted {
                connectionStatus = .error(Self.message(for: StreamError.permissionDenied))
                return
            }
        } catch {
            print("[Meta] Permission error: \(error)")
            connectionStatus = .error(Self.message(for: error))
            return
        }
        guard deviceSession === session, session.state == .started, camera == nil else { return }

        do {
            guard let newCamera = try session.addCamera(config: streamConfiguration) else {
                connectionStatus = .error("Couldn't open the glasses camera. Try again.")
                return
            }
            camera = newCamera
            listen(to: newCamera.stream)
            newCamera.stream.start()
        } catch {
            print("[Meta] addCamera failed: \(error)")
            connectionStatus = .error(Self.message(for: error))
        }
    }

    private func listen(to stream: MWDATCamera.Stream) {
        stream.statePublisher.listen { [weak self] (state: StreamState) in
            Task { @MainActor [weak self] in self?.handle(streamState: state) }
        }.store(in: streamTokens)

        let decoder = HEVCFrameDecoder()
        stream.videoFramePublisher.listen { [weak self] (frame: VideoFrame) in
            // .hvc1 frames keep coming with the app in the background or the
            // phone locked (.raw ones stop), but arrive compressed.
            guard let image = decoder.image(from: frame.sampleBuffer) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.latestImage = image
                self.latestImageAt = .now
                self.frameCount += 1
            }
        }.store(in: streamTokens)

        stream.errorPublisher.listen { [weak self] (error: StreamError) in
            Task { @MainActor [weak self] in self?.handle(streamError: error) }
        }.store(in: streamTokens)

        stream.photoDataPublisher.listen { [weak self] (photo: PhotoData) in
            let image = UIImage(data: photo.data)
            Task { @MainActor [weak self] in self?.finishPhoto(image) }
        }.store(in: streamTokens)
    }

    private func handle(streamState state: StreamState) {
        print("[Meta] Stream: \(state)")
        switch state {
        case .streaming:
            streamResumed()
        case .paused:
            isRunning = false
            connectionStatus = .paused(pauseReason ?? Self.pausedMessage)
        case .waitingForDevice, .starting:
            connectionStatus = .connecting
        case .stopping:
            break
        case .stopped:
            isRunning = false
            streamTokens.clear()
            camera?.stop()
            camera = nil
            // Keep an error already shown; the session's own state says the rest.
            if deviceSession != nil, !Self.isError(connectionStatus) {
                connectionStatus = .disconnected
            }
        @unknown default:
            break
        }
    }

    private func streamResumed() {
        pauseReason = nil
        sessionAttempts = 0
        isRunning = true
        connectionStatus = .connected
    }

    private func handle(streamError error: StreamError) {
        print("[Meta] Stream error: \(error)")
        switch error {
        case .hingesClosed:
            // The stream pauses; it resumes when the glasses are back on.
            pauseReason = Self.message(for: error)
            isRunning = false
            connectionStatus = .paused(Self.message(for: error))
        default:
            connectionStatus = .error(Self.message(for: error))
        }
    }

    // MARK: - Wearer messages

    static let pausedMessage = "The glasses paused the camera. It carries on when they're back on your face."
    static let notRegisteredMessage = "VisionClaude isn't connected to Meta AI yet. In Settings, tap Connect Glasses via Meta AI and approve it."

    private static func isError(_ status: GlassesStatus) -> Bool {
        if case .error = status { return true }
        return false
    }

    /// What to tell the wearer about a DAT error, in words they can act on.
    static func message(for error: Error) -> String {
        switch error {
        case let error as StreamError:
            switch error {
            case .deviceNotFound: return "Glasses not found. Turn them on and open the hinges."
            case .deviceNotConnected: return "Glasses disconnected. Check Bluetooth."
            case .permissionDenied: return "Camera permission denied. Allow it in the Meta AI app."
            case .hingesClosed: return "Glasses folded or taken off. Put them on to carry on."
            case .thermalHot: return "The glasses are too hot to stream. Let them cool down."
            case .batteryLow: return "The glasses' battery is too low to stream. Charge them."
            case .peakPowerLimit: return "The glasses are at their power limit. Try again in a moment."
            case .timeout: return "The glasses took too long to answer. Try again."
            case .videoStreamingError, .audioStreamingError: return "The glasses' video stopped. Try again."
            case .photoCaptureFailed: return "The glasses couldn't take a photo. Try again."
            case .internalError: return "Something went wrong in Meta's SDK. Restart the app."
            @unknown default: return "Glasses error: \(error.localizedDescription)"
            }
        case let error as DeviceSessionError:
            switch error {
            case .notRegistered: return notRegisteredMessage
            case .noEligibleDevice: return "No glasses found. Turn them on, open the hinges and keep them near the phone."
            case .thermalCritical, .thermalEmergency: return "The glasses are too hot. Let them cool down."
            case .batteryCritical: return "The glasses' battery is too low. Charge them."
            case .peakPowerShutdown: return "The glasses are at their power limit. Try again in a moment."
            case .datAppOnTheGlassesUpdateRequired: return "The glasses' own software needs an update, not the Meta AI app. Opening Meta AI. Go to Devices → your glasses → Settings → software update."
            case .insufficientSDKVersion: return "These glasses need a newer VisionClaude. Update the app."
            case .dwaUnavailable: return "The glasses' app isn't available. Check the Meta AI app."
            default: return "Glasses session error: \(error.localizedDescription)"
            }
        case let error as RegistrationError:
            switch error {
            case .unauthorized: return "Meta hasn't authorized VisionClaude for your glasses. Turn on Developer Mode in the Meta AI app, then try again. Developer Mode needs your Meta account connected in the Wearables Developer Center, after Meta checks your ID."
            case .metaAINotInstalled: return "Install the Meta AI app to connect the glasses."
            case .networkUnavailable: return "No internet. Connect to register with Meta AI."
            case .alreadyRegistered: return "Already connected to Meta AI."
            default: return "Couldn't connect to Meta AI: \(error.localizedDescription)"
            }
        case let error as PermissionError:
            switch error {
            case .metaAINotInstalled: return "Install the Meta AI app to connect the glasses."
            case .noDevice, .noDeviceWithConnection: return "No glasses connected. Turn them on and open the hinges."
            default: return "Couldn't check camera permission: \(error.localizedDescription)"
            }
        default:
            return error.localizedDescription
        }
    }
}
