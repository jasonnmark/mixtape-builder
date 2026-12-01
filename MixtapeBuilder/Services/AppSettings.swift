import Foundation

/// UserDefaults-backed preferences shown on the Setup screen.
/// Deprecated: artistReach, familiarity, namedArtistSongs, defaultSongCount → MixOptions.
enum AppSettings {
    enum ArtistReach: String, CaseIterable, Identifiable {
        case balanced = "Balanced", rising = "Rising / less established", established = "Established / hits"
        var id: String { rawValue }
        var query: String { switch self { case .balanced: "essentials"; case .rising: "rising artists"; case .established: "hits" } }
    }
    enum Familiarity: String, CaseIterable, Identifiable {
        case balanced = "Balanced", familiar = "Familiar favorites", discovery = "New to me"
        var id: String { rawValue }
    }
    static var artistReach: ArtistReach {
        get { ArtistReach(rawValue: d.string(forKey: "mixtape.artistReach") ?? "") ?? .balanced }
        set { d.set(newValue.rawValue, forKey: "mixtape.artistReach") }
    }
    static var familiarity: Familiarity {
        get { Familiarity(rawValue: d.string(forKey: "mixtape.familiarity") ?? "") ?? .balanced }
        set { d.set(newValue.rawValue, forKey: "mixtape.familiarity") }
    }
    private static var d: UserDefaults { .standard }
    private static let songCountKey = "mixtape.defaultSongCount"
    private static let folderNameKey = "mixtape.folderName"
    static let folderIDKey = "mixtape.folderID"
    static let folderIDNameKey = "mixtape.folderID.name"

    private static let themeKey = "mixtape.theme"

    /// Shows the log and debug tools in Settings, and main-thread stall warnings.
    nonisolated static var debugMode: Bool {
        get { UserDefaults.standard.bool(forKey: "mixtape.debugMode") }
        set { UserDefaults.standard.set(newValue, forKey: "mixtape.debugMode") }
    }

    static var theme: ThemeKind {
        get { ThemeKind(stored: d.string(forKey: themeKey)) ?? .deck }
        set { d.set(newValue.rawValue, forKey: themeKey) }
    }

    static var defaultSongCount: Int {
        get { let n = d.integer(forKey: songCountKey); return n > 0 ? n : 40 }
        set { d.set(max(5, min(200, newValue)), forKey: songCountKey) }
    }

    /// Songs shared by the artists you name, out of the default song count.
    static var namedArtistSongs: Int {
        get { let n = d.integer(forKey: "mixtape.namedArtistSongs"); return min(defaultSongCount, n > 0 ? n : max(2, defaultSongCount * 3 / 10)) }
        set { d.set(max(1, min(defaultSongCount, newValue)), forKey: "mixtape.namedArtistSongs") }
    }

    /// Empty string = library root (no folder).
    static var folderName: String {
        get { d.object(forKey: folderNameKey) as? String ?? "Mixtapes" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            d.set(trimmed, forKey: folderNameKey)
            if trimmed != d.string(forKey: folderIDNameKey) { clearFolderCache() }
        }
    }

    static var cachedFolderID: String? {
        get { d.string(forKey: folderIDNameKey) == folderName ? d.string(forKey: folderIDKey) : nil }
        set {
            d.set(newValue, forKey: folderIDKey)
            d.set(newValue == nil ? nil : folderName, forKey: folderIDNameKey)
        }
    }

    static func clearFolderCache() {
        d.removeObject(forKey: folderIDKey)
        d.removeObject(forKey: folderIDNameKey)
    }
}
