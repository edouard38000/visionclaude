import AVFoundation
import AudioStreaming
import os

/// Plays the Reply voice while it is still arriving from the channel server's
/// /voice/<id> route (spec #2, ticket #7), with dimitris-c/AudioStreaming (MIT).
/// Tells the caller how it ended, so a reply whose audio never started (server
/// answered 502, network error, nothing within `startTimeout`) can be spoken
/// with the phone's own voice instead.
@MainActor
final class StreamedVoicePlayer: NSObject {
    enum Outcome {
        /// Audio played (to the end, or until the stream broke after starting).
        case played
        /// No audio ever played: the caller should use the phone's own voice.
        case failed
        /// `stop()` was called.
        case stopped
    }

    static let shared = StreamedVoicePlayer()

    /// How long to wait for the first audio before giving up on the stream.
    /// Longer than the server's two model attempts (4 s each, voice.ts).
    var startTimeout: TimeInterval = 10

    private let player = AudioPlayer()
    private var currentURL: URL?
    private var started = false
    private var completion: ((Outcome) -> Void)?
    private var startTimer: Timer?
    /// Bumped on every play, so an error raised for an older reply is ignored.
    /// Locked because AudioStreaming may call the delegate off the main thread.
    private nonisolated let generation = OSAllocatedUnfairLock(initialState: 0)

    override init() {
        super.init()
        player.delegate = self
    }

    func play(url: URL, headers: [String: String], completion: @escaping (Outcome) -> Void) {
        // A new reply ends the one still playing; stopping it first keeps the old
        // stream's late errors from landing on the new one.
        if self.completion != nil { player.stop() }
        finish(.stopped)
        generation.withLock { $0 += 1 }
        currentURL = url
        started = false
        self.completion = completion

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            print("[StreamedVoice] Audio session error: \(error)")
            finish(.failed)
            return
        }

        startTimer = Timer.scheduledTimer(withTimeInterval: startTimeout, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.started, self.completion != nil else { return }
                print("[StreamedVoice] No audio after \(self.startTimeout)s")
                self.player.stop()
                self.finish(.failed)
            }
        }
        print("[StreamedVoice] Streaming \(url.path)")
        player.play(url: url, headers: headers)
    }

    func stop() {
        guard completion != nil else { return }
        player.stop()
        finish(.stopped)
    }

    private func finish(_ outcome: Outcome) {
        startTimer?.invalidate()
        startTimer = nil
        guard let completion else { return }
        self.completion = nil
        currentURL = nil
        completion(outcome)
    }

    /// Whether a delegate call is about the reply now playing (not an older one).
    private func isCurrent(_ entryId: AudioEntryId) -> Bool {
        entryId.id == currentURL?.absoluteString
    }
}

extension StreamedVoicePlayer: AudioPlayerDelegate {
    nonisolated func audioPlayerDidStartPlaying(player: AudioPlayer, with entryId: AudioEntryId) {
        Task { @MainActor in
            guard self.isCurrent(entryId) else { return }
            self.started = true
            self.startTimer?.invalidate()
            self.startTimer = nil
            print("[StreamedVoice] First audio playing")
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(
        player: AudioPlayer,
        entryId: AudioEntryId,
        stopReason: AudioPlayerStopReason,
        progress: Double,
        duration: Double
    ) {
        Task { @MainActor in
            guard self.isCurrent(entryId) else { return }
            self.finish(self.started ? .played : .failed)
        }
    }

    nonisolated func audioPlayerUnexpectedError(player: AudioPlayer, error: AudioPlayerError) {
        // The error carries no entry id: tie it to the reply playing when it was raised.
        let raisedFor = generation.withLock { $0 }
        Task { @MainActor in
            guard self.completion != nil, raisedFor == self.generation.withLock({ $0 }) else { return }
            print("[StreamedVoice] Error: \(error.localizedDescription)")
            self.player.stop()
            self.finish(self.started ? .played : .failed)
        }
    }

    nonisolated func audioPlayerDidFinishBuffering(player: AudioPlayer, with entryId: AudioEntryId) {}
    nonisolated func audioPlayerStateChanged(player: AudioPlayer, with newState: AudioPlayerState, previous: AudioPlayerState) {}
    nonisolated func audioPlayerDidCancel(player: AudioPlayer, queuedItems: [AudioEntryId]) {}
    nonisolated func audioPlayerDidReadMetadata(player: AudioPlayer, metadata: [String: String]) {}
}
