import Foundation
import MusicKit

/// Where a candidate song came from; drives base score.
enum CandidateSource: String, Sendable {
    /// A song the listener asked for by title.
    case namedSong
    case seedTopSong
    case similarTopSong
    case decadePlaylist
    case genrePlaylist
    case librarySearch
}

struct Candidate: Identifiable, Sendable {
    let song: Song
    let source: CandidateSource
    /// 0-based position in its source list.
    let rank: Int
    var sourceArtistID: String? = nil
    var referenceName: String? = nil
    var evidence: [String] = []
    /// How many named artists list this song's artist as similar.
    var support = 1
    var score: Double = 0
    var reasons: [String] = []

    var id: MusicItemID { song.id }
    var artistKey: String { sourceArtistID ?? song.artists?.first?.id.rawValue ?? ArtistIdentity.normalize(song.artistName) }
    var title: String { song.title }
    var artistName: String { song.artistName }
    var year: Int? {
        guard let d = song.releaseDate else { return nil }
        return Calendar.current.component(.year, from: d)
    }
}

/// Signals gathered from the listener's library and Apple Music ratings.
struct TasteSignals: Sendable {
    var favorite: Bool = false
    var suggestLess: Bool = false
    var artistFavorite: Bool = false
    var artistSuggestLess: Bool = false
    /// 1–5 stars from the Mac; 0 = unrated.
    var stars: Int = 0
    var playCount: Int = 0
    var skipCount: Int = 0
    var inLibrary: Bool = false
}

struct MixResult: Sendable {
    let request: MixRequest
    let playlistName: String
    let playlistID: String?
    let songs: [Song]
    let modelUsed: String
    /// nil = library root.
    let folder: String?
    let record: MixRecord
    /// Names that were asked for but not found.
    var missing: [String] = []
}
