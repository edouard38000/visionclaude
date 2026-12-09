import Foundation

/// Every Glasses adapter the app offers, in the order Settings lists them.
/// Adding a brand means writing its adapter and adding it here.
@MainActor
enum GlassesRegistry {
    /// One instance of each adapter, made at launch.
    static func makeAll() -> [any Glasses] {
        var all: [any Glasses] = [PhoneCamera(), MetaGlasses(), HaloGlasses(),
                                   MentraLiveGlasses(transport: MentraSDKTransport())]
        #if DEBUG
        if let simulated = SimulatedGlasses(bundle: .main, speaker: .none, utterances: 1, realTime: true) {
            all.append(simulated)
        }
        #endif
        return all
    }

    /// SDK setup some brands need once at launch.
    static func configureAtLaunch() {
        MetaGlasses.configureSDK()
    }

    /// Hands a URL the app was opened with to the adapter it belongs to
    /// (e.g. a companion app's callback). False when none claims it.
    @discardableResult
    static func handleOpenURL(_ url: URL) -> Bool {
        MetaGlasses.handleOpenURL(url)
    }
}

/// The wearer's glasses choice, kept between launches.
enum GlassesChoice {
    private static let activeKey = "glasses.active"
    private static let lastWearableKey = "glasses.lastWearable"

    static func load(from defaults: UserDefaults = .standard) -> (active: String?, lastWearable: String?) {
        (defaults.string(forKey: activeKey), defaults.string(forKey: lastWearableKey))
    }

    static func save(active: String, lastWearable: String?, to defaults: UserDefaults = .standard) {
        defaults.set(active, forKey: activeKey)
        if let lastWearable { defaults.set(lastWearable, forKey: lastWearableKey) }
    }
}
