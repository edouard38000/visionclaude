import Foundation
import UIKit

// The onboarding's (#35) outside world: the computer over HTTP (the routes in
// server/src/onboarding.ts, on the gateway or the channel), and the app itself
// (phone specs, the Brain setting, the test question). The decisions are in
// Models/Onboarding.swift.

final class HTTPOnboardingComputer: OnboardingComputer {
    /// The Settings address, token and key; the onboarding screen updates it as they're typed.
    var config: ClaudeConfig
    /// `find()` found the gateway: it wants its own key, not the channel's token.
    private var isGateway = false

    init(config: ClaudeConfig) {
        self.config = config
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 10) -> URLRequest {
        var comps = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false)!
        let parts = path.split(separator: "?", maxSplits: 1)
        comps.path = String(parts[0])
        if parts.count > 1 { comps.percentEncodedQuery = String(parts[1]) }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.timeoutInterval = timeout
        let secret = isGateway ? config.gatewayKey : config.channelToken
        if !secret.isEmpty {
            req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    /// Sends `req`; a refusal becomes an OnboardingProblem naming the server's step.
    private func send(_ req: URLRequest, step: OnboardingStep) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct Refusal: Decodable { let error: String?; let step: String? }
            let refusal = try? JSONDecoder().decode(Refusal.self, from: data)
            if status == 401 {
                throw OnboardingProblem(step: .findComputer, message: isGateway
                    ? "The computer refused the app: check the gateway key."
                    : "The computer refused the app: set the channel token in Settings.")
            }
            if status == 404 {
                throw OnboardingProblem(step: .findComputer, message: "The computer's server is too old for onboarding: update VisionClaude on it.")
            }
            throw OnboardingProblem(
                step: OnboardingProblem.step(fromServer: refusal?.step, default: step),
                message: refusal?.error ?? "The computer answered \(status)."
            )
        }
        return data
    }

    func find() async throws -> ComputerServer {
        let data = try await send(request("/health", timeout: 5), step: .findComputer)
        let health = try JSONDecoder().decode(HealthResponse.self, from: data)
        isGateway = health.mode != "channel"
        return isGateway ? .gateway : .channel
    }

    func specs() async throws -> SpecReport {
        // The GPU probe runs commands on the computer: give it time.
        let data = try await send(request("/onboarding/specs", timeout: 30), step: .specs)
        return try JSONDecoder().decode(SpecReport.self, from: data)
    }

    func startPull(model: String, confirmedBytes: Int64) async throws -> PullStatus {
        let data = try await send(
            request("/onboarding/pull", method: "POST", body: ["model": model, "confirmedBytes": confirmedBytes]),
            step: .download
        )
        return try JSONDecoder().decode(PullStatus.self, from: data)
    }

    func pullStatus(model: String) async throws -> PullStatus {
        let query = "model=" + (model.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? model)
        let data = try await send(request("/onboarding/pull?\(query)", timeout: 8), step: .download)
        return try JSONDecoder().decode(PullStatus.self, from: data)
    }

    func useModel(_ model: String) async throws {
        _ = try await send(request("/onboarding/use", method: "POST", body: ["model": model]), step: .brain)
    }

    func offeredBrains() async -> [OfferedBrain] {
        guard let data = try? await send(request("/config", timeout: 5), step: .brain),
              let gateway = try? JSONDecoder().decode(GatewayConfig.self, from: data) else { return [] }
        return gateway.brains ?? []
    }
}

// MARK: - The app's side

extension SessionViewModel: OnboardingApp {
    var isOnline: Bool { InternetMonitor.shared.isOnline }

    func phoneSpecs() -> PhoneSpecs {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return PhoneSpecs(
            model: model,
            ramBytes: ProcessInfo.processInfo.physicalMemory,
            osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            appleModel: PhoneBrainService.currentAppleModelState()
        )
    }

    func apply(_ plan: BrainPlan) {
        var next = config
        next.brain = plan.chosen
        next.brainOrder = plan.order
        config = next
    }

    /// A picture filled with red: the Brain is asked its colour.
    static func testPicture() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64))
        let image = renderer.image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        return image.jpegData(compressionQuality: 0.8) ?? Data()
    }
}
