import SwiftUI

@main
struct ClaudeVisionApp: App {
    init() {
        GlassesRegistry.configureAtLaunch()
        // Offline path (#31): the first internet probe runs before the first Utterance.
        _ = InternetMonitor.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    // A glasses companion app's callback (e.g. after registration)
                    GlassesRegistry.handleOpenURL(url)
                }
        }
    }
}
