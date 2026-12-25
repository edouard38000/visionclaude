import Foundation
import Combine
import SwiftUI
import UIKit

enum VoiceprintStatus: Equatable {
    case idle
    case recording
    case processing
    case failed(String)

    /// Shortest reading accepted for a Voiceprint.
    static let minimumSeconds: Double = 10
}

enum SessionState: String {
    case disconnected = "Disconnected"
    case idle = "Ready"
    case listening = "Listening"
    case thinking = "Thinking"
    case speaking = "Speaking"
}

@MainActor
class SessionViewModel: ObservableObject {
    @Published var state: SessionState = .disconnected
    @Published var transcript: [TranscriptMessage] = []
    @Published var currentTranscription: String = ""
    @Published var isConnected: Bool = false
    @Published var errorMessage: String?
    @Published var isProcessing: Bool = false
    @Published var connectionMode: ClaudeBridge.ConnectionMode = .channel

    // Brains (ticket #30): the one answering, those the gateway offers, and
    // which ones failed since the last Connect.
    @Published private(set) var activeBrain: BrainChoice = .claudeCode
    @Published private(set) var offeredBrains: [OfferedBrain] = []
    /// The gateway Brain answered its last message (gateway mode only).
    @Published private(set) var gatewayBrainOnline = false
    private var unreachableBrains = Set<BrainChoice>()

    /// The order the app falls back in: the chosen Brain first, phone-only last.
    var brainOrder: [BrainChoice] {
        BrainRouter.order(chosen: config.brain, saved: config.brainOrder, offered: offeredBrains)
    }

    /// The active Brain can answer now: the channel is up, or the gateway Brain answered.
    var brainOnline: Bool {
        switch activeBrain {
        case .claudeCode: return isConnected
        case .gateway: return gatewayBrainOnline
        case .phone: return phoneBrain.isReady
        }
    }

    @Published var config: ClaudeConfig {
        didSet {
            bridge.updateConfig(config)
            speechManager.configureElevenLabs(
                apiKey: config.elevenLabsAPIKey,
                voiceId: config.elevenLabsVoiceId
            )
            speechManager.setVoice(config.elevenLabsVoiceId)
            speechManager.setPauseThreshold(config.speechPauseThreshold)
            config.save()
        }
    }

    // Glasses (ticket #16): every camera source, the phone's included, behind one interface
    let allGlasses: [any Glasses]
    @Published private(set) var activeGlassesID: String
    @Published private(set) var glassesStatus: GlassesStatus = .disconnected
    /// The active glasses have sent a preview image yet.
    @Published private(set) var hasPreviewImage = false
    /// The wearable the main screen's toggle goes back to from the phone camera.
    private var lastWearableID: String?
    private var glassesWatch = Set<AnyCancellable>()

    var glasses: any Glasses {
        allGlasses.first { $0.id == activeGlassesID } ?? allGlasses[0]
    }

    // Mode system
    @Published var modeManager = ModeManager()

    // Owner-only listening (ticket #10)
    @Published var ownerVoice: OwnerVoiceConfig {
        didSet {
            ownerVoice.save()
            speechManager.collectsUtteranceAudio = ownerVoice.enabled
            if ownerVoice.enabled && !oldValue.enabled { warmUpOwnerCheck() }
        }
    }
    @Published private(set) var voiceprint: Voiceprint? = VoiceprintStore.load()
    @Published private(set) var voiceprintStatus: VoiceprintStatus = .idle
    /// An Utterance is being checked against the Voiceprint: hold the mic until it's decided.
    private var isCheckingOwner = false

    /// The phone's own model is answering. It takes one question at a time and
    /// always ends by itself, so there is nothing to give up on.
    private var phoneIsAnswering = false
    /// The person turned listening on with the mic button, and hasn't muted it
    /// since. The app listens again by itself (after an answer, a phone call, a
    /// lost connection, ...) only then. Where it turns the mic off itself, it
    /// forgets this: the next tap on the mic button turns it back on.
    private var wantsListening = false

    // QR/Barcode toast
    @Published var codeToastMessage: String?
    @Published var codeToastDetectedCode: DetectedCode?

    let bridge: ClaudeBridge
    let speechManager: SpeechManager
    /// The phone-only Brain (#32), the last step of the fallback order.
    let phoneBrain = PhoneBrainService()
    /// The onboarding's test question (#35), waiting for the channel's reply.
    private var pendingTestReply: CheckedContinuation<String, Error>?
    private let replyVoice: ReplyVoice
    private var cancellables = Set<AnyCancellable>()
    /// The one watcher for the current reply's end; a newer reply replaces it.
    private var speechCompletionWatch: AnyCancellable?

    init(config: ClaudeConfig = ClaudeConfig.load(),
         ownerVoice: OwnerVoiceConfig = OwnerVoiceConfig.load(),
         glasses: [any Glasses]? = nil,
         speechManager: SpeechManager? = nil) {
        let glasses = glasses ?? GlassesRegistry.makeAll()
        let speechManager = speechManager ?? SpeechManager()
        self.config = config
        self.ownerVoice = ownerVoice
        self.bridge = ClaudeBridge(config: config)
        self.allGlasses = glasses
        self.speechManager = speechManager
        self.replyVoice = ReplyVoice(phone: speechManager, isOnline: { InternetMonitor.shared.isOnline })
        let choice = GlassesChoice.load()
        self.activeGlassesID = glasses.first { $0.id == choice.active }?.id ?? glasses[0].id
        self.lastWearableID = choice.lastWearable
        speechManager.collectsUtteranceAudio = ownerVoice.enabled
        if ownerVoice.enabled { warmUpOwnerCheck() }
        setupBindings()
        setupBridgeCallbacks()
        setupCodeDetection()
        speechManager.configureElevenLabs(
            apiKey: config.elevenLabsAPIKey,
            voiceId: config.elevenLabsVoiceId
        )
        watchActiveGlasses()
        phoneBrain.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // Forward bridge connection state
        bridge.$isConnected
            .receive(on: RunLoop.main)
            .assign(to: &$isConnected)

        bridge.$mode
            .receive(on: RunLoop.main)
            .assign(to: &$connectionMode)
    }

    // MARK: - Bridge Callbacks

    private func setupBridgeCallbacks() {
        // When Claude replies via the channel
        bridge.onReply = { [weak self] text, audioUrl in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let pending = self.pendingTestReply {
                    self.pendingTestReply = nil
                    pending.resume(returning: text)
                }

                self.transcript.append(TranscriptMessage(role: .assistant, text: text))
                self.isProcessing = false

                // The Reply voice, streamed from the channel server as it is made, on
                // the glasses' speaker or the phone's; without one, the phone's own voice.
                self.state = .speaking
                var headers: [String: String] = [:]
                if !self.config.channelToken.isEmpty {
                    headers["Authorization"] = "Bearer \(self.config.channelToken)"
                }
                self.replyVoice.play(text: text, audioURL: audioUrl.flatMap(URL.init(string:)),
                                     headers: headers, on: self.glasses)
                self.observeSpeechCompletion()
            }
        }

        bridge.onStatus = { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if status == "connected" {
                    self.errorMessage = nil
                    try? AudioSessionManager.shared.configureForVoiceChat()
                    self.startActiveGlasses()
                    // Last: glasses that start clear errorMessage, and the mic can be refused.
                    self.resumeListening()
                }
            }
        }

        // Claude called look: answer with a fresh Frame from the active glasses.
        bridge.onFrameRequest = { [weak self] request in
            Task { @MainActor [weak self] in
                self?.answerFrameRequest(request)
            }
        }

        bridge.onDisconnect = { [weak self] in
            Task { @MainActor in
                self?.state = .disconnected
            }
        }

        bridge.onConnectionLost = { [weak self] retrying in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stopWaitingForAnswer()
                if !retrying { self.giveUpOnTheComputer() }
                self.resumeListening()
            }
        }

        bridge.onSendFailed = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stopWaitingForAnswer()
                self.transcript.append(TranscriptMessage(
                    role: .assistant,
                    text: "Your question didn't reach the computer. Check the connection, then ask again."
                ))
            }
        }
    }

    // MARK: - QR/Barcode Detection

    private func setupCodeDetection() {
        for glasses in allGlasses {
            glasses.detectedCodes?
                .receive(on: RunLoop.main)
                .sink { [weak self] code in
                    self?.handleDetectedCode(code)
                }
                .store(in: &cancellables)
        }
    }

    private func handleDetectedCode(_ code: DetectedCode) {
        if modeManager.activeMode.id == "qr_scanner" {
            // In QR Scanner mode: automatically send to Claude. The camera reports
            // a code in view again every few seconds, so it waits its turn.
            let message = "I scanned a \(code.type) code: \(code.value). What is this?"
            Task { await self.handleUserSpeech(message) }
        } else {
            // In other modes: show a toast notification
            codeToastDetectedCode = code
            codeToastMessage = "\(code.type): \(code.value)"
            // Auto-dismiss toast after 5 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                if self?.codeToastDetectedCode?.timestamp == code.timestamp {
                    self?.codeToastMessage = nil
                    self?.codeToastDetectedCode = nil
                }
            }
        }
    }

    func sendCodeToChat(_ code: DetectedCode) {
        // The toast goes with the first tap: a double tap must not ask twice.
        guard codeToastDetectedCode != nil else { return }
        codeToastMessage = nil
        codeToastDetectedCode = nil
        let message = "I scanned a \(code.type) code: \(code.value). What is this?"
        Task { await self.sendText(message) }
    }

    func copyCodeToClipboard(_ code: DetectedCode) {
        UIPasteboard.general.string = code.value
        codeToastMessage = "Copied!"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.codeToastMessage = nil
            self?.codeToastDetectedCode = nil
        }
    }

    // MARK: - Connection

    func connect() async {
        stopWaitingForAnswer()
        errorMessage = nil
        wantsSession = true
        // Keeps the app running with the screen locked (issue #51); started
        // here, in the foreground, since iOS won't start audio from the background.
        AudioSessionManager.shared.startKeepAlive()
        unreachableBrains = []
        activeBrain = config.brain

        // Phone-only picked in Settings: nothing to connect to.
        if config.brain == .phone {
            bridge.disconnect()
            turnListeningOff()
            await phoneBrain.refresh()
            state = .idle
            return
        }

        // A gateway Brain was picked in Settings: REST to the gateway, no channel.
        if case .gateway = config.brain {
            bridge.disconnect()
            bridge.mode = .gateway
            await connectGatewayBrain()
            return
        }

        // Claude Code, the default: channel mode (WebSocket -> Claude Code session)
        bridge.mode = .channel
        bridge.connectWebSocket()
        // The WebSocket may connect, but iOS refuses plain http to a non-local
        // address: no uploads and no Reply voice. Say so instead of staying silent.
        if let blocked = config.plainHTTPBlockedMessage {
            print("[Session] \(blocked)")
            errorMessage = blocked
        }

        // Also check health endpoint for status
        do {
            let health = try await bridge.checkHealth()
            if health.status == "ok" {
                print("[Session] Channel server health OK")
            }
        } catch {
            print("[Session] Health check failed (channel may still connect via WS): \(error.localizedDescription)")
        }
    }

    /// Whether the user wants the session running (Connect pressed, not Disconnect).
    @Published private(set) var wantsSession = false

    /// Whether the app was in the background since it was last active.
    private var wasInBackground = false

    /// Back in the foreground after the background: if iOS closed the channel
    /// meanwhile (it does when it suspends the app), connect again.
    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .background:
            wasInBackground = true
        case .active:
            defer { wasInBackground = false }
            guard wasInBackground, wantsSession, config.brain == .claudeCode, !bridge.isConnected else { return }
            print("[Session] Back in the foreground without the channel: reconnecting")
            Task { await connect() }
        default:
            break
        }
    }

    // MARK: - Brains (ticket #30)

    /// Reads the Brains the gateway at the Settings address offers (for the picker).
    func refreshBrains() async {
        if let gateway = try? await bridge.fetchGatewayConfig() {
            offeredBrains = gateway.brains ?? []
        }
    }

    /// Puts the first reachable Brain of the fallback order to work on the gateway.
    private func connectGatewayBrain() async {
        do {
            offeredBrains = try await bridge.fetchGatewayConfig().brains ?? []
        } catch {
            print("[Session] Gateway /config unreachable: \(error.localizedDescription)")
            offeredBrains = []
            // The gateway is there, it wants its key: say so.
            if case ClaudeBridgeError.serverError(401, _) = error { errorMessage = error.localizedDescription }
        }
        // The chosen Brain is tried first even when /config could not list it.
        if case .gateway(let name) = config.brain, !offeredBrains.contains(where: { $0.name == name }) {
            unreachableBrains.insert(config.brain)
        }
        let first = BrainRouter.next(in: brainOrder, after: nil, unreachable: unreachableBrains, offered: offeredBrains)
        if case .gateway(let name) = first, (try? await bridge.useBrain(name)) != nil {
            activeBrain = first
            gatewayBrainOnline = true
            bridge.isConnected = true
            resumeListening()
            if first != config.brain {
                noteFallback(from: config.brain, to: first)
            }
            return
        }
        if case .gateway = first { unreachableBrains.insert(first) }
        if await switchToNextBrain(after: first) != nil { resumeListening() }
    }

    /// Falling back on a connection error or a server-side failure (a 502 from a
    /// Brain that can't be reached), not on a request the gateway refused.
    private static func shouldFallBack(_ error: Error) -> Bool {
        if error is URLError { return true }
        if case ClaudeBridgeError.serverError(let code, _) = error { return code == 0 || code >= 500 }
        return false
    }

    /// Moves the gateway to the next Brain of the order that takes the switch.
    /// Returns nil, and says so on screen, when only phone-only is left.
    private func switchToNextBrain(after current: BrainChoice) async -> BrainChoice? {
        var from = current
        while true {
            let next = BrainRouter.next(in: brainOrder, after: from, unreachable: unreachableBrains, offered: offeredBrains)
            switch next {
            case .gateway(let name):
                if (try? await bridge.useBrain(name)) != nil {
                    activeBrain = next
                    gatewayBrainOnline = true
                    bridge.isConnected = true
                    return next
                }
                unreachableBrains.insert(next)
                from = next
            case .claudeCode:
                // One address serves the channel or the gateway: no switch mid-session.
                unreachableBrains.insert(next)
                from = next
            case .phone:
                activeBrain = .phone
                gatewayBrainOnline = false
                bridge.isConnected = false
                turnListeningOff()
                state = .idle
                await phoneBrain.refresh()
                transcript.append(TranscriptMessage(
                    role: .assistant,
                    text: phoneBrain.isReady
                        ? "No computer can be reached, so the phone answers."
                        : "No Brain can be reached. Download the phone model in Settings, or check the computer and tap Connect."
                ))
                return nil
            }
        }
    }

    private func noteFallback(from failed: BrainChoice, to next: BrainChoice) {
        transcript.append(TranscriptMessage(
            role: .assistant,
            text: "\(failed.label) can't be reached, so \(next.label) answers instead."
        ))
    }

    /// Sends one message through the gateway, falling back along the order until a
    /// Brain answers. Nil when none could.
    private func gatewayReply(text: String, images: [Data]) async -> ChatResponse? {
        if activeBrain == .phone {
            // Everything failed last time: try the whole order again.
            unreachableBrains = []
            await connectGatewayBrain()
            if activeBrain == .phone { return nil }
        }
        var current = activeBrain
        while true {
            do {
                let response = try await bridge.chatREST(text: text, images: images)
                gatewayBrainOnline = true
                if let name = response.brain { activeBrain = .gateway(name) }
                return response
            } catch {
                guard Self.shouldFallBack(error) else {
                    errorMessage = error.localizedDescription
                    return nil
                }
                unreachableBrains.insert(current)
                gatewayBrainOnline = false
                guard let next = await switchToNextBrain(after: current) else { return nil }
                noteFallback(from: current, to: next)
                current = next
            }
        }
    }

    func disconnect() {
        wantsSession = false
        AudioSessionManager.shared.stopKeepAlive()
        turnListeningOff()
        speechManager.stopSpeaking()
        for glasses in allGlasses { glasses.stop() }
        bridge.disconnect()
        stopWaitingForAnswer()
        state = .disconnected
    }

    /// The last try to connect again failed: the mic and the camera don't stay on
    /// for a computer that isn't there. Said in the conversation, where it is
    /// still to be read when the phone comes out of the pocket.
    private func giveUpOnTheComputer() {
        AudioSessionManager.shared.stopKeepAlive()
        turnListeningOff()
        for glasses in allGlasses { glasses.stop() }
        transcript.append(TranscriptMessage(
            role: .assistant,
            text: "Can't reach Claude Code at \(config.baseURL.absoluteString), so the mic and the camera are off. "
                + "Check that the channel is running and that the Address, Port and Channel Token are right, "
                + "then tap Connect in Settings."
        ))
    }

    // MARK: - Glasses

    private var glassesSettings: GlassesSettings {
        GlassesSettings(frameInterval: config.videoFrameInterval)
    }

    /// Picks the glasses the app uses (from Settings' brand list).
    func selectGlasses(_ id: String) {
        guard id != activeGlassesID, allGlasses.contains(where: { $0.id == id }) else { return }
        let old = glasses
        activeGlassesID = id
        if glasses.capabilities.isWearable { lastWearableID = id }
        GlassesChoice.save(active: id, lastWearable: lastWearableID)
        switchGlasses(from: old)
    }

    /// The main screen's toggle: phone camera <-> the last wearable picked.
    func toggleGlasses() {
        let target: (any Glasses)?
        if glasses.capabilities.isWearable {
            target = allGlasses.first { !$0.capabilities.isWearable }
        } else {
            target = allGlasses.first { $0.id == lastWearableID && $0.capabilities.isWearable }
                ?? allGlasses.first { $0.capabilities.isWearable }
        }
        if let target { selectGlasses(target.id) }
    }

    private func switchGlasses(from old: any Glasses) {
        for glasses in allGlasses { glasses.stop() }
        watchActiveGlasses()
        startActiveGlasses()

        if speechManager.isListening, old.capabilities.mic == .pcmStream || glasses.capabilities.mic == .pcmStream {
            // Listening moves to the new glasses' mic.
            startListening()
        } else if glasses.capabilities.isWearable {
            // Hands-free: listen again once the glasses' audio route has settled.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.resumeListening()
            }
        }
    }

    private func watchActiveGlasses() {
        glassesWatch.removeAll()
        glassesStatus = glasses.status
        glasses.statusPublisher
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.glassesStatus = $0 }
            .store(in: &glassesWatch)
        glasses.previewImagePublisher
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.hasPreviewImage = $0 }
            .store(in: &glassesWatch)
    }

    /// The glasses `didBecomeActive` last ran for; a reconnect doesn't run it again.
    private var activatedGlassesID: String?

    /// Starts the active glasses (on each connection to the channel server and on a switch).
    private func startActiveGlasses() {
        do {
            if activatedGlassesID != glasses.id {
                activatedGlassesID = glasses.id
                glasses.didBecomeActive()
            }
            glasses.apply(settings: glassesSettings)
            try glasses.start()
            errorMessage = nil
        } catch {
            glassesStatus = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    /// The glasses' own PCM mic when they have one and are connected;
    /// otherwise the iOS audio route (the phone's mic, or a Bluetooth headset).
    private var micInput: MicInput {
        if glasses.capabilities.mic == .pcmStream, glasses.status.isConnected,
           let stream = glasses.micBuffers() {
            return .pcm(stream)
        }
        return .audioRoute
    }

    // MARK: - Interrupt

    func interruptSpeaking() {
        speechManager.stopSpeaking()
        print("[Session] Speaking interrupted by user — resuming listening")
        // Brief delay for audio session to settle after stopping playback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.resumeListening()
        }
    }

    // MARK: - Voice

    /// The app listens, or the screen says so: the mic button then mutes it.
    var isListening: Bool { speechManager.isListening || state == .listening }

    func toggleListening() {
        stopWaitingForAnswer()
        if isListening {
            turnListeningOff()
            resumeListening()
        } else {
            startListening()
            wantsListening = speechManager.isListening
            releaseMicIfMuted()
        }
    }

    /// Turns the mic off, it doesn't just stop listening, and keeps it off until
    /// the next tap on the mic button.
    private func turnListeningOff() {
        wantsListening = false
        speechManager.releaseMic()
    }

    /// Listens again after something else had the mic or the connection was away,
    /// if the person had turned listening on. The state then says what the app
    /// really does, also when it doesn't listen.
    private func resumeListening() {
        if speechManager.isSpeaking {
            state = .speaking
        } else if isProcessing {
            state = .thinking
        } else if speechManager.isListening {
            state = .listening
        } else {
            state = stateAtRest
            if wantsListening, bridge.isConnected { startListening() }
        }
    }

    private func startListening() {
        // The Voiceprint reading owns the mic until it ends.
        guard !speechManager.isRecordingVoiceprint, !isCheckingOwner else { return }
        if speechManager.isSpeaking {
            speechManager.stopSpeaking()
        }
        do {
            try speechManager.startListening(from: micInput)
            state = .listening
            errorMessage = nil
        } catch {
            errorMessage = "Mic: \(error.localizedDescription)"
        }
    }

    private func setupBindings() {
        speechManager.$transcribedText
            .receive(on: RunLoop.main)
            .assign(to: &$currentTranscription)

        speechManager.onSpeechPause = { [weak self] text, audio in
            Task { @MainActor in
                await self?.handleUtterance(text, audio: audio)
            }
        }

        speechManager.setPauseThreshold(config.speechPauseThreshold)

        NotificationCenter.default.publisher(for: .audioInterruptionBegan)
            .sink { [weak self] _ in
                guard let self else { return }
                self.speechManager.stopListening()
                self.speechManager.stopSpeaking()
                self.state = .idle
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .audioInterruptionEnded)
            .sink { [weak self] _ in self?.resumeListening() }
            .store(in: &cancellables)
    }

    // MARK: - Owner-only listening

    /// A spoken Utterance. With Owner-only listening on, it reaches the server only
    /// if its voice matches the Voiceprint; anything else (no Voiceprint, no audio,
    /// a failed check) is dropped. Typed text and scanned codes skip this check.
    private func handleUtterance(_ text: String, audio: UtteranceAudio?) async {
        guard ownerVoice.enabled else {
            await handleUserSpeech(text)
            return
        }
        guard !isProcessing, !isCheckingOwner else { return }
        currentTranscription = ""
        guard let voiceprint else {
            rejectUtterance(reason: "Owner-only listening is on but no Voiceprint is recorded — record it in Settings")
            return
        }
        let started = Date()
        isCheckingOwner = true
        let verdict: OwnerCheck.Verdict
        do {
            if let audio, let embedding = try await OwnerVoiceEmbedder.shared.embed(audio) {
                verdict = OwnerCheck.verdict(utterance: embedding, voiceprint: voiceprint, threshold: ownerVoice.threshold)
            } else {
                verdict = .invalid
            }
        } catch {
            print("[OwnerVoice] Check failed: \(error.localizedDescription)")
            verdict = .invalid
        }
        isCheckingOwner = false
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        print("[OwnerVoice] \(verdict) in \(ms) ms (threshold \(ownerVoice.threshold))")
        if verdict.isOwner {
            await handleUserSpeech(text)
        } else {
            rejectUtterance(reason: nil)
        }
    }

    /// Drops an Utterance without sending anything and goes back to listening.
    private func rejectUtterance(reason: String?) {
        resumeListening()
        // After resumeListening, which clears errorMessage, so the reason stays on screen.
        if let reason { errorMessage = reason }
    }

    /// Loads the CAM++ model ahead of the first check (only once a Voiceprint exists,
    /// so turning the switch on never starts a download by itself).
    private func warmUpOwnerCheck() {
        guard voiceprint != nil else { return }
        Task { await OwnerVoiceEmbedder.shared.warmUp() }
    }

    /// Starts the ~30 s Voiceprint reading through the live mic path.
    func startVoiceprintRecording() {
        // Never record Claude's own Reply voice into the Voiceprint.
        guard !isProcessing, !speechManager.isSpeaking, state != .speaking, state != .thinking else {
            voiceprintStatus = .failed("Wait until Claude has finished answering, then record")
            return
        }
        speechManager.stopListening()
        do {
            try speechManager.startVoiceprintRecording(from: micInput)
            state = .idle
            voiceprintStatus = .recording
        } catch {
            releaseMicIfMuted()
            voiceprintStatus = .failed("Mic: \(error.localizedDescription)")
            resumeListening()
        }
    }

    /// Ends the reading, makes the Voiceprint and stores it on the phone.
    func finishVoiceprintRecording() async {
        let audio = speechManager.stopVoiceprintRecording()
        releaseMicIfMuted()
        defer { resumeListening() }
        guard audio.duration >= VoiceprintStatus.minimumSeconds else {
            voiceprintStatus = .failed("Too short — read for about 30 seconds")
            return
        }
        voiceprintStatus = .processing
        do {
            guard let embedding = try await OwnerVoiceEmbedder.shared.enroll(audio) else {
                voiceprintStatus = .failed("Couldn't make a Voiceprint from that recording")
                return
            }
            let made = Voiceprint(embedding: embedding, recordedAt: Date())
            try VoiceprintStore.save(made)
            voiceprint = made
            voiceprintStatus = .idle
        } catch {
            voiceprintStatus = .failed(error.localizedDescription)
        }
    }

    func cancelVoiceprintRecording() {
        guard voiceprintStatus != .processing else { return }
        _ = speechManager.stopVoiceprintRecording()
        releaseMicIfMuted()
        voiceprintStatus = .idle
        resumeListening()
    }

    /// After a reading, or a tap that couldn't start listening: the mic stays on
    /// only if the person wants the app to listen.
    private func releaseMicIfMuted() {
        if !wantsListening { speechManager.releaseMic() }
    }

    // MARK: - Look (ticket #6)

    /// A Look on the active glasses through Frame prep, at the usual size or,
    /// for a high-detail request, the high-detail size (the usual one if that
    /// fails). No Frame: a no-Frame answer, and the server falls back to the
    /// newest it has.
    private func answerFrameRequest(_ request: FrameRequest) {
        let glasses = self.glasses
        let normal = config.frameLongEdge ?? FramePrep.placeholderLongEdge
        let quality = config.videoJPEGQuality
        Task { [weak self] in
            var frame: Frame?
            var sent = FrameRequest.Detail.normal
            if request.detail == .high {
                frame = try? await Look.frame(from: glasses, longEdge: request.longEdge(normal: normal), jpegQuality: quality, sharp: true)
                if frame != nil { sent = .high }
            }
            if frame == nil {
                frame = try? await Look.frame(from: glasses, longEdge: normal, jpegQuality: quality)
            }
            self?.bridge.sendFrame(request, image: frame?.jpeg, source: frame?.source ?? glasses.channelSource, sent: sent)
        }
    }

    // MARK: - Send Message

    func sendText(_ text: String) async {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        stopWaitingForAnswer()
        await handleUserSpeech(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Gives up on the question Claude is still answering, so the next one is
    /// heard. If the answer still comes, it is shown and spoken as usual.
    private func stopWaitingForAnswer() {
        guard !phoneIsAnswering else { return }
        isProcessing = false
        guard state == .thinking else { return }
        state = stateAtRest
    }

    /// Nobody speaks, thinks or listens.
    private var stateAtRest: SessionState {
        bridge.isConnected || activeBrain == .phone ? .idle : .disconnected
    }

    private func handleUserSpeech(_ text: String) async {
        guard !isProcessing else { return }
        isProcessing = true

        transcript.append(TranscriptMessage(role: .user, text: text))
        currentTranscription = ""
        state = .thinking
        errorMessage = nil

        // Prepend mode system prompt as context
        let modeContext = modeManager.activeMode.systemPrompt
        let fullText = "[Mode: \(modeManager.activeMode.name)] \(modeContext)\n\nUser: \(text)"

        // A Look on the active glasses
        let frame = try? await Look.frame(
            from: glasses,
            longEdge: config.frameLongEdge ?? FramePrep.placeholderLongEdge,
            jpegQuality: config.videoJPEGQuality
        )
        let image = frame?.jpeg
        let source = frame?.source ?? glasses.channelSource

        // Phone-only (#32): picked in Settings, or the channel is down and the phone can answer.
        if config.brain == .phone || (bridge.mode == .channel && !bridge.isConnected && phoneBrain.isReady) {
            await phoneReply(to: text, image: image)
            isProcessing = false
            return
        }

        if bridge.mode == .channel {
            // Channel mode: send via WebSocket or HTTP upload
            if let imageData = image, imageData.count > 100_000 {
                // Large images: use HTTP multipart (avoids base64 bloat)
                do {
                    try await bridge.uploadImage(text: fullText, image: imageData, source: source)
                } catch {
                    print("[Session] Upload error, falling back to WS: \(error)")
                    bridge.sendMessage(text: fullText, image: imageData, source: source)
                }
            } else {
                // Small images or text-only: send via WebSocket
                bridge.sendMessage(text: fullText, image: image, source: source)
            }
            print("[Session] Sent to channel: \"\(text)\" with \(image != nil ? "image" : "no image") [mode: \(modeManager.activeMode.name)]")
            // Reply comes back via onReply callback — don't set isProcessing = false here

        } else {
            // Gateway mode: REST, falling back along the Brain order (#30)
            if let response = await gatewayReply(text: fullText, images: image.map { [$0] } ?? []) {
                transcript.append(TranscriptMessage(
                    role: .assistant,
                    text: response.text,
                    toolCalls: response.tool_calls
                ))
                state = .speaking
                speechManager.speak(response.text)
                observeSpeechCompletion()
            } else if activeBrain == .phone, phoneBrain.isReady {
                await phoneReply(to: text, image: image)
            } else {
                state = .idle
            }
            isProcessing = false
        }
    }

    /// One answer from the phone's own model (#32), spoken by the phone.
    private func phoneReply(to text: String, image: Data?) async {
        phoneIsAnswering = true
        defer { phoneIsAnswering = false }
        if activeBrain != .phone {
            noteFallback(from: activeBrain, to: .phone)
            activeBrain = .phone
        }
        do {
            let reply = try await phoneBrain.answer(
                question: text,
                modeName: modeManager.activeMode.name,
                modeContext: modeManager.activeMode.systemPrompt,
                jpeg: image
            )
            transcript.append(TranscriptMessage(role: .assistant, text: reply))
            state = .speaking
            speechManager.speak(reply)
            observeSpeechCompletion()
        } catch {
            errorMessage = error.localizedDescription
            state = .idle
        }
    }

    /// Listens again when the reply is spoken, not before: an answer the app had
    /// given up on can come while it listens, and would be heard as a question.
    private func observeSpeechCompletion() {
        speechManager.stopListening()
        speechCompletionWatch = speechManager.$isSpeaking
            .dropFirst()
            .filter { !$0 }
            .first()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.state == .speaking else { return }
                self.resumeListening()
            }
    }

    // MARK: - Onboarding test question (#35)

    /// Connects with the Brain onboarding just set, asks one question with a
    /// picture, and speaks the answer. A failure names the step to fix.
    func testQuestion() async throws -> String {
        let question = "What colour fills this picture? Answer in one word."
        let picture = Self.testPicture()
        await connect()
        switch config.brain {
        case .phone:
            await phoneBrain.refresh()
            guard phoneBrain.isReady else {
                throw OnboardingProblem(step: .phone, message: "The phone model isn't on this phone yet: download it, then try again.")
            }
            let answer = try await phoneBrain.answer(question: question, modeName: "Test", modeContext: "", jpeg: picture)
            speechManager.speak(answer)
            return answer
        case .gateway:
            guard let reply = await gatewayReply(text: question, images: [picture]) else {
                throw OnboardingProblem(
                    step: .findComputer,
                    message: errorMessage ?? "No Brain on the computer answered: check the computer is on and the server runs."
                )
            }
            speechManager.speak(reply.text)
            return reply.text
        case .claudeCode:
            // The channel speaks the reply itself (onReply).
            return try await channelTestReply(question, picture: picture)
        }
    }

    private func channelTestReply(_ question: String, picture: Data) async throws -> String {
        for _ in 0..<40 where !bridge.isConnected {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard bridge.isConnected else {
            throw OnboardingProblem(
                step: .findComputer,
                message: "Claude Code's channel didn't connect: start Claude Code with the VisionClaude channel on the computer."
            )
        }
        return try await withCheckedThrowingContinuation { continuation in
            pendingTestReply = continuation
            bridge.sendMessage(text: question, image: picture, source: "iphone")
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 90_000_000_000)
                guard let self, let pending = self.pendingTestReply else { return }
                self.pendingTestReply = nil
                pending.resume(throwing: OnboardingProblem(
                    step: .findComputer,
                    message: "Claude Code got the question but didn't answer within 90 s: check its session on the computer."
                ))
            }
        }
    }

    func resetConversation() async {
        stopWaitingForAnswer()
        transcript.removeAll()
        bridge.resetConversation()
        phoneBrain.resetConversation()
        errorMessage = nil
    }
}
