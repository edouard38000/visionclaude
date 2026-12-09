import AVFoundation
import Combine
import UIKit

/// Simulated glasses: a fixture photo for every Look, a fixture recording as
/// the mic, and a speaker that records what it was asked to play. For tests
/// and for Debug builds, so the whole pipeline runs without hardware.
@MainActor
final class SimulatedGlasses: ObservableObject, Glasses {
    let id = "simulated"
    let displayName = "Simulated glasses"
    let icon = "eyeglasses.slash"
    let channelSource = "rayban"
    let capabilities: GlassesCapabilities

    @Published private(set) var connectionStatus: GlassesStatus = .disconnected
    @Published private(set) var latestImage: UIImage?
    /// Every Reply voice played on the speaker (`speaker: .device`), in order.
    private(set) var playedAudio: [Data] = []
    private(set) var lookCount = 0

    private let photo: UIImage
    private let audio: AVAudioPCMBuffer
    /// Mic sessions that still say the fixture; after that the mic stays silent.
    /// Nil: every session says it.
    private var utterancesLeft: Int?
    /// Sends audio at real-time speed (the app) instead of all at once (tests).
    private let realTime: Bool

    init(photo: UIImage, audio: AVAudioPCMBuffer,
         speaker: GlassesCapabilities.Speaker = .device,
         utterances: Int? = nil, realTime: Bool = false) {
        self.photo = photo
        self.audio = audio
        self.utterancesLeft = utterances
        self.realTime = realTime
        capabilities = GlassesCapabilities(
            camera: .photoPerLook, mic: .pcmStream, speaker: speaker,
            maxPhotoSize: CGSize(width: photo.size.width * photo.scale, height: photo.size.height * photo.scale),
            isWearable: true
        )
    }

    /// The fixtures shipped in `bundle` (look.jpg, utterance.wav).
    convenience init?(bundle: Bundle, speaker: GlassesCapabilities.Speaker = .device,
                      utterances: Int? = nil, realTime: Bool = false) {
        guard let photoURL = bundle.url(forResource: "look", withExtension: "jpg"),
              let photo = UIImage(contentsOfFile: photoURL.path),
              let audioURL = bundle.url(forResource: "utterance", withExtension: "wav"),
              let audio = try? Self.readPCM(audioURL)
        else { return nil }
        self.init(photo: photo, audio: audio, speaker: speaker, utterances: utterances, realTime: realTime)
    }

    /// The whole file as one mono Float32 buffer.
    static func readPCM(_ url: URL) throws -> AVAudioPCMBuffer {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)) else {
            throw GlassesError.noFrame
        }
        try file.read(into: buffer)
        return buffer
    }

    // MARK: State

    var status: GlassesStatus { connectionStatus }
    var statusPublisher: AnyPublisher<GlassesStatus, Never> { $connectionStatus.eraseToAnyPublisher() }

    func start() throws {
        connectionStatus = .connected
        latestImage = photo
    }

    func stop() {
        connectionStatus = .disconnected
        latestImage = nil
    }

    // MARK: Camera

    var preview: GlassesPreview { .images }
    var latestPreviewImage: UIImage? { latestImage }
    var previewImagePublisher: AnyPublisher<UIImage?, Never> { $latestImage.eraseToAnyPublisher() }

    func look() async throws -> UIImage {
        guard connectionStatus.isConnected else { throw GlassesError.notConnected }
        lookCount += 1
        latestImage = photo
        return photo
    }

    // MARK: Mic

    /// The fixture recording in 100 ms buffers, then the end of the stream.
    func micBuffers() -> AsyncStream<AVAudioPCMBuffer>? {
        if let left = utterancesLeft {
            guard left > 0 else {
                // Silent from now on: a stream that never sends (ends when its reader stops).
                return AsyncStream { _ in }
            }
            utterancesLeft = left - 1
        }
        let chunks = Self.split(audio, framesPerChunk: AVAudioFrameCount(audio.format.sampleRate / 10))
        let realTime = self.realTime
        return AsyncStream { continuation in
            let task = Task {
                for chunk in chunks {
                    if Task.isCancelled { break }
                    if realTime { try? await Task.sleep(nanoseconds: 100_000_000) }
                    continuation.yield(chunk)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    nonisolated static func split(_ buffer: AVAudioPCMBuffer, framesPerChunk: AVAudioFrameCount) -> [AVAudioPCMBuffer] {
        guard let source = buffer.floatChannelData, framesPerChunk > 0 else { return [] }
        let channels = Int(buffer.format.channelCount)
        var chunks: [AVAudioPCMBuffer] = []
        var start: AVAudioFrameCount = 0
        while start < buffer.frameLength {
            let count = min(framesPerChunk, buffer.frameLength - start)
            guard let chunk = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: count),
                  let target = chunk.floatChannelData else { break }
            for ch in 0..<channels {
                target[ch].update(from: source[ch].advanced(by: Int(start)), count: Int(count))
            }
            chunk.frameLength = count
            chunks.append(chunk)
            start += count
        }
        return chunks
    }

    // MARK: Speaker

    func play(audio: Data) async throws {
        guard capabilities.speaker == .device else { throw GlassesError.noSpeaker }
        playedAudio.append(audio)
    }
}
