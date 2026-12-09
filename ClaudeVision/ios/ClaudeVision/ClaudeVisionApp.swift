import SwiftUI

@main
struct ClaudeVisionApp: App {
    init() {
        GlassesRegistry.configureAtLaunch()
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
