import SwiftUI
import UIKit
import AppIntents

@main
struct MixtapeBuilderApp: App {
    /// Debug-only: `-screenshots` launch flag skips iCloud and old log lines.
    static var screenshotMode: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-screenshots")
        #else
        false
        #endif
    }

    /// Debug-only: `-prefill "text"` fills the request box for screenshots.
    static var prefill: String {
        #if DEBUG
        UserDefaults.standard.string(forKey: "prefill") ?? ""
        #else
        ""
        #endif
    }

    init() {
        // Apply the approved backgrounds once; later preview choices remain saved.
        if !UserDefaults.standard.bool(forKey: "deck.approvedC2M5") {
            UserDefaults.standard.set(2, forKey: "deck.controlsMaterial")
            UserDefaults.standard.set(5, forKey: "deck.mixtapesMaterial")
            UserDefaults.standard.set(true, forKey: "deck.approvedC2M5")
        }
        if !UserDefaults.standard.bool(forKey: "deck.approvedOriginalCream") {
            UserDefaults.standard.set(5, forKey: "deck.labelMaterial")
            UserDefaults.standard.set(true, forKey: "deck.approvedOriginalCream")
        }
        if !UserDefaults.standard.bool(forKey: "deck.approvedClassicCassette") {
            UserDefaults.standard.set(1, forKey: "deck.icon")
            UserDefaults.standard.set(true, forKey: "deck.approvedClassicCassette")
        }
        if !UserDefaults.standard.bool(forKey: "deck.approvedBlackTape") {
            UserDefaults.standard.set(4, forKey: "deck.icon")
            UserDefaults.standard.set(true, forKey: "deck.approvedBlackTape")
        }
        if !UserDefaults.standard.bool(forKey: "deck.dynamicColorsV1") {
            UserDefaults.standard.set(0, forKey: "deck.stripePalette")
            UserDefaults.standard.set(true, forKey: "deck.dynamicColorsV1")
        }
        if !UserDefaults.standard.bool(forKey: "deck.approvedM3Cream") {
            UserDefaults.standard.set(3, forKey: "deck.mixtapesMaterial")
            UserDefaults.standard.set(5, forKey: "deck.labelMaterial")
            UserDefaults.standard.set(true, forKey: "deck.approvedM3Cream")
        }
        MixtapeShortcuts.updateAppShortcutParameters()
        MainThreadWatchdog.start()
    }

    /// UIKit work waits until the window exists; earlier deadlocks launch on Mac.
    @MainActor private static func afterLaunch() {
        UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor =
            UIColor(red: 1.0, green: 0.62, blue: 0.25, alpha: 1)
        SpeechListener.prewarm()
        for skin in Skin.all { SkinCache.warm(skin) }
        if !screenshotMode { CloudSync.shared.start() }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .task { Self.afterLaunch() }
        }
    }
}
