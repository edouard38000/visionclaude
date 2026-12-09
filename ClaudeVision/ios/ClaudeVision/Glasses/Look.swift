import UIKit

/// A picture ready for Claude: the glasses' image after Frame prep.
struct Frame: Equatable {
    let jpeg: Data
    /// The channel server's `source` for this Frame.
    let source: String
}

/// Look: one picture from the active glasses, through Frame prep (ticket #8),
/// whatever the brand. Prep runs off the main actor.
@MainActor
enum Look {
    static func frame(from glasses: any Glasses, longEdge: Int, jpegQuality: Double) async throws -> Frame {
        let image = try await glasses.look()
        let source = glasses.channelSource
        let jpeg = await Task.detached(priority: .userInitiated) {
            FramePrep.jpeg(from: image, longEdge: longEdge, jpegQuality: jpegQuality)
        }.value
        guard let jpeg else { throw GlassesError.noFrame }
        return Frame(jpeg: jpeg, source: source)
    }
}
