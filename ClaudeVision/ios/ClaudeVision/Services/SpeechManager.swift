import Foundation
import Speech
import AVFoundation

// MARK: - ElevenLabs Voice Directory

struct ElevenLabsVoice: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let description: String
    let gender: String

    var icon: String {
        gender == "female" ? "person.crop.circle.fill" : "person.crop.circle"
    }

    static let allVoices: [ElevenLabsVoice] = [
        ElevenLabsVoice(id: "21m00Tcm4TlvDq8ikWAM", name: "Rachel", description: "Calm & warm", gender: "female"),
        ElevenLabsVoice(id: "29vD33N1CtxCmqQRPOHJ", name: "Drew", description: "Well-rounded", gender: "male"),
        ElevenLabsVoice(id: "2EiwWnXFnvU5JabPnv8n", name: "Clyde", description: "Deep & strong", gender: "male"),
        ElevenLabsVoice(id: "5Q0t7uMcjvnagumLfvZi", name: "Paul", description: "Ground news", gender: "male"),
        ElevenLabsVoice(id: "AZnzlk1XvdvUeBnXmlld", name: "Domi", description: "Assertive", gender: "female"),
        ElevenLabsVoice(id: "CYw3kZ02Hs0563khs1Fj", name: "Dave", description: "British conversational", gender: "male"),
        ElevenLabsVoice(id: "D38z5RcWu1voky8WS1ja", name: "Fin", description: "Irish", gender: "male"),
        ElevenLabsVoice(id: "EXAVITQu4vr4xnSDxMaL", name: "Sarah", description: "Soft & young", gender: "female"),
        ElevenLabsVoice(id: "ErXwobaYiN019PkySvjV", name: "Antoni", description: "Well-rounded", gender: "male"),
        ElevenLabsVoice(id: "MF3mGyEYCl7XYWbV9V6O", name: "Elli", description: "Young & emotional", gender: "female"),
    ]

    static func voice(for id: String) -> ElevenLabsVoice {
        allVoices.first { $0.id == id } ?? allVoices[0]
    }
}

// MARK: - ElevenLabs REST TTS Client (no package dependency)

class ElevenLabsTTSClient {
    private let apiKey: String
    private let session = URLSession.shared

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    /// Synthesize with optimized latency settings
    func synthesize(text: String, voiceId: String) async throws -> Data {
        // Use streaming endpoint for lower time-to-first-byte
        let url = URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(voiceId)/stream")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.timeoutInterval = 15

        let body: [String: Any] = [
            "text": text,
            // Flash model — ~75% faster than multilingual_v2, still high quality
            "model_id": "eleven_flash_v2_5",
            "voice_settings": [
                "stability": 0.5,
                "similarity_boost": 0.75,
                "style": 0.0,
                "use_speaker_boost": true
            ],
            // Optimize for low latency
            "optimize_streaming_latency": 3
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let errorBody = String(data: data, encoding: .utf8) ?? "unknown"
            throw NSError(domain: "ElevenLabs", code: statusCode,
                         userInfo: [NSLocalizedDescriptionKey: "ElevenLabs API error \(statusCode): \(errorBody)"])
        }

        return data
    }
}

// MARK: - Audio Player for MP3 data

class AudioDataPlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = AudioDataPlayer()
    private var player: AVAudioPlayer?
    private var completion: (() -> Void)?

    func play(data: Data, completion: @escaping () -> Void) {
        self.completion = completion

        do {
            // The app's one session: no switch to .playback (issue #51).
            try AudioSessionManager.shared.activateForPlayback()

            player = try AVAudioPlayer(data: data)
            player?.delegate = self
            player?.play()
        } catch {
            print("[AudioPlayer] Error: \(error)")
            completion()
        }
    }

    func stop() {
        player?.stop()
        player = nil
        completion?()
        completion = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.completion?()
            self.completion = nil
        }
    }
}

// MARK: - Speech Manager

/// Speech in and out: speech-to-text (SpeechToText, from the iOS mic or the
/// glasses' PCM) and the voice that speaks replies on the phone.
@MainActor
class SpeechManager: NSObject, ObservableObject, PhoneVoice {
    // STT state (mirrored from SpeechToText)
    @Published private(set) var transcribedText: String = ""
    @Published private(set) var isListening: Bool = false
    @Published private(set) var isRecordingVoiceprint = false
    @Published var isSpeaking: Bool = false

    let speechToText: SpeechToText

    // TTS — ElevenLabs (direct REST, no package)
    private var elevenLabsClient: ElevenLabsTTSClient?
    private var elevenLabsVoiceId: String = "21m00Tcm4TlvDq8ikWAM" // Rachel default

    // Fallback TTS — Apple (if no ElevenLabs key)
    private let appleSynthesizer = AVSpeechSynthesizer()

    /// The Reply voice streamed from the channel server, with its fallback.
    private let streamedReply: StreamedReply

    /// The Reply voice playing on the glasses' own speaker, if any.
    private var glassesPlayback: Task<Void, Never>?

    /// An Utterance ended: its text, and its mic audio when `collectsUtteranceAudio` is on.
    var onSpeechPause: ((String, UtteranceAudio?) -> Void)? {
        get { speechToText.onUtterance }
        set { speechToText.onUtterance = newValue }
    }
    var onSpeechFinished: (() -> Void)?

    /// Owner-only listening: keep each Utterance's audio for the owner check.
    var collectsUtteranceAudio: Bool {
        get { speechToText.collectsUtteranceAudio }
        set { speechToText.collectsUtteranceAudio = newValue }
    }

    init(speechToText: SpeechToText? = nil, voiceStream: VoiceStream? = nil) {
        self.speechToText = speechToText
            ?? SpeechToText(recognizer: AppleSpeechRecognizer(isOnline: { InternetMonitor.shared.isOnline }))
        self.streamedReply = StreamedReply(stream: voiceStream ?? StreamedVoicePlayer.shared)
        super.init()
        appleSynthesizer.delegate = self
        self.speechToText.$transcribedText.assign(to: &$transcribedText)
        self.speechToText.$isListening.assign(to: &$isListening)
        self.speechToText.$isRecordingVoiceprint.assign(to: &$isRecordingVoiceprint)
    }

    // MARK: - Configuration

    func configureElevenLabs(apiKey: String, voiceId: String? = nil) {
        if !apiKey.isEmpty {
            elevenLabsClient = ElevenLabsTTSClient(apiKey: apiKey)
            if let voiceId { elevenLabsVoiceId = voiceId }
            let voice = ElevenLabsVoice.voice(for: elevenLabsVoiceId)
            print("[Speech] ElevenLabs TTS configured (voice: \(voice.name))")
        } else {
            elevenLabsClient = nil
            // Only replies without a channel voice URL use this (gateway and
            // phone-only Brains); the channel's Reply voice comes from the server's key.
            print("[Speech] No ElevenLabs key on the phone: replies without a channel voice use the phone's own voice")
        }
    }

    func setVoice(_ voiceId: String) {
        elevenLabsVoiceId = voiceId
        let voice = ElevenLabsVoice.voice(for: voiceId)
        print("[Speech] Voice changed to: \(voice.name)")
    }

    func setPauseThreshold(_ threshold: TimeInterval) {
        speechToText.pauseThreshold = threshold
    }

    // MARK: - Authorization

    func requestAuthorization() async -> Bool {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        return status == .authorized
    }

    // MARK: - STT

    /// Listens on `mic`: the iOS audio route, or the glasses' own PCM stream.
    func startListening(from mic: MicInput = .audioRoute) throws {
        // Stop any current speech first, then wait for audio session to settle
        if isSpeaking {
            stopSpeaking()
            // Give audio session time to transition before reconfiguring
            Thread.sleep(forTimeInterval: 0.15)
        }
        speechToText.stopListening()
        // Reconfigure audio session for recording (and the reply's route)
        try? AudioSessionManager.shared.configureForVoiceChat()
        try speechToText.startListening(from: mic)
    }

    func stopListening() {
        speechToText.stopListening()
    }

    /// Turns the mic fully off: the session ended, the wearer muted it, or it
    /// was only on for a Voiceprint reading. stopListening keeps it running so
    /// the next turn can listen with the phone locked.
    func releaseMic() {
        speechToText.stopListening()
        speechToText.turnMicOff()
    }

    // MARK: - Voiceprint recording (Owner-only listening)

    /// Records the owner's reading through the same audio session, route and
    /// input as live listening, without speech-to-text.
    func startVoiceprintRecording(from mic: MicInput = .audioRoute) throws {
        if isSpeaking { stopSpeaking() }
        speechToText.stopListening()
        try AudioSessionManager.shared.configureForVoiceChat()
        try speechToText.startVoiceprintRecording(from: mic)
    }

    /// Stops the reading and returns its audio.
    func stopVoiceprintRecording() -> UtteranceAudio {
        speechToText.stopVoiceprintRecording()
    }

    // MARK: - TTS

    func speak(_ text: String) {
        isSpeaking = true

        if let client = elevenLabsClient {
            speakWithElevenLabs(client, text: text)
        } else {
            speakWithApple(text)
        }
    }

    func speakInOwnVoice(_ text: String) {
        stopSpeaking()
        isSpeaking = true
        speakWithApple(text)
    }

    func stopSpeaking() {
        glassesPlayback?.cancel()
        glassesPlayback = nil
        streamedReply.stop()
        AudioDataPlayer.shared.stop()
        appleSynthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
    }

    /// Speaks a reply in the Reply voice streamed from the channel server
    /// (channel mode), playing it as it arrives. The phone's own voice says
    /// whatever wasn't heard: all of it when the stream never starts, the rest
    /// when it breaks early (StreamedReply). `isSpeaking` turns false at the end.
    func playStreamedVoice(url: URL, headers: [String: String], fallbackText: String) {
        isSpeaking = true
        streamedReply.play(url: url, headers: headers, text: fallbackText) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .played:
                print("[Speech] Reply voice finished")
                self.isSpeaking = false
            case .speakInOwnVoice(let text):
                let all = text.count >= fallbackText.trimmingCharacters(in: .whitespacesAndNewlines).count
                print(all ? "[Speech] Reply voice unavailable, using the phone's own voice"
                          : "[Speech] Reply voice broke, the phone's own voice says the rest")
                self.speakWithApple(text)
            case .stopped:
                break // stopSpeaking() or a newer reply owns isSpeaking
            }
        }
    }

    /// Plays the Reply voice on the glasses' own speaker (`play`), as the
    /// current speech; speaks `fallbackText` on the phone if it fails.
    /// `stopSpeaking()` cancels it.
    func playOnGlasses(fallbackText: String, _ play: @escaping @MainActor () async throws -> Void) {
        stopSpeaking()
        isSpeaking = true
        glassesPlayback = Task { @MainActor [weak self] in
            do {
                try await play()
                guard !Task.isCancelled else { return }
                print("[Speech] Reply voice finished on the glasses")
                self?.glassesPlayback = nil
                self?.isSpeaking = false
            } catch {
                guard !Task.isCancelled else { return }
                print("[Speech] Glasses speaker failed (\(error.localizedDescription)), using the phone's own voice")
                self?.glassesPlayback = nil
                self?.speakWithApple(fallbackText)
            }
        }
    }

    private func speakWithElevenLabs(_ client: ElevenLabsTTSClient, text: String) {
        Task {
            do {
                let voiceName = ElevenLabsVoice.voice(for: elevenLabsVoiceId).name
                print("[Speech] ElevenLabs: synthesizing (voice: \(voiceName))...")
                let audioData = try await client.synthesize(text: text, voiceId: elevenLabsVoiceId)
                print("[Speech] ElevenLabs: received \(audioData.count) bytes, playing...")

                AudioDataPlayer.shared.play(data: audioData) { [weak self] in
                    Task { @MainActor in
                        self?.isSpeaking = false
                        self?.onSpeechFinished?()
                        print("[Speech] ElevenLabs playback finished")
                    }
                }
            } catch {
                print("[Speech] ElevenLabs error: \(error.localizedDescription)")
                print("[Speech] Falling back to Apple TTS...")
                speakWithApple(text)
            }
        }
    }

    private func speakWithApple(_ text: String) {
        // The voice session must be active, or the phone's own voice is silent.
        do {
            try AudioSessionManager.shared.activateForPlayback()
        } catch {
            print("[Speech] Audio session for the phone's voice: \(error.localizedDescription)")
        }
        print("[Speech] Phone's own voice speaking")
        let utterance = AVSpeechUtterance(string: text)
        let language = SpeechLanguage.phone.voice
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate

        if let premiumVoice = AVSpeechSynthesisVoice.speechVoices().first(where: {
            $0.language == language && $0.quality == .enhanced
        }) {
            utterance.voice = premiumVoice
        }

        appleSynthesizer.speak(utterance)
    }
}

// MARK: - AVSpeechSynthesizerDelegate (Apple TTS fallback)

extension SpeechManager: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
            self.onSpeechFinished?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
}
