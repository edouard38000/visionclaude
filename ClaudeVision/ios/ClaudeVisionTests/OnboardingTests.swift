import XCTest

// First-run onboarding (#35): the state machine against a stubbed computer (its
// spec report and a scripted Ollama download) and a stubbed app. No network.

private let GiB: Int64 = 1_073_741_824

private func report(model: String? = "gemma4:e4b", pulled: Bool = false, why: String = "16 GB unified memory (Apple Silicon)") -> SpecReport {
    SpecReport(
        os: "macOS 15.2", platform: "darwin", arch: "arm64", chip: "Apple M2 Pro", ramGb: 16,
        gpus: [.init(name: "Apple M2 Pro", vramGb: nil)], freeDiskGb: 120,
        ollama: .init(installed: true, running: true, models: []),
        recommendation: .init(
            model: model, why: why,
            download: model == nil ? nil : "~7 GB",
            downloadBytes: model == nil ? nil : 7 * GiB,
            speed: model == nil ? nil : "a few seconds per answer",
            pulled: model == nil ? nil : pulled
        ),
        setupCommand: "./setup.sh --ollama-only"
    )
}

private func pull(_ state: PullStatus.State, _ done: Int64, error: String? = nil) -> PullStatus {
    PullStatus(model: "gemma4:e4b", state: state, status: "pulling", completedBytes: done, totalBytes: 1000, attempts: 1, error: error)
}

private struct Down: Error, LocalizedError {
    var errorDescription: String? { "The network connection was lost." }
}

/// The computer: its server, its specs and a scripted Ollama download.
private final class StubComputer: OnboardingComputer {
    var server: ComputerServer? = .gateway
    var specReport = report()
    var specError: Error?
    /// What each startPull answers, in order (the last one repeats).
    var starts: [Result<PullStatus, Error>] = [.success(pull(.pulling, 0))]
    /// What each pullStatus answers, in order (the last one repeats).
    var reads: [Result<PullStatus, Error>] = [.success(pull(.done, 1000))]
    var useError: Error?
    var offered: [OfferedBrain] = [OfferedBrain(name: "anthropic", vision: true, tools: true, local: false)]

    private(set) var startCalls: [(String, Int64)] = []
    private(set) var readCalls = 0
    private(set) var used: [String] = []

    func find() async throws -> ComputerServer {
        guard let server else { throw Down() }
        return server
    }
    func specs() async throws -> SpecReport {
        if let specError { throw specError }
        return specReport
    }
    func startPull(model: String, confirmedBytes: Int64) async throws -> PullStatus {
        startCalls.append((model, confirmedBytes))
        let r = starts.count > 1 ? starts.removeFirst() : starts[0]
        return try r.get()
    }
    func pullStatus(model: String) async throws -> PullStatus {
        readCalls += 1
        let r = reads.count > 1 ? reads.removeFirst() : reads[0]
        return try r.get()
    }
    func useModel(_ model: String) async throws {
        if let useError { throw useError }
        used.append(model)
    }
    func offeredBrains() async -> [OfferedBrain] {
        offered + (used.isEmpty ? [] : [OfferedBrain(name: "ollama", vision: true, tools: false, local: true)])
    }
}

@MainActor
private final class StubApp: OnboardingApp {
    var isOnline = true
    var phone = PhoneSpecs(model: "iPhone17,1", ramBytes: 8 * 1_073_741_824, osMajorVersion: 27, appleModel: .notEnabled)
    var testResult: Result<String, Error> = .success("It's red.")
    private(set) var applied: [BrainPlan] = []
    private(set) var tests = 0

    func phoneSpecs() -> PhoneSpecs { phone }
    func apply(_ plan: BrainPlan) { applied.append(plan) }
    func testQuestion() async throws -> String {
        tests += 1
        return try testResult.get()
    }
}

@MainActor
final class OnboardingTests: XCTestCase {
    private var computer: StubComputer!
    private var app: StubApp!
    private var flow: OnboardingFlow!

    override func setUp() async throws {
        computer = StubComputer()
        app = StubApp()
        flow = OnboardingFlow(computer: computer, app: app, pollNanos: 0, maxReadFailures: 3, maxRestarts: 2, sleep: { _ in })
        flow.answers = OnboardingAnswers(glasses: .meta, computer: .mac, subscriptions: [.claude])
    }

    // MARK: Spec report parsing

    func testDecodesTheServersSpecReport() throws {
        // As server/src/onboarding.ts sends it for a Windows PC.
        let json = """
        {"os":"Windows 11 (build 22631)","platform":"win32","arch":"x64","chip":"AMD Ryzen 7 7800X3D",
         "ramGb":32,"gpus":[{"name":"NVIDIA GeForce RTX 4090","vramGb":24}],"freeDiskGb":412.5,
         "ollama":{"installed":true,"running":false,"models":[]},
         "recommendation":{"model":"gemma4:26b","why":"24 GB graphics memory","download":"~17 GB",
           "downloadBytes":18253611008,"speed":"slower, the most detailed answers","pulled":false},
         "setupCommand":".\\\\setup.ps1 -OllamaOnly"}
        """
        let r = try JSONDecoder().decode(SpecReport.self, from: Data(json.utf8))
        XCTAssertEqual(r.gpus.first?.vramGb, 24)
        XCTAssertEqual(r.recommendation.model, "gemma4:26b")
        XCTAssertEqual(r.recommendation.downloadBytes, 17 * GiB)
        XCTAssertEqual(r.setupCommand, ".\\setup.ps1 -OllamaOnly")
        XCTAssertEqual(r.summary, "Windows 11 (build 22631) · AMD Ryzen 7 7800X3D · 32 GB RAM · NVIDIA GeForce RTX 4090 (24 GB) · 412 GB free")
    }

    func testDecodesTooSmallAndPullStatus() throws {
        let json = """
        {"os":"macOS 15.2","platform":"darwin","arch":"arm64","chip":"Apple M1","ramGb":4,"gpus":[{"name":"Apple M1"}],
         "freeDiskGb":20,"ollama":{"installed":false,"running":false,"models":[]},
         "recommendation":{"model":null,"why":"4 GB RAM: a local vision model needs at least 8 GB"},"setupCommand":"./setup.sh --ollama-only"}
        """
        let r = try JSONDecoder().decode(SpecReport.self, from: Data(json.utf8))
        XCTAssertNil(r.recommendation.model)
        XCTAssertEqual(r.summary, "macOS 15.2 · Apple M1 · 4 GB RAM · 20 GB free")

        let p = try JSONDecoder().decode(PullStatus.self, from: Data(#"{"model":"m","state":"pulling","completedBytes":250,"totalBytes":1000,"attempts":2}"#.utf8))
        XCTAssertEqual(p.fraction, 0.25)
        XCTAssertEqual(p.state, .pulling)
    }

    // MARK: Computer path

    func testHappyPathAsksFirstDownloadsSetsTheOrderAndTests() async {
        await flow.submitDevices()
        guard case .confirmDownload(let r) = flow.state else { return XCTFail("\(flow.state)") }
        XCTAssertEqual(r.recommendation.model, "gemma4:e4b")
        XCTAssertTrue(computer.startCalls.isEmpty, "nothing downloads before the yes")

        await flow.confirmDownload()
        XCTAssertEqual(computer.startCalls.first?.0, "gemma4:e4b")
        XCTAssertEqual(computer.startCalls.first?.1, 7 * GiB, "the yes is for the size shown")
        XCTAssertEqual(computer.used, ["gemma4:e4b"])
        XCTAssertEqual(app.applied.last, BrainPlan(chosen: .gateway("anthropic"), order: [.gateway("anthropic"), .gateway("ollama"), .phone]))
        XCTAssertEqual(flow.state, .done(answer: "It's red.", brain: .gateway("anthropic")))
    }

    func testProgressIsShownWhileDownloading() async {
        computer.reads = [.success(pull(.pulling, 300)), .success(pull(.pulling, 600)), .success(pull(.done, 1000))]
        var seen: [Double] = []
        let watch = flow.$state.sink { if case .downloading(_, let f, _) = $0 { seen.append(f) } }
        await flow.submitDevices()
        await flow.confirmDownload()
        watch.cancel()
        XCTAssertEqual(seen, [0, 0, 0.3, 0.6])
        XCTAssertEqual(computer.readCalls, 3)
    }

    func testADroppedPhoneConnectionKeepsReadingAndAFailedPullResumes() async {
        computer.reads = [
            .failure(Down()), .failure(Down()),          // the phone lost Wi-Fi for a moment
            .success(pull(.failed, 600, error: "connection dropped")), // Ollama's side dropped
            .success(pull(.done, 1000)),
        ]
        computer.starts = [.success(pull(.pulling, 0)), .success(pull(.pulling, 600))]
        await flow.submitDevices()
        await flow.confirmDownload()
        XCTAssertEqual(computer.startCalls.count, 2, "started again: Ollama resumes from 600")
        XCTAssertEqual(flow.state, .done(answer: "It's red.", brain: .gateway("anthropic")))
    }

    func testADownloadThatKeepsFailingNamesTheDownloadStep() async {
        computer.starts = [.success(pull(.failed, 600, error: "download stopped after 5 tries"))]
        await flow.submitDevices()
        await flow.confirmDownload()
        XCTAssertEqual(computer.startCalls.count, 3, "first try and 2 restarts")
        XCTAssertEqual(flow.state, .failed(step: .download, message: "download stopped after 5 tries"))
    }

    func testThePhoneLosingTheComputerForGoodFailsTheDownload() async {
        computer.reads = [.failure(Down())]
        await flow.submitDevices()
        await flow.confirmDownload()
        XCTAssertEqual(computer.readCalls, 3)
        guard case .failed(.download, _) = flow.state else { return XCTFail("\(flow.state)") }
    }

    func testNotEnoughDiskAndNoOllamaNameTheirSteps() async {
        computer.starts = [.failure(OnboardingProblem(step: .disk, message: "not enough free disk"))]
        await flow.submitDevices()
        await flow.confirmDownload()
        XCTAssertEqual(flow.state, .failed(step: .disk, message: "not enough free disk"))

        computer.starts = [.failure(OnboardingProblem(step: .ollama, message: "Ollama is not installed: run ./setup.sh --ollama-only"))]
        await flow.retry() // .disk retries from the spec check
        await flow.confirmDownload()
        XCTAssertEqual(flow.state, .failed(step: .ollama, message: "Ollama is not installed: run ./setup.sh --ollama-only"))

        computer.starts = [.success(pull(.pulling, 0))]
        await flow.retry()
        await flow.confirmDownload()
        XCTAssertEqual(flow.state, .done(answer: "It's red.", brain: .gateway("anthropic")))
    }

    func testAModelAlreadyPulledSkipsTheDownload() async {
        computer.specReport = report(pulled: true)
        await flow.submitDevices()
        XCTAssertTrue(computer.startCalls.isEmpty)
        XCTAssertEqual(computer.used, ["gemma4:e4b"])
        XCTAssertEqual(flow.state, .done(answer: "It's red.", brain: .gateway("anthropic")))
    }

    func testComputerNotFoundShowsTheCommandThenRetries() async {
        computer.server = nil
        flow.answers.computer = .windows
        await flow.submitDevices()
        XCTAssertEqual(flow.state, .computerNotFound(command: ".\\setup.ps1", error: "The network connection was lost."))
        computer.server = .gateway
        await flow.retry()
        guard case .confirmDownload = flow.state else { return XCTFail("\(flow.state)") }
    }

    func testAComputerTooSmallGoesToThePhone() async {
        computer.specReport = report(model: nil, why: "4 GB RAM: a local vision model needs at least 8 GB")
        await flow.submitDevices()
        guard case .computerTooSmall = flow.state else { return XCTFail("\(flow.state)") }
        flow.continueWithoutComputerModel()
        XCTAssertEqual(flow.state, .phone(.possible(.mlx(.default))))
        await flow.acceptPhone()
        // Online with Claude on the gateway: the subscription answers, phone-only is the fallback.
        XCTAssertEqual(app.applied.last, BrainPlan(chosen: .gateway("anthropic"), order: [.gateway("anthropic"), .phone]))
        XCTAssertTrue(computer.used.isEmpty)
    }

    func testDecliningTheDownloadKeepsTheSubscription() async {
        await flow.submitDevices()
        flow.declineDownload()
        guard case .phone = flow.state else { return XCTFail("\(flow.state)") }
        await flow.acceptPhone()
        XCTAssertTrue(computer.startCalls.isEmpty)
        XCTAssertEqual(app.applied.last?.chosen, .gateway("anthropic"))
    }

    func testSpecsUnreadableNamesTheCheckStep() async {
        computer.specError = Down()
        await flow.submitDevices()
        XCTAssertEqual(flow.state, .failed(step: .specs, message: "The network connection was lost."))
    }

    // MARK: No computer

    func testNoComputerAndAPhoneThatCanRunsThePhoneBrain() async {
        flow.answers = OnboardingAnswers(glasses: .none, computer: .none, subscriptions: [])
        await flow.submitDevices()
        XCTAssertEqual(flow.state, .phone(.possible(.mlx(.default))))
        await flow.acceptPhone()
        XCTAssertEqual(app.applied.last, BrainPlan(chosen: .phone, order: [.phone]))
        XCTAssertEqual(flow.state, .done(answer: "It's red.", brain: .phone))
    }

    func testNoComputerAndAPhoneThatCantSaysSoClearly() async {
        flow.answers = OnboardingAnswers(glasses: .none, computer: .none, subscriptions: [])
        app.phone = PhoneSpecs(model: "iPhone12,1", ramBytes: 4 * 1_073_741_824, osMajorVersion: 27, appleModel: .deviceNotEligible)
        await flow.submitDevices()
        guard case .phone(.notPossible(let reason)) = flow.state else { return XCTFail("\(flow.state)") }
        XCTAssertTrue(reason.hasPrefix("Not possible on this phone"))
        XCTAssertTrue(reason.contains("6 GB"))
        await flow.acceptPhone()
        XCTAssertEqual(flow.state, .failed(step: .phone, message: reason))
        XCTAssertEqual(app.tests, 0)
    }

    func testPhoneVerdicts() {
        func phone(_ ram: UInt64, ios: Int, apple: AppleModelState) -> PhoneVerdict {
            PhoneVerdict.decide(PhoneSpecs(model: "x", ramBytes: ram * 1_073_741_824, osMajorVersion: ios, appleModel: apple))
        }
        XCTAssertEqual(phone(8, ios: 27, apple: .available), .possible(.appleOnDevice))
        XCTAssertEqual(phone(6, ios: 27, apple: .notEnabled), .possible(.mlx(.default)))
        XCTAssertEqual(phone(4, ios: 27, apple: .available), .possible(.appleOnDevice), "Apple's model needs no extra RAM")
        guard case .notPossible(let old) = phone(8, ios: 26, apple: .available) else { return XCTFail() }
        XCTAssertTrue(old.contains("iOS 27"))
        guard case .notPossible = phone(4, ios: 27, apple: .notEnabled) else { return XCTFail() }
    }

    // MARK: The test question

    func testAFailedTestNamesTheStepToFix() async {
        app.testResult = .failure(Down())
        await flow.submitDevices()
        await flow.confirmDownload()
        XCTAssertEqual(flow.state, .failed(step: .findComputer, message: "The network connection was lost."))

        // The user fixes the computer and tries again: the model is there by now.
        app.testResult = .success("Red.")
        computer.specReport = report(pulled: true)
        await flow.retry()
        XCTAssertEqual(flow.state, .done(answer: "Red.", brain: .gateway("anthropic")))
    }

    func testStepToFixFollowsTheBrain() {
        XCTAssertEqual(OnboardingFlow.stepToFix(brain: .phone, error: Down()), .phone)
        XCTAssertEqual(OnboardingFlow.stepToFix(brain: .gateway("ollama"), error: Down()), .download)
        XCTAssertEqual(OnboardingFlow.stepToFix(brain: .claudeCode, error: Down()), .findComputer)
        XCTAssertEqual(OnboardingFlow.stepToFix(brain: .claudeCode, error: OnboardingProblem(step: .brain, message: "x")), .brain)
    }

    // MARK: Brain order

    func testOrderSubscriptionFirstWhenOnlineLocalModelAsFallback() {
        let offered = [
            OfferedBrain(name: "codex", vision: true, tools: true, local: false),
            OfferedBrain(name: "gemini-cli", vision: true, tools: true, local: false),
            OfferedBrain(name: "ollama", vision: true, tools: false, local: true),
        ]
        let plan = BrainPlan.make(subscriptions: [.chatgpt, .gemini], online: true, server: .gateway, offered: offered, localModel: true)
        XCTAssertEqual(plan.order, [.gateway("codex"), .gateway("gemini-cli"), .gateway("ollama"), .phone])
        XCTAssertEqual(plan.chosen, .gateway("codex"))

        let offline = BrainPlan.make(subscriptions: [.chatgpt], online: false, server: .gateway, offered: offered, localModel: true)
        XCTAssertEqual(offline, BrainPlan(chosen: .gateway("ollama"), order: [.gateway("ollama"), .phone]))

        let channel = BrainPlan.make(subscriptions: [.claude], online: true, server: .channel, offered: [], localModel: true)
        XCTAssertEqual(channel.order, [.claudeCode, .gateway("ollama"), .phone])

        let nothing = BrainPlan.make(subscriptions: [.chatgpt], online: true, server: .gateway, offered: [], localModel: false)
        XCTAssertEqual(nothing, BrainPlan(chosen: .phone, order: [.phone]))
    }

    func testRestartGoesBackToTheFirstQuestion() async {
        await flow.submitDevices()
        flow.restart()
        XCTAssertEqual(flow.state, .devices)
        XCTAssertNil(flow.plan)
    }
}
