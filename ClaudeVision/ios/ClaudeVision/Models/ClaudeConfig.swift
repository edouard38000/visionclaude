import Foundation

struct ClaudeConfig: Codable {
    var gatewayHost: String = "MR-DULA-SOLUTIONS.local"
    var gatewayPort: Int = 18790
    var videoFrameInterval: TimeInterval = 1.0
    var videoJPEGQuality: Double = 0.85
    /// Long edge, in pixels, every Frame is resized to before upload (FramePrep).
    /// Optional so configs saved before it existed still decode; nil means
    /// FramePrep.placeholderLongEdge until the test report sets the default.
    var frameLongEdge: Int?
    var speechPauseThreshold: TimeInterval = 1.5
    var elevenLabsAPIKey: String = ""
    var elevenLabsVoiceId: String = "21m00Tcm4TlvDq8ikWAM" // Rachel (default)
    var channelToken: String = ""
    /// The Brain picked in Settings (#30). Optional so older configs still decode;
    /// nil is Claude Code over the channel, the default.
    var chosenBrain: BrainChoice?
    /// The fallback order edited in Settings; nil is BrainRouter's default order.
    var brainOrder: [BrainChoice]?

    var brain: BrainChoice {
        get { chosenBrain ?? .claudeCode }
        set { chosenBrain = newValue }
    }

    /// Where the computer side is, read from the Settings address field (#9).
    /// The field takes a bare host ("mac.local", "100.101.102.103", "mac.local:8790"),
    /// which talks plain http/ws on `gatewayPort`, or a full address with a scheme
    /// ("https://mac.tailnet.ts.net" from `tailscale serve`), whose https/wss scheme
    /// makes every URL secure and whose own port (or the scheme's default) wins.
    struct Endpoint: Equatable {
        var secure: Bool
        var host: String
        /// nil: the scheme's default port (443 for https/wss).
        var port: Int?
    }

    var endpoint: Endpoint {
        let raw = gatewayHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasScheme = raw.contains("://")
        if let comps = URLComponents(string: hasScheme ? raw : "http://\(raw)"),
           let host = comps.host, !host.isEmpty {
            let scheme = comps.scheme?.lowercased() ?? "http"
            let secure = scheme == "https" || scheme == "wss"
            return Endpoint(secure: secure, host: host, port: comps.port ?? (secure ? nil : gatewayPort))
        }
        return Endpoint(secure: false, host: raw, port: gatewayPort)
    }

    /// The address field carries its own scheme, so Port may not be used.
    var addressHasScheme: Bool { gatewayHost.contains("://") }

    private func components(scheme: (_ secure: Bool) -> String, path: String) -> URLComponents {
        let endpoint = self.endpoint
        var comps = URLComponents()
        comps.scheme = scheme(endpoint.secure)
        comps.host = endpoint.host
        comps.port = endpoint.port
        comps.path = path
        return comps
    }

    var baseURL: URL {
        components(scheme: { $0 ? "https" : "http" }, path: "").url
            ?? URL(string: "http://invalid.invalid")!
    }

    var wsURL: URL {
        var comps = components(scheme: { $0 ? "wss" : "ws" }, path: "/ws")
        if !channelToken.isEmpty {
            comps.queryItems = [URLQueryItem(name: "token", value: channelToken)]
        }
        return comps.url ?? URL(string: "ws://invalid.invalid/ws")!
    }

    /// A server file path (e.g. a Reply's "/files/<name>") as a full URL with the
    /// channel token as ?token=, since /files/ refuses requests without it and
    /// audio players load a plain URL (no custom headers).
    func fileURL(_ path: String) -> URL? {
        guard var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        comps.path = path
        if !channelToken.isEmpty {
            comps.queryItems = [URLQueryItem(name: "token", value: channelToken)]
            // The server reads "+" in a query as a space.
            comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return comps.url
    }

    var uploadURL: URL { baseURL.appendingPathComponent("upload") }
    var chatURL: URL { baseURL.appendingPathComponent("chat") }
    var healthURL: URL { baseURL.appendingPathComponent("health") }
    var toolsURL: URL { baseURL.appendingPathComponent("tools") }
    var configURL: URL { baseURL.appendingPathComponent("config") }

    // MARK: - Persistence

    private static let storageKey = "ClaudeConfig"

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    static func load() -> ClaudeConfig {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let config = try? JSONDecoder().decode(ClaudeConfig.self, from: data) else {
            return ClaudeConfig()
        }
        return config
    }
}
