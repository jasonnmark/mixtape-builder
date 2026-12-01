import AppIntents
import Foundation
import os

/// "Hey Siri, build a mixtape in Mixtape Builder" → Siri asks what to play.
struct BuildMixIntent: LongRunningIntent {
    static let title: LocalizedStringResource = "Build a Mixtape"
    static let description = IntentDescription("Builds a playlist from a spoken description and plays it.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "What should I play?", requestValueDialog: "What should I play?")
    var request: String

    @Parameter(title: "Play right away", default: true)
    var play: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Build a mixtape of \(\.$request)") {
            \.$play
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<MixEntity> & ProvidesDialog {
        let text = request, shouldPlay = play
        let pipeline = MixPipeline()
        // Siri uses the compose screen's saved dials.
        let options = MixOptions.current
        log("Siri: \(text)")
        let prepared = try await withTimeout(seconds: 40) { try await pipeline.prepare(text: text, options: options, autoPick: true) }

        // Extended background window for the AI steps.
        let result = try await performBackgroundTask {
            try await withTimeout(seconds: 120) { try await pipeline.build(prepared, play: shouldPlay) }
        }
        let entity = MixEntity(record: result.record)
        let dialog: IntentDialog
        if result.request.destination.isEmpty {
            let left = result.missing.isEmpty ? "" : " I couldn't find \(result.missing.joined(separator: " or ")). (E405)"
            dialog = shouldPlay ? "Playing \(result.playlistName), \(result.songs.count) songs.\(left)"
                                : "\(result.playlistName) is ready with \(result.songs.count) songs.\(left)"
        } else {
            dialog = "\(result.playlistName) is ready for the \(result.request.destination)."
        }
        return .result(value: entity, dialog: dialog)
    }
}

struct MixTimeout: LocalizedError {
    let seconds: Int
    var errorDescription: String? { "Mixtape timed out after \(seconds) seconds. Check the log in the app. (E408)" }
}

/// Races `body` against a deadline so Siri never hangs. On timeout the work is
/// cancelled; stages check cancellation, so it stops at the next stage boundary.
func withTimeout<T: Sendable>(seconds: Int, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    let resumed = OSAllocatedUnfairLock(initialState: false)
    func claim() -> Bool { resumed.withLock { let was = $0; $0 = true; return !was } }
    return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, any Error>) in
        let work = Task {
            do {
                let v = try await body()
                if claim() { cont.resume(returning: v) }
            } catch {
                if claim() { cont.resume(throwing: error) }
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if claim() {
                log("Timed out after \(seconds)s")
                work.cancel()
                cont.resume(throwing: MixTimeout(seconds: seconds))
            }
        }
    }
}

/// Result handed back to Shortcuts so it can branch on destination.
struct MixEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Mixtape")
    static let defaultQuery = MixEntityQuery()

    var id: String
    @Property(title: "Playlist Name") var playlistName: String
    @Property(title: "Destination") var destination: String
    @Property(title: "Song Count") var songCount: Int
    @Property(title: "Folder") var folder: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(playlistName)", subtitle: "\(songCount) songs")
    }

    init(record: MixRecord) {
        id = record.id.uuidString
        playlistName = record.playlistName
        destination = record.request.destination
        songCount = record.songIDs.count
        folder = record.folder ?? ""
    }
}

struct MixEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [MixEntity] {
        MixHistory.shared.all().filter { identifiers.contains($0.id.uuidString) }.map { MixEntity(record: $0) }
    }

    func suggestedEntities() async throws -> [MixEntity] {
        MixHistory.shared.all().prefix(5).map { MixEntity(record: $0) }
    }
}

struct MixtapeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ListenForMixIntent(),
            // App display name is "Mixtape", so these read "make Mixtape", "new Mixtape"…
            phrases: [
                "Make \(.applicationName)",
                "Make a \(.applicationName)",
                "Make me a \(.applicationName)",
                "Build \(.applicationName)",
                "Build a \(.applicationName)",
                "New \(.applicationName)",
                "Start \(.applicationName)",
                "\(.applicationName) time",
                "\(.applicationName)",
                "Make a playlist in \(.applicationName)",
                "Build a playlist with \(.applicationName)",
                "Make a mix with \(.applicationName)",
                "Open \(.applicationName) and listen"
            ],
            shortTitle: "Make a Mixtape",
            systemImageName: "music.note.list"
        )
    }
    static let shortcutTileColor: ShortcutTileColor = .pink
}
