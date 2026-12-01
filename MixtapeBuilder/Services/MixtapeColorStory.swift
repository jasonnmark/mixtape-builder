import Foundation
import SwiftUI

/// Local, deterministic color semantics. No inference from artist nationality or names.
enum MixtapeColorStory {
    struct Result {
        let inks: [UInt32]
        let explanation: String
        var colors: [Color] {
            inks.map { Color(red: Double(($0 >> 16) & 255) / 255,
                             green: Double(($0 >> 8) & 255) / 255,
                             blue: Double($0 & 255) / 255) }
        }
    }

    static func story(for record: MixRecord) -> Result {
        make(tally: record.genreTally ?? [:], genres: record.request.genres,
             decades: record.request.decades, medianYear: record.medianYear,
             moods: record.request.moods, request: record.requestText, id: record.id)
    }

    static func make(tally: [String: Int], genres: [String], decades: [Int],
                     medianYear: Int?, moods: [String], request: String, id: UUID) -> Result {
        var counts: [StripeFamily: Int] = [:]
        for (key, count) in tally where count > 0 {
            let family = StripeFamily.family(forKey: key) ?? .unclassified
            counts[family, default: 0] += min(count, 100_000)
        }
        // Unknown catalog entries must not hide usable request genres.
        let savedGenres = counts.keys.contains { $0 != .unclassified }
        if !savedGenres {
            counts = [:]
            for genre in genres {
                if let family = StripeFamily.family(forKey: genre) {
                    counts[family, default: 0] += 1
                }
            }
        }
        if counts.keys.contains(where: { $0 != .unclassified }) {
            counts.removeValue(forKey: .unclassified)
        }
        let ranked = counts.sorted {
            $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue
        }
        let dominant = ranked.first?.key ?? .unclassified
        let total = max(1, counts.values.reduce(0, +))
        let eclectic = contains(request, any: ["all genres", "all genre", "mixed genres", "every genre", "eclectic"])
            || (ranked.count >= 3 && Double(ranked[0].value) / Double(total) < 0.5)
        let moodText = moods.joined(separator: " ")
        let dark = contains(moodText, any: ["moody", "dark", "sad", "melancholy", "melancholic", "brooding"])
        let calm = contains(moodText, any: ["mellow", "calm", "chill", "relaxing", "gentle", "quiet"])
        let energetic = contains(moodText, any: ["upbeat", "energetic", "party", "workout", "happy", "uplifting"])
        let irish = genres.contains { contains($0, any: ["irish", "celtic"]) }
            || contains(request, any: ["irish music", "irish traditional", "traditional irish", "irish folk", "irish punk", "celtic music", "celtic folk", "celtic punk"])
        let punk = dominant == .punkMetal || genres.contains { contains($0, any: ["punk"]) }
            || contains(request, any: ["irish punk", "celtic punk"])
        let requestedDecades = Array(Set(decades.filter { (1900...2090).contains($0) })).sorted()
        let decade = medianYear.map { ($0 / 10) * 10 } ?? requestedDecades.first
        let periodLed = !requestedDecades.isEmpty && genres.isEmpty &&
            requestedDecades.allSatisfy { $0 == 1960 || $0 == 1970 }
        var inks: [UInt32]
        var basis: String
        var tailoredMood = false
        if irish {
            inks = punk ? [0x642C32, 0x3D5136, 0xDCCBA8] : [0x526541, 0x484333, 0xD8C8A2]
            basis = punk ? "Irish / Celtic punk" : "Irish / Celtic tradition"
        } else if periodLed {
            inks = [0xCAA332, 0x7A843F, 0xBE622C]
            basis = "Requested ’60s–’70s period colors"
        } else if eclectic {
            inks = [0xD36A50, 0xC5AA48, 0x7769A0]
            basis = "Eclectic mix · contrasting genre colors"
        } else {
            inks = base(dominant)
            basis = name(dominant)
            if dominant == .hipHop {
                if dark { inks = [0x492731, 0x975335, 0xB3954C]; tailoredMood = true }
                else if energetic { inks = [0xA34836, 0xD58648, 0xE7AF8C]; tailoredMood = true }
            } else if dominant == .folk, dark {
                inks = [0x304B38, 0x7A8B5B, 0xA78C51]; tailoredMood = true
            } else if dominant == .pop {
                if dark { inks = [0xB77C86, 0x93647D, 0x594060]; tailoredMood = true }
                else if energetic { inks = [0xD76D60, 0xE6A46E, 0xE3CE86]; tailoredMood = true }
            }
            // A substantial second genre contributes one accent, without losing the main family.
            if ranked.count > 1, Double(ranked[1].value) / Double(total) >= 0.25 {
                let secondary = ranked[1].key
                inks[2] = base(secondary)[1]
                basis += " + \(name(secondary)) accent"
            }
        }
        if !tailoredMood {
            if dark { inks = inks.map { blend($0, with: 0x231C29, amount: 0.20) } }
            else if calm { inks = inks.map { blend($0, with: 0xB6A68B, amount: 0.12) } }
            if energetic { inks = inks.map { blend($0, with: 0xEEC991, amount: dark ? 0.06 : 0.12) } }
        } else if dark && energetic {
            // Dark and energetic are compatible: preserve depth, brighten one accent.
            inks[2] = blend(inks[2], with: 0xEEC991, amount: 0.12)
        }
        var eraDescription = "Era unknown · neutral shade"
        if let decade {
            eraDescription = medianYear != nil ? "Mostly \(decade)s (saved release years)" : "Requested \(requestedDecades.map { "\($0)s" }.joined(separator: "/"))"
            if !periodLed {
                // Preserve genre identity: decade changes only the supporting shades.
                let eraInk: UInt32 = decade <= 1970 ? 0xB89555 : decade == 1980 ? 0xB27886 : decade == 1990 ? 0xB57845 : decade == 2000 ? 0x9787A1 : 0xD7BB9B
                for i in 1...2 { inks[i] = blend(inks[i], with: eraInk, amount: 0.10) }
            }
        }
        // Stable per-collection variation, limited to one accent and under 4%.
        let seed = id.uuidString.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        inks[2] = blend(inks[2], with: seed.isMultiple(of: 2) ? 0xF0DFC1 : 0x30242B,
                        amount: Double(seed % 5) / 125)
        let moodDescription: String
        if dark && energetic { moodDescription = "Moody + energetic · deep inks, brighter accent" }
        else if dark { moodDescription = "Moody · deeper shades" }
        else if energetic { moodDescription = "Upbeat · brighter shades" }
        else if calm { moodDescription = "Mellow · softer shades" }
        else { moodDescription = "No recognized mood · neutral finish" }
        let source = savedGenres ? "Genre family from saved songs" : counts.isEmpty ? "No genre data · contrasting retro fallback" : "Genre family from your request"
        return Result(inks: inks, explanation: "\(basis). \(eraDescription). \(moodDescription). \(source). Subtle variation stays fixed for this tape. Colors are calculated locally; no AI call.")
    }

    static func base(_ family: StripeFamily) -> [UInt32] {
        switch family {
        case .hipHop: [0x642C32, 0xC26432, 0xD1AC55]
        case .folk: [0x36563D, 0x91A476, 0xC9A451]
        case .pop: [0xC87973, 0xD9A07C, 0xCEB77D]
        case .electronic: [0x41494C, 0x6C7375, 0xA0A6A5]
        case .jazzBlues: [0x51483E, 0x827565, 0xB5A48C]
        case .classical: [0x5E5850, 0x968D7E, 0xC9BFA9]
        case .rock: [0x813A2D, 0xD09342, 0x657747]
        case .punkMetal: [0x642C32, 0x6C5473, 0xC39B48]
        case .soulFunk: [0x9D503A, 0xC68846, 0xD4AF6A]
        case .country: [0x815A3D, 0xBB9366, 0xD3BE91]
        case .reggae: [0x56663B, 0xC4A34B, 0xA64D39]
        case .latin: [0xAF503D, 0xD29549, 0x7B8250]
        case .unclassified: [0x9D7F27, 0xAF503D, 0x607B49]
        }
    }

    static func name(_ family: StripeFamily) -> String {
        switch family {
        case .hipHop: "Rap / hip-hop · oxblood, copper and gold"
        case .folk: "Folk · forest, sage and ochre"
        case .pop: "Pop · rose and apricot"
        case .electronic: "Electronic · cool gray"
        case .jazzBlues: "Jazz / blues · sepia"
        case .classical: "Classical · taupe and parchment"
        case .rock: "Rock · brick and ochre"
        case .punkMetal: "Punk / metal · oxblood and charcoal plum"
        case .soulFunk: "Soul / funk · amber and sienna"
        case .country: "Country · saddle brown and straw"
        case .reggae: "Reggae · olive and gold"
        case .latin: "Latin · terracotta and saffron"
        case .unclassified: "Unclassified · gold, terracotta and olive"
        }
    }

    /// Whole words/phrases only; basic explicit negations do not become positive cues.
    private static func contains(_ text: String, any phrases: [String]) -> Bool {
        let normalized = text.lowercased().replacingOccurrences(of: "-", with: " ")
        return phrases.contains { phrase in
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: phrase) + "\\b"
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
            let ns = normalized as NSString
            return regex.matches(in: normalized, range: NSRange(location: 0, length: ns.length)).contains { match in
                let prefix = ns.substring(to: match.range.location)
                return !["no ", "not ", "without ", "exclude ", "excluding "].contains { prefix.hasSuffix($0) }
            }
        }
    }

    private static func blend(_ a: UInt32, with b: UInt32, amount: Double) -> UInt32 {
        [16, 8, 0].reduce(UInt32(0)) { result, shift in
            let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
            return result | (UInt32((x + (y - x) * amount).rounded()) << shift)
        }
    }
}
