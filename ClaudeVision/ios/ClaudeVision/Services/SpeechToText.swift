import AVFoundation
import Foundation
import Speech

/// Where speech-to-text gets its audio.
enum MicInput {
    /// The iOS audio route: the phone's mic, or a Bluetooth HFP headset such as glasses.
    case audioRoute
    /// Mono Float32 PCM sent by the glasses themselves (see `Glasses.micBuffers()`).
    case pcm(AsyncStream<AVAudioPCMBuffer>)
}

/// One recognition result.
struct RecognizedSpeech: Equatable {
    var text: String
    var spans: [SpeechSpan]
    var isFinal: Bool
}

/// One running recognition: audio goes in with `append` (from any thread).
protocol SpeechRecognition: AnyObject, Sendable {
    func append(_ buffer: AVAudioPCMBuffer)
    /// No more audio: the recognizer gives its final result.
    func endAudio()
    func cancel()
}

/// Starts recognitions. Results and errors may arrive on any thread.
protocol SpeechRecognizer {
    func start(onResult: @escaping @Sendable (RecognizedSpeech) -> Void,
               onError: @escaping @Sendable () -> Void) -> SpeechRecognition?
}

/// Where one recognition runs (offline path, #31).
enum SpeechRecognitionPlan: Equatable {
    /// On the phone: `requiresOnDeviceRecognition`, nothing leaves the phone.
    case onDevice
    /// Apple's servers: only online, on a phone without the on-device model.
    case server
    /// Offline on a phone without the on-device model: no recognition can run.
    case unavailable

    /// On-device whenever the phone supports it; with no internet, on-device
    /// is required, since a server recognition would only fail.
    static func choose(online: Bool, supportsOnDevice: Bool) -> SpeechRecognitionPlan {
        if supportsOnDevice { return .onDevice }
        return online ? .server : .unavailable
    }

    var requiresOnDeviceRecognition: Bool { self == .onDevice }
}

/// The language the app hears and speaks: the phone's, or English when Apple
/// can't both hear and speak it. The two can differ in region: Belgian French
/// is heard as such, and spoken by a voice from France.
struct SpeechLanguage: Equatable {
    let recognizer: String
    let voice: String

    static let english = SpeechLanguage(recognizer: "en-US", voice: "en-US")

    /// From the phone's own list of languages: `Locale.current` says English
    /// here, the only language of the app's texts.
    static let phone = choose(
        phone: Locale.preferredLanguages.first ?? "en-US",
        recognizers: SFSpeechRecognizer.supportedLocales().map(\.identifier),
        voices: AVSpeechSynthesisVoice.speechVoices().map(\.language)
    )

    static func choose(phone: String, recognizers: [String], voices: [String]) -> SpeechLanguage {
        func closest(in available: [String]) -> String {
            Bundle.preferredLocalizations(from: available, forPreferences: [phone, "en-US"]).first ?? "en-US"
        }
        let choice = SpeechLanguage(recognizer: closest(in: recognizers), voice: closest(in: voices))
        // One of them fell back to English, the other didn't: English for both.
        return choice.recognizer.hasPrefix("en") == choice.voice.hasPrefix("en") ? choice : english
    }
}

/// Apple Speech, in the phone's language: on-device when the phone supports it,
/// and always with no internet (`isOnline`, read when each recognition starts).
struct AppleSpeechRecognizer: SpeechRecognizer {
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: SpeechLanguage.phone.recognizer))
    private let isOnline: @Sendable () -> Bool

    init(isOnline: @escaping @Sendable () -> Bool = { true }) {
        self.isOnline = isOnline
    }

    func start(onResult: @escaping @Sendable (RecognizedSpeech) -> Void,
               onError: @escaping @Sendable () -> Void) -> SpeechRecognition? {
        guard let recognizer else { return nil }
        let plan = SpeechRecognitionPlan.choose(online: isOnline(),
                                                supportsOnDevice: recognizer.supportsOnDeviceRecognition)
        guard plan != .unavailable else {
            print("[Speech] No internet and no on-device recognition on this phone")
            return nil
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = plan.requiresOnDeviceRecognition
        let task = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                onResult(RecognizedSpeech(
                    text: result.bestTranscription.formattedString,
                    spans: result.bestTranscription.segments.map { SpeechSpan(start: $0.timestamp, duration: $0.duration) },
                    isFinal: result.isFinal
                ))
            }
            if error != nil { onError() }
        }
        return Recognition(request: request, task: task)
    }

    private final class Recognition: SpeechRecognition, @unchecked Sendable {
        let request: SFSpeechAudioBufferRecognitionRequest
        let task: SFSpeechRecognitionTask

        init(request: SFSpeechAudioBufferRecognitionRequest, task: SFSpeechRecognitionTask) {
            self.request = request
            self.task = task
        }

        func append(_ buffer: AVAudioPCMBuffer) { request.append(buffer) }
        func endAudio() { request.endAudio() }
        func cancel() { task.cancel() }
    }
}

/// Where the running mic's sound goes; nil between turns. The tap calls it
/// on the audio thread.
private final class AudioSink: @unchecked Sendable {
    private let lock = NSLock()
    private var target: ((AVAudioPCMBuffer) -> Void)?
    func set(_ target: ((AVAudioPCMBuffer) -> Void)?) {
        lock.lock(); self.target = target; lock.unlock()
    }
    func send(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); let target = self.target; lock.unlock()
        target?(buffer)
    }
}

/// Speech-to-text: turns mic audio (the iOS audio route, or PCM from the
/// glasses) into Utterances, ending one at a pause or at the recognizer's final
/// result. Also records the Voiceprint reading through the same input.
@MainActor
final class SpeechToText: ObservableObject {
    @Published private(set) var transcribedText: String = ""
    @Published private(set) var isListening: Bool = false
    @Published private(set) var isRecordingVoiceprint = false

    /// An Utterance ended: its text, and its mic audio when `collectsUtteranceAudio` is on.
    var onUtterance: ((String, UtteranceAudio?) -> Void)?
    /// Owner-only listening: the input that feeds speech-to-text also keeps the
    /// Utterance's audio for the owner check.
    var collectsUtteranceAudio = false
    var pauseThreshold: TimeInterval = 1.5

    private let recognizer: SpeechRecognizer
    private let audioRouteMic: AudioRouteMic
    private var recognition: SpeechRecognition?
    private var listenPump: Task<Void, Never>?
    private var voiceprintPump: Task<Void, Never>?

    private var silenceTimer: Timer?
    /// Whether the current listening session collects audio (fixed when it starts).
    private var sessionCollectsAudio = false
    /// Bumped on every start/stop so late recognizer callbacks of an old session are ignored.
    private var listenGeneration = 0
    /// Word timings of the latest recognition result, for trimming the Utterance audio.
    private var speechSpans: [SpeechSpan] = []
    private let utteranceAudio = UtteranceAudioBuffer(maxSeconds: 30)
    private let voiceprintAudio = UtteranceAudioBuffer(maxSeconds: 45)

    init(recognizer: SpeechRecognizer = AppleSpeechRecognizer(), audioRouteMic: AudioRouteMic? = nil) {
        self.recognizer = recognizer
        self.audioRouteMic = audioRouteMic ?? EngineMic()
    }

    // MARK: Listening

    func startListening(from mic: MicInput) throws {
        stopListening()

        utteranceAudio.reset()
        speechSpans = []
        sessionCollectsAudio = collectsUtteranceAudio
        let audioBuffer = sessionCollectsAudio ? utteranceAudio : nil

        listenGeneration += 1
        let generation = listenGeneration
        guard let recognition = recognizer.start(
            onResult: { [weak self] result in
                Task { @MainActor in self?.handle(result, generation: generation) }
            },
            onError: { [weak self] in
                Task { @MainActor in
                    guard let self, generation == self.listenGeneration, self.isListening else { return }
                    self.stopListening()
                }
            }
        ) else {
            throw NSError(domain: "SpeechToText", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Speech recognition unavailable"])
        }
        self.recognition = recognition

        do {
            switch mic {
            case .audioRoute:
                try audioRouteMic.start { buffer in
                    recognition.append(buffer)
                    audioBuffer?.append(buffer)
                }
            case .pcm(let stream):
                listenPump = Task.detached(priority: .userInitiated) {
                    for await buffer in stream {
                        recognition.append(buffer)
                        audioBuffer?.append(buffer)
                    }
                    // The glasses stopped sending: the recognizer gives its final result.
                    if !Task.isCancelled { recognition.endAudio() }
                }
            }
        } catch {
            recognition.cancel()
            self.recognition = nil
            throw error
        }

        isListening = true
        transcribedText = ""
    }

    func stopListening() {
        listenGeneration += 1
        silenceTimer?.invalidate()
        silenceTimer = nil
        listenPump?.cancel()
        listenPump = nil
        // The Voiceprint reading uses the same mic: leave it running.
        if !isRecordingVoiceprint { audioRouteMic.pause() }
        recognition?.endAudio()
        recognition?.cancel()
        recognition = nil
        isListening = false
    }

    private func handle(_ result: RecognizedSpeech, generation: Int) {
        guard generation == listenGeneration, isListening else { return }
        transcribedText = result.text
        speechSpans = result.spans
        resetSilenceTimer()
        if result.isFinal { endUtterance() }
    }

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: pauseThreshold, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.endUtterance() }
        }
    }

    private func endUtterance() {
        let text = transcribedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        stopListening()
        var audio = sessionCollectsAudio ? utteranceAudio.snapshot() : nil
        audio?.speech = speechSpans
        onUtterance?(text, audio)
    }

    // MARK: Voiceprint reading (Owner-only listening)

    /// Records the owner's reading through the same input as live listening,
    /// without speech-to-text. A second start while one runs does nothing.
    func startVoiceprintRecording(from mic: MicInput) throws {
        guard !isRecordingVoiceprint else { return }
        stopListening()
        let buffer = voiceprintAudio
        buffer.reset()
        switch mic {
        case .audioRoute:
            try audioRouteMic.start { pcm in buffer.append(pcm) }
        case .pcm(let stream):
            voiceprintPump = Task.detached(priority: .userInitiated) {
                for await pcm in stream { buffer.append(pcm) }
            }
        }
        isRecordingVoiceprint = true
    }

    /// Stops the reading and returns its audio.
    func stopVoiceprintRecording() -> UtteranceAudio {
        if isRecordingVoiceprint {
            voiceprintPump?.cancel()
            voiceprintPump = nil
            audioRouteMic.pause()
            isRecordingVoiceprint = false
        }
        let audio = voiceprintAudio.snapshot()
        voiceprintAudio.clear()
        return audio
    }

    /// Really turns the mic off, unless a Voiceprint reading uses it. It can then
    /// only be turned back on with the app in the foreground.
    func turnMicOff() {
        if !isRecordingVoiceprint { audioRouteMic.turnOff() }
    }
}

// MARK: - iOS audio route

/// The mic of the iOS audio route (`MicInput.audioRoute`). It stays on between
/// turns: iOS refuses to START recording while the app is in the background or
/// the phone is locked (com.apple.coreaudio.avfaudio). Behind a protocol so the
/// tests can tell whether it is on without opening a real one.
@MainActor
protocol AudioRouteMic: AnyObject {
    /// Sends the mic's sound to `onBuffer`, on the audio thread, turning it on if it is off.
    func start(_ onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws
    /// Between turns: the mic keeps running, its sound goes nowhere.
    func pause()
    /// Really turns the mic off.
    func turnOff()
}

/// The real one: a tap on an AVAudioEngine's input.
@MainActor
private final class EngineMic: AudioRouteMic {
    private let audioEngine = AVAudioEngine()
    private var tapInstalled = false
    private var tapFormat: AVAudioFormat?
    private let sink = AudioSink()

    func start(_ onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
        let inputNode = audioEngine.inputNode
        // Still running from the last turn on the same route: just point it at
        // the new listener.
        let current = inputNode.outputFormat(forBus: 0)
        if tapInstalled, audioEngine.isRunning, let tapFormat,
           tapFormat.sampleRate == current.sampleRate, tapFormat.channelCount == current.channelCount {
            sink.set(onBuffer)
            return
        }
        // Reset to pick up the current route (iPhone mic vs Bluetooth).
        // A second tap on the input node crashes: drop the old one first.
        turnOff()
        audioEngine.reset()
        // The node's ACTUAL format adapts to the active route
        // (iPhone mic = 48 kHz, Bluetooth HFP = 16 kHz).
        let format = inputNode.outputFormat(forBus: 0)
        // Zero channels happens during route transitions.
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw NSError(domain: "SpeechToText", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Audio input not ready — try again"])
        }
        sink.set(onBuffer)
        let sink = self.sink
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in sink.send(buffer) }
        tapInstalled = true
        tapFormat = format
        audioEngine.prepare()
        try audioEngine.start()
    }

    func pause() {
        sink.set(nil)
    }

    func turnOff() {
        sink.set(nil)
        guard tapInstalled else { return }
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        tapInstalled = false
        tapFormat = nil
    }
}
