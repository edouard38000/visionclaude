import AVFoundation

// Mic audio kept for Owner-only listening (ticket #10). Split out of
// OwnerVoice.swift so speech-to-text builds without FluidAudio.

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

