import Foundation
import SwiftUI
import MWDATCore

// The app-only half of the Meta adapter: SDK setup, the Meta AI callback,
// the HFP audio route and the Settings rows. Kept out of MetaGlasses.swift so
// the host-less tests can build the adapter without the app around it.

extension MetaGlasses {
    /// The mic is the glasses' HFP headset: route iOS input to it, and again
    /// after DAT has set up streaming, which may reset the audio route.
    func didBecomeActive() {
        try? AudioSessionManager.shared.configureForVoiceChat()
        for delay in [0.5, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                AudioSessionManager.shared.routeToBluetoothMicIfAvailable()
            }
        }
    }

    func settingsSection(accent: Color) -> AnyView? {
        AnyView(MetaGlassesSettingsSection(meta: self, accentColor: accent))
    }

    // MARK: - SDK setup (called by the registry at launch)

    static func configureSDK() {
        do {
            try Wearables.configure()
            print("[App] DAT SDK configured")
        } catch {
            print("[App] DAT SDK configuration failed: \(error)")
        }
    }

    /// Handles the Meta AI app's callback after registration or a permission
    /// prompt. False when the URL isn't a DAT callback.
    static func handleOpenURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.queryItems?.contains(where: { $0.name == "metaWearablesAction" }) == true
        else { return false }
        print("[App] Received DAT SDK callback: \(url)")
        Task {
            do {
                _ = try await Wearables.shared.handleUrl(url)
                print("[App] DAT SDK URL handled successfully")
            } catch {
                print("[App] DAT SDK URL error: \(error)")
            }
        }
        return true
    }
}
