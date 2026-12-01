import Foundation
import MusicKit

/// Seasonal music stays out of ordinary tapes unless it was asked for.
enum HolidayFilter {
    /// Said in a request, these mean holiday music is wanted.
    static let askWords = ["christmas", "xmas", "holiday", "holidays", "hanukkah", "chanukah", "kwanzaa",
                           "yuletide", "carols", "carol", "santa", "festive", "noel"]
    /// In a song or album title, these mark it as seasonal. "Holiday" alone is not enough (Madonna, Green Day).
    static let titleWords = ["christmas", "xmas", "santa", "santa claus", "noel", "navidad", "hanukkah", "chanukah",
                             "kwanzaa", "yuletide", "jingle bell", "jingle bells", "silent night", "winter wonderland",
                             "let it snow", "sleigh ride", "rudolph", "frosty the snowman", "little drummer boy",
                             "auld lang syne", "o holy night", "deck the halls", "mistletoe", "holly jolly"]

    private static func has(_ text: String, _ words: [String]) -> Bool {
        let t = " " + ArtistIdentity.normalize(text) + " "
        return words.contains { t.contains(" " + $0 + " ") }
    }

    static func requested(_ request: MixRequest, text: String = "") -> Bool {
        has(([text, request.title] + request.genres + request.moods + request.seedSongs).joined(separator: " "), askWords)
    }

    static func isHoliday(_ song: Song) -> Bool {
        let genres = song.genreNames.map { $0.lowercased() }
        if genres.contains(where: { $0.contains("holiday") || $0.contains("christmas") }) { return true }
        return has(song.title, titleWords) || has(song.albumTitle ?? "", titleWords)
    }
}

/// Keeps a curated playlist only when it really is the genre we asked for.
/// Apple Music search is fuzzy: "punk essentials" returns Daft Punk Essentials.
enum GenreGate {
    /// Apple's genre vocabulary, grouped so neighbours count as a match.
    private static let families: [String: [String]] = [
        "rock": ["rock", "alternative", "punk", "pop punk", "post-punk", "punk rock", "hardcore",
                 "grunge", "emo", "garage", "indie rock", "indie", "ska", "metal", "hard rock",
                 "new wave", "psychedelic", "surf"],
        "electronic": ["electronic", "dance", "house", "techno", "edm", "trance", "dubstep",
                       "drum & bass", "ambient", "downtempo", "synth-pop"],
        "urban": ["hip-hop/rap", "hip hop", "hip-hop", "rap", "r&b/soul", "r&b", "soul", "funk",
                  "motown", "disco", "trap"],
        "country": ["country", "americana", "bluegrass"],
        "jazz": ["jazz", "blues", "big band", "swing"],
        "classical": ["classical", "opera", "orchestral"],
        "folk": ["folk", "singer/songwriter", "acoustic"],
        "reggae": ["reggae", "dancehall", "dub"],
        "latin": ["latin", "salsa", "reggaeton"],
        "pop": ["pop"]
    ]

    /// Families that rule each other out. "pop" is neutral: pop punk is still punk.
    private static let opposed: [String: [String]] = [
        "rock": ["electronic", "urban", "classical", "country", "latin"],
        "electronic": ["rock", "country", "classical", "jazz", "folk"],
        "urban": ["rock", "country", "classical", "folk"],
        "country": ["electronic", "urban", "classical"],
        "jazz": ["electronic", "rock"],
        "classical": ["rock", "electronic", "urban", "country"],
        "folk": ["electronic", "urban"],
        "reggae": ["classical", "country"],
        "latin": ["rock", "classical"],
        "pop": []
    ]

    private static func norm(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: .whitespaces)
    }

    private static func family(of genreWord: String) -> String? {
        let g = norm(genreWord)
        for (name, members) in families where members.contains(where: { $0 == g || g.contains($0) }) {
            return name
        }
        return nil
    }

    static func isGenre(_ word: String) -> Bool {
        // Exact names only: "Iggy Pop" and "Kid Rock" are artists.
        let w = norm(word)
        return families.values.contains { $0.contains(w) } || RulesParser.genreWords.contains(w)
    }

    /// Spoken styles Apple files under other names.
    private static let aliases: [String: [String]] = [
        "edm": ["dance", "electronic"], "rap": ["rap", "hip-hop"], "hip hop": ["hip-hop", "rap"],
        "hip-hop": ["hip-hop", "rap"], "r&b": ["r&b", "soul"], "motown": ["motown", "soul"]
    ]

    private static func compact(_ s: String) -> String {
        norm(s).replacingOccurrences(of: #"[^a-z0-9]"#, with: "", options: .regularExpression)
    }

    /// True when any of the song's genres names this style.
    static func song(_ song: Song, matches style: String) -> Bool { genres(song.genreNames, match: style) }

    static func genres(_ names: [String], match style: String) -> Bool {
        let wanted = (aliases[norm(style)] ?? [style]).map(compact).filter { !$0.isEmpty }
        return names.map(compact).contains { n in wanted.contains { n.contains($0) } }
    }

    /// "Twangy country" → "country"; unknown phrases come back unchanged.
    static func knownGenre(in phrase: String) -> String {
        let p = " " + norm(phrase) + " "
        let known = Set(families.values.flatMap { $0 } + RulesParser.genreWords)
        return known.filter { p.contains(" " + $0 + " ") }.max { $0.count < $1.count } ?? norm(phrase)
    }

    /// Wide for a hedged request ("somewhat punk sounding"), narrow for an exact genre.
    static func sets(for genreWord: String, approximate: Bool) -> (allow: Set<String>, deny: Set<String>)? {
        guard let fam = family(of: genreWord) else { return nil }
        var allow = Set(families[fam] ?? [])
        if !approximate, let exact = families[fam]?.first(where: { norm(genreWord).contains($0) }) {
            // Exact request: still allow the family, but the word itself must lead.
            allow.insert(exact)
        }
        let deny = Set((opposed[fam] ?? []).flatMap { families[$0] ?? [] }).subtracting(allow)
        return (allow, deny)
    }

    /// True when enough of the batch sits in the right family.
    static func accepts(_ songs: [Song], allow: Set<String>, deny: Set<String>) -> Bool {
        guard !songs.isEmpty else { return false }
        var hits = 0, misses = 0
        for s in songs {
            let names = s.genreNames.map(norm)
            if names.contains(where: { n in allow.contains(where: { n.contains($0) }) }) { hits += 1 }
            else if names.contains(where: { n in deny.contains(where: { n.contains($0) }) }) { misses += 1 }
        }
        let n = Double(songs.count)
        return Double(hits) / n >= 0.5 && Double(misses) / n < 0.4
    }

    /// Drops individual songs from the wrong family.
    static func filter(_ songs: [Song], deny: Set<String>) -> [Song] {
        guard !deny.isEmpty else { return songs }
        return songs.filter { s in
            let names = s.genreNames.map(norm)
            return !names.contains { n in deny.contains { n.contains($0) } }
        }
    }
}
