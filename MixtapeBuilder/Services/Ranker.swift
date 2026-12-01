import Foundation
import MusicKit

/// Scores candidates with taste signals and the dials, then picks the tape.
struct Ranker {
    /// `avoid`: song IDs from the tape being replaced, so a redo sounds different.
    func rank(_ candidates: [Candidate], signals: [MusicItemID: TasteSignals], request: MixRequest,
              options: MixOptions, avoid: Set<String> = [], nudges: [MusicItemID: Double] = [:]) -> [Candidate] {
        let pop = max(-1, min(1, options.popularity))
        let fresh = max(-1, min(1, options.freshness))
        // Similar artists in fetch order: closest/biggest first.
        var similarOrder: [String: Int] = [:]
        for c in candidates where c.source == .similarTopSong && similarOrder[c.artistKey] == nil {
            similarOrder[c.artistKey] = similarOrder.count
        }
        let similarSpan = Double(max(1, similarOrder.count - 1))
        // Exact 0 turns "just these artists" into "artists like these".
        let alone = request.artistsOnly && options.exactMatches != 0
        var scored: [Candidate] = []
        // Per named artist: songs found, and why any were thrown out.
        var found: [String: Int] = [:], dropped: [String: [String: Int]] = [:]
        // With named artists, their neighbours beat a generic genre list.
        let hasSeeds = !request.seedArtists.isEmpty
        let blockList = BlockList.shared
        var blocked = 0
        var knownIDs: [String: String] = [:]
        // Named artist's catalog ID → that artist's share group.
        var seedGroups: [String: String] = [:]
        func seedGroup(_ c: Candidate) -> String { "seed:" + ArtistIdentity.normalize(c.referenceName ?? c.artistName) }
        for c in candidates {
            if c.source == .seedTopSong {
                if let id = c.sourceArtistID { seedGroups[id] = seedGroup(c) }
                // A duet filed under another lead artist says nothing about that artist.
                guard ArtistIdentity.normalize(c.artistName) == ArtistIdentity.normalize(c.referenceName ?? "") else { continue }
            }
            if let id = c.sourceArtistID ?? c.song.artists?.first?.id.rawValue { knownIDs[ArtistIdentity.normalize(c.artistName)] = id }
        }
        /// Whose allowance a song counts against: a named artist's, or its own artist's.
        func group(_ c: Candidate) -> String {
            c.source == .seedTopSong ? seedGroup(c) : (seedGroups[c.artistKey] ?? c.artistKey)
        }
        for var c in candidates {
            if c.source != .seedTopSong, let id = knownIDs[ArtistIdentity.normalize(c.artistName)] { c.sourceArtistID = id }
            let seedName = c.source == .seedTopSong ? ArtistIdentity.normalize(c.referenceName ?? c.artistName) : nil
            if let seedName { found[seedName, default: 0] += 1 }
            func drop(_ why: String) { if let seedName { dropped[seedName, default: [:]][why, default: 0] += 1 } }
            if blockList.reason(for: c.song) != nil { blocked += 1; drop("on your never-play list"); continue }
            // Named artists alone: other artists' songs don't belong. Named songs lift that.
            if alone && !request.seedArtists.contains(where: {
                ArtistIdentity.isSpellingVariant($0, c.artistName) || ArtistIdentity.normalize($0) == ArtistIdentity.normalize(c.referenceName ?? "")
            }) { continue }
            let s = signals[c.id] ?? TasteSignals()
            if s.suggestLess { c.reasons.append("suggest less"); drop("marked Suggest Less"); continue }
            if s.artistSuggestLess { c.reasons.append("artist suggest less"); drop("artist marked Suggest Less"); continue }
            if s.stars == 1 { c.reasons.append("1 star"); drop("rated 1 star"); continue }

            var score: Double
            switch c.source {
            case .namedSong: score = 20
            case .seedTopSong:
                // Popular: hits win. Indie: any top song equally likely.
                score = 10 - Double(c.rank) * 0.25 * (1 + pop)
                // Toward Indie, shuffle among top songs instead of ties by ID.
                if pop < 0 { score += Double.random(in: 0..<(1.5 * -pop)) }
                // Prefer songs under the named artist's own name over guest spots.
                if !ArtistIdentity.normalize(c.artistName).contains(ArtistIdentity.normalize(c.referenceName ?? c.artistName)) {
                    score -= 3; c.reasons.append("guest appearance")
                }
            case .similarTopSong:
                score = (hasSeeds ? 7.5 : 6) - Double(c.rank) * 0.3 * (1 + pop)
                // Toward Indie, lift artists further down the similar list.
                if pop < 0, let position = similarOrder[c.artistKey] {
                    score += 1.5 * -pop * Double(position) / similarSpan
                }
                // Similar artists that several named artists share fit best.
                if c.support > 1 { score += min(2, Double(c.support - 1)); c.reasons.append("shared by \(c.support)") }
            case .decadePlaylist: score = 7 - Double(c.rank) * 0.05
            case .genrePlaylist: score = (hasSeeds ? 6 : 8) - Double(c.rank) * 0.05
            case .librarySearch: score = 5
            }
            if s.favorite { score += 4; c.reasons.append("favorite") }
            if s.artistFavorite { score += 1.5; c.reasons.append("favorite artist") }
            if s.stars >= 2 { score += Double(s.stars - 3) * 1.5; c.reasons.append("\(s.stars)★") }
            if s.playCount > 0 { score += min(2, log2(Double(s.playCount) + 1) * 0.5); c.reasons.append("played \(s.playCount)") }
            if s.skipCount > 0 { score -= min(3, Double(s.skipCount) * 0.75); c.reasons.append("skipped \(s.skipCount)") }
            if s.inLibrary { score += 0.5 }
            if fresh < 0, s.inLibrary { score += 2.5 * -fresh; c.reasons.append("in library") }
            if fresh > 0, Self.isKnown(s) { score -= 5 * fresh; c.reasons.append("known") }
            if avoid.contains(c.id.rawValue) { score -= 4; c.reasons.append("on the tape being replaced") }
            // Shared-vibe fit from the AI: a nudge, never a veto. Named songs aren't marked down.
            if let n = nudges[c.id], !(n < 0 && c.source == .namedSong) {
                score += n; c.reasons.append(n > 0 ? "fits the vibe" : "off the vibe")
            }
            // Stable scores make repeated debug comparisons meaningful.
            if DebugContext.trace != nil { log("Score \(c.id): \(score); taste \(String(describing: s)); reasons \(c.reasons)") }
            c.score = score
            scored.append(c)
        }
        if blocked > 0 { log("Block list removed \(blocked)") }
        scored.sort { $0.score == $1.score ? $0.id.rawValue < $1.id.rawValue : $0.score > $1.score }
        let total = request.effectiveSongCount
        // At the slider ends, filter strictly if enough songs remain.
        if abs(fresh) >= 0.999 {
            let kept = scored.filter { c in
                if c.source == .namedSong { return true }
                let s = signals[c.id] ?? TasteSignals()
                return fresh > 0 ? !Self.isKnown(s) : s.inLibrary
            }
            if kept.count >= total { scored = kept; log("\(fresh > 0 ? "New only" : "Library only"): \(kept.count) songs left") }
            else { log("[WARN] Could not be strict (\(fresh > 0 ? "new" : "library") only): \(kept.count) of \(total) needed; scored instead") }
        }
        // Named artists, in the order they first appear.
        var seedKeys: [String] = []
        for name in request.seedArtists {
            let key = "seed:" + ArtistIdentity.normalize(name)
            if !seedKeys.contains(key), scored.contains(where: { group($0) == key }) { seedKeys.append(key) }
        }
        let selection = Self.select(scored, total: total, seedKeys: seedKeys, options: options,
                                    artistsOnly: alone, group: group) { candidate in
            request.excludedArtists.contains { ArtistIdentity.isSpellingVariant($0, candidate.artistName) }
        }
        let picked = selection.picked
        let exactLabel = options.exactMatches.map(String.init) ?? "All"
        // Say what each named artist ended up with, and why if it is nothing.
        for name in request.seedArtists {
            let key = ArtistIdentity.normalize(name)
            let onTape = picked.filter { group($0) == "seed:" + key }.count
            let why = (dropped[key] ?? [:]).sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
            log("\(onTape == 0 && options.exactMatches != 0 ? "[WARN] " : "")\(name): \(onTape) on the tape of \(found[key, default: 0]) found (exact \(exactLabel))\(why.isEmpty ? "" : "; removed: \(why)")")
        }
        let tally = Dictionary(grouping: picked, by: \.artistName).mapValues(\.count).sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        log("Tape by artist: " + tally.map { "\($0.key) ×\($0.value)" }.joined(separator: ", "))
        return Self.spread(picked)
    }

    struct Selection { var picked: [Candidate]; var relax: Int; var pastBudget: Bool }

    /// Exact Matches: named songs, then named artists round-robin up to the budget.
    static func select(_ scored: [Candidate], total: Int, seedKeys: [String], options: MixOptions,
                       artistsOnly: Bool, group: (Candidate) -> String,
                       excluded: (Candidate) -> Bool) -> Selection {
        // Named artists alone must fill the tape themselves.
        let allMode = options.exactMatches == nil || artistsOnly
        let budget = seedKeys.isEmpty ? 0 : (allMode ? total : options.exactBudget(total: total))
        let seedSet = Set(seedKeys)
        var seedOpen = true
        var relax = 0
        var counts: [String: Int] = [:]
        var recordings = Set<String>(), recordingIDs = Set<String>()
        var ids = Set<MusicItemID>()
        var picked: [Candidate] = []
        var exactTaken = 0
        func allowed(_ key: String) -> Bool {
            if seedSet.contains(key) { return seedOpen }
            // All: only named artists and named songs.
            return !(allMode && !seedKeys.isEmpty) && counts[key, default: 0] < 2 + relax
        }
        @discardableResult
        func take(_ candidate: Candidate, force: Bool = false) -> Bool {
            guard picked.count < total else { return false }
            let recording = ArtistIdentity.normalize(candidate.artistName) + "|" + ArtistIdentity.normalize(candidate.title)
            if let isrc = candidate.song.isrc, !isrc.isEmpty, recordingIDs.contains(isrc) { return false }
            guard !ids.contains(candidate.id), !recordings.contains(recording) else { return false }
            let key = group(candidate)
            guard force || allowed(key) else { return false }
            guard force || !excluded(candidate) else { return false }
            counts[key, default: 0] += 1
            if candidate.source == .namedSong || seedSet.contains(key) { exactTaken += 1 }
            if let isrc = candidate.song.isrc, !isrc.isEmpty { recordingIDs.insert(isrc) }
            recordings.insert(recording)
            ids.insert(candidate.id)
            picked.append(candidate)
            return true
        }
        /// One song per named artist per round while `more()` holds.
        func roundRobin(while more: () -> Bool) {
            var progress = true
            while progress && more() {
                progress = false
                for key in seedKeys where more() {
                    if scored.contains(where: { group($0) == key && take($0) }) { progress = true }
                }
            }
        }
        // Songs asked for by title always make the tape.
        for candidate in scored where candidate.source == .namedSong { take(candidate, force: true) }
        roundRobin { exactTaken < budget && picked.count < total }
        // Budget spent: named artists closed, others capped.
        seedOpen = false
        for candidate in scored { take(candidate) }
        while picked.count < total && relax < 3 && !(allMode && !seedKeys.isEmpty) {
            relax += 1
            for candidate in scored { take(candidate) }
        }
        if relax > 0 { log("Tape was short; allowed \(relax) more per artist") }
        // Still short: named artists past the budget, unless 0 was asked.
        var pastBudget = false
        if picked.count < total && budget > 0 && !seedKeys.isEmpty {
            seedOpen = true
            let before = picked.count
            roundRobin { picked.count < total }
            pastBudget = picked.count > before
            if pastBudget { log("Tape was short; took \(picked.count - before) more from named artists past \(budget) exact") }
        }
        if picked.count < total {
            log("Shortfall: \(picked.count)/\(total); exact \(exactTaken) of \(budget), others \(2 + relax) each")
        }
        return Selection(picked: picked, relax: relax, pastBudget: pastBudget)
    }

    /// In the library, played or favorited.
    static func isKnown(_ s: TasteSignals) -> Bool { s.inLibrary || s.playCount > 0 || s.favorite }

    static func spread(_ songs: [Candidate]) -> [Candidate] {
        var pool = songs
        var output: [Candidate] = []
        while !pool.isEmpty {
            let last = output.last?.artistKey
            let counts = Dictionary(grouping: pool, by: \.artistKey).mapValues(\.count)
            let eligible = pool.indices.filter { pool[$0].artistKey != last }
            let index = eligible.max { counts[pool[$0].artistKey, default: 0] < counts[pool[$1].artistKey, default: 0] } ?? 0
            output.append(pool.remove(at: index))
        }
        return output
    }

    static func primaryArtist(_ name: String) -> String { ArtistIdentity.normalize(name) }
}
