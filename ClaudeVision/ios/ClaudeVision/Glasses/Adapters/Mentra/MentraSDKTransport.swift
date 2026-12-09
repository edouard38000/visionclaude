import Foundation
import MentraBluetoothSDK

/// `MentraTransport` on Mentra's Bluetooth SDK (`MentraBluetoothSDK`, Apache-2.0).
/// The SDK is made on the first `connect()`, so picking another brand never
/// starts Mentra's Bluetooth stack. Its analytics are off; Info.plist also sets
/// `MentraBluetoothSdkAnalyticsDisabled`.
@MainActor
final class MentraSDKTransport: MentraTransport, MentraBluetoothSDKDelegate {
    var onConnection: ((MentraConnection) -> Void)?
    var onMicPcm: ((Data) -> Void)?

    private var sdk: MentraBluetoothSDK?
    private var scanSession: ScanSession?
    private var lastConnection: MentraConnection = .disconnected

    /// No ANCS (the app relays no notifications); Classic bridging on, for the audio route.
    private static let connectOptions = ConnectOptions(saveAsDefault: true, requiresAncs: false)

    private func makeSDK() -> MentraBluetoothSDK {
        if let sdk { return sdk }
        let sdk = MentraBluetoothSDK(configuration: MentraBluetoothSDKConfiguration(analytics: .disabled))
        sdk.delegate = self
        self.sdk = sdk
        return sdk
    }

    func connect() throws {
        let sdk = makeSDK()
        report(.connecting)
        if sdk.defaultDevice?.model == .mentraLive {
            try sdk.connectDefault(options: Self.connectOptions)
            return
        }
        scanSession?.stop()
        scanSession = try sdk.scan(model: .mentraLive, timeout: 15, onResults: { [weak self] devices in
            guard let self, let device = devices.first, self.scanSession != nil else { return }
            self.scanSession?.stop()
            self.scanSession = nil
            do {
                try self.sdk?.connect(to: device, options: Self.connectOptions)
            } catch {
                self.report(.failed(error.localizedDescription))
            }
        }, onComplete: { [weak self] devices in
            guard let self, self.scanSession != nil else { return }
            self.scanSession = nil
            if devices.isEmpty, self.lastConnection != .connected {
                self.report(.failed("No Mentra Live found nearby"))
            }
        })
    }

    func disconnect() {
        scanSession?.stop()
        scanSession = nil
        sdk?.setMicState(enabled: false)
        sdk?.disconnect()
        report(.disconnected)
    }

    func takePhoto(requestId: String, size: MentraPhotoSize, waitForCamera: Bool) async throws -> MentraPhoto {
        guard let sdk else { throw GlassesError.notConnected }
        let request = PhotoRequest(
            requestId: requestId,
            size: size == .low ? .low : .medium,
            sound: false,
            preview: false,
            queue: waitForCamera
        )
        // Kept on the phone and sent over Bluetooth: no webhook server.
        let event = try await sdk.takePhoto(request)
        switch event.response {
        case let .success(answered, _, photoUrl, _, _, _, _):
            guard let photoUrl, let url = URL(string: photoUrl) else { throw GlassesError.noFrame }
            defer {
                try? FileManager.default.removeItem(at: url)
                if let thumb = event.thumbnail.flatMap({ URL(string: $0.url) }) {
                    try? FileManager.default.removeItem(at: thumb)
                }
            }
            return MentraPhoto(requestId: answered, jpeg: try Data(contentsOf: url))
        case let .error(_, _, message, _):
            throw BluetoothSdkError(code: "photo_failed", message: message)
        }
    }

    func setMic(enabled: Bool) {
        sdk?.setMicState(enabled: enabled, useGlassesMic: true)
    }

    var isAudioPaired: Bool { MentraAudioPairing.isPairedNow() }

    private func report(_ connection: MentraConnection) {
        guard connection != lastConnection else { return }
        lastConnection = connection
        onConnection?(connection)
    }

    // MARK: MentraBluetoothSDKDelegate

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didUpdateGlasses glasses: GlassesRuntimeState) {
        if glasses.connected {
            report(glasses.ready ? .connected : .connecting)
        } else if glasses.connection.isBusy {
            report(.connecting)
        } else if lastConnection == .connected || lastConnection == .connecting, scanSession == nil {
            report(.disconnected)
        }
    }

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didReceiveMicPcm event: MicPcmEvent) {
        onMicPcm?(event.pcm)
    }

    func mentraBluetoothSDK(_ sdk: MentraBluetoothSDK, didFail error: BluetoothSdkError) {
        if lastConnection != .connected { report(.failed(error.message)) }
    }
}
