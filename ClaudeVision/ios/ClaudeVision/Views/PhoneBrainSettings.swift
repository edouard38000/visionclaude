import SwiftUI

/// Settings rows for the phone-only Brain (#32): which model answers on the
/// phone, its size, the download (size shown first) and a delete button.
struct PhoneBrainSection: View {
    @ObservedObject var phone: PhoneBrainService
    @State private var askSize: Int64?
    @State private var gateMessage: String?

    var body: some View {
        Section {
            switch phone.runtime {
            case .appleOnDevice:
                LabeledContent("Model", value: "Apple on-device model")
                LabeledContent("Size", value: "Built into iOS")
            case .mlx(let model):
                LabeledContent("Model", value: model.name)
                LabeledContent("Size", value: phone.sizeBytes.map(DownloadGate.sizeText) ?? "Unknown")
                LabeledContent("License", value: model.license)
                mlxRows
            case .unsupported(let reason):
                Text(reason).foregroundStyle(.secondary)
            }
            if let gateMessage {
                Text(gateMessage).font(.caption).foregroundStyle(.secondary)
            }
            if let error = phone.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text("Phone-only Brain")
        } footer: {
            Text("Answers on the phone when no computer can be reached: slower and simpler, and the last step of the order above. The model downloads once, while online.")
        }
        .task {
            await phone.refresh()
            await phone.fetchSize()
        }
        .alert(
            "Download the phone model?",
            isPresented: Binding(get: { askSize != nil }, set: { if !$0 { askSize = nil } }),
            presenting: askSize
        ) { size in
            Button("Download \(DownloadGate.sizeText(size))") {
                Task { show(await phone.download(confirmedSize: size)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { size in
            Text("It takes \(DownloadGate.sizeText(size)) on this phone. Use Wi-Fi if your data plan is limited.")
        }
    }

    @ViewBuilder
    private var mlxRows: some View {
        switch phone.status {
        case .ready:
            LabeledContent("Status", value: "On this phone")
            Button("Delete the phone model", role: .destructive) {
                Task { await phone.deleteModel() }
            }
        case .downloading(let fraction):
            ProgressView(value: fraction) {
                Text("Downloading…")
            }
        case .needsDownload:
            Button("Download…") { show(phone.gate(confirmedSize: nil)) }
        case .unavailable(let reason):
            Text(reason).foregroundStyle(.secondary)
        }
    }

    private func show(_ gate: DownloadGate) {
        gateMessage = nil
        switch gate {
        case .confirm(let size): askSize = size
        case .start, .alreadyDownloaded: break
        case .offline: gateMessage = "No internet: connect to download the model."
        case .sizeUnknown: gateMessage = "The download size isn't known yet. Try again online."
        case .notEnoughSpace(let size, let free):
            gateMessage = "Needs \(DownloadGate.sizeText(size + DownloadGate.headroomBytes)) free; \(DownloadGate.sizeText(free)) left."
        }
    }
}
