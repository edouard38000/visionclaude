import Foundation
import AVFoundation
import FluidAudio

// Owner-only listening (ticket #10): the speaker embedder, the Voiceprint file
// and the mic audio collected for each Utterance. The accept/reject rule is in
// Models/OwnerCheck.swift.

/// The mic audio of one Utterance (or of the Voiceprint reading): channel 0 at the input rate.
struct UtteranceAudio: Sendable {
    var samples: [Float] = []
    var sampleRate: Double = 0

    var duration: Double { sampleRate > 0 ? Double(samples.count) / sampleRate : 0 }

    /// As 16 kHz mono, the input CAM++ expects.
    func samples16k() throws -> [Float] {
        guard !samples.isEmpty, sampleRate > 0 else { return [] }
        return try AudioConverter(sampleRate: 16_000).resample(samples, from: sampleRate)
    }
}

/// Collects `UtteranceAudio` from the audio tap, which runs on the audio thread.
/// Keeps the newest `maxSeconds`, so a long quiet wait before speaking doesn't
/// crowd out the Utterance itself.
final class UtteranceAudioBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var sampleRate: Double = 0
    private let maxSeconds: Double

    init(maxSeconds: Double) {
        self.maxSeconds = maxSeconds
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        samples.removeAll(keepingCapacity: true)
        sampleRate = 0
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        let rate = buffer.format.sampleRate
        lock.lock(); defer { lock.unlock() }
        if sampleRate != rate {
            // A route change mid-Utterance changes the rate: keep only the newest part.
            samples.removeAll(keepingCapacity: true)
            sampleRate = rate
        }
        samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
        // Trim in batches (at 1.5x the cap) so the audio thread rarely moves memory.
        let cap = Int(maxSeconds * rate)
        if samples.count > cap + cap / 2 {
            samples.removeFirst(samples.count - cap)
        }
    }

    func snapshot() -> UtteranceAudio {
        lock.lock(); defer { lock.unlock() }
        let cap = Int(maxSeconds * sampleRate)
        return UtteranceAudio(samples: Array(samples.suffix(cap)), sampleRate: sampleRate)
    }
}

/// FluidAudio's CAM++ speaker embedder, loaded once. The models download from
/// Hugging Face on first use (at Voiceprint recording) and stay cached on the phone.
actor OwnerVoiceEmbedder {
    static let shared = OwnerVoiceEmbedder()

    /// Shortest audio worth embedding; anything shorter is rejected as not the owner.
    static let minimumSamples = 8_000  // 0.5 s at 16 kHz

    private var embedder: CampPlusEmbedder?

    private func loaded() async throws -> CampPlusEmbedder {
        if let embedder { return embedder }
        let e = try await CampPlusEmbedder.load()
        embedder = e
        return e
    }

    /// Embedding of one Utterance (16 kHz mono), or nil when it is too short.
    func embed(_ samples16k: [Float]) async throws -> [Float]? {
        guard samples16k.count >= Self.minimumSamples else { return nil }
        return try await loaded().embed(audio: samples16k)
    }

    /// Voiceprint embedding from the enrollment reading: the average of 5 s windows.
    func enroll(_ samples16k: [Float]) async throws -> [Float]? {
        let e = try await loaded()
        var windows: [[Float]] = []
        for range in OwnerCheck.enrollmentWindows(sampleCount: samples16k.count, windowLength: 5 * 16_000) {
            windows.append(try await e.embed(audio: Array(samples16k[range])))
        }
        return OwnerCheck.enrollmentEmbedding(from: windows)
    }
}

/// The Voiceprint file. It lives in Application Support, is excluded from
/// backups and is protected while the phone is locked: it never leaves the phone.
enum VoiceprintStore {
    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OwnerVoice", isDirectory: true)
        return dir.appendingPathComponent("voiceprint.json")
    }

    static func load() -> Voiceprint? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(Voiceprint.self, from: data)
    }

    static func save(_ voiceprint: Voiceprint) throws {
        var url = fileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(voiceprint).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    static func delete() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
