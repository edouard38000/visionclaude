import AVFoundation
import Foundation

// The seam between the Mentra Live adapter and Mentra's Bluetooth SDK
// (ticket #18). The adapter only talks to a `MentraTransport`, so the Glasses
// contract suite runs host-less against a fake one; `MentraSDKTransport` is
// the real one, on `MentraBluetoothSDK`.

/// The link to the glasses, as the transport reports it.
enum MentraConnection: Equatable {
    case disconnected
    case connecting
    /// Linked and booted: photos and mic work.
    case connected
    case failed(String)
}

/// Photo sizes Mentra Live takes (`PhotoSize` in the SDK).
enum MentraPhotoSize: String {
    /// 640x480: the slow preview.
    case low
    /// 1280x960: each Look.
    case medium
}

/// One photo the glasses took for a request, kept on the phone.
struct MentraPhoto: Equatable {
    /// The request it answers: a Look only accepts the photo of its own request.
    let requestId: String
    let jpeg: Data
}

@MainActor
protocol MentraTransport: AnyObject {
    /// Called on every link change.
    var onConnection: ((MentraConnection) -> Void)? { get set }
    /// 16 kHz, 16-bit little-endian, mono PCM from the glasses' mic.
    var onMicPcm: ((Data) -> Void)? { get set }

    /// Connects to the remembered glasses, or scans for Mentra Live and connects to the first found.
    func connect() throws
    func disconnect()
    /// Asks the glasses for a new photo and returns it once it is on the phone.
    /// `waitForCamera`: queue behind a photo already being taken instead of failing.
    func takePhoto(requestId: String, size: MentraPhotoSize, waitForCamera: Bool) async throws -> MentraPhoto
    func setMic(enabled: Bool)
    /// Whether iOS has the glasses as a Bluetooth audio device (paired in iOS Settings).
    var isAudioPaired: Bool { get }
}

/// The glasses' mic bytes as the buffers speech-to-text takes.
enum MentraPCM {
    static let sampleRate: Double = 16_000
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                      channels: 1, interleaved: false)!

    /// 16-bit little-endian mono samples to a Float32 buffer in -1...1; nil when empty.
    static func buffer(from data: Data) -> AVAudioPCMBuffer? {
        let count = data.count / 2
        guard count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let out = buffer.floatChannelData?[0]
        else { return nil }
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                out[i] = Float(sample) / 32_768
            }
        }
        buffer.frameLength = AVAudioFrameCount(count)
        return buffer
    }
}

/// Whether the iOS audio route reaches Bluetooth glasses.
enum MentraAudioPairing {
    static let bluetoothPorts: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE]

    /// True when a current output or an available input is a Bluetooth audio device.
    static func isPaired(outputs: [AVAudioSession.Port], inputs: [AVAudioSession.Port]) -> Bool {
        (outputs + inputs).contains { bluetoothPorts.contains($0) }
    }

    static func isPairedNow(session: AVAudioSession = .sharedInstance()) -> Bool {
        isPaired(outputs: session.currentRoute.outputs.map(\.portType),
                 inputs: (session.availableInputs ?? []).map(\.portType))
    }

    /// The one step a wearer takes when the glasses aren't an iOS audio device.
    static let instruction = "To hear Claude in your glasses, open iOS Settings › Bluetooth and tap Mentra Live to pair it for audio."
}
