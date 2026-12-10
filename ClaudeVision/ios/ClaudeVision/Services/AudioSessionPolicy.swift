import AVFoundation

/// The one audio session the app runs on, for the mic and for every voice it
/// plays (issue #51).
///
/// Listening, the Reply voice and the phone's own voice all share it: a
/// `.playAndRecord` session whose Bluetooth options keep glasses that are a
/// Bluetooth headset (Meta Ray-Ban, Mentra) on their HFP route, mic and speaker.
///
/// Playback used to switch the category to `.playback` for each reply. On the
/// glasses' HFP route that moves the output to A2DP while the SCO link is torn
/// down, stops any engine still recording, and, with the app in the background,
/// leaves it with no recording session to keep it running. One category for
/// everything avoids all three.
struct AudioSessionPolicy: Equatable {
    var category: AVAudioSession.Category
    var mode: AVAudioSession.Mode
    var options: AVAudioSession.CategoryOptions

    /// Mic and voice together: HFP (`.allowBluetooth`) for the glasses' mic and
    /// speaker, A2DP when only output is needed, the phone's loudspeaker (not
    /// the earpiece) when no headset is connected.
    static let voiceSession = AudioSessionPolicy(
        category: .playAndRecord,
        mode: .voiceChat,
        options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP]
    )

    /// The session a reply plays on: the same as listening, so playing a reply
    /// never reroutes the glasses or ends the session that keeps the app
    /// running in the background.
    static let replyPlayback = voiceSession

    /// Whether `current` already matches this policy (no `setCategory` needed:
    /// setting it again while audio runs makes AVAudioEngine reconfigure).
    func matches(category current: AVAudioSession.Category,
                 mode currentMode: AVAudioSession.Mode,
                 options currentOptions: AVAudioSession.CategoryOptions) -> Bool {
        current == category && currentMode == mode && currentOptions.isSuperset(of: options)
    }
}
