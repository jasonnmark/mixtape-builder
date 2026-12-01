import Foundation
import MusicKit

/// Gathers candidate songs from the Apple Music catalog for a request.
/// What went wrong while gathering, so the error can say why.
final class GatherReport: @unchecked Sendable {
    @TaskLocal static var current: GatherReport?
    private let lock = NSLock()
    private var _unresolved: [String] = []
    private var _failures = 0
    var unresolved: [String] { lock.withLock { _unresolved } }
    var catalogFailures: Int { lock.withLock { _failures } }
    func unresolved(_ name: String) { lock.withLock { _unresolved.append(name) } }
    func failed() { lock.withLock { _failures += 1 } }
}

struct CandidateBuilder {
    var similarArtistLimit = 12
    var maxSimilarTotal = 40
    var topSongsPerSeed = 25
    var topSongsPerSimilar = 14
    var playlistTrackLimit = 100

    /// `lookupMissing: false` trusts the caller's choices and never re-guesses a name.
    @concurrent func gather(for request: MixRequest, resolvedArtists: [String: Artist] = [:],
                           namedSongs: [Song] = [], options: MixOptions, lookupMissing: Bool = true,
                           similarOverride: [SimilarPick]? = nil,
                           report: GatherReport = GatherReport()) async -> [Candidate] {
        var out: [Candidate] = []
        var seen = Set<MusicItemID>()

        let blockList = BlockList.shared
        // Christmas songs only when the request asks for them.
        let holidayOK = HolidayFilter.requested(request)
        var holidaySkipped = 0
        /// Returns how many songs the never-play list removed.
        @discardableResult
        func add(_ songs: some Sequence<Song>, source: CandidateSource, artistID: String? = nil,
                 reference: String? = nil, support: Int = 1) -> Int {
            var removed = 0
            // Ruled-out styles never apply to what the listener named.
            let named = source == .namedSong || source == .seedTopSong
            for (i, s) in songs.enumerated() {
                if !holidayOK, source != .namedSong, HolidayFilter.isHoliday(s) { holidaySkipped += 1; continue }
                if !named, request.excludedGenres.contains(where: { GenreGate.song(s, matches: $0) }) { continue }
                let evidence = "\(source.rawValue): \(reference ?? s.artistName)"
                if let index = out.firstIndex(where: { $0.id == s.id }) {
                    if !out[index].evidence.contains(evidence) { out[index].evidence.append(evidence) }
                    continue
                }
                guard seen.insert(s.id).inserted else { continue }
                if blockList.reason(for: s) != nil { removed += 1; continue }
                if request.excludedArtists.contains(where: { excluded in ArtistIdentity.isSpellingVariant(excluded, s.artistName) || (s.artists ?? []).contains { ArtistIdentity.isSpellingVariant(excluded, $0.name) } }) { continue }
                out.append(Candidate(song: s, source: source, rank: i, sourceArtistID: artistID, referenceName: reference,
                                     evidence: [evidence], support: support))
            }
            return removed
        }

        // Seed artists → top songs, plus similar artists' top songs.
        var seedGenres: [String] = []
        var neighborhoods: [[Artist]] = []
        var seedIDs = Set<String>()
        // Songs named alone ("songs like Wagon Wheel") imply similar music.
        // Exact 0: none of their own songs, so neighbours must fill.
        let exactNone = options.exactMatches == 0 && !request.seedArtists.isEmpty
        let wantSimilar = request.includeSimilar || exactNone || (request.seedArtists.isEmpty && !namedSongs.isEmpty)

        // Songs asked for by title go in first, then a little of each one's artist.
        add(namedSongs, source: .namedSong)
        for song in namedSongs {
            seedGenres.append(contentsOf: song.genreNames)
            if Task.isCancelled { return out }
            guard let artist = (try? await song.with([.artists]))?.artists?.first,
                  !seedIDs.contains(artist.id.rawValue),
                  let detailed = try? await artist.with([.topSongs, .similarArtists]) else { continue }
            seedIDs.insert(artist.id.rawValue)
            let top = Array((detailed.topSongs ?? []).prefix(topSongsPerSimilar))
            log("\(song.title): +\(top.count) more by \(artist.name)")
            add(top, source: .similarTopSong, artistID: artist.id.rawValue, reference: artist.name)
            if wantSimilar { neighborhoods.append(Array((detailed.similarArtists ?? []).prefix(similarArtistLimit))) }
        }

        for name in request.seedArtists {
            if BlockList.shared.isBlockedArtist(name) { log("Skipping blocked artist: \(name)"); continue }
            let resolved: Artist?
            if let cached = resolvedArtists[ArtistIdentity.normalize(name)] { resolved = cached }
            else if lookupMissing { resolved = await findArtist(named: name, report: report) }
            else { resolved = nil }
            guard let artist = resolved else { log("Artist not found: \(name)"); report.unresolved(name); continue }
            seedIDs.insert(artist.id.rawValue)
            seedGenres.append(contentsOf: artist.genreNames ?? [])
            if Task.isCancelled { return out }
            do {
                // "Faster songs by X": a wider pool for the AI to choose from.
                let quality = request.artistQualities.first {
                    ArtistIdentity.normalize($0.artist) == ArtistIdentity.normalize(name)
                }?.quality
                // Fill alone, or dig for deep cuts toward Indie.
                let deep = !exactNone && (quality != nil || (request.artistsOnly && namedSongs.isEmpty)
                                          || options.exactMatches == nil || options.popularity < -0.5)
                let detailed = try await artist.with(deep ? [.topSongs, .similarArtists, .albums] : [.topSongs, .similarArtists])
                var top = Array((detailed.topSongs ?? []).prefix(topSongsPerSeed))
                log("\(artist.name): \(top.count) top songs")
                // One artist, no similar: dig into albums so 40+ songs is possible.
                var extra: [Song] = []
                if deep, let albums = detailed.albums {
                    let topIDs = Set(top.map(\.id))
                    for album in albums.prefix(6) where extra.count < request.effectiveSongCount * 2 {
                        if let a = try? await album.with([.tracks]) {
                            for t in a.tracks ?? [] { if case .song(let s) = t, !topIDs.contains(s.id) { extra.append(s) } }
                        }
                    }
                    if !extra.isEmpty { log("\(artist.name): +\(extra.count) album tracks") }
                }
                // A word on this artist ("faster"): the AI's fits go first.
                if let quality, let fits = await QualityPicker().pick(top + extra, artist: artist.name, quality: quality) {
                    let fitIDs = Set(fits.map(\.id))
                    top = fits + top.filter { !fitIDs.contains($0.id) }
                    extra.removeAll { fitIDs.contains($0.id) }
                }
                let removed = add(top, source: .seedTopSong, artistID: artist.id.rawValue, reference: name)
                if removed > 0 { log("[WARN] \(artist.name): \(removed) of \(top.count) removed by your never-play list") }
                add(extra, source: .seedTopSong, artistID: artist.id.rawValue, reference: name)
                if wantSimilar {
                    neighborhoods.append(Array((detailed.similarArtists ?? []).prefix(similarArtistLimit)))
                }
            } catch {
                report.failed()
                log("Artist detail failed for \(artist.name): \(error.localizedDescription)")
            }
        }
        // The review screen's list replaces the computed one; empty = none.
        let similarPicks = similarOverride.map { list in list.filter { !seedIDs.contains($0.artist.id.rawValue) } }
            ?? (wantSimilar ? rankSimilar(neighborhoods, request: request, seedIDs: seedIDs) : [])
        if !similarPicks.isEmpty {
            let picked = similarPicks.map(\.artist)
            let votes = Dictionary(similarPicks.map { ($0.artist.id.rawValue, $0.support) }, uniquingKeysWith: max)
            let limit = topSongsPerSimilar
            let results: [(String, String, [Song])] = await withTaskGroup(of: (String, String, [Song]).self) { group in
                for a in picked {
                    group.addTask {
                        let d = try? await a.with([.topSongs])
                        return (a.name, a.id.rawValue, Array((d?.topSongs ?? []).prefix(limit)))
                    }
                }
                var out: [(String, String, [Song])] = []
                for await r in group { out.append(r) }
                // Keep closeness order; the Indie slider reads it.
                let order = Dictionary(picked.enumerated().map { ($0.element.id.rawValue, $0.offset) }, uniquingKeysWith: min)
                return out.sorted { order[$0.1, default: .max] < order[$1.1, default: .max] }
            }
            for (name, artistID, top) in results {
                let shared = votes[artistID, default: 1]
                log("Similar: \(name) (\(top.count))\(shared > 1 ? " · shared by \(shared)" : "")")
                add(top, source: .similarTopSong, artistID: artistID, reference: name, support: shared)
            }
        }

        // Decades → Apple's curated decade playlists, filtered by release year.
        for decade in request.decades {
            let two = decade % 100
            let terms = ["'\(String(format: "%02d", two))s hits essentials", "\(decade)s hits", "best of the \(String(format: "%02d", two))s"]
            var got = 0
            for term in terms where got == 0 {
                let songs = await playlistTracks(searchTerm: term, gate: nil, label: "\(decade)s")
                let filtered = songs.filter { s in
                    guard let y = Calendar.current.component(.year, from: s.releaseDate ?? .distantPast) as Int? else { return false }
                    return s.releaseDate == nil || (y >= decade - 1 && y < decade + 11)
                }
                got = filtered.count
                if got > 0 { log("\(decade)s: \(got) songs from '\(term)'") }
                add(filtered, source: .decadePlaylist)
            }
        }

        // Genres and moods → curated playlists, checked against the genre we asked for.
        for term in request.genres {
            let gate = GenreGate.sets(for: term, approximate: request.isApproximate)
            let songs = await playlistTracks(searchTerm: "\(term) essentials", gate: gate, label: term)
            if !songs.isEmpty { log("\(term): \(songs.count) songs") }
            add(songs, source: .genrePlaylist, reference: "\(term) essentials")
        }
        // Moods ride on a style, so "energy" can't pull unrelated pop.
        let seedStyle = Dictionary(grouping: seedGenres.filter { $0 != "Music" }, by: { $0 })
            .max { $0.value.count < $1.value.count }?.key
        let moodStyle = request.genres.first ?? seedStyle
        for term in request.moods {
            // Only playlists actually named for the mood; "campfire" once pulled ’80s Christian.
            let queries = (moodStyle.map { ["\($0) \(term)"] } ?? []) + [term, "\(term) songs", "\(term) essentials"]
            var found = false
            for query in queries where !found {
                if Task.isCancelled { return out }
                let songs = await playlistTracks(searchTerm: query, gate: nil, label: term, mention: term)
                guard !songs.isEmpty else { continue }
                found = true
                log("\(term): \(songs.count) songs from '\(query)'")
                add(songs, source: .genrePlaylist, reference: query)
            }
            if !found { log("\(term): no playlist is named for this mood") }
        }

        // Editorial discovery terms are a search preference, not a measured popularity score.
        if let word = Self.popularityWord(options.popularity), !(request.seedArtists.count == 1 && !wantSimilar) {
            let terms = Array(Set(request.genres + seedGenres + request.moods)).sorted().prefix(3)
            for term in terms {
                if Task.isCancelled { return out }
                let query = "\(term) \(word)"
                let songs = await playlistTracks(searchTerm: query, gate: nil, label: word)
                add(songs, source: .genrePlaylist, reference: query)
            }
        }

        if holidaySkipped > 0 { log("Left out \(holidaySkipped) holiday songs (not asked for)") }

        // If artists were named with a decade, keep only that decade for those artists.
        if !request.decades.isEmpty && !request.seedArtists.isEmpty {
            out = out.filter { c in
                guard c.source == .seedTopSong || c.source == .similarTopSong, let y = c.year else { return true }
                return request.decades.contains { y >= $0 - 1 && y < $0 + 11 }
            }
        }
        return out
    }

    /// Interleaves each seed's neighbours; ones several seeds share come first.
    func rankSimilar(_ neighborhoods: [[Artist]], request: MixRequest, seedIDs: Set<String>) -> [SimilarPick] {
        var seenArtists = Set(request.seedArtists.map { $0.lowercased() })
        var unique: [Artist] = []
        var votes: [String: Int] = [:]
        for list in neighborhoods { for id in Set(list.map { $0.id.rawValue }) { votes[id, default: 0] += 1 } }
        let similar = (0..<similarArtistLimit).flatMap { index in neighborhoods.compactMap { index < $0.count ? $0[index] : nil } }
        for a in similar where !seenArtists.contains(a.name.lowercased()) && !seedIDs.contains(a.id.rawValue)
            && !BlockList.shared.isBlockedArtist(a.name) && !request.excludedArtists.contains(where: { ArtistIdentity.isSpellingVariant($0, a.name) }) {
            seenArtists.insert(a.name.lowercased())
            unique.append(a)
        }
        return unique.enumerated()
            .sorted { l, r in
                let lv = votes[l.element.id.rawValue, default: 1], rv = votes[r.element.id.rawValue, default: 1]
                return lv == rv ? l.offset < r.offset : lv > rv
            }
            .prefix(maxSimilarTotal)
            .map { SimilarPick(artist: $0.element, support: votes[$0.element.id.rawValue, default: 1]) }
    }

    /// Similar artists for the review screen, found the same way gather does.
    /// Nil when every lookup failed, so the build looks them up itself.
    @concurrent func previewSimilar(artists: [Artist], namedSongs: [Song], request: MixRequest) async -> [SimilarPick]? {
        var seeds = artists
        for song in namedSongs {
            if let a = (try? await song.with([.artists]))?.artists?.first, !seeds.contains(where: { $0.id == a.id }) { seeds.append(a) }
        }
        let limit = similarArtistLimit
        let fetched: [[Artist]?] = await withTaskGroup(of: (Int, [Artist]?).self) { group in
            for (i, a) in seeds.enumerated() {
                group.addTask { (i, (try? await a.with([.similarArtists])).map { Array(($0.similarArtists ?? []).prefix(limit)) }) }
            }
            var out: [(Int, [Artist]?)] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        if !seeds.isEmpty, fetched.allSatisfy({ $0 == nil }) { return nil }
        return rankSimilar(fetched.compactMap { $0 }, request: request, seedIDs: Set(seeds.map(\.id.rawValue)))
    }

    /// Indie ↔ Popular search word; nil near the centre ("essentials").
    static func popularityWord(_ p: Double) -> String? { p > 0.33 ? "hits" : p < -0.33 ? "indie" : nil }

    /// For callers with nobody to ask: takes the closest artist if it is close.
    func findArtist(named name: String, report: GatherReport? = nil) async -> Artist? {
        let resolved = await NameResolver().resolve(name, wanted: .artist, report: report)
        if let artist = resolved.pick?.artist { return artist }
        guard let guess = resolved.choices.first(where: { $0.kind == .artist && $0.similarity >= 0.7 }),
              let artist = guess.artist else { return nil }
        log("Best guess \(name) → \(artist.name) [\(artist.id)]")
        return artist
    }

    /// `mention`: keep only playlists whose own name contains this word.
    private func playlistTracks(searchTerm: String,
                                gate: (allow: Set<String>, deny: Set<String>)?,
                                label: String, mention: String? = nil) async -> [Song] {
        log("Playlist query: \(searchTerm)")
        var req = MusicCatalogSearchRequest(term: searchTerm, types: [Playlist.self])
        req.limit = mention == nil ? 5 : 15
        let resp: MusicCatalogSearchResponse
        do { resp = try await req.response() } catch {
            GatherReport.current?.failed()
            log("Playlist search failed for '\(searchTerm)': \(error.localizedDescription)")
            return []
        }
        // Apple's own editorial first; its curators are "Apple Music <Genre>".
        var matching = Array(resp.playlists)
        if let mention {
            // "Fun summer" matches a playlist named for either word.
            let whole = ArtistIdentity.normalize(mention)
            let parts = whole.split(separator: " ").map(String.init).filter { $0.count >= 4 }
            let words = parts.isEmpty ? [whole] : parts
            matching = matching.filter { p in
                let name = ArtistIdentity.normalize(p.name)
                return words.contains { name.contains($0) }
            }
            let skipped = resp.playlists.count - matching.count
            if skipped > 0 { log("\(label): skipped \(skipped) playlists not named '\(mention)'") }
        }
        let ordered = matching.sorted {
            (($0.curatorName?.hasPrefix("Apple Music") ?? false) ? 0 : 1)
            < (($1.curatorName?.hasPrefix("Apple Music") ?? false) ? 0 : 1)
        }
        var songs: [Song] = []
        var used = 0
        for playlist in ordered.prefix(3) where used < 3 && songs.count < playlistTrackLimit {
            guard let detailed = try? await playlist.with([.tracks]) else { continue }
            var batch: [Song] = []
            for track in (detailed.tracks ?? []).prefix(30) {
                if case .song(let s) = track { batch.append(s) }
            }
            guard !batch.isEmpty else { continue }
            if let gate {
                guard GenreGate.accepts(batch, allow: gate.allow, deny: gate.deny) else {
                    log("\(label): rejected '\(playlist.name)' (\(playlist.curatorName ?? "no curator"))")
                    continue
                }
                batch = GenreGate.filter(batch, deny: gate.deny)
            }
            log("\(label): took \(batch.count) from '\(playlist.name)'")
            if DebugContext.trace != nil { log("Playlist [\(playlist.id)] \(playlist.name); query \(searchTerm); track IDs \(batch.map { $0.id.rawValue })") }
            songs.append(contentsOf: batch)
            used += 1
        }
        return songs
    }
}
