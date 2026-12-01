import Foundation
import MusicKit
import MediaPlayer

enum MixError: LocalizedError {
    case notAuthorized
    case nothingFound(String)
    case artistsNotFound([String])
    case leftOut([String])
    case appleMusicUnavailable
    case playlistMissing
    case playlistEditFailed

    var errorDescription: String? {
        switch self {
        case .notAuthorized: "Apple Music access not granted. Open Mixtape once to allow it. (E403)"
        case .nothingFound(let s): "Couldn't find any songs for \(s). Try naming an artist or genre. (E400)"
        case .artistsNotFound(let names):
            "Couldn't find \(names.map { "“\($0)”" }.joined(separator: " or ")) on Apple Music. Check the spelling and try again. (E401)"
        case .leftOut(let names):
            "Your mixtape was built, but I couldn't find \(names.map { "“\($0)”" }.joined(separator: " or ")) on Apple Music, so it was left out. (E405)"
        case .appleMusicUnavailable: "Apple Music didn't respond. Check your internet connection and try again. (E402)"
        case .playlistMissing: "That playlist is no longer in your library. Use Recreate. (E404)"
        case .playlistEditFailed: "Apple Music wouldn't change that playlist, so the song is still on it. Try again in a moment. (E406)"
        }
    }
}

/// Parsed request and the catalog matches for its names.
struct PreparedMix: Sendable, Identifiable {
    let id = UUID()
    let text: String
    var request: MixRequest
    let engine: String
    var names: [ResolvedName] = []
    /// Dial and slider positions this tape is built with.
    var options: MixOptions = MixOptions()
    /// Set by the review screen; nil = work it out while building.
    var vibeRows: [VibeRow]?
    var similarPicks: [SimilarPick]?

    /// Everyone the listener named: found artists, named songs' artists, and names not found.
    var namedArtists: [String] {
        var named: [String] = []
        let songArtists = names.compactMap { $0.pick?.song?.artistName }
        let notFound = names.filter({ $0.missing && !$0.skipped && $0.wanted == .artist }).map(\.heard)
        for n in request.seedArtists + songArtists + notFound
            where !named.contains(where: { ArtistIdentity.normalize($0) == ArtistIdentity.normalize(n) }) { named.append(n) }
        return named
    }

    /// True while the listener still has to pick between matches.
    var needsChoice: Bool { names.contains { $0.needsChoice } }
    /// Names nothing was found for, or that the listener skipped.
    var missing: [String] { names.filter { $0.missing && !$0.skipped }.map(\.heard) }
}

/// A similar artist and how many named artists share it.
struct SimilarPick: Sendable, Identifiable, Equatable {
    let artist: Artist
    let support: Int
    var id: MusicItemID { artist.id }
}

/// The songs chosen for a tape, before anything is saved.
struct MixSelection: Sendable {
    let picked: [Candidate]
    let candidateCount: Int
    let missing: [String]
}

/// text → request → candidates → taste → rank → playlist → play.
struct MixPipeline {
    static var preferCloud: Bool {
        get { UserDefaults.standard.object(forKey: "mixtape.preferCloud") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "mixtape.preferCloud") }
    }

    static func ensureAuthorized() async -> Bool {
        var status = MusicAuthorization.currentStatus
        if status == .notDetermined { status = await MusicAuthorization.request() }
        guard status == .authorized else { return false }
        if MPMediaLibrary.authorizationStatus() == .notDetermined {
            await withCheckedContinuation { c in MPMediaLibrary.requestAuthorization { _ in c.resume() } }
        }
        return true
    }

    /// Step 1: parse the request and match every name against Apple Music.
    /// `autoPick`: nobody can be asked (Siri), so take the best match.
    @concurrent func prepare(text: String, options: MixOptions = MixOptions.current,
                             autoPick: Bool = false) async throws -> PreparedMix {
        log("Request: \(text)")
        guard await Self.ensureAuthorized() else { throw MixError.notAuthorized }
        let parsed = await RequestParser().parse(text, preferCloud: Self.preferCloud)
        try Task.checkCancellation()
        log("After clean-up (\(parsed.engine.rawValue)): \(parsed.request.summary)")

        var request = parsed.request
        // A spoken count beats the Songs dial.
        if request.songCount <= 0 { request.songCount = options.songCount }
        var prepared = PreparedMix(text: text, request: request, engine: parsed.engine.rawValue,
                                   options: options)
        prepared.names = await Self.resolveNames(in: parsed.request)
        try Task.checkCancellation()
        // Words the catalog didn't recognise get a second look from the AI.
        prepared = await NameClarifier().clarify(prepared)
        try Task.checkCancellation()
        // "Songs from X films": seed with what those films played.
        prepared = await NameClarifier.soundtrack(prepared)
        try Task.checkCancellation()
        if autoPick {
            for i in prepared.names.indices where prepared.names[i].needsChoice {
                // Close matches only; a wild guess is worse than leaving it out.
                let wanted = prepared.names[i].wanted
                prepared.names[i].pick = prepared.names[i].choices.first { $0.kind == wanted && $0.similarity >= 0.7 }
                // No close match: clear the list so it is reported as left out.
                if prepared.names[i].pick == nil { prepared.names[i].choices = [] }
            }
        }
        return prepared.needsChoice ? prepared : await Self.settle(prepared)
    }

    /// Looks up every named artist and song at once.
    @concurrent static func resolveNames(in request: MixRequest) async -> [ResolvedName] {
        let wanted: [(String, NameChoice.Kind)] = request.seedArtists.map { ($0, .artist) } + request.seedSongs.map { ($0, .song) }
        return await withTaskGroup(of: (Int, ResolvedName).self) { group in
            for (i, item) in wanted.enumerated() {
                group.addTask { (i, await NameResolver().resolve(item.0, wanted: item.1)) }
            }
            var out: [(Int, ResolvedName)] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// Step 2, once every name is decided: use catalog spellings and title.
    @concurrent static func settle(_ input: PreparedMix) async -> PreparedMix { settleNow(input) }

    /// Same as settle, synchronously: the review screen edits must not race it.
    static func settleNow(_ input: PreparedMix) -> PreparedMix {
        var prepared = input
        var artists: [String] = [], songs: [String] = []
        for name in prepared.names {
            guard let pick = name.pick else { continue }
            if pick.kind == .artist { if !artists.contains(pick.title) { artists.append(pick.title) } }
            else if !songs.contains(pick.title) { songs.append(pick.title) }
        }
        prepared.request.seedArtists = artists
        prepared.request.seedSongs = songs
        // Re-key describing words from the heard name to the catalog name.
        prepared.request.artistQualities = prepared.request.artistQualities.compactMap { q in
            let key = ArtistIdentity.normalize(q.artist)
            guard let pick = prepared.names.first(where: {
                $0.pick?.kind == .artist && (ArtistIdentity.normalize($0.heard) == key || ArtistIdentity.normalize($0.pick?.title ?? "") == key)
            })?.pick else {
                // Still unmatched: keep the word so a later Fix can carry it over.
                let open = prepared.names.contains { $0.missing && !$0.skipped && ArtistIdentity.normalize($0.heard) == key }
                return open ? q : nil
            }
            return ArtistQuality(artist: pick.title, quality: q.quality)
        }
        // Named artists or songs: title from catalog spellings, never the AI's
        // guess at a misheard name ("Meal & Sniffers Mix").
        if !artists.isEmpty || !songs.isEmpty { prepared.request.title = "" }
        prepared.request.title = prepared.request.readableTitle
        if !prepared.missing.isEmpty { log("Left out (not found): \(prepared.missing.joined(separator: ", "))") }
        log("Understood: \(prepared.request.summary)")
        return prepared
    }

    /// Step 3: gather and choose the songs. Saves and plays nothing.
    @concurrent func select(_ prepared: PreparedMix, avoiding: Set<String> = []) async throws -> MixSelection {
        let request = prepared.request
        let options = prepared.options
        log("Options: \(options.summary)")
        var artists: [String: Artist] = [:]
        var namedSongs: [Song] = []
        for name in prepared.names {
            if let artist = name.pick?.artist { artists[ArtistIdentity.normalize(artist.name)] = artist }
            if let song = name.pick?.song { namedSongs.append(song) }
        }
        // What the named artists and words share: tempo, energy, mood, style.
        let songLabels = namedSongs.map { "\($0.title) by \($0.artistName)" }
        let requestText = prepared.text, seedArtists = prepared.namedArtists
        // The review screen already settled the vibe; otherwise ask now.
        let chosen = prepared.vibeRows
        async let vibeTask: VibeProfile? = chosen == nil
            ? VibeScreen().profile(request: requestText, artists: seedArtists, songs: songLabels) : nil
        let report = GatherReport()
        let similarOverride = prepared.similarPicks
        let candidates = await GatherReport.$current.withValue(report) {
            await CandidateBuilder().gather(for: request, resolvedArtists: artists, namedSongs: namedSongs,
                                            options: options, lookupMissing: false,
                                            similarOverride: similarOverride, report: report)
        }
        let vibe = await vibeTask
        let tiers: (strong: [String], light: [String])
        if let chosen {
            tiers = (chosen.filter { $0.level == .lots }.map(\.criterion), chosen.filter { $0.level == .little }.map(\.criterion))
            log("Vibe (your picks) · strong: \(tiers.strong.isEmpty ? "none" : tiers.strong.joined(separator: "; ")) · light: \(tiers.light.isEmpty ? "none" : tiers.light.joined(separator: "; "))")
        } else {
            tiers = vibe?.tiers(artists: seedArtists, request: requestText) ?? ([], [])
        }
        // Settings likes and dislikes join every tape's vibe check.
        let taste = TasteList.shared
        let avoids = taste.avoids(for: requestText)
        let extra = TasteList.criteria(avoids: avoids, likes: taste.likes(), namedArtists: seedArtists)
        if !extra.strong.isEmpty || !extra.light.isEmpty {
            log("Your likes & dislikes · avoid: \(avoids.isEmpty ? "none" : avoids.joined(separator: "; ")) · like: \(extra.light.isEmpty ? "none" : taste.likes().joined(separator: "; "))")
        }
        let strong = tiers.strong + extra.strong, light = tiers.light + extra.light
        try Task.checkCancellation()
        if candidates.isEmpty {
            if report.catalogFailures > 0 { throw MixError.appleMusicUnavailable }
            if !prepared.missing.isEmpty { throw MixError.artistsNotFound(prepared.missing) }
            throw MixError.nothingFound(request.summary.isEmpty ? prepared.text : request.summary)
        }
        log("Candidates: \(candidates.count)")
        // Taste and the AI's vibe nudges run side by side.
        async let tasteTask = TasteProfile().signals(for: candidates)
        async let nudgeTask = VibeScreen().nudges(candidates, strong: strong, light: light)
        let (signals, nudges) = await (tasteTask, nudgeTask)
        try Task.checkCancellation()
        // rank() returns an artist-spread shuffle; that order is what gets saved.
        // Clashing songs are cut outright when the rest can still fill the tape.
        // Disliked Apple genres go, except songs from artists the listener named.
        var pool = candidates.filter { c in
            c.source == .namedSong || c.source == .seedTopSong || TasteList.avoidedGenre(c.song, avoids: avoids) == nil
        }
        if pool.count < candidates.count {
            let (full, trial) = LogMute.$on.withValue(true) {
                (Ranker().rank(candidates, signals: signals, request: request, options: options, avoid: avoiding),
                 Ranker().rank(pool, signals: signals, request: request, options: options, avoid: avoiding))
            }
            if trial.count >= full.count { log("Left out \(candidates.count - pool.count) songs in genres you dislike") }
            else { pool = candidates; log("[WARN] Too few songs without your disliked genres; keeping them") }
        }
        let tastePool = pool
        let clashing = Set(nudges.filter { $0.value <= VibeScreen.cutBelow }.keys)
        if !clashing.isEmpty {
            // Named artists' songs are only cut for the listener's own words, not general dislikes.
            let spareSeeds = !avoids.isEmpty
            let kept = tastePool.filter { !clashing.contains($0.id) || $0.source == .namedSong || (spareSeeds && $0.source == .seedTopSong) }
            // Compare with the full pool: artists-only tapes can run short either way.
            let (full, trial) = LogMute.$on.withValue(true) {
                (Ranker().rank(tastePool, signals: signals, request: request, options: options, avoid: avoiding, nudges: nudges),
                 Ranker().rank(kept, signals: signals, request: request, options: options, avoid: avoiding, nudges: nudges))
            }
            if trial.count >= full.count { pool = kept; log("Vibe check cut \(tastePool.count - kept.count) clashing songs") }
            else { log("Vibe check: too few songs without the \(clashing.count) clashes; ranking them low instead") }
        }
        var picked = Ranker().rank(pool, signals: signals, request: request, options: options, avoid: avoiding,
                                   nudges: nudges)
        // AI catches holiday songs the word filter misses; refill once.
        if !HolidayFilter.requested(request, text: prepared.text), !picked.isEmpty {
            // Songs the listener named are never screened out.
            let named = Set(picked.filter { $0.source == .namedSong }.map(\.id))
            let flagged = await HolidayScreen().flagged(picked, preferCloud: Self.preferCloud).subtracting(named)
            try Task.checkCancellation()
            if !flagged.isEmpty {
                let names = picked.filter { flagged.contains($0.id) }.map { "\($0.artistName) – \($0.title)" }
                log("Left out \(flagged.count) holiday songs (AI): \(names.joined(separator: ", "))")
                let before = Set(picked.map(\.id))
                log("Re-picking without them (selection lines below repeat):")
                picked = Ranker().rank(pool.filter { !flagged.contains($0.id) }, signals: signals,
                                       request: request, options: options, avoid: avoiding, nudges: nudges)
                let added = picked.filter { !before.contains($0.id) }.count
                log("Refilled \(added) songs; these were not re-checked by AI")
            }
        }
        log("Picked \(picked.count) songs")
        if picked.isEmpty { throw MixError.nothingFound(request.summary.isEmpty ? prepared.text : request.summary) }
        return MixSelection(picked: picked, candidateCount: candidates.count, missing: prepared.missing)
    }

    /// Step 4: build a new mixtape.
    /// `avoiding`: songs on the tape this one replaces.
    @concurrent func build(_ prepared: PreparedMix, play: Bool,
                           avoiding: Set<String> = []) async throws -> MixResult {
        let request = prepared.request
        let text = prepared.text
        let selection = try await select(prepared, avoiding: avoiding)
        let songs = selection.picked.map { $0.song }
        try Task.checkCancellation()

        let name = Self.uniqueName(request.title)
        let written = await PlaylistWriter().write(name: name, description: "“\(text)” · Mixtape", songs: songs)

        let record = MixRecord(id: UUID(), date: Date(), requestText: text, request: request,
                               playlistName: written.name, playlistID: written.id, folder: written.folder,
                               songIDs: songs.map { $0.id.rawValue },
                               songLabels: songs.map { "\($0.artistName) — \($0.title)" },
                               modelUsed: prepared.engine,
                               genreTally: StripeCode.tally(genreNames: songs.map { $0.genreNames }),
                               medianYear: Self.medianYear(of: songs), options: prepared.options)
        MixHistory.shared.add(record)

        if play { await Self.play(songs: songs) }
        return MixResult(request: request, playlistName: written.name, playlistID: written.id,
                         songs: songs, modelUsed: prepared.engine, folder: written.folder, record: record,
                         missing: selection.missing)
    }

    /// Median release year across the tape, for the stripe's tone.
    static func medianYear(of songs: [Song]) -> Int? {
        let years = songs.compactMap { $0.releaseDate }
            .map { Calendar.current.component(.year, from: $0) }
            .sorted()
        guard !years.isEmpty else { return nil }
        return years[years.count / 2]
    }

    /// Convenience: prepare + build, ignoring similarity.
    func run(text: String, play: Bool) async throws -> MixResult {
        try await build(prepare(text: text, autoPick: true), play: play)
    }

    // MARK: Existing mixtapes

    /// Plays a stored mixtape's library playlist; falls back to its songs.
    @concurrent static func playExisting(_ record: MixRecord) async throws {
        if let pid = record.playlistID, let playlist = await MixHistory.libraryPlaylist(id: pid) {
            let player = SystemMusicPlayer.shared
            player.queue = SystemMusicPlayer.Queue(for: [playlist])
            try await player.play()
            log("Playing existing '\(record.playlistName)'")
            return
        }
        let songs = await MixHistory.songs(for: record.songIDs)
        guard !songs.isEmpty else { throw MixError.playlistMissing }
        await play(songs: songs)
        log("Playlist missing; playing its \(songs.count) songs")
    }

    /// Drops one song from a tape and its Apple Music playlist.
    /// Edits the playlist's own entries, so changes made in Music survive.
    /// Does nothing if that row no longer holds `label` (stale screen).
    @concurrent static func removeSong(at index: Int, label: String, recordID: UUID) async throws {
        guard let record = MixHistory.shared.record(id: recordID),
              record.songLabels.indices.contains(index), record.songIDs.indices.contains(index),
              record.songLabels[index] == label else { return }
        let songID = record.songIDs[index]
        if let pid = record.playlistID {
            let playlist: Playlist?
            do {
                var req = MusicLibraryRequest<Playlist>()
                req.filter(matching: \.id, equalTo: MusicItemID(pid))
                playlist = try await req.response().items.first
            } catch {
                log("Remove song: playlist lookup failed: \(error.localizedDescription)")
                throw MixError.playlistEditFailed
            }
            // Nil = playlist deleted in Music; only the tape changes.
            if let playlist {
                do {
                    let full = try await playlist.with([.entries])
                    var entries = Array(full.entries ?? [])
                    var batch = full.entries
                    while let b = batch, b.hasNextBatch, let next = try await b.nextBatch() {
                        entries += next
                        batch = next
                    }
                    let parts = (artist: label.components(separatedBy: " — ").first, title: label.components(separatedBy: " — ").dropFirst().joined(separator: " — "))
                    func same(_ e: Playlist.Entry) -> Bool {
                        BlockList.norm(e.title) == BlockList.norm(parts.title.isEmpty ? label : parts.title)
                            && (parts.title.isEmpty || BlockList.norm(e.artistName) == BlockList.norm(parts.artist ?? ""))
                    }
                    // Same position first; else the first matching song.
                    let at = entries.indices.contains(index) && same(entries[index]) ? index : entries.firstIndex(where: same)
                    if let at {
                        entries.remove(at: at)
                        try await MusicLibrary.shared.edit(full, items: entries)
                    } else {
                        log("Remove song: '\(label)' already gone from the Music playlist")
                    }
                } catch {
                    log("Remove song: playlist edit failed: \(error.localizedDescription)")
                    throw MixError.playlistEditFailed
                }
            }
        }
        // Re-read: an iCloud merge may have landed during the edit.
        guard var latest = MixHistory.shared.record(id: recordID),
              let j = latest.songIDs.indices.first(where: {
                  latest.songIDs[$0] == songID && latest.songLabels.indices.contains($0) && latest.songLabels[$0] == label
              }) else { return }
        latest.songIDs.remove(at: j)
        latest.songLabels.remove(at: j)
        MixHistory.shared.update(latest)
        log("Removed \(label) from '\(record.playlistName)'")
    }

    /// Re-creates a deleted playlist from stored song IDs.
    @concurrent static func recreate(_ record: MixRecord) async throws -> MixRecord {
        let songs = await MixHistory.songs(for: record.songIDs)
        guard !songs.isEmpty else { throw MixError.nothingFound(record.playlistName) }
        let written = await PlaylistWriter().write(name: record.playlistName,
                                                   description: "“\(record.requestText)” · Mixtape", songs: songs)
        var updated = record
        updated.playlistID = written.id
        updated.folder = written.folder
        MixHistory.shared.update(updated)
        log("Recreated '\(record.playlistName)' (\(songs.count) songs)")
        return updated
    }

    @concurrent static func play(songs: [Song]) async {
        do {
            let player = SystemMusicPlayer.shared
            player.queue = SystemMusicPlayer.Queue(for: songs)
            try await player.play()
            log("Playing on this device")
        } catch {
            log("Playback failed: \(error.localizedDescription)")
        }
    }

    private static func uniqueName(_ base: String) -> String {
        let f = DateFormatter(); f.dateFormat = "MMM d"
        return "\(base) · \(f.string(from: Date()))"
    }
}
