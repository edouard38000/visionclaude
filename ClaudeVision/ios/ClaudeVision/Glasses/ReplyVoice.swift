import Foundation

/// The phone side of the Reply voice (SpeechManager in the app).
@MainActor
protocol PhoneVoice: AnyObject {
    /// Streams the Reply voice from the channel server on the iOS audio route.
    func playStreamedVoice(url: URL, headers: [String: String], fallbackText: String)
    /// Speaks text with the phone's own voice.
    func speak(_ text: String)
    /// Runs `play` (audio on the glasses' own speaker) as the current speech;
    /// speaks `fallbackText` on the phone if it throws.
    func playOnGlasses(fallbackText: String, _ play: @escaping @MainActor () async throws -> Void)
}

/// Sends the Reply voice to the active glasses' speaker, or to the phone when
/// the glasses play through the iOS audio route or have no speaker.
@MainActor
final class ReplyVoice {
    enum Route: Equatable {
        case glassesSpeaker
        case phone
    }

    static func route(for speaker: GlassesCapabilities.Speaker) -> Route {
        speaker == .device ? .glassesSpeaker : .phone
    }

    typealias Fetch = (URLRequest) async throws -> Data

    private let phone: PhoneVoice
    private let fetch: Fetch

    init(phone: PhoneVoice, fetch: @escaping Fetch = ReplyVoice.urlSessionFetch) {
        self.phone = phone
        self.fetch = fetch
    }

    /// Plays one reply: its streamed voice at `audioURL` when there is one,
    /// otherwise its text in the phone's own voice.
    func play(text: String, audioURL: URL?, headers: [String: String], on glasses: any Glasses) {
        guard let audioURL else {
            phone.speak(text)
            return
        }
        switch Self.route(for: glasses.capabilities.speaker) {
        case .phone:
            phone.playStreamedVoice(url: audioURL, headers: headers, fallbackText: text)
        case .glassesSpeaker:
            var request = URLRequest(url: audioURL)
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            let fetch = self.fetch
            phone.playOnGlasses(fallbackText: text) { [weak glasses] in
                let audio = try await fetch(request)
                guard let glasses else { throw GlassesError.notConnected }
                try await withTaskCancellationHandler {
                    try await glasses.play(audio: audio)
                } onCancel: {
                    Task { @MainActor in glasses.stopPlayback() }
                }
            }
        }
    }

    nonisolated static func urlSessionFetch(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
