import Foundation
import AVFoundation
import FluidAudio

// Owner-only listening (ticket #10): the speaker embedder and the Voiceprint
// file. The accept/reject rule is in Models/OwnerCheck.swift; the mic audio
// collected for each Utterance is in UtteranceAudio.swift.

extension UtteranceAudio {
    /// As 16 kHz mono, the input CAM++ expects.
    func samples16k() throws -> [Float] {
        guard !samples.isEmpty, sampleRate > 0 else { return [] }
        return try AudioConverter(sampleRate: 16_000).resample(samples, from: sampleRate)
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
