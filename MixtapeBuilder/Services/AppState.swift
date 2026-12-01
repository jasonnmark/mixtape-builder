import Foundation
import Observation

/// Cross-cutting flags set by intents, observed by the UI.
@MainActor
@Observable
final class AppState {
    static let shared = AppState()
    /// Incremented when Siri asks the app to start listening.
    var listenRequests = 0
}
