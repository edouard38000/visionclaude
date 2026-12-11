import AVFoundation
import Combine
import SwiftUI
import UIKit

// The one interface between the app and a camera source (spec #15, ticket #16).
// Every brand is a Glasses adapter under Glasses/Adapters/; nothing outside the
// adapters names a brand. The shape (camera, mic, speaker, capabilities) is
// borrowed from xg.glass's device interfaces, without depending on it.

/// A camera wearable (or the phone's own camera) behind the interface.
@MainActor
protocol Glasses: AnyObject {
    /// Stable id, kept in UserDefaults as the wearer's choice.
    var id: String { get }
    var displayName: String { get }
    /// SF Symbol for the brand list and the main screen.
    var icon: String { get }
    /// The `source` value sent to the channel server with each Frame
    /// (the server knows `iphone` and `rayban`, which it treats as "glasses").
    var channelSource: String { get }
    var capabilities: GlassesCapabilities { get }

    // MARK: State

    var status: GlassesStatus { get }
    var statusPublisher: AnyPublisher<GlassesStatus, Never> { get }

    /// Connects and starts the camera (stream or photo-ready).
    func start() throws
    func stop()
    /// Called before each `start()`, also on a channel reconnect.
    func apply(settings: GlassesSettings)
    /// Called once each time the wearer picks these glasses (and for the
    /// choice restored at launch), before `start()`; not on reconnects.
    func didBecomeActive()

    // MARK: Camera

    /// A picture for Claude: a fresh photo (photo-per-Look glasses) or the
    /// newest stream frame (live video), full size, before Frame prep.
    /// Throws `GlassesError.noFrame` when there is none yet.
    func look() async throws -> UIImage
    /// A picture sharp enough to read small text (high-detail Look). Glasses
    /// that can take a still photo while streaming return one; the others
    /// return `look()`.
    func lookSharp() async throws -> UIImage
    var preview: GlassesPreview { get }
    /// The newest preview image (read by the screen's display link).
    var latestPreviewImage: UIImage? { get }
    var previewImagePublisher: AnyPublisher<UIImage?, Never> { get }
    /// Codes (QR, barcodes) the camera spotted, for cameras that detect them.
    var detectedCodes: AnyPublisher<DetectedCode, Never>? { get }

    // MARK: Mic

    /// For `.pcmStream` mics: a new stream of mono Float32 PCM buffers that ends
    /// when the glasses stop sending. Nil for `.iosAudioRoute` mics.
    func micBuffers() -> AsyncStream<AVAudioPCMBuffer>?

    // MARK: Speaker

    /// For `.device` speakers: plays the Reply voice (encoded audio, e.g. MP3)
    /// on the glasses and returns when it has finished.
    func play(audio: Data) async throws
    func stopPlayback()

    // MARK: Settings

    /// Brand-only rows for Settings (registration, setup help), or nil.
    func settingsSection(accent: Color) -> AnyView?
}

extension Glasses {
    var detectedCodes: AnyPublisher<DetectedCode, Never>? { nil }
    func apply(settings: GlassesSettings) {}
    func didBecomeActive() {}
    func lookSharp() async throws -> UIImage { try await look() }
    func micBuffers() -> AsyncStream<AVAudioPCMBuffer>? { nil }
    func play(audio: Data) async throws { throw GlassesError.noSpeaker }
    func stopPlayback() {}
    func settingsSection(accent: Color) -> AnyView? { nil }
}

/// App settings an adapter may use.
struct GlassesSettings: Equatable {
    /// Seconds between camera frames kept for Claude (live video cameras that throttle).
    var frameInterval: TimeInterval
}

/// What a pair of glasses can do; the rest of the app adapts to it without brand checks.
struct GlassesCapabilities: Equatable {
    enum Camera: Equatable {
        /// A live stream; Look takes its newest frame.
        case liveVideo
        /// No stream; each Look takes a fresh photo.
        case photoPerLook
    }

    enum Mic: Equatable {
        /// The mic is whatever iOS routes to (the phone, or a Bluetooth HFP headset).
        case iosAudioRoute
        /// The glasses send PCM themselves (e.g. over BLE): see `micBuffers()`.
        case pcmStream
    }

    enum Speaker: Equatable {
        /// Plays through the iOS audio route (the glasses as a Bluetooth headset, or the phone).
        case iosAudioRoute
        /// The glasses have their own audio path: see `play(audio:)`.
        case device
        /// No speaker: the Reply voice plays on the phone.
        case none
    }

    var camera: Camera
    var mic: Mic
    var speaker: Speaker
    /// Largest photo the camera gives, in pixels (long edge x short edge).
    var maxPhotoSize: CGSize
    /// Worn on the head (false for the phone's own camera).
    var isWearable: Bool

    /// One line for the brand list, e.g. "Live video · speaker".
    var summary: String {
        let cam = camera == .liveVideo ? "Live video" : "Photo per Look"
        let mic = mic == .pcmStream ? "glasses mic" : (isWearable ? "Bluetooth mic" : "phone mic")
        let speaker: String
        switch self.speaker {
        case .device: speaker = "glasses speaker"
        case .iosAudioRoute: speaker = isWearable ? "Bluetooth speaker" : "phone speaker"
        case .none: speaker = "phone speaker"
        }
        return "\(cam) · \(mic) · \(speaker)"
    }
}

/// How the screen shows what the camera sees.
enum GlassesPreview {
    /// The phone camera's own preview layer.
    case captureSession(AVCaptureSession)
    /// Images from `latestPreviewImage` (a stream, or slow periodic photos).
    case images
}

enum GlassesStatus: Equatable {
    case disconnected
    case connecting
    case connected
    /// Connected but not sending, with what the wearer can do about it
    /// (e.g. Meta glasses folded or taken off).
    case paused(String)
    case error(String)

    var label: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .connected: return "Connected"
        case .paused(let msg): return "Paused: \(msg)"
        case .error(let msg): return "Error: \(msg)"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

enum GlassesError: LocalizedError, Equatable {
    case noFrame
    case noSpeaker
    case notConnected

    var errorDescription: String? {
        switch self {
        case .noFrame: return "No camera frame yet"
        case .noSpeaker: return "These glasses have no speaker"
        case .notConnected: return "Glasses not connected"
        }
    }
}

/// A QR code or barcode a camera spotted.
struct DetectedCode: Equatable {
    let type: String
    let value: String
    let timestamp: Date

    static func == (lhs: DetectedCode, rhs: DetectedCode) -> Bool {
        lhs.type == rhs.type && lhs.value == rhs.value
    }
}
