import Combine
import Foundation

// First-run onboarding (spec #25, ticket #35): asks what the user has, reads
// the computer's specs (or the phone's), downloads the model the shared table
// picks (server/src/model-table.ts), sets the Brain order and ends with one test
// question. This file is the pure part: the answers, the decisions and the state
// machine, driven through protocols, so it is tested host-less with a stubbed
// computer and Ollama. OnboardingView shows it; OnboardingServices runs it.

// MARK: - What the user has

enum GlassesKind: String, CaseIterable, Codable {
    case meta, mentra, halo, none

    var label: String {
        switch self {
        case .meta: return "Meta Ray-Ban"
        case .mentra: return "Mentra Live"
        case .halo: return "Brilliant Labs Halo"
        case .none: return "No glasses (phone camera)"
        }
    }
}

enum ComputerKind: String, CaseIterable, Codable {
    case mac, windows, none

    var label: String {
        switch self {
        case .mac: return "Mac"
        case .windows: return "Windows PC"
        case .none: return "No computer"
        }
    }

    /// The one command that sets the computer side up (the server and Ollama).
    var setupCommand: String {
        switch self {
        case .windows: return ".\\setup.ps1"
        case .mac, .none: return "./setup.sh"
        }
    }
}

enum Subscription: String, CaseIterable, Codable, Hashable {
    case claude, chatgpt, gemini

    var label: String {
        switch self {
        case .claude: return "Claude"
        case .chatgpt: return "ChatGPT"
        case .gemini: return "Gemini"
        }
    }
}

struct OnboardingAnswers: Equatable, Codable {
    var glasses: GlassesKind = .none
    var computer: ComputerKind = .mac
    var subscriptions: Set<Subscription> = []
}

// MARK: - The computer's answers (server/src/onboarding.ts)

struct SpecReport: Codable, Equatable {
    struct Gpu: Codable, Equatable {
        let name: String
        let vramGb: Double?
    }
    struct Ollama: Codable, Equatable {
        let installed: Bool
        let running: Bool
        let models: [String]
    }
    struct Recommendation: Codable, Equatable {
        let model: String?
        let why: String
        let download: String?
        let downloadBytes: Int64?
        let speed: String?
        let pulled: Bool?
    }

    let os: String
    let platform: String
    let arch: String
    let chip: String
    let ramGb: Double
    let gpus: [Gpu]
    let freeDiskGb: Double
    let ollama: Ollama
    let recommendation: Recommendation
    let setupCommand: String

    /// One line for the screen: "macOS 15.2 · Apple M2 Pro · 16 GB RAM · 120 GB free".
    var summary: String {
        var parts = [os, chip, "\(Int(ramGb.rounded())) GB RAM"]
        for gpu in gpus where gpu.name != chip {
            parts.append(gpu.vramGb.map { "\(gpu.name) (\(Int($0.rounded())) GB)" } ?? gpu.name)
        }
        parts.append("\(Int(freeDiskGb.rounded(.down))) GB free")
        return parts.joined(separator: " · ")
    }
}

struct PullStatus: Codable, Equatable {
    enum State: String, Codable { case idle, pulling, done, failed }
    let model: String
    let state: State
    let status: String?
    let completedBytes: Int64
    let totalBytes: Int64
    let attempts: Int
    let error: String?

    var fraction: Double {
        totalBytes > 0 ? min(1, Double(completedBytes) / Double(totalBytes)) : 0
    }
}

/// Which server the computer runs at the address: the channel (Claude Code) or the gateway.
enum ComputerServer: Equatable {
    case channel
    case gateway
}

// MARK: - Steps and problems

/// The steps a failure can point at, in the words the screen uses.
enum OnboardingStep: String, Equatable, CaseIterable {
    case findComputer = "Find your computer"
    case specs = "Check the computer"
    case ollama = "Install Ollama"
    case disk = "Free up disk space"
    case download = "Download the model"
    case brain = "Set the Brain"
    case phone = "Phone-only Brain"
    case test = "Test question"
}

/// A problem the computer reported, with the step that fixes it.
struct OnboardingProblem: Error, Equatable, LocalizedError {
    let step: OnboardingStep
    let message: String
    var errorDescription: String? { message }

    /// The server names steps in lowercase ("ollama", "disk", "download", "brain").
    static func step(fromServer name: String?, default fallback: OnboardingStep) -> OnboardingStep {
        switch name {
        case "ollama": return .ollama
        case "disk": return .disk
        case "download": return .download
        case "brain": return .brain
        default: return fallback
        }
    }
}

// MARK: - The phone

struct PhoneSpecs: Equatable {
    /// "iPhone16,1".
    let model: String
    let ramBytes: UInt64
    let osMajorVersion: Int
    let appleModel: AppleModelState

    var ramGB: Double { Double(ramBytes) / 1_073_741_824 }
}

/// Whether this phone can run the phone-only Brain (#32).
enum PhoneVerdict: Equatable {
    case possible(PhoneRuntime)
    case notPossible(String)

    /// The MLX model needs this much RAM: it fits the default iOS memory limit of a 6 GB phone.
    static let minRamGB = 6.0

    static func decide(_ phone: PhoneSpecs) -> PhoneVerdict {
        switch PhoneRuntime.choose(osMajorVersion: phone.osMajorVersion, appleModel: phone.appleModel) {
        case .unsupported(let reason):
            return .notPossible("Not possible on this phone: \(reason)")
        case .appleOnDevice:
            return .possible(.appleOnDevice)
        case .mlx(let model):
            // iOS reports a little under the marketing size (a 6 GB phone shows ~5.6).
            if phone.ramGB + 0.6 < minRamGB {
                return .notPossible(
                    "Not possible on this phone: the phone model needs \(Int(minRamGB)) GB of RAM and this one has \(Int(phone.ramGB.rounded())) GB."
                )
            }
            return .possible(.mlx(model))
        }
    }
}

// MARK: - The Brain order it ends with

struct BrainPlan: Equatable {
    let chosen: BrainChoice
    let order: [BrainChoice]

    /// Subscription first when online, the local model as fallback, phone-only last.
    static func make(
        subscriptions: Set<Subscription>,
        online: Bool,
        server: ComputerServer?,
        offered: [OfferedBrain],
        localModel: Bool
    ) -> BrainPlan {
        let names = Set(offered.map(\.name))
        var order: [BrainChoice] = []
        if online, let server {
            for sub in Subscription.allCases where subscriptions.contains(sub) {
                switch (sub, server) {
                case (.claude, .channel): order.append(.claudeCode)
                case (.claude, .gateway) where names.contains("anthropic"): order.append(.gateway("anthropic"))
                case (.chatgpt, .gateway) where names.contains("codex"): order.append(.gateway("codex"))
                case (.chatgpt, .gateway) where names.contains("openai"): order.append(.gateway("openai"))
                case (.gemini, .gateway) where names.contains("gemini-cli"): order.append(.gateway("gemini-cli"))
                case (.gemini, .gateway) where names.contains("gemini"): order.append(.gateway("gemini"))
                default: break
                }
            }
        }
        if localModel { order.append(.gateway("ollama")) }
        order.append(.phone)
        var seen = Set<BrainChoice>()
        order = order.filter { seen.insert($0).inserted }
        // Phone-only is chosen only when it is all there is.
        let chosen = order.first { $0 != .phone } ?? .phone
        return BrainPlan(chosen: chosen, order: order)
    }
}

// MARK: - The state machine

enum OnboardingState: Equatable {
    /// Ask about glasses, computer and subscriptions.
    case devices
    /// Looking for the computer at the address.
    case findingComputer
    /// Not found: the address field and the one command to run on the computer.
    case computerNotFound(command: String, error: String)
    case checkingSpecs
    /// The model the table picked, in plain words, waiting for the user's yes.
    case confirmDownload(SpecReport)
    /// The computer can't run any local model.
    case computerTooSmall(SpecReport)
    case downloading(model: String, fraction: Double, status: String?)
    /// No computer (or too small): the phone decides.
    case phone(PhoneVerdict)
    case testing(BrainChoice)
    case done(answer: String, brain: BrainChoice)
    case failed(step: OnboardingStep, message: String)
}

/// The computer side, over HTTP (server/src/onboarding.ts), or a stub in tests.
protocol OnboardingComputer {
    func find() async throws -> ComputerServer
    func specs() async throws -> SpecReport
    func startPull(model: String, confirmedBytes: Int64) async throws -> PullStatus
    func pullStatus(model: String) async throws -> PullStatus
    func useModel(_ model: String) async throws
    func offeredBrains() async -> [OfferedBrain]
}

/// The rest of the app: phone specs, the network, the Brain setting and the test question.
@MainActor
protocol OnboardingApp: AnyObject {
    var isOnline: Bool { get }
    func phoneSpecs() -> PhoneSpecs
    func apply(_ plan: BrainPlan)
    /// Asks one question with a picture through the Brain just set, and speaks the answer.
    func testQuestion() async throws -> String
}

@MainActor
final class OnboardingFlow: ObservableObject {
    @Published private(set) var state: OnboardingState = .devices
    @Published var answers = OnboardingAnswers()
    @Published private(set) var plan: BrainPlan?

    private let computer: OnboardingComputer
    private unowned let app: OnboardingApp
    private let sleep: (UInt64) async -> Void
    /// How often the download's progress is read.
    let pollNanos: UInt64
    /// Reads of the progress that may fail in a row (the phone lost Wi-Fi) before giving up.
    let maxReadFailures: Int
    /// Times a failed download is restarted (Ollama resumes it) before giving up.
    let maxRestarts: Int

    private var server: ComputerServer?
    private var specs: SpecReport?
    private var localModel = false

    init(
        computer: OnboardingComputer,
        app: OnboardingApp,
        pollNanos: UInt64 = 2_000_000_000,
        maxReadFailures: Int = 15,
        maxRestarts: Int = 3,
        sleep: @escaping (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }
    ) {
        self.computer = computer
        self.app = app
        self.pollNanos = pollNanos
        self.maxReadFailures = maxReadFailures
        self.maxRestarts = maxRestarts
        self.sleep = sleep
    }

    /// Step 1 done: with a computer, find it; without, check the phone.
    func submitDevices() async {
        if answers.computer == .none {
            checkPhone()
        } else {
            await findComputer()
        }
    }

    func findComputer() async {
        state = .findingComputer
        do {
            server = try await computer.find()
        } catch {
            state = .computerNotFound(command: answers.computer.setupCommand, error: error.localizedDescription)
            return
        }
        await checkSpecs()
    }

    private func checkSpecs() async {
        state = .checkingSpecs
        do {
            let report = try await computer.specs()
            specs = report
            if report.recommendation.model == nil {
                state = .computerTooSmall(report)
            } else if report.recommendation.pulled == true {
                await useModel()
            } else {
                state = .confirmDownload(report)
            }
        } catch {
            fail(error, default: .specs)
        }
    }

    /// The user said yes to the size shown.
    func confirmDownload() async {
        guard let rec = specs?.recommendation, let model = rec.model, let size = rec.downloadBytes else { return }
        state = .downloading(model: model, fraction: 0, status: nil)
        var restarts = 0
        var readFailures = 0
        do {
            var status = try await computer.startPull(model: model, confirmedBytes: size)
            while status.state != .done {
                if status.state == .failed || status.state == .idle {
                    // Ollama keeps what it has: starting again resumes the download.
                    guard restarts < maxRestarts else {
                        state = .failed(step: .download, message: status.error ?? "The download stopped.")
                        return
                    }
                    restarts += 1
                    status = try await computer.startPull(model: model, confirmedBytes: size)
                    continue
                }
                state = .downloading(model: model, fraction: status.fraction, status: status.status)
                await sleep(pollNanos)
                do {
                    status = try await computer.pullStatus(model: model)
                    readFailures = 0
                } catch {
                    // The phone's connection dropped; the computer keeps downloading.
                    readFailures += 1
                    if readFailures >= maxReadFailures { throw error }
                }
            }
        } catch {
            fail(error, default: .download)
            return
        }
        await useModel()
    }

    /// No download: subscription and phone only.
    func declineDownload() {
        checkPhone()
    }

    /// The computer is too small: the phone decides.
    func continueWithoutComputerModel() {
        checkPhone()
    }

    private func useModel() async {
        guard let model = specs?.recommendation.model else { return }
        do {
            try await computer.useModel(model)
            localModel = true
        } catch {
            fail(error, default: .brain)
            return
        }
        await finish()
    }

    private func checkPhone() {
        state = .phone(PhoneVerdict.decide(app.phoneSpecs()))
    }

    /// From the phone step: use the phone-only Brain (when possible) and test.
    func acceptPhone() async {
        guard case .phone(let verdict) = state else { return }
        if case .notPossible(let reason) = verdict, !hasAnyOtherBrain {
            state = .failed(step: .phone, message: reason)
            return
        }
        await finish()
    }

    private var hasAnyOtherBrain: Bool {
        server != nil && !answers.subscriptions.isEmpty
    }

    private func finish() async {
        let offered = server == .gateway ? await computer.offeredBrains() : []
        let plan = BrainPlan.make(
            subscriptions: answers.subscriptions,
            online: app.isOnline,
            server: server,
            offered: offered,
            localModel: localModel
        )
        self.plan = plan
        app.apply(plan)
        await runTest(plan.chosen)
    }

    private func runTest(_ brain: BrainChoice) async {
        state = .testing(brain)
        do {
            let answer = try await app.testQuestion()
            state = .done(answer: answer, brain: brain)
        } catch {
            state = .failed(step: Self.stepToFix(brain: brain, error: error), message: error.localizedDescription)
        }
    }

    /// The test question failed: the step whose setup the answering Brain needs.
    static func stepToFix(brain: BrainChoice, error: Error) -> OnboardingStep {
        if let problem = error as? OnboardingProblem { return problem.step }
        switch brain {
        case .phone: return .phone
        case .gateway("ollama"): return .download
        case .claudeCode, .gateway: return .findComputer
        }
    }

    /// Try again from the step that failed.
    func retry() async {
        guard case .failed(let step, _) = state else {
            if case .computerNotFound = state { await findComputer() }
            return
        }
        switch step {
        case .findComputer: await findComputer()
        case .specs, .ollama, .disk: await checkSpecs()
        case .download: await confirmDownload()
        case .brain: await useModel()
        case .phone: checkPhone()
        case .test: if let plan { await runTest(plan.chosen) }
        }
    }

    /// Back to the first question (Settings → Run onboarding again).
    func restart() {
        server = nil
        specs = nil
        localModel = false
        plan = nil
        state = .devices
    }

    private func fail(_ error: Error, default step: OnboardingStep) {
        if let problem = error as? OnboardingProblem {
            state = .failed(step: problem.step, message: problem.message)
        } else {
            state = .failed(step: step, message: error.localizedDescription)
        }
    }
}

// MARK: - First launch

enum OnboardingRecord {
    static let key = "OnboardingDone"

    static func isDone(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    static func markDone(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key)
    }
}
