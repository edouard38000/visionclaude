import AVFoundation
import AudioStreaming
import os

/// Plays the Reply voice while it is still arriving from the channel server's
/// /voice/<id> route (spec #2, ticket #7), with dimitris-c/AudioStreaming (MIT).
/// StreamedReply drives it and falls back to the phone's own voice when it
/// reports no audio.
///
/// It plays on the app's one audio session (AudioSessionPolicy.replyPlayback):
/// it no longer switches the category to `.playback`, which rerouted glasses on
/// their HFP route and ended the session that keeps the app running in the
/// background (issue #51).
@MainActor
final class StreamedVoicePlayer: NSObject, VoiceStream {
    static let shared = StreamedVoicePlayer()

    private let player = AudioPlayer()
    private var currentURL: URL?
    private var events: (@MainActor (VoiceStreamEvent) -> Void)?
    /// Bumped on every start, so an error raised for an older reply is ignored.
    /// Locked because AudioStreaming may call the delegate off the main thread.
    private nonisolated let generation = OSAllocatedUnfairLock(initialState: 0)

    override init() {
        super.init()
        player.delegate = self
    }

    func start(url: URL, headers: [String: String],
               events: @escaping @MainActor (VoiceStreamEvent) -> Void) throws {
        // A new reply ends the one still playing; stopping it first keeps the old
        // stream's late errors from landing on the new one.
        stop()
        try AudioSessionManager.shared.activateForPlayback()
        generation.withLock { $0 += 1 }
        currentURL = url
        self.events = events
        print("[StreamedVoice] Streaming \(url.scheme ?? "?")://\(url.host ?? "?")\(url.port.map { ":\($0)" } ?? "")\(url.path)")
        player.play(url: url, headers: headers)
    }

    func stop() {
        guard events != nil else { return }
        events = nil
        currentURL = nil
        player.stop()
    }

    private func send(_ event: VoiceStreamEvent) {
        guard let events else { return }
        if event != .started {
            self.events = nil
            currentURL = nil
            if case .failed = event { player.stop() }
        }
        events(event)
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
            print("[StreamedVoice] First audio playing")
            self.send(.started)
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
            print("[StreamedVoice] Finished (\(stopReason), \(String(format: "%.1f", progress)) s)")
            self.send(stopReason == .error ? .failed(heard: progress) : .ended)
        }
    }

    nonisolated func audioPlayerUnexpectedError(player: AudioPlayer, error: AudioPlayerError) {
        // The error carries no entry id: tie it to the reply playing when it was raised.
        let raisedFor = generation.withLock { $0 }
        Task { @MainActor in
            guard raisedFor == self.generation.withLock({ $0 }) else { return }
            // How much audio had played: "first audio" alone may be nothing heard.
            let heard = self.player.progress
            print("[StreamedVoice] Error after \(String(format: "%.1f", heard)) s of audio: \(error.localizedDescription)")
            self.send(.failed(heard: heard))
        }
    }

    nonisolated func audioPlayerDidFinishBuffering(player: AudioPlayer, with entryId: AudioEntryId) {}
    nonisolated func audioPlayerStateChanged(player: AudioPlayer, with newState: AudioPlayerState, previous: AudioPlayerState) {}
    nonisolated func audioPlayerDidCancel(player: AudioPlayer, queuedItems: [AudioEntryId]) {}
    nonisolated func audioPlayerDidReadMetadata(player: AudioPlayer, metadata: [String: String]) {}
}
