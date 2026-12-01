import Foundation
import SwiftUI


/// Five bounded ink palettes: no era-dependent desaturation or extra hues.
enum DeckInkPalette {
    static let names = ["Original print", "Sun-faded light", "Deep ink", "Warm hue shift", "1985 dusk"]
    static let hex: [[UInt32]] = [
        [0xB52B20, 0xD16B1C, 0xCAA332, 0x46663D, 0x285D85],
        [0xE26359, 0xEBA168, 0xE0C882, 0x73A366, 0x4A92C9],
        [0x852018, 0xA05215, 0x9D7F27, 0x2E4328, 0x1B3F5A],
        [0xB54420, 0xD1891C, 0xCABC32, 0x3F663D, 0x284D85],
        [0xAD4779, 0xDE987E, 0xD5BC82, 0x8B7FB4, 0x594467]
    ]
    static func colors(_ selection: Int) -> [Color] {
        hex[min(max(selection - 1, 0), hex.count - 1)].map {
            Color(red: Double(($0 >> 16) & 255) / 255,
                  green: Double(($0 >> 8) & 255) / 255,
                  blue: Double($0 & 255) / 255)
        }
    }
    static func color(_ family: StripeFamily, selection: Int) -> Color {
        let index: Int
        switch family {
        case .rock, .punkMetal, .latin: index = 0
        case .hipHop, .soulFunk, .country: index = 1
        case .pop, .unclassified: index = 2
        case .folk, .reggae: index = 3
        case .electronic, .jazzBlues, .classical: index = 4
        }
        return colors(selection)[index]
    }
}

// MARK: - Palette

/// The J-card stripe palette: genre anchors drawn only from red, orange, yellow, green and blue,
/// drawn from real 1970s cassette and hi-fi packaging.
enum StripePalette {
    struct Anchor: Sendable, Hashable {
        let name: String
        let hue: Double      // degrees
        let sat: Double
        let bri: Double
    }

    /// Five tone rungs per anchor, darkest first.
    static let toneSat: [Double] = [1.12, 1.06, 1.00, 0.90, 0.80]
    static let toneBri: [Double] = [0.66, 0.82, 1.00, 1.16, 1.28]

    /// Light rungs stop here so nothing bleaches into the cream card.
    static let maxBrightness = 0.92

    static func color(_ a: Anchor, rung: Int) -> Color {
        let r = min(max(rung, 0), toneBri.count - 1)
        return Color(hue: a.hue / 360,
                     saturation: min(a.sat * toneSat[r], 1.0),
                     brightness: min(a.bri * toneBri[r], maxBrightness))
    }
}

// MARK: - Families

/// Genre families a stripe block can encode. Declaration order breaks ties.
enum StripeFamily: String, CaseIterable, Sendable {
    case rock, punkMetal, pop, hipHop, soulFunk, electronic
    case jazzBlues, folk, country, reggae, latin, classical
    case unclassified

    var anchor: StripePalette.Anchor {
        switch self {
        case .rock:         .init(name: "Scotch Rust",      hue: 8,   sat: 0.74, bri: 0.62)
        case .punkMetal:    .init(name: "Oxide Red",   hue: 7,   sat: 0.78, bri: 0.64)
        case .pop:          .init(name: "Harvest Gold",     hue: 50,  sat: 0.84, bri: 0.72)
        case .hipHop:       .init(name: "Maxell Orange",    hue: 32,  sat: 0.82, bri: 0.78)
        case .soulFunk:     .init(name: "Warm Orange",         hue: 32,  sat: 0.78, bri: 0.75)
        case .electronic:   .init(name: "Cassette Blue",        hue: 211, sat: 0.70, bri: 0.65)
        case .jazzBlues:    .init(name: "Blue Note Indigo", hue: 222, sat: 0.70, bri: 0.54)
        case .folk:         .init(name: "Avocado",          hue: 130, sat: 0.62, bri: 0.55)
        case .country:      .init(name: "Saddle Khaki",     hue: 32,  sat: 0.76, bri: 0.70)
        case .reggae:       .init(name: "Kingston Green",   hue: 133, sat: 0.64, bri: 0.55)
        case .latin:        .init(name: "Bossa Red",       hue: 8,   sat: 0.76, bri: 0.72)
        case .classical:    .init(name: "Concerto Blue",  hue: 220, sat: 0.70, bri: 0.62)
        case .unclassified: .init(name: "Tape Gold",  hue: 47,  sat: 0.82, bri: 0.78)
        }
    }

    /// Apple genre words. Matching is longest-first, so order here is free.
    private static let keywords: [(String, StripeFamily)] = [
        ("hip-hop", .hipHop), ("hip hop", .hipHop), ("rap", .hipHop), ("trap", .hipHop),
        ("drill", .hipHop), ("boom bap", .hipHop),
        ("r&b", .soulFunk), ("rhythm & blues", .soulFunk), ("rhythm and blues", .soulFunk),
        ("soul", .soulFunk), ("funk", .soulFunk), ("motown", .soulFunk), ("disco", .soulFunk),
        ("gospel", .soulFunk), ("afrobeat", .soulFunk),
        ("funk metal", .punkMetal), ("pop punk", .punkMetal), ("post-punk", .punkMetal),
        ("punk", .punkMetal), ("metal", .punkMetal), ("hardcore", .punkMetal),
        ("grunge", .punkMetal), ("emo", .punkMetal), ("industrial", .punkMetal), ("thrash", .punkMetal),
        ("synth-pop", .electronic), ("synthpop", .electronic), ("electronic", .electronic),
        ("electronica", .electronic), ("dance", .electronic), ("house", .electronic),
        ("techno", .electronic), ("edm", .electronic), ("trance", .electronic), ("dubstep", .electronic),
        ("drum & bass", .electronic), ("drum and bass", .electronic),
        ("breakbeat", .electronic), ("jungle", .electronic), ("trip-hop", .electronic),
        ("trip hop", .electronic), ("uk garage", .electronic), ("ambient", .electronic),
        ("downtempo", .electronic), ("idm", .electronic), ("new age", .electronic),
        ("jazz", .jazzBlues), ("blues", .jazzBlues), ("big band", .jazzBlues), ("swing", .jazzBlues),
        ("bebop", .jazzBlues), ("ragtime", .jazzBlues),
        ("bluegrass", .country), ("americana", .country), ("country", .country), ("honky", .country),
        ("singer/songwriter", .folk), ("singer-songwriter", .folk), ("folk", .folk), ("acoustic", .folk),
        ("dancehall", .reggae), ("reggae", .reggae), ("dub", .reggae), ("ska", .reggae),
        ("rocksteady", .reggae),
        ("reggaeton", .latin), ("salsa", .latin), ("bossa", .latin), ("samba", .latin),
        ("cumbia", .latin), ("tango", .latin), ("mariachi", .latin), ("latin", .latin),
        ("classical", .classical), ("opera", .classical), ("orchestral", .classical),
        ("soundtrack", .classical), ("baroque", .classical), ("chamber", .classical),
        ("alternative", .rock), ("indie rock", .rock), ("new wave", .rock), ("psychedelic", .rock),
        ("surf", .rock), ("garage", .rock), ("britpop", .rock), ("shoegaze", .rock),
        ("rockabilly", .rock), ("indie", .rock), ("rock", .rock),
        ("dance pop", .pop), ("indie pop", .pop), ("k-pop", .pop), ("pop", .pop)
    ]

    /// Longest keyword wins, so "dancehall" beats "dance".
    private static let ranked: [(String, StripeFamily)] = keywords.sorted {
        $0.0.count != $1.0.count ? $0.0.count > $1.0.count : $0.0 < $1.0
    }

    /// Maps a stored key: a family name first, then an Apple genre string.
    static func family(forKey key: String) -> StripeFamily? {
        if let exact = StripeFamily(rawValue: key) { return exact }
        let g = key.lowercased().trimmingCharacters(in: .whitespaces)
        guard !g.isEmpty else { return nil }
        for (word, fam) in ranked where g.contains(word) { return fam }
        return nil
    }
}

// MARK: - Stripe

/// Three J-card blocks: hue is the genre mix, tone is the era.
/// Deterministic, so a tape keeps its colours for good.
enum StripeCode {
    static let slots = 3
    private static let maxCount = 100_000

    /// Colours for a saved mixtape. Tapes built before genres were stored fall
    /// back to whatever genres were actually spoken.
    static func code(for record: MixRecord, palette: Int? = nil) -> [Color] {
        var tally = record.genreTally ?? [:]
        if tally.isEmpty { tally = fallbackTally(for: record.request) }
        let year = record.medianYear ?? record.request.decades.min().map { $0 + 5 }
        return code(tally: tally, medianYear: year, palette: palette)
    }

    /// `tally` counts songs per genre, `medianYear` sets the tone.
    static func code(tally: [String: Int], medianYear: Int?, palette: Int? = nil) -> [Color] {
        let counts = folded(tally)
        if let palette {
            guard !counts.isEmpty else {
                return Array(repeating: DeckInkPalette.color(.unclassified, selection: palette), count: slots)
            }
            return apportion(counts).flatMap { family, count in
                Array(repeating: DeckInkPalette.color(family, selection: palette), count: count)
            }
        }
        let centre = rung(forYear: medianYear)
        guard !counts.isEmpty else {
            return ladder(.unclassified, slotCount: slots, centre: centre)
        }
        var out: [Color] = []
        for (family, n) in apportion(counts) {
            out.append(contentsOf: ladder(family, slotCount: n, centre: centre))
        }
        while out.count < slots {
            out.append(out.last ?? StripePalette.color(StripeFamily.unclassified.anchor, rung: centre))
        }
        return Array(out.prefix(slots))
    }

    /// Built at mix time from each song's genre names.
    static func tally(genreNames: [[String]]) -> [String: Int] {
        var t: [String: Int] = [:]
        for names in genreNames {
            let fam = names.lazy.compactMap { StripeFamily.family(forKey: $0) }.first ?? .unclassified
            t[fam.rawValue, default: 0] += 1
        }
        return t
    }

    // MARK: Internals

    /// Unrecognised genres use warm gold rather than gray.
    private static func folded(_ tally: [String: Int]) -> [StripeFamily: Int] {
        var counts: [StripeFamily: Int] = [:]
        for (key, n) in tally where n > 0 {
            let fam = StripeFamily.family(forKey: key) ?? .unclassified
            counts[fam, default: 0] += min(n, maxCount)
        }
        return counts
    }

    private static func fallbackTally(for request: MixRequest) -> [String: Int] {
        var t: [String: Int] = [:]
        for g in request.genres {
            guard let fam = StripeFamily.family(forKey: g) else { continue }
            t[fam.rawValue, default: 0] += 1
        }
        return t
    }

    /// Largest-remainder split of three slots across the families present.
    private static func apportion(_ counts: [StripeFamily: Int]) -> [(StripeFamily, Int)] {
        let total = counts.values.reduce(0, +)
        guard total > 0 else { return [] }
        let order = StripeFamily.allCases.enumerated()
            .reduce(into: [StripeFamily: Int]()) { $0[$1.element] = $1.offset }
        let ranked = counts.sorted { a, b in
            a.value != b.value ? a.value > b.value : (order[a.key] ?? 0) < (order[b.key] ?? 0)
        }
        let quota = ranked.map { Double(slots) * Double($0.value) / Double(total) }
        var assigned = quota.map { Int($0.rounded(.down)) }
        var left = slots - assigned.reduce(0, +)
        let byRemainder = quota.indices.sorted { i, j in
            let ri = quota[i] - quota[i].rounded(.down)
            let rj = quota[j] - quota[j].rounded(.down)
            return ri != rj ? ri > rj : i < j
        }
        for i in byRemainder where left > 0 {
            assigned[i] += 1
            left -= 1
        }
        return zip(ranked.map(\.key), assigned).filter { $0.1 > 0 }
    }

    /// One family across k blocks: a tonal ladder around the era rung.
    private static func ladder(_ family: StripeFamily, slotCount k: Int, centre: Int) -> [Color] {
        let rungs: [Int]
        switch max(k, 1) {
        case 1:  rungs = [centre]
        case 2:  rungs = [centre - 1, centre + 1]
        default: rungs = [centre - 1, centre, centre + 1]
        }
        return rungs.map { StripePalette.color(family.anchor, rung: $0) }
    }

    /// Older music sits on a deeper, dustier rung.
    private static func rung(forYear year: Int?) -> Int {
        guard let y = year else { return 2 }
        if y <= 1974 { return 1 }
        if y <= 1999 { return 2 }
        return 3
    }
}
