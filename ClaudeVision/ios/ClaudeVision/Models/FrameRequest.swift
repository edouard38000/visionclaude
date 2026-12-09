import Foundation

/// Look (spec #2, ticket #6): when Claude calls the channel's `look` tool, the
/// server sends `{"type":"frame_request","id":…,"detail":"normal"|"high"}` on
/// the WebSocket, and the phone answers with a fresh Frame in a `frame`
/// message. Pattern from evalstate/mcp-webcam (MIT): the server asks, the
/// client captures and posts the image back.
struct FrameRequest: Equatable {
    enum Detail: String {
        case normal
        case high
    }

    /// Long edge of a high-detail Frame, for reading small text: the full size
    /// of the phone camera (1920x1080) and of the glasses (720x1280).
    static let highDetailLongEdge = 1920

    let id: String
    let detail: Detail

    /// Reads a WebSocket message; nil unless it is a frame request with an id.
    /// An unknown detail is treated as normal.
    init?(json: [String: Any]) {
        guard json["type"] as? String == "frame_request",
              let id = json["id"] as? String, !id.isEmpty else { return nil }
        self.id = id
        self.detail = Detail(rawValue: json["detail"] as? String ?? "") ?? .normal
    }

    /// The long edge the answering Frame is sized to: the usual Frame size, or
    /// the high-detail size (never smaller than the usual one).
    func longEdge(normal: Int) -> Int {
        switch detail {
        case .normal: return normal
        case .high: return max(normal, Self.highDetailLongEdge)
        }
    }

    /// The `frame` message that answers this request.
    func answer(image: Data, source: String) -> [String: Any] {
        [
            "type": "frame",
            "request_id": id,
            "detail": detail.rawValue,
            "source": source,
            "image": image.base64EncodedString(),
        ]
    }
}
