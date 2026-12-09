import Foundation
import Network

/// Whether the phone can reach the internet (offline path, #31). Speech-to-text
/// and the Reply voice read it: offline, recognition runs on the phone and the
/// phone's own voice speaks.
///
/// A network path alone isn't enough: a Wi-Fi with no internet, or a hotspot
/// whose phone has no signal, still gives a satisfied path that reaches the
/// computer. So each path change, and every `recheckInterval`, an https probe
/// to Apple's connectivity check page decides.
final class InternetMonitor: @unchecked Sendable {
    static let shared = InternetMonitor()

    /// Apple's own page for "is there internet": answers 200 with "Success".
    static let probeURL = URL(string: "https://www.apple.com/library/test/success.html")!
    private let probeTimeout: TimeInterval = 4
    private let recheckInterval: TimeInterval = 30

    private let lock = NSLock()
    private var online = true
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "InternetMonitor")
    private var timer: DispatchSourceTimer?
    private var probeGeneration = 0

    /// Starts on first use. Until the first probe answers, the phone counts as online.
    var isOnline: Bool {
        lock.lock(); defer { lock.unlock() }
        return online
    }

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in self?.check(path) }
        monitor.start(queue: queue)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + recheckInterval, repeating: recheckInterval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.check(self.monitor.currentPath)
        }
        timer.resume()
        self.timer = timer
    }

    private func set(_ value: Bool) {
        lock.lock()
        let changed = online != value
        online = value
        lock.unlock()
        if changed { print("[Internet] \(value ? "online" : "offline")") }
    }

    /// Runs on `queue`.
    private func check(_ path: NWPath) {
        probeGeneration += 1
        let generation = probeGeneration
        guard path.status == .satisfied else {
            set(false)
            return
        }
        var request = URLRequest(url: Self.probeURL, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: probeTimeout)
        request.httpMethod = "GET"
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
                && data.map { String(decoding: $0, as: UTF8.self).contains("Success") } == true
            self?.queue.async {
                // A newer path change owns the answer.
                guard let self, generation == self.probeGeneration else { return }
                self.set(ok)
            }
        }.resume()
    }
}
