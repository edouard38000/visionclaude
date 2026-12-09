import Foundation

// Owner-only listening (spec #2, ticket #10): the pure part of the owner check.
// No FluidAudio or AVFoundation here, so the unit tests compile this file alone
// (see project.yml). Embeddings come from FluidAudio's CAM++ embedder in
// Services/OwnerVoice.swift.

/// The owner's voice, taken once and kept on the phone only.
struct Voiceprint: Codable, Equatable {
    /// L2-normalised CAM++ speaker embedding (192 values).
    var embedding: [Float]
    var recordedAt: Date
}

/// Settings for Owner-only listening. Stored apart from `ClaudeConfig` so an
/// older saved config still decodes.
struct OwnerVoiceConfig: Codable, Equatable {
    /// Off by default until the test report (ticket #12) sets it.
    var enabled: Bool = false
    /// Cosine similarity an Utterance must reach to count as the owner.
    /// A starting point, to be set by the test report: CAM++ scores about 0.8
    /// for the same speaker and about 0.26 for different speakers on clean speech.
    var threshold: Float = 0.5

    init(enabled: Bool = false, threshold: Float = 0.5) {
        self.enabled = enabled
        self.threshold = threshold
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = OwnerVoiceConfig()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        threshold = try c.decodeIfPresent(Float.self, forKey: .threshold) ?? defaults.threshold
    }

    private static let storageKey = "OwnerVoiceConfig"

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    static func load(from defaults: UserDefaults = .standard) -> OwnerVoiceConfig {
        guard let data = defaults.data(forKey: storageKey),
              let config = try? JSONDecoder().decode(OwnerVoiceConfig.self, from: data) else {
            return OwnerVoiceConfig()
        }
        return config
    }
}

/// Where a recognised word sits in the Utterance's audio, in seconds from the
/// start of listening (`SFTranscriptionSegment.timestamp` / `.duration`).
struct SpeechSpan: Equatable, Sendable {
    var start: Double
    var duration: Double
}

enum OwnerCheck {
    enum Verdict: Equatable {
        case owner(score: Float)
        case notOwner(score: Float)
        /// Nothing to compare (empty or mismatched embeddings): never let it through.
        case invalid

        var isOwner: Bool {
            if case .owner = self { return true }
            return false
        }
    }

    /// Cosine similarity of two embeddings; nil when they can't be compared.
    static func cosine(_ a: [Float], _ b: [Float]) -> Float? {
        guard !a.isEmpty, a.count == b.count else { return nil }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in a.indices {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        guard na > 0, nb > 0, dot.isFinite else { return nil }
        return dot / (na.squareRoot() * nb.squareRoot())
    }

    /// Accepts the Utterance when its similarity to the Voiceprint is at or above the threshold.
    static func verdict(utterance: [Float], voiceprint: Voiceprint, threshold: Float) -> Verdict {
        guard let score = cosine(utterance, voiceprint.embedding), score.isFinite else { return .invalid }
        return score >= threshold ? .owner(score: score) : .notOwner(score: score)
    }

    /// Averages the embeddings of several enrollment windows into one L2-normalised
    /// Voiceprint embedding. Returns nil when there is nothing usable.
    static func enrollmentEmbedding(from windows: [[Float]]) -> [Float]? {
        guard let dim = windows.first?.count, dim > 0,
              windows.allSatisfy({ $0.count == dim }) else { return nil }
        var sum = [Float](repeating: 0, count: dim)
        for w in windows {
            for i in 0..<dim { sum[i] += w[i] }
        }
        let norm = sum.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard norm > 0, norm.isFinite else { return nil }
        return sum.map { $0 / norm }
    }

    /// The samples that hold the recognised words, padded by `pad` seconds on each
    /// side, so the silence before and after speaking isn't embedded.
    /// `firstSample` is the index (since listening started) of `samples[0]`.
    /// Nil when there is no usable word timing; the caller then keeps all the audio.
    static func speechSampleRange(spans: [SpeechSpan], pad: Double, sampleRate: Double,
                                  firstSample: Int, sampleCount: Int) -> Range<Int>? {
        let timed = spans.filter { $0.duration > 0 && $0.start >= 0 && $0.start.isFinite && $0.duration.isFinite }
        guard sampleRate > 0, sampleCount > 0,
              let start = timed.map(\.start).min(),
              let end = timed.map({ $0.start + $0.duration }).max() else { return nil }
        let lo = Int(((start - pad) * sampleRate).rounded(.down)) - firstSample
        let hi = Int(((end + pad) * sampleRate).rounded(.up)) - firstSample
        let clampedLo = max(0, lo), clampedHi = min(sampleCount, hi)
        guard clampedLo < clampedHi else { return nil }
        return clampedLo..<clampedHi
    }

    /// Root mean square level of some samples.
    static func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// The enrollment windows with speech in them: a window is kept when its level
    /// is at least `relativeFloor` of the loudest window's and above `absoluteFloor`
    /// (about -50 dBFS), so pauses in the reading don't enter the Voiceprint.
    static func voicedWindows(_ windows: [Range<Int>], in samples: [Float],
                              relativeFloor: Float = 0.3, absoluteFloor: Float = 0.003) -> [Range<Int>] {
        let levels = windows.map { rms(samples[$0.clamped(to: samples.indices)]) }
        guard let loudest = levels.max() else { return [] }
        let floor = max(absoluteFloor, relativeFloor * loudest)
        return zip(windows, levels).filter { $0.1 >= floor }.map(\.0)
    }

    /// Splits enrollment audio into windows of `windowLength` samples, dropping a
    /// final piece shorter than half a window (too short for a steady embedding).
    static func enrollmentWindows(sampleCount: Int, windowLength: Int) -> [Range<Int>] {
        guard windowLength > 0, sampleCount > 0 else { return [] }
        var ranges: [Range<Int>] = []
        var start = 0
        while start < sampleCount {
            let end = min(start + windowLength, sampleCount)
            if end - start >= windowLength / 2 { ranges.append(start..<end) }
            start = end
        }
        return ranges
    }
}
