import SwiftUI

/// The first-run onboarding (#35): what the user has, the computer's specs, the
/// model download, the phone check, and one test question. Shown on first
/// launch and from Settings → Run onboarding again. The steps are decided in
/// OnboardingFlow (Models/Onboarding.swift).
struct OnboardingView: View {
    @ObservedObject var session: SessionViewModel
    @StateObject private var flow: OnboardingFlow
    private let computer: HTTPOnboardingComputer
    @Environment(\.dismiss) private var dismiss

    private let accent = Color(red: 232/255, green: 123/255, blue: 53/255)

    init(session: SessionViewModel) {
        self.session = session
        let computer = HTTPOnboardingComputer(config: session.config)
        self.computer = computer
        _flow = StateObject(wrappedValue: OnboardingFlow(computer: computer, app: session))
    }

    var body: some View {
        NavigationStack {
            List { content }
                .listStyle(.insetGrouped)
                .navigationTitle("Set up")
                .navigationBarTitleDisplayMode(.inline)
                .tint(accent)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(isFinished ? "Done" : "Skip") { finish() }
                    }
                }
        }
        .interactiveDismissDisabled()
    }

    private var isFinished: Bool {
        if case .done = flow.state { return true }
        return false
    }

    private func finish() {
        OnboardingRecord.markDone()
        dismiss()
    }

    /// Runs a step with the address, token and key as they are in the fields now.
    private func run(_ step: @escaping () async -> Void) {
        computer.config = session.config
        Task { await step() }
    }

    @ViewBuilder
    private var content: some View {
        switch flow.state {
        case .devices:
            devicesStep
        case .findingComputer:
            busy("Looking for your \(flow.answers.computer.label) at \(session.config.gatewayHost)…")
        case .computerNotFound(let command, let error):
            Section {
                Text("Couldn't reach the computer: \(error)").foregroundStyle(.secondary)
                Text("On the computer, in the VisionClaude folder, run:")
                Text(command).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Text("Then type the address it shows, with the phone on the same Wi-Fi (or the computer on the phone's hotspot).")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text(OnboardingStep.findComputer.rawValue) }
            addressSection
            Section { Button("Try again") { run { await flow.retry() } } }
        case .checkingSpecs:
            busy("Reading the computer's specs…")
        case .confirmDownload(let report):
            specsSection(report)
            Section {
                LabeledContent("Model", value: report.recommendation.model ?? "")
                LabeledContent("Download", value: report.recommendation.download ?? "")
                LabeledContent("Speed", value: report.recommendation.speed ?? "")
                Text("Picked for \(report.recommendation.why). It downloads once, while online, and then answers even without internet.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Download \(report.recommendation.download ?? "")") { run { await flow.confirmDownload() } }
                Button("Not now", role: .cancel) { flow.declineDownload() }
            } header: { Text("Best local model for this computer") }
        case .computerTooSmall(let report):
            specsSection(report)
            Section {
                Text("No local model fits this computer: \(report.recommendation.why).")
                Button("Continue") { flow.continueWithoutComputerModel() }
            }
        case .downloading(let model, let fraction, let status):
            Section {
                ProgressView(value: fraction) {
                    Text("Downloading \(model)…")
                } currentValueLabel: {
                    Text("\(Int(fraction * 100))%" + (status.map { " · \($0)" } ?? ""))
                }
                Text("You can leave this screen open: if the connection drops, the download picks up where it stopped.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text(OnboardingStep.download.rawValue) }
        case .phone(let verdict):
            phoneStep(verdict)
        case .testing(let brain):
            busy("Asking \(brain.label) what it sees in a test picture…")
        case .done(let answer, let brain):
            Section {
                Label("\(brain.label) answered: “\(answer)”", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if let plan = flow.plan {
                    Text("Brain order: " + plan.order.map(\.label).joined(separator: " → "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Done") { finish() }
            } header: { Text("All set") }
        case .failed(let step, let message):
            Section {
                Label("Step to fix: \(step.rawValue)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
            }
            if step == .findComputer { addressSection }
            if step == .phone { PhoneBrainSection(phone: session.phoneBrain) }
            Section {
                Button("Try again") { run { await flow.retry() } }
                Button("Start over") { flow.restart() }
            }
        }
    }

    // MARK: Steps

    @ViewBuilder
    private var devicesStep: some View {
        Section {
            Picker("Glasses", selection: $flow.answers.glasses) {
                ForEach(GlassesKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Picker("Computer", selection: $flow.answers.computer) {
                ForEach(ComputerKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        } header: {
            Text("What do you have?")
        } footer: {
            Text("A computer runs much bigger, faster models than the phone. Without one, a small model on the phone answers.")
        }
        Section {
            ForEach(Subscription.allCases, id: \.self) { sub in
                Toggle(sub.label, isOn: Binding(
                    get: { flow.answers.subscriptions.contains(sub) },
                    set: { on in
                        if on { flow.answers.subscriptions.insert(sub) } else { flow.answers.subscriptions.remove(sub) }
                    }
                ))
            }
        } header: {
            Text("AI subscriptions you pay for")
        } footer: {
            Text("They answer first when you're online; the local model takes over without internet.")
        }
        if flow.answers.computer != .none { addressSection }
        Section {
            Button("Continue") { run { await flow.submitDevices() } }
        }
    }

    private var addressSection: some View {
        Section {
            TextField("Computer address (e.g. mac.local)", text: $session.config.gatewayHost)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            SecureField("Channel token (Claude Code only)", text: $session.config.channelToken)
            SecureField("Gateway key (only if the gateway has one)", text: $session.config.gatewayKey)
        } header: {
            Text("Your computer")
        }
    }

    private func specsSection(_ report: SpecReport) -> some View {
        Section {
            Text(report.summary)
        } header: {
            Text("This computer")
        }
    }

    @ViewBuilder
    private func phoneStep(_ verdict: PhoneVerdict) -> some View {
        switch verdict {
        case .possible:
            Section {
                Text("This phone can answer on its own with a small model: slower and simpler than a computer, and it works anywhere.")
            } header: { Text(OnboardingStep.phone.rawValue) }
            PhoneBrainSection(phone: session.phoneBrain)
            Section { Button("Use it and test") { run { await flow.acceptPhone() } } }
        case .notPossible(let reason):
            Section {
                Text(reason)
            } header: { Text(OnboardingStep.phone.rawValue) }
            Section { Button("Continue") { run { await flow.acceptPhone() } } }
        }
    }

    private func busy(_ text: String) -> some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                Text(text)
            }
        }
    }
}
