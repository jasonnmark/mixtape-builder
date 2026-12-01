import Foundation
import FoundationModels
import MusicKit

@Generable struct ChunkMeaning: Codable, Sendable {
    @Guide(description: "What the words are: 'artist', 'song', 'theme' (a film, show, game, war, era, place or scene whose music you know), or 'none'.")
    var kind: String
    @Guide(description: "Corrected artist name, or song title, as Apple Music spells it. Empty for 'none'.")
    var name: String
    @Guide(description: "For a song: its artist. Empty otherwise.")
    var songArtist: String
    @Guide(description: "A describing word put on the artist's songs, e.g. 'faster' in 'faster songs by X'. Empty if none.")
    var quality: String
    @Guide(description: "For 'theme': real songs closely tied to it, each written 'Title by Artist'. Empty otherwise.", .maximumCount(10))
    var themeSongs: [String]
}

@Generable struct SoundtrackPick: Codable, Sendable {
    @Guide(description: "The subject, e.g. 'Vietnam War movies of the 1980s and 1990s'. Empty if the request names none.")
    var subject: String
    @Guide(description: "Real recordings used in those films, shows or games, each 'Title by Artist'.", .maximumCount(14))
    var songs: [String]
}

/// Words the catalog couldn't match go back to the AI, up to `maxRounds` times.
struct NameClarifier {
    static let step = "Clarify unknown words"
    static let maxRounds = 2
    static let maxChunks = 4
    /// Stop starting AI calls after this, so Siri's 40 s limit holds.
    static let budget: TimeInterval = 12
    /// Below this, the catalog's best guess is junk worth a second look.
    static let weakMatch = 0.7

    static let instructions = """
    A spoken music request was turned into text, and one chunk of it matched nothing in Apple Music. \
    Speech recognition often mishears names ('a meal and the sniffers' is Amyl and the Sniffers, 'Lincoln Park' is Linkin Park). \
    Using the whole request, say what the chunk most likely means. \
    A describing word before 'songs' ('faster songs by Linkin Park') means artist Linkin Park with quality 'faster', not a song title. \
    A chunk naming a subject rather than a musician is a 'theme': 'Vietnam films' means songs heard in or tied to Vietnam War movies \
    (Fortunate Son by Creedence Clearwater Revival, Paint It Black by The Rolling Stones). For a theme, list 6 to 10 well-known \
    real recordings in themeSongs, by different artists where possible. \
    If earlier guesses are listed, they were not found; give a different answer or 'none'.
    """

    /// Re-resolves names that found nothing. Falls back to "X by Artist" → Artist when the AI can't help.
    @concurrent func clarify(_ input: PreparedMix) async -> PreparedMix {
        var prepared = input
        var asked = 0
        var themeExtras: [ResolvedName] = []
        let deadline = Date().addingTimeInterval(Self.budget)
        // Subject chunks ("Vietnam films") go to the soundtrack step instead.
        let soundtrack = Self.asksForSoundtrack(prepared.text)
        for i in prepared.names.indices where Self.unclear(prepared.names[i])
            && !(soundtrack && Self.asksForSoundtrack(prepared.names[i].heard)) {
            guard asked < Self.maxChunks, Date() < deadline, !Task.isCancelled else { break }
            asked += 1
            let original = prepared.names[i]
            var tried: [String] = []
            // Theme songs fill at most half the tape; the rest stays fresh.
            let cap = max(3, prepared.request.songCount / 2)
            for _ in 0..<Self.maxRounds where Date() < deadline {
                guard let m = await ask(chunk: original.heard, request: prepared.text, tried: tried) else { break }
                // A subject, not a name: seed the tape with its songs.
                if m.kind == "theme" {
                    let found = await Self.themeNames(m.themeSongs, taken: prepared.names + themeExtras, cap: cap)
                    tried.append(contentsOf: m.themeSongs)
                    guard let first = found.first else { continue }
                    log("Theme '\(original.heard)' → \(found.compactMap { $0.pick?.title }.joined(separator: "; "))")
                    prepared.names[i] = first
                    themeExtras += found.dropFirst()
                    prepared.request.includeSimilar = true
                    break
                }
                guard m.kind == "artist" || m.kind == "song",
                      !m.name.trimmingCharacters(in: .whitespaces).isEmpty else { break }
                let artist = m.kind == "artist"
                let query = artist || m.songArtist.isEmpty ? m.name : "\(m.name) by \(m.songArtist)"
                tried.append(query)
                let r = await NameResolver().resolve(query, wanted: artist ? .artist : .song)
                guard r.pick != nil || !r.choices.isEmpty else { continue }
                log("Clarified '\(original.heard)' → \(query)")
                prepared.names[i] = r
                // A describing word the parser put on the misheard name follows it.
                for k in prepared.request.artistQualities.indices
                    where ArtistIdentity.normalize(prepared.request.artistQualities[k].artist) == ArtistIdentity.normalize(original.heard) {
                    prepared.request.artistQualities[k].artist = query
                }
                let q = m.quality.trimmingCharacters(in: .whitespaces)
                if artist, !q.isEmpty, prepared.text.localizedCaseInsensitiveContains(q) {
                    prepared.request.artistQualities.append(ArtistQuality(artist: query, quality: q))
                }
                break
            }
            if Self.unclear(prepared.names[i]) {
                prepared.names[i] = await artistFallback(original) ?? original
            }
            // Nothing in the catalog came close: Apple's song search often knows
            // subjects. Near-miss spellings have choices, so they keep Fix/Skip.
            if Self.unclear(prepared.names[i]), original.choices.isEmpty {
                let found = await Self.catalogTheme(original.heard, taken: prepared.names + themeExtras, cap: cap)
                if let first = found.first {
                    log("Theme from catalog '\(original.heard)' → \(found.compactMap { $0.pick?.title }.joined(separator: "; "))")
                    prepared.names[i] = first
                    themeExtras += found.dropFirst()
                    prepared.request.includeSimilar = true
                }
            }
        }
        prepared.names += themeExtras
        return prepared
    }

    // MARK: Soundtracks

    static let soundtrackStep = "Find soundtrack songs"
    // "series" and "musical" left out: "a musical vibe" isn't a show.
    static let soundtrackWords = ["film", "films", "movie", "movies", "soundtrack", "soundtracks",
                                  "tv show", "tv shows", "video game", "video games", "broadway"]
    private static let negations = ["no", "not", "without", "skip", "avoid", "exclude"]
    static let soundtrackInstructions = """
    A playlist request asks for music from a subject: films, a TV show, a video game or a musical. \
    Name the subject and list 10 to 14 well-known real recordings actually used in those works (on screen or on \
    their soundtrack albums), by different artists where possible, each written 'Title by Artist'. \
    Decades in the request describe when the works came out, not the songs: 1980s Vietnam War films used 1960s rock \
    (Paint It Black by The Rolling Stones, The End by The Doors). Prefer songs over orchestral score unless 'score' is said. \
    If the request names no such subject, leave both fields empty.
    """
    private static let filler: Set<String> = ["make", "me", "a", "an", "mix", "mixtape", "tape", "playlist", "of", "music",
        "songs", "song", "from", "and", "similar", "the", "with", "some", "please", "play", "like", "that", "for", "in"]

    /// A soundtrack word not right after "no"/"without" ("no movie stuff").
    static func asksForSoundtrack(_ text: String) -> Bool {
        let low = text.lowercased()
        return soundtrackWords.contains { w in
            RulesParser.hasWord(low, w) && !negations.contains { n in
                RulesParser.hasWord(low, "\(n) \(w)") || RulesParser.hasWord(low, "\(n) the \(w)")
            }
        }
    }

    /// "Songs from X films": AI lists the soundtrack; Apple playlists if it refuses.
    @concurrent static func soundtrack(_ input: PreparedMix) async -> PreparedMix {
        var prepared = input
        guard asksForSoundtrack(prepared.text), !Task.isCancelled else { return prepared }
        let cap = max(4, prepared.request.songCount / 2)
        var found: [ResolvedName] = []
        var subject = ""
        // Apple's guardrails refuse "war" in the request (tested 2026-12-01);
        // the instructions keep the meaning, so drop it from the prompt only.
        let text = softened(prepared.text), taken = prepared.names
        let pick = await waitAtMost(.seconds(12), {
            await AIAsk.respond(soundtrackStep, instructions: soundtrackInstructions,
                                prompt: "Request: \"\(text)\"", as: SoundtrackPick.self)
        })
        if let pick {
            subject = pick.subject.trimmingCharacters(in: .whitespaces)
            // AI says there's no subject: trust it, change nothing.
            guard !subject.isEmpty else { return prepared }
            let songs = pick.songs
            found = await waitAtMost(.seconds(8)) { await themeNames(songs, taken: taken, cap: cap) } ?? []
        }
        guard !Task.isCancelled else { return prepared }
        if found.count < 3 {
            // AI refused (guardrails) or its songs weren't in the catalog.
            let term = subject.isEmpty ? searchTerm(text) : subject
            let have = taken + found, room = cap - found.count
            found += await waitAtMost(.seconds(6)) { await playlistSongs(term, taken: have, cap: room) } ?? []
        }
        guard !found.isEmpty else { log("[WARN] No soundtrack songs found"); return prepared }
        log("Soundtrack\(subject.isEmpty ? "" : " (\(subject))") → \(found.compactMap { $0.pick?.title }.joined(separator: "; "))")
        // Unmatched chunks naming the subject ("Vietnam Films") are now covered.
        for i in prepared.names.indices where unclear(prepared.names[i]) && asksForSoundtrack(prepared.names[i].heard) {
            prepared.names[i].skipped = true
        }
        prepared.names += found
        prepared.request.includeSimilar = true
        // "80s war movies" dates the films; their songs may be older.
        if !prepared.request.decades.isEmpty {
            log("Decades \(prepared.request.decades) read as film years, not song years")
            prepared.request.decades = []
        }
        return prepared
    }

    private static let guardrailWords: Set<String> = ["war", "wars", "combat", "battle", "battles", "military", "army"]

    /// Request without words that trip Apple's safety guardrails.
    /// Film requests only, so the band War ("Low Rider") still parses.
    static func softened(_ text: String) -> String {
        guard asksForSoundtrack(text) else { return text }
        return text.split(separator: " ", omittingEmptySubsequences: true)
            .filter { !guardrailWords.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) }
            .joined(separator: " ")
    }

    /// The request minus filler words, for Apple's search box.
    static func searchTerm(_ text: String) -> String {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { !filler.contains($0) }.joined(separator: " ")
    }

    /// Tracks from Apple's best playlist for the subject.
    @concurrent static func playlistSongs(_ term: String, taken: [ResolvedName], cap: Int) async -> [ResolvedName] {
        guard cap > 0, !term.isEmpty else { return [] }
        var req = MusicCatalogSearchRequest(term: term, types: [Playlist.self])
        req.limit = 3
        guard let list = try? await req.response().playlists.first,
              let full = try? await list.with([.tracks]), let tracks = full.tracks else { return [] }
        log("Soundtrack playlist: \(list.name)")
        let songs: [Song] = tracks.compactMap { if case .song(let s) = $0 { s } else { nil } }
        return seeds(songs, taken: taken, cap: cap, minimum: 3)
    }

    /// Catalog songs as picked names, one per artist.
    static func seeds(_ songs: [Song], taken: [ResolvedName], cap: Int, minimum: Int) -> [ResolvedName] {
        var artists = Set<String>(), seen = Set(taken.compactMap { $0.pick?.title.lowercased() })
        var out: [ResolvedName] = []
        for (k, s) in songs.enumerated() {
            let low = (s.title + " " + s.artistName).lowercased()
            if NameResolver.rejectWords.contains(where: { low.contains($0) }) { continue }
            guard artists.insert(ArtistIdentity.normalize(s.artistName)).inserted,
                  seen.insert(s.title.lowercased()).inserted else { continue }
            let c = NameChoice(kind: .song, artist: nil, song: s, similarity: 1, rank: k)
            out.append(ResolvedName(heard: "\(s.title) by \(s.artistName)", wanted: .song, choices: [c], pick: c, confident: true))
            if out.count >= cap { break }
        }
        return out.count >= minimum ? out : []
    }

    /// Songs Apple's search returns for a subject; needs 3+ different artists.
    @concurrent static func catalogTheme(_ chunk: String, taken: [ResolvedName], cap: Int) async -> [ResolvedName] {
        guard chunk.split(separator: " ").count >= 2 else { return [] }
        var req = MusicCatalogSearchRequest(term: chunk, types: [Song.self])
        req.limit = 10
        guard let songs = try? await req.response().songs else { return [] }
        return seeds(Array(songs), taken: taken, cap: cap, minimum: 3)
    }

    /// Resolves the AI's theme songs; keeps only close catalog matches.
    @concurrent static func themeNames(_ songs: [String], taken: [ResolvedName], cap: Int) async -> [ResolvedName] {
        let wanted = Array(songs.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(10))
        let resolved = await withTaskGroup(of: (Int, ResolvedName).self) { group in
            for (k, s) in wanted.enumerated() {
                group.addTask { (k, await NameResolver().resolve(s, wanted: .song)) }
            }
            var out: [(Int, ResolvedName)] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        var seen = Set(taken.compactMap { $0.pick?.title.lowercased() })
        var ids = Set(taken.map(\.id))
        var out: [ResolvedName] = []
        for var r in resolved {
            // Nobody chooses among a theme's songs; take a close match or drop it.
            if r.pick == nil { r.pick = r.choices.first { $0.kind == .song && $0.similarity >= weakMatch } }
            r.confident = true
            guard let title = r.pick?.title, r.pick?.kind == .song, !ids.contains(r.id) else { continue }
            // A cover or same-named song by someone else isn't the one meant.
            if let by = byArtist(r.heard), NameResolver.similarity(by, r.pick?.song?.artistName ?? "") < 0.8 { continue }
            guard seen.insert(title.lowercased()).inserted else { continue }
            ids.insert(r.id)
            out.append(r)
            if out.count >= cap { break }
        }
        return out
    }

    /// Nothing found, or "Title by Artist" where no offered song is by that artist.
    static func unclear(_ n: ResolvedName) -> Bool {
        guard n.missing, !n.skipped else { return false }
        if n.choices.isEmpty { return true }
        if (n.choices.map(\.similarity).max() ?? 0) < Self.weakMatch { return true }
        guard n.wanted == .song, let artist = byArtist(n.heard) else { return false }
        return !n.choices.contains { $0.kind == .song && NameResolver.similarity(artist, $0.song?.artistName ?? "") >= 0.8 }
    }

    static func byArtist(_ heard: String) -> String? {
        guard let r = heard.range(of: " by ", options: [.caseInsensitive, .backwards]) else { return nil }
        let a = String(heard[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        return a.isEmpty ? nil : a
    }

    /// "Faster by Linkin Park" with no such song: keep the artist.
    private func artistFallback(_ name: ResolvedName) async -> ResolvedName? {
        guard name.wanted == .song, let artist = Self.byArtist(name.heard) else { return nil }
        let found = await NameResolver().resolve(artist, wanted: .artist)
        guard found.pick != nil || !found.choices.isEmpty else { return nil }
        log("No song '\(name.heard)'; using artist \(artist)")
        return found
    }

    private func ask(chunk: String, request: String, tried: [String]) async -> ChunkMeaning? {
        var prompt = "Request: \"\(request)\"\nUnmatched chunk: \"\(chunk)\""
        if !tried.isEmpty { prompt += "\nEarlier guesses not found: \(tried.joined(separator: "; "))" }
        return await AIAsk.respond(Self.step, instructions: Self.instructions, prompt: prompt, as: ChunkMeaning.self)
    }
}
