import Foundation
import MusicKit

/// One catalog match offered for a spoken name.
struct NameChoice: Identifiable, Sendable {
    enum Kind: String, Sendable { case artist, song }
    let kind: Kind
    let artist: Artist?
    let song: Song?
    /// 0…1: how closely the catalog name matches what was heard.
    let similarity: Double
    /// Position in Apple's own search results (0 = first).
    let rank: Int

    var id: String { "\(kind.rawValue):\(artist?.id.rawValue ?? song?.id.rawValue ?? "")" }
    var title: String { artist?.name ?? song?.title ?? "" }
    var subtitle: String {
        switch kind {
        case .artist:
            let genre = artist?.genreNames?.first { $0 != "Music" }
            return genre.map { "Artist · \($0)" } ?? "Artist"
        case .song: return "Song · \(song?.artistName ?? "")"
        }
    }
    var score: Double { 0.75 * similarity + 0.25 / Double(1 + rank) }
}

/// A spoken name plus what the catalog offered for it.
struct ResolvedName: Identifiable, Sendable {
    let heard: String
    /// What the listener's wording implied.
    let wanted: NameChoice.Kind
    var choices: [NameChoice]
    var pick: NameChoice?
    /// False = show the choices and let the listener decide.
    var confident: Bool
    /// The listener chose "skip this one".
    var skipped = false

    var id: String { "\(wanted.rawValue):\(heard)" }
    var needsChoice: Bool { !confident && !skipped && !choices.isEmpty && pick == nil }
    var missing: Bool { pick == nil }
    var corrected: Bool {
        guard let pick else { return false }
        return ArtistIdentity.normalize(pick.title) != ArtistIdentity.normalize(heard)
    }
}

/// Matches spoken names to Apple Music artists and songs.
struct NameResolver {
    static let rejectWords = ["tribute", "karaoke", "made famous", "originally performed", "in the style of"]
    /// "Tribute" is a real song title, so titles get a shorter list.
    static let rejectTitleWords = ["karaoke", "made famous", "originally performed", "in the style of"]

    @concurrent func resolve(_ heard: String, wanted: NameChoice.Kind, report: GatherReport? = nil) async -> ResolvedName {
        // "Wagon Wheel by Old Crow Medicine Show" → title + artist hint.
        var title = heard, artistHint: String?
        if wanted == .song, let r = heard.range(of: " by ", options: [.caseInsensitive, .backwards]) {
            title = String(heard[..<r.lowerBound]); artistHint = String(heard[r.upperBound...])
        }
        var req = MusicCatalogSearchRequest(term: heard, types: [Artist.self, Song.self])
        req.limit = 8
        let resp: MusicCatalogSearchResponse
        do { resp = try await req.response() } catch {
            (report ?? GatherReport.current)?.failed()
            log("Catalog search failed for '\(heard)': \(error.localizedDescription)")
            return ResolvedName(heard: heard, wanted: wanted, choices: [], pick: nil, confident: false)
        }
        log("Name query (\(wanted.rawValue)): \(heard); artists: \(resp.artists.map { "\($0.id):\($0.name)" }.joined(separator: "; ")); songs: \(resp.songs.prefix(5).map { "\($0.title) – \($0.artistName)" }.joined(separator: "; "))")

        let artists: [NameChoice] = resp.artists.enumerated().compactMap { i, a in
            let lower = a.name.lowercased()
            if Self.rejectWords.contains(where: { lower.contains($0) }) { return nil }
            return NameChoice(kind: .artist, artist: a, song: nil, similarity: Self.similarity(heard, a.name), rank: i)
        }
        var seenSongs = Set<String>()
        let songs: [NameChoice] = resp.songs.enumerated().compactMap { i, s in
            let by = s.artistName.lowercased(), named = s.title.lowercased()
            if Self.rejectWords.contains(where: { by.contains($0) }) { return nil }
            if Self.rejectTitleWords.contains(where: { named.contains($0) }) { return nil }
            let key = ArtistIdentity.normalize(Self.baseTitle(s.title)) + "|" + ArtistIdentity.normalize(s.artistName)
            guard seenSongs.insert(key).inserted else { return nil }
            var sim = Self.titleSimilarity(title, s.title)
            if let artistHint {
                sim = Self.similarity(artistHint, s.artistName) >= 0.8 ? min(1, sim + 0.1) : sim * 0.7
                // "Stand by Me": the whole phrase may be the title.
                sim = max(sim, Self.titleSimilarity(heard, s.title))
            }
            return NameChoice(kind: .song, artist: nil, song: s, similarity: sim, rank: i)
        }

        let primary = (wanted == .artist ? artists : songs).sorted { $0.score > $1.score }
        let other = (wanted == .artist ? songs : artists).sorted { $0.score > $1.score }
        var result = ResolvedName(heard: heard, wanted: wanted, choices: [], pick: nil, confident: false)

        // Apple's first result that also sounds right is taken without asking.
        // An exact name anywhere in the results beats a sound-alike ranked above it.
        let exact = primary.filter { $0.similarity >= 0.999 }.min { $0.rank < $1.rank }
        if let top = exact ?? primary.first, exact != nil || Self.isConfident(top, among: primary) {
            result.pick = top; result.confident = true; result.choices = [top]
            log("Resolved \(heard) → \(top.title) [\(top.kind.rawValue), match \(Self.pct(top.similarity))]")
            return result
        }
        // Asked for a song but only an artist carries that name: use the artist.
        if wanted == .song, (primary.first?.similarity ?? 0) < 0.8,
           let artist = other.first, artist.rank == 0, artist.similarity >= 0.9 {
            result.pick = artist; result.confident = true; result.choices = [artist]
            log("Resolved \(heard) → artist \(artist.title) (no song by that name)")
            return result
        }
        // What was asked for comes first; the other kind only as a fallback.
        var offered = primary.filter { $0.similarity >= 0.5 }.prefix(4).map { $0 }
        offered += other.filter { $0.similarity >= 0.8 }.prefix(5 - offered.count)
        result.choices = offered
        log(result.choices.isEmpty
            ? "Unresolved name: \(heard)"
            : "Unsure about \(heard): \(result.choices.map { "\($0.title) (\($0.subtitle), \(Self.pct($0.similarity)))" }.joined(separator: "; "))")
        return result
    }

    /// First result, sounds right, and nothing lower down matches clearly better.
    static func isConfident(_ top: NameChoice, among all: [NameChoice]) -> Bool {
        guard top.rank == 0, top.similarity >= 0.8 else { return false }
        return !all.contains { $0.id != top.id && $0.similarity > top.similarity + 0.05 }
    }

    static func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    // MARK: Similarity

    /// Best of spelling and sound, with and without spaces ("MIA" vs "M.I.A.").
    static func similarity(_ heard: String, _ name: String) -> Double {
        let a = ArtistIdentity.normalize(heard), b = ArtistIdentity.normalize(name)
        // Names with no letters at all ("!!!") can only match exactly.
        guard !a.isEmpty, !b.isEmpty else {
            return heard.trimmingCharacters(in: .whitespaces).lowercased() == name.trimmingCharacters(in: .whitespaces).lowercased() ? 1 : 0
        }
        if a == b { return 1 }
        let ac = a.replacingOccurrences(of: " ", with: ""), bc = b.replacingOccurrences(of: " ", with: "")
        if ac == bc { return 1 }
        // "The" at the front is often dropped or added in speech.
        func bare(_ s: String) -> String { s.hasPrefix("the ") && s != "the the" ? String(s.dropFirst(4)) : s }
        let at = bare(a), bt = bare(b)
        if at == bt { return 0.98 }
        // Sound only counts for longer names; short ones collide (Pink/Punk, Cake/Coke).
        let sound = min(ac.count, bc.count) >= 6 ? ratio(soundKey(at), soundKey(bt)) * 0.97 : 0
        return max(ratio(at, bt), ratio(ac, bc), sound)
    }

    /// Song titles: ignore "(Remastered)" tails and allow a spoken short form.
    static func titleSimilarity(_ heard: String, _ title: String) -> Double {
        let base = baseTitle(title)
        var best = max(similarity(heard, base), similarity(heard, title))
        let want = words(heard), have = words(base)
        if !want.isEmpty, want.allSatisfy({ w in have.contains { $0 == w || $0 == w + "s" || $0 + "s" == w } }) {
            best = max(best, want.count == have.count ? 0.97 : 0.85)
        }
        return best
    }

    static func baseTitle(_ title: String) -> String {
        var t = title
        for marker in [" (", " [", " - "] {
            if let r = t.range(of: marker) { t = String(t[..<r.lowerBound]) }
        }
        return t
    }

    private static func words(_ s: String) -> [String] {
        ArtistIdentity.normalize(s).split(separator: " ").map(String.init).filter { !["the", "a", "an", "and", "of"].contains($0) }
    }

    private static func ratio(_ a: String, _ b: String) -> Double {
        let longest = max(a.count, b.count)
        guard longest > 0 else { return 0 }
        return 1 - Double(ArtistIdentity.distance(a, b)) / Double(longest)
    }

    /// Rough "sounds like" key: dictation swaps letters that sound the same.
    static func soundKey(_ s: String) -> String {
        s.split(separator: " ").map { word -> String in
            var w = String(word)
            for (from, to) in [("ph", "f"), ("ck", "k"), ("gh", "g"), ("qu", "k"), ("x", "ks"), ("z", "s"),
                               ("ce", "se"), ("ci", "si"), ("cy", "si"), ("c", "k"), ("q", "k"), ("y", "i"),
                               ("w", "v"), ("h", "")] {
                w = w.replacingOccurrences(of: from, with: to)
            }
            guard let first = w.first else { return "" }
            // Keep a leading vowel, drop the rest, and collapse doubled letters.
            var out = String(first)
            for ch in w.dropFirst() where !"aeiou".contains(ch) && out.last != ch { out.append(ch) }
            return out
        }.joined(separator: " ")
    }
}
