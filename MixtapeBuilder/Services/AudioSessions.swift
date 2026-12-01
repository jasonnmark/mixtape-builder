import AVFoundation

/// One session config for talking and listening, incl. car Bluetooth.
/// Everything runs off the main actor: session calls block on XPC.
enum AudioSessions {
    static func configure() async throws {
        try await Task.detached(priority: .userInitiated) {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
            try s.setActive(true)
        }.value
    }

    static func deactivate() async {
        await Task.detached(priority: .utility) {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }.value
    }
}
