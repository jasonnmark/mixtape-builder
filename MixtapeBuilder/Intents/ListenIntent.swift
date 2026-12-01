import AppIntents
import Foundation

/// Siri phrase → opens the app already listening. No Siri text prompt involved.
struct ListenForMixIntent: AppIntent {
    static let title: LocalizedStringResource = "Make a Mixtape by Voice"
    static let description = IntentDescription("Opens Mixtape listening for what you want to hear.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    func perform() async throws -> some IntentResult {
        await MainActor.run { AppState.shared.listenRequests += 1 }
        return .result()
    }
}
