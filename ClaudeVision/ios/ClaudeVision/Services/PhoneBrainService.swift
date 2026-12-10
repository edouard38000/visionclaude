import CoreImage
import Foundation
import FoundationModels
import HuggingFace
import MLXFoundationModels
import MLXLMCommon
import MLXVLM
import Network
import Tokenizers

/// Phone-only Brain (ticket #32): answers on the iPhone when no computer can be
/// reached. Apple's on-device model when it is ready, else a small MLX vision
/// model, both through Foundation Models' `LanguageModelSession` (iOS 27).
/// The MLX model downloads once, only after the user has seen its size.
@MainActor
final class PhoneBrainService: ObservableObject {
    enum Status: Equatable {
        /// The MLX model isn't on the phone yet.
        case needsDownload
        case downloading(fraction: Double)
        case ready
        /// Can't answer on this phone (iOS too old, no Metal GPU, a failed load).
        case unavailable(String)
    }

    @Published private(set) var runtime: PhoneRuntime
    @Published private(set) var status: Status = .needsDownload
    /// The MLX model's download size: the Hub's answer, else the pinned size.
    @Published private(set) var sizeBytes: Int64?
    @Published private(set) var online = true
    @Published private(set) var lastError: String?

    /// Long edge the Frame is cut to for the phone's model: fewer image tokens,
    /// a faster first word. PLACEHOLDER: the test script (#12) times it.
    nonisolated static let imageLongEdge = 512

    private let monitor = NWPathMonitor()
    /// `MLXLanguageModel` and `LanguageModelSession` exist from iOS 27 only.
    private var mlxModel: Any?
    private var session: Any?
    private var sessionInstructions: String?

    var isReady: Bool { status == .ready }

    init() {
        runtime = .unsupported("Phone-only answers need iOS 27 or later.")
        sizeBytes = PhoneModel.default.knownSizeBytes
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor in self?.online = up }
        }
        monitor.start(queue: DispatchQueue(label: "PhoneBrain.network"))
        Task { await refresh() }
    }

    deinit { monitor.cancel() }

    // MARK: - Runtime and status

    /// Picks the runtime and reads whether it can answer now.
    func refresh() async {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        guard #available(iOS 27.0, *) else {
            runtime = PhoneRuntime.choose(osMajorVersion: major, appleModel: .deviceNotEligible)
            status = .unavailable("Phone-only answers need iOS 27 or later.")
            return
        }
        let chosen = PhoneRuntime.choose(osMajorVersion: major, appleModel: Self.appleModelState())
        if chosen != runtime { session = nil; sessionInstructions = nil }
        runtime = chosen
        switch chosen {
        case .appleOnDevice:
            status = .ready
        case .mlx(let model):
            if case .downloading = status { return }
            switch await mlxLanguageModel(model).availability {
            case .available: status = .ready
            case .downloading: status = .downloading(fraction: 0)
            case .unavailable(.deviceNotCapable): status = .unavailable("This phone has no GPU MLX can use.")
            case .unavailable: status = .needsDownload
            }
        case .unsupported(let reason):
            status = .unavailable(reason)
        }
    }

    /// Apple's model on this phone, for the onboarding's phone check (#35).
    static func currentAppleModelState() -> AppleModelState {
        guard #available(iOS 27.0, *) else { return .deviceNotEligible }
        return appleModelState()
    }

    @available(iOS 27.0, *)
    private static func appleModelState() -> AppleModelState {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return model.capabilities.contains(.vision) ? .available : .noImageInput
        case .unavailable(.appleIntelligenceNotEnabled): return .notEnabled
        case .unavailable(.modelNotReady): return .notReady
        case .unavailable: return .deviceNotEligible
        }
    }

    // MARK: - Download (MLX runtime only)

    /// Asks the Hub for the pinned commit's download size, so Settings shows the
    /// real number before the download. Keeps the pinned size when offline.
    func fetchSize() async {
        guard case .mlx(let model) = runtime else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: model.hubInfoURL)
            if (response as? HTTPURLResponse)?.statusCode == 200,
               let size = PhoneModel.downloadSize(fromHubInfo: data) {
                sizeBytes = size
            }
        } catch {
            print("[PhoneBrain] Hub size unavailable: \(error.localizedDescription)")
        }
    }

    /// What tapping Download would do now. `confirmedSize` is the size the user
    /// said yes to; nil asks first.
    func gate(confirmedSize: Int64?) -> DownloadGate {
        DownloadGate.decide(
            sizeBytes: sizeBytes,
            freeBytes: Self.freeDiskBytes(),
            online: online,
            downloaded: status == .ready,
            userConfirmedSize: confirmedSize
        )
    }

    /// Downloads the MLX model once the gate allows it. Returns the gate's answer
    /// so the caller can show why it didn't start.
    @discardableResult
    func download(confirmedSize: Int64?) async -> DownloadGate {
        let decision = gate(confirmedSize: confirmedSize)
        guard case .start = decision, case .mlx(let model) = runtime else { return decision }
        guard #available(iOS 27.0, *) else { return decision }
        lastError = nil
        status = .downloading(fraction: 0)
        do {
            try FileManager.default.createDirectory(at: Self.storeDirectory, withIntermediateDirectories: true)
            var store = Self.storeDirectory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? store.setResourceValues(values)
            try await mlxLanguageModel(model).preload()
            status = .ready
        } catch {
            lastError = error.localizedDescription
            status = .needsDownload
        }
        return decision
    }

    /// Removes the MLX model from the phone.
    func deleteModel() async {
        if #available(iOS 27.0, *), let model = mlxModel as? MLXLanguageModel {
            await model.evict()
        }
        mlxModel = nil
        session = nil
        sessionInstructions = nil
        try? FileManager.default.removeItem(at: Self.storeDirectory)
        await refresh()
    }

    // MARK: - Answering

    enum AnswerError: LocalizedError {
        case notReady(String)
        var errorDescription: String? {
            switch self { case .notReady(let why): return why }
        }
    }

    /// One answer from the phone's model. `jpeg` is the Look's Frame (already
    /// through Frame prep); it is cut down again for the small model.
    func answer(question: String, modeName: String, modeContext: String, jpeg: Data?) async throws -> String {
        guard #available(iOS 27.0, *) else { throw AnswerError.notReady("Phone-only answers need iOS 27 or later.") }
        await refresh()
        // Never let a question start the download: only the gate in Settings does.
        guard status == .ready else {
            throw AnswerError.notReady("The phone model isn't downloaded. Download it in Settings, under Brain.")
        }
        let instructions = PhonePrompt.instructions(modeName: modeName, modeContext: modeContext)
        let image = jpeg.flatMap(Self.smallImage)
        let prompt = PhonePrompt.prompt(question: question, hasImage: image != nil)
        do {
            return try await respond(session: languageSession(instructions: instructions), prompt: prompt, image: image)
        } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
            // Too many turns (and pictures) for the small context: start over once.
            session = nil
            return try await respond(session: languageSession(instructions: instructions), prompt: prompt, image: image)
        }
    }

    /// Forgets the conversation (Reset in the app).
    func resetConversation() {
        session = nil
        sessionInstructions = nil
    }

    @available(iOS 27.0, *)
    private func respond(session: LanguageModelSession, prompt: String, image: CGImage?) async throws -> String {
        let response = try await session.respond {
            prompt
            if let image { Attachment(image) }
        }
        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The session kept across turns, so follow-ups remember; a new one when the
    /// mode (and so the instructions) changed.
    @available(iOS 27.0, *)
    private func languageSession(instructions: String) -> LanguageModelSession {
        if let existing = session as? LanguageModelSession, sessionInstructions == instructions {
            return existing
        }
        let fresh: LanguageModelSession
        switch runtime {
        case .mlx(let model):
            fresh = LanguageModelSession(model: mlxLanguageModel(model), instructions: instructions)
        default:
            fresh = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
        }
        session = fresh
        sessionInstructions = instructions
        return fresh
    }

    // MARK: - MLX model

    /// Where the model's files live: Application Support, not Caches, so iOS
    /// never purges it, and out of the iCloud backup.
    static var storeDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhoneBrain", isDirectory: true)
    }

    @available(iOS 27.0, *)
    private func mlxLanguageModel(_ phoneModel: PhoneModel) -> MLXLanguageModel {
        if let existing = mlxModel as? MLXLanguageModel { return existing }
        let cache = HubCache(cacheDirectory: Self.storeDirectory)
        let revision = phoneModel.revision
        let model = MLXLanguageModel(
            configuration: ModelConfiguration(id: phoneModel.repo, revision: revision),
            capabilities: [.vision],
            weightsLocation: { id in
                guard let repo = Repo.ID(rawValue: id),
                      let snapshot = try? cache.snapshotPath(repo: repo, kind: .model, commitHash: revision)
                else { return cache.cacheDirectory }
                return snapshot
            },
            progress: LoadProgressHandlers(download: { [weak self] progress in
                let fraction = progress.fractionCompleted
                Task { @MainActor in
                    guard let self, case .downloading = self.status else { return }
                    self.status = .downloading(fraction: fraction)
                }
            }),
            load: { configuration, progress in
                try await loadModelContainer(
                    from: HubDownloader(hub: HubClient(cache: cache)),
                    using: TransformersTokenizerLoader(),
                    configuration: configuration,
                    progress: progress
                )
            }
        )
        mlxModel = model
        return model
    }

    // MARK: - Helpers

    /// The Frame cut to `imageLongEdge` with Frame prep, as a CGImage.
    nonisolated static func smallImage(_ jpeg: Data) -> CGImage? {
        guard let source = CIImage(data: jpeg, options: [.applyOrientationProperty: true]),
              let small = FramePrep.jpeg(from: source, longEdge: imageLongEdge, jpegQuality: 0.85),
              let decoded = CIImage(data: small)
        else { return nil }
        return FramePrep.context.createCGImage(decoded, from: decoded.extent)
    }

    nonisolated static func freeDiskBytes() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}
