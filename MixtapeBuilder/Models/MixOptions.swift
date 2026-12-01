import Foundation

/// The compose screen's dials and sliders, applied after parsing.
struct MixOptions: Codable, Sendable, Equatable {
    var songCount = 30
    /// nil = All.
    var exactMatches: Int? = 6
    /// −1 indie … +1 popular.
    var popularity = 0.0
    /// −1 my library … +1 new.
    var freshness = 0.0

    static let songChoices = [10, 15, 20, 25, 30, 35, 40, 45, 50]
    /// nil = All.
    static let exactChoices: [Int?] = [0, 2, 4, 6, 8, 10, 12, 16, 30, nil]

    static let storageKey = "mix.options.v1"

    /// Saved positions; migrates the old Settings values once.
    static var current: MixOptions {
        get {
            let d = UserDefaults.standard
            if let data = d.data(forKey: storageKey), let saved = try? JSONDecoder().decode(MixOptions.self, from: data) {
                return saved
            }
            let migrated = migrated(from: d)
            save(migrated, to: d)
            return migrated
        }
        set { save(newValue, to: .standard) }
    }

    private static func save(_ options: MixOptions, to d: UserDefaults) {
        // Sorted keys keep iCloud from seeing a change every write.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(options) { d.set(data, forKey: storageKey) }
    }

    /// Reads the old Settings keys; leaves them in place.
    static func migrated(from d: UserDefaults) -> MixOptions {
        var o = MixOptions()
        let count = d.integer(forKey: "mixtape.defaultSongCount")
        if count > 0 { o.songCount = nearest(count, in: songChoices) }
        let named = d.integer(forKey: "mixtape.namedArtistSongs")
        if named > 0 { o.exactMatches = nearest(named, in: exactChoices.compactMap { $0 }) }
        switch d.string(forKey: "mixtape.artistReach") {
        case "Rising / less established": o.popularity = -1
        case "Established / hits": o.popularity = 1
        default: break
        }
        switch d.string(forKey: "mixtape.familiarity") {
        case "Familiar favorites": o.freshness = -1
        case "New to me": o.freshness = 1
        default: break
        }
        return o
    }

    static func nearest(_ value: Int, in choices: [Int]) -> Int {
        choices.min { abs($0 - value) == abs($1 - value) ? $0 < $1 : abs($0 - value) < abs($1 - value) } ?? value
    }

    /// Exact Matches budget for a tape of `total` songs.
    func exactBudget(total: Int) -> Int { exactMatches.map { min(total, max(0, $0)) } ?? total }

    /// "30 songs · 6 exact · popularity +0.0 · library/new +0.0"
    var summary: String {
        func signed(_ v: Double) -> String { String(format: "%+.1f", v == 0 ? 0.0 : v) }
        let exact = exactMatches.map { "\($0) exact" } ?? "All exact"
        return "\(songCount) songs · \(exact) · popularity \(signed(popularity)) · library/new \(signed(freshness))"
    }
}

extension MixOptions {
    enum CodingKeys: String, CodingKey { case songCount, exactMatches, popularity, freshness }

    /// Saved tapes must survive new fields; missing ones take defaults.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MixOptions()
        songCount = (try? c.decode(Int.self, forKey: .songCount)) ?? d.songCount
        if !c.contains(.exactMatches) { exactMatches = d.exactMatches }
        else if (try? c.decodeNil(forKey: .exactMatches)) == true { exactMatches = nil }
        else { exactMatches = (try? c.decode(Int.self, forKey: .exactMatches)) ?? d.exactMatches }
        popularity = (try? c.decode(Double.self, forKey: .popularity)) ?? d.popularity
        freshness = (try? c.decode(Double.self, forKey: .freshness)) ?? d.freshness
    }

    /// Writes null for All, so it never reads back as the default.
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(songCount, forKey: .songCount)
        try c.encode(exactMatches, forKey: .exactMatches)
        try c.encode(popularity, forKey: .popularity)
        try c.encode(freshness, forKey: .freshness)
    }
}
