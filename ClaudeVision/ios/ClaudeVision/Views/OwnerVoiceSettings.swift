import SwiftUI

/// Settings for Owner-only listening (ticket #10): the on/off switch and the
/// Voiceprint (record or re-record).
struct OwnerVoiceSection: View {
    @ObservedObject var session: SessionViewModel
    let accentColor: Color
    @State private var showRecorder = false

    var body: some View {
        Section {
            Toggle(isOn: $session.ownerVoice.enabled) {
                HStack(spacing: 14) {
                    icon("person.wave.2.fill", color: .indigo)
                    Text("Owner-only listening")
                }
            }

            HStack(spacing: 14) {
                icon("waveform.badge.checkmark", color: .indigo)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Voiceprint")
                    Text(voiceprintSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(session.voiceprint == nil ? "Record" : "Re-record") {
                    showRecorder = true
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 14) {
                icon("slider.horizontal.3", color: .indigo)
                Text("Match threshold")
                Spacer()
                Text("\(session.ownerVoice.threshold, specifier: "%.2f")")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        } header: {
            Label("Owner-only listening", systemImage: "person.badge.shield.checkmark")
                .textCase(nil)
                .font(.subheadline.weight(.semibold))
        } footer: {
            Text(footer)
        }
        .sheet(isPresented: $showRecorder) {
            VoiceprintRecorderView(session: session, accentColor: accentColor)
        }
    }

    private var voiceprintSummary: String {
        guard let print = session.voiceprint else { return "Not recorded" }
        return "Recorded \(print.recordedAt.formatted(date: .abbreviated, time: .shortened)) · on this phone only"
    }

    private var footer: String {
        if session.ownerVoice.enabled && session.voiceprint == nil {
            return "Record your Voiceprint first: until then every spoken message is ignored."
        }
        return "When on, only your voice reaches Claude. Each message is checked on the phone against your Voiceprint; anyone else's speech is dropped before it is sent. Typed messages are not checked. Recording the Voiceprint the first time downloads the voice model (CAM++, from FluidInference/campplus-coreml on Hugging Face); your voice itself never leaves the phone."
    }

    private func icon(_ name: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(color.opacity(0.15))
                .frame(width: 30, height: 30)
            Image(systemName: name)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(color)
        }
    }
}

/// Records the ~30 s Voiceprint reading. Wear the glasses so it goes through
/// the same mic as live use.
struct VoiceprintRecorderView: View {
    @ObservedObject var session: SessionViewModel
    let accentColor: Color
    @Environment(\.dismiss) private var dismiss
    @State private var elapsed: Double = 0
    @State private var timer: Timer?
    @State private var isFinishing = false

    private static let targetSeconds: Double = 30

    private static let passage = """
    I'm wearing my glasses and talking to Claude. Today I want to fix the hinge on \
    a kitchen cabinet, check the label on a jar of pasta sauce, and compare the \
    price of two bags of coffee. Can you tell me which screwdriver I need, how much \
    sugar is in this sauce, and which coffee is cheaper per hundred grams? Thanks. \
    Now read the numbers out loud: one, two, three, four, five, six, seven, eight, \
    nine, ten. The quick brown fox jumps over the lazy dog, and the five boxing \
    wizards jump quickly.
    """

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("Put your glasses on, then read this aloud in your normal voice for about \(Int(Self.targetSeconds)) seconds.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                ScrollView {
                    Text(Self.passage)
                        .font(.title3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                ProgressView(value: min(elapsed, Self.targetSeconds), total: Self.targetSeconds)
                    .tint(accentColor)

                statusLine

                Button(action: primaryAction) {
                    Text(primaryTitle)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.voiceprintStatus == .processing || isFinishing)
            }
            .padding()
            .navigationTitle("Voiceprint")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        stopTimer()
                        session.cancelVoiceprintRecording()
                        dismiss()
                    }
                    .disabled(session.voiceprintStatus == .processing || isFinishing)
                }
            }
        }
        .interactiveDismissDisabled(session.voiceprintStatus == .recording || session.voiceprintStatus == .processing)
        .onDisappear {
            stopTimer()
            if session.voiceprintStatus == .recording { session.cancelVoiceprintRecording() }
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch session.voiceprintStatus {
        case .idle:
            Text(session.voiceprint == nil ? "Not recorded yet." : "Voiceprint saved on this phone.")
                .font(.footnote).foregroundStyle(.secondary)
        case .recording:
            Text("Recording… \(Int(elapsed)) s").font(.footnote.monospacedDigit())
        case .processing:
            HStack { ProgressView(); Text("Making your Voiceprint…") }.font(.footnote)
        case .failed(let message):
            Text(message).font(.footnote).foregroundStyle(.red)
        }
    }

    private var primaryTitle: String {
        switch session.voiceprintStatus {
        case .recording: return "Stop and save"
        case .processing: return "Saving…"
        default: return session.voiceprint == nil ? "Start recording" : "Record again"
        }
    }

    private func primaryAction() {
        if session.voiceprintStatus == .recording {
            finish()
        } else {
            elapsed = 0
            session.startVoiceprintRecording()
            guard session.voiceprintStatus == .recording else { return }
            let t = Timer(timeInterval: 0.25, repeats: true) { _ in
                Task { @MainActor in
                    elapsed += 0.25
                    if elapsed >= Self.targetSeconds { finish() }
                }
            }
            // .common keeps it ticking while the passage scrolls.
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func finish() {
        guard !isFinishing, session.voiceprintStatus == .recording else { return }
        isFinishing = true
        stopTimer()
        Task {
            await session.finishVoiceprintRecording()
            isFinishing = false
            if session.voiceprintStatus == .idle { dismiss() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
