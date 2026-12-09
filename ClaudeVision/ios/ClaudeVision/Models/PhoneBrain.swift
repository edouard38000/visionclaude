import Foundation

// Phone-only Brain (spec #25, ticket #32): a small vision model on the iPhone,
// the last step of the Brain fallback order. This file is the pure part: which
// runtime answers, the prompt, and the download-size gate. No FoundationModels,
// no MLX, no network, so it is tested host-less. PhoneBrainService runs it.

/// Which on-device runtime answers for the phone-only Brain.
enum PhoneRuntime: Equatable {
    /// Apple's on-device Foundation Models (Apple Intelligence). Takes images
    /// since iOS 27; built into iOS, nothing to download.
    case appleOnDevice
    /// A small vision model run with MLX Swift, downloaded once.
    case mlx(PhoneModel)
    /// Neither can run on this phone.
    case unsupported(String)

    /// Apple's model when it is ready on this phone, else the MLX model.
    /// Both go through Foundation Models' `LanguageModelSession`, which takes
    /// images from iOS 27 only, so older iOS gets no phone-only Brain.
    static func choose(osMajorVersion: Int, appleModel: AppleModelState, mlxModel: PhoneModel = .default) -> PhoneRuntime {
        guard osMajorVersion >= 27 else {
            return .unsupported("Phone-only answers need iOS 27 or later.")
        }
        switch appleModel {
        case .available:
            return .appleOnDevice
        case .notEnabled, .notReady, .deviceNotEligible, .noImageInput:
            // Not enabled or still downloading on Apple's side: the MLX model
            // answers now rather than wait on a setting the user may never change.
            return .mlx(mlxModel)
        }
    }
}

/// Apple's on-device model, as `SystemLanguageModel.availability` reports it.
enum AppleModelState: Equatable {
    case available
    /// Apple Intelligence is off in Settings.
    case notEnabled
    /// iOS is still downloading Apple's model.
    case notReady
    /// The phone can't run Apple Intelligence.
    case deviceNotEligible
    /// Apple's model on this phone doesn't list image input.
    case noImageInput
}

/// A vision model the phone downloads and runs with MLX Swift.
struct PhoneModel: Equatable, Hashable {
    /// Hugging Face repo, in the MLX format.
    let repo: String
    /// Pinned commit, so the files (and the size shown) never change underneath.
    let revision: String
    let name: String
    let license: String
    /// Download size when the Hub can't be asked (offline): the pinned commit's files.
    let knownSizeBytes: Int64

    /// PLACEHOLDER default: the test-script ticket (#12) times the candidates on
    /// an iPhone and sets the real one. Qwen2-VL 2B in 4 bits: Apache-2.0,
    /// 1.26 GB, fits the default iOS memory limit of a 6 GB phone.
    static let `default` = PhoneModel(
        repo: "mlx-community/Qwen2-VL-2B-Instruct-4bit",
        revision: "01af461cdb9574acc09084a0ef94e216e142b085",
        name: "Qwen2-VL 2B (4-bit)",
        license: "Apache-2.0",
        knownSizeBytes: 1_261_853_827
    )

    /// The Hub API URL that lists the pinned commit's files with their sizes.
    var hubInfoURL: URL {
        URL(string: "https://huggingface.co/api/models/\(repo)/revision/\(revision)?blobs=true")!
    }

    /// Files the MLX loader downloads: weights, configs and tokenizer files.
    static func isDownloaded(_ filename: String) -> Bool {
        let lower = filename.lowercased()
        if lower.hasPrefix(".") || lower.hasSuffix(".md") { return false }
        return [".safetensors", ".json", ".txt", ".jinja", ".model"].contains { lower.hasSuffix($0) }
    }

    /// Download size from the Hub API's model info (`?blobs=true`): the sizes of
    /// the files the loader fetches. Nil when the answer has no sizes.
    static func downloadSize(fromHubInfo data: Data) -> Int64? {
        struct Info: Decodable {
            struct Sibling: Decodable { let rfilename: String; let size: Int64? }
            let siblings: [Sibling]?
        }
        guard let info = try? JSONDecoder().decode(Info.self, from: data),
              let siblings = info.siblings else { return nil }
        let wanted = siblings.filter { isDownloaded($0.rfilename) }
        guard !wanted.isEmpty, wanted.allSatisfy({ $0.size != nil }) else { return nil }
        return wanted.reduce(0) { $0 + ($1.size ?? 0) }
    }
}

// MARK: - Download-size gate

/// What may happen when the user asks for the phone model. The download starts
/// only once the user has seen its size and said yes, while online, with room.
enum DownloadGate: Equatable {
    /// Show the size and ask first.
    case confirm(sizeBytes: Int64)
    /// The user saw the size and agreed: download now.
    case start(sizeBytes: Int64)
    /// Already on the phone: nothing to download.
    case alreadyDownloaded
    /// No internet: the download waits until the phone is online.
    case offline
    /// The size isn't known yet (Hub not asked, no fallback): never start blind.
    case sizeUnknown
    /// Not enough free space for the files plus headroom.
    case notEnoughSpace(sizeBytes: Int64, freeBytes: Int64)

    /// Free space kept on top of the files, so the phone isn't left full.
    static let headroomBytes: Int64 = 1_000_000_000

    static func decide(
        sizeBytes: Int64?,
        freeBytes: Int64?,
        online: Bool,
        downloaded: Bool,
        userConfirmedSize: Int64?
    ) -> DownloadGate {
        if downloaded { return .alreadyDownloaded }
        guard online else { return .offline }
        guard let size = sizeBytes, size > 0 else { return .sizeUnknown }
        if let free = freeBytes, free < size + headroomBytes {
            return .notEnoughSpace(sizeBytes: size, freeBytes: free)
        }
        // A yes counts only for the size that was shown: a bigger download asks again.
        if let confirmed = userConfirmedSize, confirmed >= size {
            return .start(sizeBytes: size)
        }
        return .confirm(sizeBytes: size)
    }

    static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Prompt

/// The instructions and prompt for a small on-device model. Short on purpose:
/// the phone's context window is small and every token slows the first word.
enum PhonePrompt {
    /// Longest mode context and question kept, in characters.
    static let maxModeContext = 600
    static let maxQuestion = 800

    static func instructions(modeName: String, modeContext: String) -> String {
        var lines = [
            "You are the voice of smart glasses. The person asks about what they see.",
            "Answer in one to three short sentences, as they will be spoken aloud.",
            "No markdown, no lists, no emoji.",
            "If the picture doesn't show the answer, say so in one sentence. Never guess text you can't read.",
        ]
        let context = clip(modeContext, to: maxModeContext)
        if !context.isEmpty {
            lines.append("Mode \(modeName.trimmingCharacters(in: .whitespacesAndNewlines)): \(context)")
        }
        return lines.joined(separator: "\n")
    }

    static func prompt(question: String, hasImage: Bool) -> String {
        let q = clip(question, to: maxQuestion)
        return hasImage
            ? "The picture is what the glasses see now.\n\(q)"
            : "No picture this time.\n\(q)"
    }

    /// Trims whitespace and cuts to `limit` characters on a word boundary.
    static func clip(_ text: String, to limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let cut = trimmed.prefix(limit)
        if let space = cut.lastIndex(where: { $0.isWhitespace }) {
            return String(cut[..<space]) + "…"
        }
        return String(cut) + "…"
    }
}
