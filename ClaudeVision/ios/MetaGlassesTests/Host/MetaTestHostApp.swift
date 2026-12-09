import SwiftUI

/// An empty app that hosts MetaGlassesTests (#17). Meta's DAT SDK keeps its
/// state in the keychain, which only a signed app process can open: the
/// host-less xctest process can't, and the real app would launch everything
/// else with it. So the Meta suite runs inside this, signed ad hoc.
@main
struct MetaTestHostApp: App {
    var body: some Scene {
        WindowGroup { Text("Meta glasses tests") }
    }
}
