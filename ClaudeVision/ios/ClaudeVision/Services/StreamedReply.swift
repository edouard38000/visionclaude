import Foundation

/// What a voice stream reports while it plays.
enum VoiceStreamEvent: Equatable {
    /// The first audio is audible.
    case started
    /// The stream ended (to its end, or broken after it started).
    case ended
    /// The stream broke: HTTP error, network error (ATS included), bad audio.
    case failed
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

/// Plays one reply's streamed Reply voice and says how it ended, so the caller
/// can speak the text with the phone's own voice whenever nothing was heard:
/// the stream couldn't start, failed before its first audio, ended without
/// any, or stayed silent for `startTimeout`. Never silent (issue #51).
@MainActor
final class StreamedReply {
    enum Outcome: Equatable {
        /// Audio was heard.
        case played
        /// Nothing was heard: the caller speaks the text itself.
        case failed
        /// `stop()` was called, or a newer reply replaced this one.
        case stopped
    }

    /// How long to wait for the first audio before giving up on the stream.
    /// Longer than the server's two model attempts (4 s each, voice.ts).
    let startTimeout: TimeInterval

    private let stream: VoiceStream
    private var started = false
    private var completion: ((Outcome) -> Void)?
    private var startTimer: Timer?
    /// Bumped on every play, so a late event of an older reply is ignored.
    private var generation = 0

    init(stream: VoiceStream, startTimeout: TimeInterval = 10) {
        self.stream = stream
        self.startTimeout = startTimeout
    }

    var isPlaying: Bool { completion != nil }

    func play(url: URL, headers: [String: String], completion: @escaping (Outcome) -> Void) {
        // A new reply ends the one still playing.
        if self.completion != nil { stream.stop() }
        finish(.stopped)
        generation += 1
        let current = generation
        started = false
        self.completion = completion

        startTimer = Timer.scheduledTimer(withTimeInterval: startTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, current == self.generation, !self.started, self.completion != nil else { return }
                print("[StreamedReply] No audio after \(self.startTimeout)s")
                self.stream.stop()
                self.finish(.failed)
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
                case .ended, .failed:
                    if event == .failed { self.stream.stop() }
                    self.finish(self.started ? .played : .failed)
                }
            }
        } catch {
            print("[StreamedReply] Stream couldn't start: \(error.localizedDescription)")
            finish(.failed)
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
