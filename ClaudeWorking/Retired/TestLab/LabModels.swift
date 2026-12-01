import Foundation

enum DiscoveryEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case neighbors = "Artist neighbors", descriptors = "Style search", hybrid = "Hybrid"
    var id: String { rawValue }
}

enum LabBackend: String, Codable, CaseIterable, Identifiable, Sendable {
    case onDevice = "On-device", rules = "Rules", cloud = "Private Cloud Compute"
    var id: String { rawValue }
    var parserEngine: RequestParser.Engine {
        switch self { case .onDevice: .onDevice; case .rules: .rules; case .cloud: .privateCloud }
    }
}

struct LabCase: Codable, Identifiable, Sendable {
    var id = UUID()
    var text: String
    var expectationsEnabled = true
    var artists: String = ""
    var genres: String = ""
    var moods: String = ""
    var exclusions: String = ""
    var similar = false
    var resolvedArtists: String = ""
    // Optional additions preserve previously saved cases and result snapshots.
    var name: String? = nil
    var listeningGoals: String? = nil
    var expectedDecades: [Int]? = nil
    var expectedCount: Int? = nil
    var expectedHits: Bool? = nil
    var displayName: String { name ?? text }
    static let suiteVersion = 2

    static func values(_ text: String) -> [String] { text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
    static var regressionFixtures: [LabCase] { [
        LabCase(text: "make me a mix tape with artists like tori amos, regina spector, and brandi carlile", artists: "Tori Amos; Regina Spector; Brandi Carlile", similar: true, resolvedArtists: "Tori Amos; Regina Spektor; Brandi Carlile"),
        LabCase(text: "songs by Earth, Wind & Fire", artists: "Earth, Wind & Fire"),
        LabCase(text: "songs by Tape", artists: "Tape"),
        LabCase(text: "make me a mix tape with Tori Amos", artists: "Tori Amos"),
        LabCase(text: "songs by Florence and the Machine", artists: "Florence and the Machine"),
        LabCase(text: "artists like Tori Amos but no PJ Harvey", artists: "Tori Amos", exclusions: "PJ Harvey", similar: true),
        LabCase(text: "mellow acoustic music for cooking", genres: "acoustic", moods: "mellow; cooking"),
        LabCase(text: "upbeat jazz", genres: "jazz", moods: "upbeat"),
        LabCase(text: "songs by M.I.A.", artists: "M.I.A."),
        LabCase(text: "songs by No Doubt", artists: "No Doubt")
    ] }

    /// Broad real requests. Listening goals are acceptance criteria, not claims
    /// that today's parser can already express every constraint.
    static var fixtures: [LabCase] {
        var tests: [LabCase] = [
            LabCase(text: "Make me a playlist of ska and punk music from the late 90s, and also add in some earlier songs that inspired this music such as cherry-bomb by the runnaways, and any newer songs with a similar vibe like the interuptors",
                    artists: "the runnaways; the interuptors", genres: "ska; punk", similar: true,
                    resolvedArtists: "The Runaways; The Interrupters", name: "Ska & punk: roots to revival",
                    listeningGoals: "Main mix: late-1990s ska and punk (use 1997–1999 as the test convention). Include Cherry Bomb by The Runaways as an explicit older-song exception. Include newer music such as The Interrupters. Preserve the main era without filtering out the requested exceptions. A broad artist mix. Misspellings are intentional. Song selection, influence and scoped date exceptions are not yet automatically scored.",
                    expectedDecades: [1990]),
            LabCase(text: "Popular upbeat Songs from the 60s and 70s, including some folk songs",
                    genres: "folk", moods: "upbeat", name: "60s / 70s radio with folk",
                    listeningGoals: "Recognizable upbeat songs spanning both decades, with some folk mixed in. Folk is a portion of the playlist, not a requirement for every track. No artist should dominate.",
                    expectedDecades: [1960, 1970], expectedHits: true),
            LabCase(text: "Beastie Boys Run DMC and similar rap artists from the late 80s and early 90s. Focus on songs that broke through to radio mainstream, but also some undeground hits that are considered game-changers. Maybe NWA or Public Enemy. Make it a wide mix of different artists",
                    artists: "Beastie Boys; Run DMC; NWA; Public Enemy", genres: "rap", similar: true,
                    name: "Rap breakthroughs: radio & underground",
                    listeningGoals: "Separate Beastie Boys and Run DMC despite the missing separator. Treat NWA and Public Enemy as suggestions, not four mandatory anchors. Focus on 1987–1993 (test convention), mixing radio breakthroughs and influential underground tracks. Do not reduce the underground request to a popularity-only ranking. Many distinct artists. 'undeground' is intentionally misspelled.",
                    expectedDecades: [1980, 1990]),
            LabCase(text: "Late-night trip-hop like Portishead, Massive Attack, and morcheeba. Keep it dark and mellow, mostly 90s, with a few newer discoveries. No live versions.",
                    artists: "Portishead; Massive Attack; morcheeba", genres: "trip-hop", moods: "dark; mellow", similar: true,
                    name: "After-hours trip-hop",
                    listeningGoals: "Moody trip-hop with a 1990s center and a few newer discoveries. Avoid treating 'late-night' as an era. Exclude live recordings. Inferred musical traits must not replace the explicit dark/mellow request.", expectedDecades: [1990]),
            LabCase(text: "Make a 25-song road trip playlist with Fleetwood Mac, Tom Petty, Lucinda Williams, and similar artists. Rock and Americana from the 70s through the 90s, with no Eagles.",
                    artists: "Fleetwood Mac; Tom Petty; Lucinda Williams", genres: "rock; Americana", moods: "road trip", exclusions: "Eagles", similar: true,
                    name: "Road trip: rock & Americana",
                    listeningGoals: "25 songs, a balanced rock/Americana blend across the entire 1970–1999 range, including the 1980s. No Eagles. Music by Lucinda Williams must not be discarded merely for country-adjacent metadata.",
                    expectedDecades: [1970, 1980, 1990], expectedCount: 25),
            LabCase(text: "Soul and funk for a party, with Earth, Wind & Fire, Parliament, and Sharon Jones and the Dap-Kings. Mix classics with newer songs, but no disco.",
                    artists: "Earth, Wind & Fire; Parliament; Sharon Jones and the Dap-Kings", genres: "soul; funk", moods: "party",
                    name: "Soul / funk across generations",
                    listeningGoals: "Preserve both punctuation-bearing band names. Mix older and newer soul/funk suitable for a party. Disco is excluded, not a requested genre. Do not assume an unspoken decade or similar-artist instruction."),
            LabCase(text: "Find lesser-known indie folk artists for a mellow acoustic cooking mix. Mostly artists I haven't heard before, not just the big names, and no Bon Iver.",
                    genres: "indie; folk; acoustic", moods: "mellow; cooking", exclusions: "Bon Iver",
                    name: "Small-name indie folk discoveries",
                    listeningGoals: "No required seed artists: Bon Iver is an exclusion. Find mellow acoustic indie folk suitable for cooking. Favor discovery, while distinguishing unknown-to-me from less popular and acknowledging missing popularity evidence."),
            LabCase(text: "Make me 20 songs for an evening that starts with mellow acoustic folk and gradually builds into energetic indie rock. No live recordings and no artist more than twice.",
                    genres: "acoustic; folk; indie; rock", moods: "mellow; energetic",
                    name: "An evening that builds",
                    listeningGoals: "20 songs. Start with mellow acoustic folk and end with energetic indie rock, with a gradual transition. The descriptors apply to different parts of the sequence, not all tracks simultaneously. No live recordings. Maximum two songs per artist.", expectedCount: 20),
            regressionFixtures[0],
            regressionFixtures[2],
            regressionFixtures[6]
        ]
        tests[8].name = "Regression: three artists & dictation"
        tests[8].listeningGoals = "Resolve Regina Spector to Regina Spektor. Keep Tori Amos complete. Do not introduce an artist named Tape from the phrase 'mix tape'. Represent all three references without artist overload."
        tests[9].name = "Regression: Tape is an artist"
        tests[10].name = "Regression: keep every mood / style"
        for index in tests.indices {
            tests[index].id = UUID(uuidString: String(format: "8DB302CA-218B-4BE6-9AA2-%012d", index + 1))!
        }
        return tests
    }

    func checks(for request: MixRequest) -> [LabCheck] {
        guard expectationsEnabled else { return [] }
        var result = [
            LabCheck(field: "Artists", expected: Self.values(artists), actual: request.seedArtists),
            LabCheck(field: "Genres", expected: Self.values(genres), actual: request.genres),
            LabCheck(field: "Moods", expected: Self.values(moods), actual: request.moods),
            LabCheck(field: "Exclusions", expected: Self.values(exclusions), actual: request.excludedArtists),
            LabCheck(field: "Similar intent", expected: [String(similar)], actual: [String(request.includeSimilar)])
        ]
        if let expectedDecades { result.append(LabCheck(field: "Decades (scope judged separately)", expected: expectedDecades.map(String.init), actual: request.decades.map(String.init))) }
        if let expectedCount { result.append(LabCheck(field: "Requested song count", expected: [String(expectedCount)], actual: [String(request.songCount)])) }
        if let expectedHits { result.append(LabCheck(field: "Hits requested", expected: [String(expectedHits)], actual: [String(request.wantsHits)])) }
        return result
    }

    /// Replace only untouched v1 defaults. Edited/custom cases and all runs survive.
    static func upgrading(_ saved: [LabCase]) -> [LabCase] {
        let old = regressionFixtures
        var kept = saved.filter { test in
            !old.contains { baseline in
                test.text == baseline.text && test.expectationsEnabled == baseline.expectationsEnabled &&
                test.artists == baseline.artists && test.genres == baseline.genres && test.moods == baseline.moods &&
                test.exclusions == baseline.exclusions && test.similar == baseline.similar &&
                test.resolvedArtists == baseline.resolvedArtists && test.name == nil && test.listeningGoals == nil &&
                test.expectedDecades == nil && test.expectedCount == nil && test.expectedHits == nil
            }
        }
        for test in fixtures where !kept.contains(where: { $0.id == test.id || $0.text == test.text }) { kept.append(test) }
        return kept
    }

}

struct LabCheck: Codable, Sendable {
    var field: String
    var expected: [String]
    var actual: [String]
    var passed: Bool {
        Set(expected.map(ArtistIdentity.normalize)) == Set(actual.map(ArtistIdentity.normalize))
    }
}

struct LabTrack: Codable, Identifiable, Sendable {
    var id: String
    var artistID: String
    var artist: String
    var title: String
    var score: Double
    var source: String
    var reasons: [String]
    var rating: String = "Unrated"
}

struct LabRun: Codable, Identifiable, Sendable {
    var id = UUID()
    var date = Date()
    var test: LabCase
    var backend: LabBackend
    var engine: DiscoveryEngine
    var version = "lab-v1 / parser-v2 / ranking-v2"
    var environment = ProcessInfo.processInfo.operatingSystemVersionString
    var modelRevision = "Not exposed; backend and OS recorded"
    var stage = "Extraction"
    var checks: [LabCheck] = []
    var trace: [String] = []
    var tracks: [LabTrack] = []
    var error: String?
    var seconds: Double = 0
    var requestedCount = 0
    var candidateCount = 0
    var inferenceRating = "Unrated"
    var queryRating = "Unrated"
    var candidateRating = "Unrated"
    var playlistRating = "Unrated"
    var notes = ""
    // Optional snapshots keep old archives decodable. Nil means not captured/run,
    // while an empty array means the step ran and returned no results.
    var extractedRequest: MixRequest? = nil
    var resolvedArtistNames: [String]? = nil
    var catalogGenres: [String]? = nil
    var styleQueries: [String]? = nil
    var retrievedCandidates: [LabTrack]? = nil
    var catalogRequested: Bool? = nil
    var extractionRating: String? = nil
    var resolutionRating: String? = nil
    var maximumArtistCount: Int { Dictionary(grouping: tracks, by: \.artistID).values.map(\.count).max() ?? 0 }
    var feedbackKey: String {
        ([extractionRating ?? "Unrated", resolutionRating ?? "Unrated", inferenceRating, queryRating, candidateRating, playlistRating, notes] + tracks.map(\.rating)).joined(separator: "\u{0}")
    }
    var report: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return String(data: (try? encoder.encode(self)) ?? Data(), encoding: .utf8) ?? "Export failed"
    }
}

extension LabRun {
    mutating func applyExpectations(_ test: LabCase) {
        self.test = test
        if let request = self.extractedRequest {
            let finalChecks = self.checks.filter { ["Artist cap", "Unique track IDs", "Requested count"].contains($0.field) }
            self.checks = test.checks(for: request)
            if test.expectationsEnabled, !test.resolvedArtists.isEmpty, let resolved = self.resolvedArtistNames {
                self.checks.append(LabCheck(field: "Resolved artists", expected: LabCase.values(test.resolvedArtists), actual: resolved))
            }
            self.checks += finalChecks
        } else {
            // Old runs lack a typed extraction snapshot; preserve their original checks.
            self.notes += "\nExpected values edited. Rerun this older test to refresh its checks."
        }
    }
}
