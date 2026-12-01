import Foundation
import MusicKit
import MediaPlayer
import os

/// Reads Favorite / Suggest Less (Apple Music ratings API), star ratings,
/// play and skip counts (MediaPlayer library) for a set of candidates.
struct TasteProfile {
    struct Rating: Decodable {
        struct Attributes: Decodable { let value: Int }
        let id: String
        let attributes: Attributes
    }
    private struct RatingsResponse: Decodable { let data: [Rating] }

    @concurrent func signals(for candidates: [Candidate]) async -> [MusicItemID: TasteSignals] {
        var result: [MusicItemID: TasteSignals] = [:]
        for c in candidates { result[c.id] = TasteSignals() }

        // Song ratings: +1 favorite, -1 suggest less.
        let songRatings = await fetchRatings(kind: "songs", ids: candidates.map { $0.id.rawValue })
        for (id, v) in songRatings {
            let key = MusicItemID(id)
            result[key]?.favorite = v > 0
            result[key]?.suggestLess = v < 0
        }

        // Artist ratings via each song's artist ID.
        var artistIDs: [MusicItemID: String] = [:]
        for c in candidates {
            if let a = c.song.artists?.first?.id { artistIDs[c.id] = a.rawValue }
        }
        let uniqueArtists = Array(Set(artistIDs.values))
        let artistRatings = await fetchRatings(kind: "artists", ids: uniqueArtists)
        for (songID, artistID) in artistIDs {
            if let v = artistRatings[artistID] {
                result[songID]?.artistFavorite = v > 0
                result[songID]?.artistSuggestLess = v < 0
            }
        }

        // Library stats via MediaPlayer, keyed by catalog store ID.
        let library = libraryStats()
        var matched = 0
        for c in candidates {
            if let s = library[c.id.rawValue] {
                result[c.id]?.stars = s.stars
                result[c.id]?.playCount = s.playCount
                result[c.id]?.skipCount = s.skipCount
                result[c.id]?.inLibrary = true
                matched += 1
            } else if let s = library[Self.key(title: c.title, artist: c.artistName)] {
                result[c.id]?.stars = s.stars
                result[c.id]?.playCount = s.playCount
                result[c.id]?.skipCount = s.skipCount
                result[c.id]?.inLibrary = true
                matched += 1
            }
        }
        let favs = songRatings.values.filter { $0 > 0 }.count
        let less = songRatings.values.filter { $0 < 0 }.count + artistRatings.values.filter { $0 < 0 }.count
        log("Taste: \(favs) favorites, \(less) suggest-less, \(matched) in library")
        return result
    }

    /// Batched GET /v1/me/ratings/{kind}?ids=… ; missing = unrated.
    private func fetchRatings(kind: String, ids: [String]) async -> [String: Int] {
        var out: [String: Int] = [:]
        let chunks = stride(from: 0, to: ids.count, by: 50).map { Array(ids[$0..<min($0 + 50, ids.count)]) }
        for chunk in chunks {
            guard var comps = URLComponents(string: "https://api.music.apple.com/v1/me/ratings/\(kind)") else { continue }
            comps.queryItems = [URLQueryItem(name: "ids", value: chunk.joined(separator: ","))]
            guard let url = comps.url else { continue }
            do {
                let resp = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
                let decoded = try JSONDecoder().decode(RatingsResponse.self, from: resp.data)
                for r in decoded.data { out[r.id] = r.attributes.value }
            } catch {
                // 404 = nothing rated in this chunk; keep going.
                log("Ratings lookup (\(kind)) chunk skipped: \(error.localizedDescription)")
                continue
            }
        }
        return out
    }

    struct LibraryStat: Sendable { let stars: Int; let playCount: Int; let skipCount: Int }

    static func key(title: String, artist: String) -> String {
        "t:" + title.lowercased().trimmingCharacters(in: .whitespaces) + "|" + artist.lowercased().trimmingCharacters(in: .whitespaces)
    }

    /// Whole-library scan keyed by store ID and by title|artist. Cached per process.
    private func libraryStats() -> [String: LibraryStat] {
        if let cached = LibraryCache.shared.get() { return cached }
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return [:] }
        var out: [String: LibraryStat] = [:]
        let items = MPMediaQuery.songs().items ?? []
        for item in items {
            let stat = LibraryStat(stars: Int(item.rating), playCount: Int(item.playCount), skipCount: Int(item.skipCount))
            if !item.playbackStoreID.isEmpty && item.playbackStoreID != "0" { out[item.playbackStoreID] = stat }
            out[Self.key(title: item.title ?? "", artist: item.artist ?? "")] = stat
        }
        LibraryCache.shared.set(out)
        return out
    }
}

/// Lock-guarded 10-minute cache of the library scan.
final class LibraryCache: Sendable {
    static let shared = LibraryCache()
    private let lock = OSAllocatedUnfairLock<(stats: [String: TasteProfile.LibraryStat]?, date: Date)>(initialState: (nil, .distantPast))

    func get() -> [String: TasteProfile.LibraryStat]? {
        lock.withLock { s in Date().timeIntervalSince(s.date) < 600 ? s.stats : nil }
    }

    func set(_ stats: [String: TasteProfile.LibraryStat]) {
        lock.withLock { $0 = (stats, Date()) }
    }
}
