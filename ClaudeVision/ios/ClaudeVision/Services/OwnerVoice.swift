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
    /// Index of `samples[0]` counted from when listening started; nil when unknown
    /// (the route, and so the rate, changed mid-Utterance).
    var firstSample: Int? = 0
    /// Word timings from speech-to-text, used to cut away the silence around them.
    var speech: [SpeechSpan] = []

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
    /// Samples dropped from the front since `reset()`; nil once alignment is lost.
    private var dropped: Int? = 0
    private let maxSeconds: Double

    init(maxSeconds: Double) {
        self.maxSeconds = maxSeconds
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        samples.removeAll(keepingCapacity: true)
        sampleRate = 0
        dropped = 0
    }

    /// Frees the memory too (the Voiceprint reading is up to 45 s of audio).
    func clear() {
        lock.lock(); defer { lock.unlock() }
        samples = []
        sampleRate = 0
        dropped = 0
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        let rate = buffer.format.sampleRate
        lock.lock(); defer { lock.unlock() }
        if sampleRate != rate {
            // A route change mid-Utterance changes the rate: keep only the newest part,
            // whose position against the word timings is no longer known.
            if sampleRate != 0 { dropped = nil }
            samples.removeAll(keepingCapacity: true)
            sampleRate = rate
        }
        samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
        // Trim in batches (at 1.5x the cap) so the audio thread rarely moves memory.
        let cap = Int(maxSeconds * rate)
        if samples.count > cap + cap / 2 {
            let excess = samples.count - cap
            samples.removeFirst(excess)
            dropped = dropped.map { $0 + excess }
        }
    }

    func snapshot() -> UtteranceAudio {
        lock.lock(); defer { lock.unlock() }
        let cap = Int(maxSeconds * sampleRate)
        let kept = Array(samples.suffix(cap))
        return UtteranceAudio(samples: kept, sampleRate: sampleRate,
                              firstSample: dropped.map { $0 + samples.count - kept.count })
    }
}

/// FluidAudio's CAM++ speaker embedder, loaded once. The models download from
/// Hugging Face on first use (at Voiceprint recording) and stay cached on the phone.
actor OwnerVoiceEmbedder {
    static let shared = OwnerVoiceEmbedder()

    /// Shortest audio worth embedding; anything shorter is rejected as not the owner.
    static let minimumSamples = 8_000  // 0.5 s at 16 kHz

    private var embedder: CampPlusEmbedder?

    /// Loads (and compiles) the model ahead of the first check, so the first
    /// Utterance doesn't pay for it. Downloads it if it isn't on the phone yet.
    func warmUp() async {
        do { _ = try await loaded() } catch { print("[OwnerVoice] Warm-up failed: \(error.localizedDescription)") }
    }

    private func loaded() async throws -> CampPlusEmbedder {
        if let embedder { return embedder }
        let e = try await CampPlusEmbedder.load()
        embedder = e
        return e
    }

    /// Embedding of one Utterance, cut to its recognised words (plus 0.3 s each
    /// side) and resampled here, off the main actor. Nil when too short.
    func embed(_ audio: UtteranceAudio) async throws -> [Float]? {
        var speech = audio
        if let first = audio.firstSample,
           let range = OwnerCheck.speechSampleRange(spans: audio.speech, pad: 0.3, sampleRate: audio.sampleRate,
                                                   firstSample: first, sampleCount: audio.samples.count) {
            speech.samples = Array(audio.samples[range])
        }
        let samples16k = try speech.samples16k()
        guard samples16k.count >= Self.minimumSamples else { return nil }
        return try await loaded().embed(audio: samples16k)
    }

    /// Voiceprint embedding from the enrollment reading: the average of its 5 s
    /// windows that hold speech (silent ones are left out).
    func enroll(_ audio: UtteranceAudio) async throws -> [Float]? {
        let samples16k = try audio.samples16k()
        let e = try await loaded()
        let all = OwnerCheck.enrollmentWindows(sampleCount: samples16k.count, windowLength: 5 * 16_000)
        var windows: [[Float]] = []
        for range in OwnerCheck.voicedWindows(all, in: samples16k) {
            windows.append(try await e.embed(audio: Array(samples16k[range])))
        }
        return OwnerCheck.enrollmentEmbedding(from: windows)
    }
}

/// The Voiceprint file. It lives in Application Support and is excluded from
/// backups, so it never leaves the phone; it is encrypted until the phone is
/// first unlocked after a restart (`completeUntilFirstUserAuthentication`).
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
