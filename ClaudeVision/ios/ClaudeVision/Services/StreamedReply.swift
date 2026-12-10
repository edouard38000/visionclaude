import Foundation

/// What a voice stream reports while it plays.
enum VoiceStreamEvent: Equatable {
    /// The player says audio started. Not proof anything was heard: a stream
    /// that breaks right after it may have played nothing (issue #51).
    case started
    /// The stream played to its end.
    case ended
    /// The stream broke (HTTP error, network error, ATS, bad audio) after
    /// `heard` seconds of audio had played.
    case failed(heard: TimeInterval)
}

/// A player that streams one reply's audio from a URL (StreamedVoicePlayer in
/// the app, with AudioStreaming). `start` throws when it can't even begin (no
/// audio session). Events for a stream that `stop` ended, or that a newer
/// `start` replaced, must not be sent.
@MainActor
protocol VoiceStream: AnyObject {
    func start(url: URL, headers: [String: String],
               events: @escaping @MainActor (VoiceStreamEvent) -> Void) throws
    func stop()
}

/// What the phone's own voice still has to say when the streamed Reply voice
/// broke after `heard` seconds. The Reply voice speaks about
/// `charactersPerSecond`; the cut is moved back to the start of its sentence,
/// so nothing is lost and no sentence starts mid-word.
enum ReplyFallback {
    /// ElevenLabs' speaking pace, a little slow on purpose: it underestimates
    /// what was heard, so the phone repeats a little rather than skip a little.
    static let charactersPerSecond = 13.0
    /// Heard this share of the reply's estimated length: it counts as heard.
    static let heardShare = 0.85

    /// The text left to speak, or nil when (nearly) all of it was heard.
    static func remainingText(of text: String, heard: TimeInterval,
                              charactersPerSecond: Double = charactersPerSecond) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let heardCharacters = max(0, heard) * charactersPerSecond
        if heardCharacters >= Double(trimmed.count) * heardShare { return nil }
        let cut = Int(heardCharacters)
        guard cut > 0 else { return trimmed }

        // Back to the start of the sentence the cut falls in.
        let chars = Array(trimmed)
        var start = min(cut, chars.count)
        while start > 0 {
            let before = chars[start - 1]
            if before == "\n" { break }
            if ".!?".contains(before), start < chars.count, chars[start].isWhitespace { break }
            start -= 1
        }
        let rest = String(chars[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : rest
    }
}

/// Plays one reply's streamed Reply voice and says how it ended, so the caller
/// can speak with the phone's own voice whatever was not heard: the whole text
/// when the stream couldn't start, failed or ended before its first audio, or
/// stayed silent for `startTimeout`; the rest of it when the stream broke
/// before most of the reply had played. Never silent (issue #51).
@MainActor
final class StreamedReply {
    enum Outcome: Equatable {
        /// The reply was heard.
        case played
        /// Not (all) heard: the caller speaks this text with the phone's own voice.
        case speakInOwnVoice(String)
        /// `stop()` was called, or a newer reply replaced this one.
        case stopped
    }

    /// How long to wait for the first audio before giving up on the stream.
    /// Longer than the server's two model attempts (4 s each, voice.ts).
    let startTimeout: TimeInterval

    private let stream: VoiceStream
    private var started = false
    private var text = ""
    private var completion: ((Outcome) -> Void)?
    private var startTimer: Timer?
    /// Bumped on every play, so a late event of an older reply is ignored.
    private var generation = 0

    init(stream: VoiceStream, startTimeout: TimeInterval = 10) {
        self.stream = stream
        self.startTimeout = startTimeout
    }

    var isPlaying: Bool { completion != nil }

    /// Streams `url`, the Reply voice of `text`.
    func play(url: URL, headers: [String: String], text: String,
              completion: @escaping (Outcome) -> Void) {
        // A new reply ends the one still playing.
        if self.completion != nil { stream.stop() }
        finish(.stopped)
        generation += 1
        let current = generation
        started = false
        self.text = text
        self.completion = completion

        startTimer = Timer.scheduledTimer(withTimeInterval: startTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, current == self.generation, !self.started, self.completion != nil else { return }
                print("[StreamedReply] No audio after \(self.startTimeout)s")
                self.stream.stop()
                self.finish(.speakInOwnVoice(self.text))
            }
        }

        do {
            try stream.start(url: url, headers: headers) { [weak self] event in
                guard let self, current == self.generation, self.completion != nil else { return }
                switch event {
                case .started:
                    self.started = true
                    self.startTimer?.invalidate()
                    self.startTimer = nil
                case .ended:
                    self.finish(self.started ? .played : .speakInOwnVoice(self.text))
                case .failed(let heard):
                    self.stream.stop()
                    // "Started" alone proves nothing: what counts is how much played.
                    let rest = ReplyFallback.remainingText(of: self.text, heard: self.started ? heard : 0)
                    print("[StreamedReply] Stream broke after \(String(format: "%.1f", heard)) s of audio"
                          + (rest == nil ? ", reply heard" : ", the phone says the rest"))
                    self.finish(rest.map { .speakInOwnVoice($0) } ?? .played)
                }
            }
        } catch {
            print("[StreamedReply] Stream couldn't start: \(error.localizedDescription)")
            finish(.speakInOwnVoice(text))
        }
    }

    func stop() {
        guard completion != nil else { return }
        stream.stop()
        finish(.stopped)
    }

    private func finish(_ outcome: Outcome) {
        startTimer?.invalidate()
        startTimer = nil
        guard let completion else { return }
        self.completion = nil
        completion(outcome)
    }
}
