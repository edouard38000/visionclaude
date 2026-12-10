import Foundation
import AVFoundation

class AudioSessionManager {
    static let shared = AudioSessionManager()

    private init() {
        setupNotifications()
    }

    /// Configure for voice chat with Bluetooth mic support (glasses that are a
    /// Bluetooth headset): the app's one session (AudioSessionPolicy).
    func configureForVoiceChat() throws {
        try apply(.voiceSession)
        // If glasses are connected via Bluetooth, prefer their mic
        routeToBluetoothMicIfAvailable()
    }

    /// Readies the session for a reply's voice without leaving the voice
    /// session (no switch to `.playback`, see AudioSessionPolicy).
    func activateForPlayback() throws {
        try apply(.replyPlayback)
    }

    /// Sets the category only when it differs (setting it again while audio runs
    /// makes every AVAudioEngine reconfigure), then activates the session.
    private func apply(_ policy: AudioSessionPolicy) throws {
        let session = AVAudioSession.sharedInstance()
        if !policy.matches(category: session.category, mode: session.mode, options: session.categoryOptions) {
            try session.setCategory(policy.category, mode: policy.mode, options: policy.options)
        }
        try session.setActive(true)
    }

    // MARK: - Background keep-alive (issue #51)

    /// Silent output that runs while a session is live. UIBackgroundModes
    /// `audio` only keeps an app running while it plays or records; between
    /// replies (thinking, nothing playing, mic stopped) iOS suspended the app
    /// within seconds of the screen locking, which closed the channel
    /// WebSocket, so the next reply was never received.
    private var keepAliveEngine: AVAudioEngine?
    private var keepAliveWanted = false

    /// Starts the silent output (from the foreground: iOS won't start audio
    /// from the background). Safe to call again.
    func startKeepAlive() {
        keepAliveWanted = true
        if let engine = keepAliveEngine, engine.isRunning { return }
        do {
            try apply(.voiceSession)
            let engine = keepAliveEngine ?? makeKeepAliveEngine()
            keepAliveEngine = engine
            engine.prepare()
            try engine.start()
            print("[Audio] Background keep-alive running")
        } catch {
            print("[Audio] Background keep-alive failed: \(error.localizedDescription)")
        }
    }

    func stopKeepAlive() {
        keepAliveWanted = false
        keepAliveEngine?.stop()
        keepAliveEngine = nil
    }

    private func makeKeepAliveEngine() -> AVAudioEngine {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        // Zeros, but not flagged as silence: an output flagged silent doesn't
        // count as playing, and iOS suspends the app anyway.
        let silence = AVAudioSourceNode(format: format) { _, _, _, buffers in
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            return noErr
        }
        engine.attach(silence)
        engine.connect(silence, to: engine.mainMixerNode, format: format)
        // A route or category change stops the engine: start it again.
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.keepAliveWanted else { return }
            print("[Audio] Audio configuration changed, restarting keep-alive")
            self.startKeepAlive()
        }
        return engine
    }

    /// Route audio input to Bluetooth mic (glasses) if available
    func routeToBluetoothMicIfAvailable() {
        let session = AVAudioSession.sharedInstance()
        guard let availableInputs = session.availableInputs else {
            print("[Audio] No available inputs found")
            return
        }

        // Log all available inputs for debugging
        for input in availableInputs {
            print("[Audio] Available input: \(input.portName) type=\(input.portType.rawValue) uid=\(input.uid)")
        }

        // Log current route
        let currentRoute = session.currentRoute
        for input in currentRoute.inputs {
            print("[Audio] Current input route: \(input.portName) type=\(input.portType.rawValue)")
        }
        for output in currentRoute.outputs {
            print("[Audio] Current output route: \(output.portName) type=\(output.portType.rawValue)")
        }

        // Priority order: HFP first (best for mic), then any Bluetooth input
        let bluetoothTypes: [AVAudioSession.Port] = [.bluetoothHFP, .bluetoothA2DP, .bluetoothLE]
        for btType in bluetoothTypes {
            for input in availableInputs {
                if input.portType == btType {
                    do {
                        try session.setPreferredInput(input)
                        print("[Audio] ✅ Routed mic to Bluetooth: \(input.portName) (\(btType.rawValue))")
                        return
                    } catch {
                        print("[Audio] Failed to route to \(input.portName): \(error)")
                    }
                }
            }
        }

        // Also check for known glasses headset names as fallback
        for input in availableInputs {
            if input.portName.lowercased().contains("ray-ban") || input.portName.lowercased().contains("meta") {
                do {
                    try session.setPreferredInput(input)
                    print("[Audio] ✅ Routed mic to glasses by name: \(input.portName)")
                    return
                } catch {
                    print("[Audio] Failed to route to \(input.portName): \(error)")
                }
            }
        }

        print("[Audio] No Bluetooth mic found — using iPhone mic")
    }

    func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )

        // Monitor audio route changes (glasses connect/disconnect)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
    }

    @objc private func handleRouteChange(notification: Notification) {
        guard let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
            return
        }

        switch reason {
        case .newDeviceAvailable:
            // New Bluetooth device connected — try to route mic to it
            print("[Audio] New audio device connected")
            routeToBluetoothMicIfAvailable()
        case .oldDeviceUnavailable:
            print("[Audio] Audio device disconnected — falling back to iPhone mic")
        default:
            break
        }
    }

    @objc private func handleInterruption(notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }

        switch type {
        case .began:
            NotificationCenter.default.post(name: .audioInterruptionBegan, object: nil)
        case .ended:
            if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                if options.contains(.shouldResume) {
                    try? configureForVoiceChat()
                    NotificationCenter.default.post(name: .audioInterruptionEnded, object: nil)
                }
            }
            if keepAliveWanted { startKeepAlive() }
        @unknown default:
            break
        }
    }
}

extension Notification.Name {
    static let audioInterruptionBegan = Notification.Name("audioInterruptionBegan")
    static let audioInterruptionEnded = Notification.Name("audioInterruptionEnded")
}
