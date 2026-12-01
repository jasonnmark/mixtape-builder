import Foundation
import FoundationModels
import MusicKit

/// One criterion: its value, and how firmly the request points to it.
@Generable struct VibeTrait: Codable, Sendable {
    @Guide(description: "The shared value, e.g. 'fast'. Nil when nothing points one way.")
    var value: String?
    @Guide(description: "True only if the listener said this word themselves.")
    var spoken: Bool
    @Guide(description: "Which of the listed artists have this trait, names exactly as listed. Empty if none.")
    var sharedBy: [String]
}

/// What a request's artists and words share, criterion by criterion.
@Generable struct VibeProfile: Codable, Sendable {
    @Guide(description: "Tempo.")
    var tempo: VibeTrait
    @Guide(description: "Energy.")
    var energy: VibeTrait
    @Guide(description: "Mood.")
    var mood: VibeTrait
    @Guide(description: "Danceability.")
    var danceability: VibeTrait
    @Guide(description: "Loudness and aggression.")
    var aggression: VibeTrait
    @Guide(description: "Style or subgenre.")
    var style: VibeTrait
    @Guide(description: "Era as years.")
    var era: VibeTrait
    @Guide(description: "Vocal style.")
    var vocals: VibeTrait
    @Guide(description: "Main instruments.")
    var instruments: VibeTrait
    @Guide(description: "Production.")
    var production: VibeTrait
    @Guide(description: "Lyric themes.")
    var lyrics: VibeTrait
    @Guide(description: "Explicit lyrics ('clean only' if asked for).")
    var explicitness: VibeTrait
    @Guide(description: "Popularity.")
    var popularity: VibeTrait
    @Guide(description: "Song length.")
    var length: VibeTrait
    @Guide(description: "Version type.")
    var version: VibeTrait
    @Guide(description: "One line: the vibe these all share.")
    var summary: String

    /// Spoken, or every one of 2+ named artists: leads. A majority (or the only artist): a little.
    /// Counts are made here from names, and "spoken" must show up in the request.
    func tiers(artists: [String], request: String) -> (strong: [String], light: [String]) {
        let r = rows(artists: artists, request: request)
        return (r.filter { $0.level == .lots }.map(\.criterion), r.filter { $0.level == .little }.map(\.criterion))
    }

    /// Every meaningful criterion as a review-screen row; weak ones start off.
    func rows(artists: [String], request: String) -> [VibeRow] {
        let roster = Set(artists.map(ArtistIdentity.normalize))
        let artistCount = roster.count
        let said = Set(request.lowercased().split { !$0.isLetter }.map(String.init))
        // (criterion, trait, noun added to the shown label)
        // Most telling first: only the top shared traits can lead.
        let all: [(String, VibeTrait, String)] = [("tempo", tempo, "tempo"), ("energy", energy, "energy"), ("mood", mood, ""),
            ("loudness/aggression", aggression, ""), ("style", style, ""), ("danceability", danceability, "danceability"),
            ("era", era, ""), ("vocals", vocals, "vocals"), ("instruments", instruments, ""),
            ("production", production, "production"), ("lyric themes", lyrics, "lyrics"),
            ("explicit lyrics", explicitness, ""), ("popularity", popularity, "popularity"), ("length", length, "songs"),
            ("version", version, "versions")]
        var out: [VibeRow] = []
        var sharedLeads = 0
        for (name, t, noun) in all {
            guard let v = Self.meaningful(t.value) else { continue }
            let shared = Set(t.sharedBy.map(ArtistIdentity.normalize)).intersection(roster).count
            let spoken = t.spoken && v.lowercased().split { !$0.isLetter }.contains { $0.count >= 3 && said.contains(String($0)) }
            let level: VibeRow.Level
            if spoken { level = .lots }
            // The AI tends to say every band shares everything; three shared leads at most.
            else if artistCount >= 2, shared == artistCount, sharedLeads < Self.maxSharedLeads { level = .lots; sharedLeads += 1 }
            else if shared >= 1, shared * 2 > artistCount { level = .little }
            else { level = .off }
            let why = spoken ? "you said" : artistCount >= 2 && shared >= 1 ? "\(shared) of \(artistCount) bands" : "inferred"
            let label = noun.isEmpty || v.lowercased().contains(noun) ? v : "\(v) \(noun)"
            out.append(VibeRow(label: label.prefix(1).uppercased() + label.dropFirst(), criterion: "\(name): \(v)",
                               level: level, why: why, source: .trait))
        }
        return out
    }

    static let maxSharedLeads = 3

    /// Nil for empty or vague values ("varied", "moderate", "any era").
    static func meaningful(_ value: String?) -> String? {
        let v = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let lower = v.lowercased()
        let vague = ["none", "nil", "null", "any", "mixed", "n/a", "na", "unclear", "unknown", "varied", "various",
                     "variety", "not specified", "unspecified", "no preference", "explicit fine", "any era", "diverse",
                     "moderate", "medium", "average", "neutral", "normal", "balanced", "standard", "typical",
                     "original", "originals", "studio", "album", "album versions", "original versions"]
        return v.isEmpty || vague.contains(lower) || lower.hasPrefix("any ") || lower.hasPrefix("not ") ? nil : v
    }
}

/// One editable vibe line on the review screen.
struct VibeRow: Identifiable, Sendable, Equatable {
    enum Level: Sendable { case off, little, lots }
    /// Where the row came from; spoken genres, eras and moods also drive the search.
    enum Source: Sendable, Equatable { case trait, genre(String), decade(Int), mood(String), custom }
    let id = UUID()
    var label: String
    /// What the scoring AI is told, e.g. "tempo: fast".
    var criterion: String
    var level: Level
    var why: String
    var source: Source
    /// The listener changed it; a vibe refresh leaves it alone.
    var touched = false

    /// Spoken eras and moods lead. A spoken genre beside named artists only leans,
    /// so "Eminem and some rock" doesn't cut Eminem.
    static func spoken(in request: MixRequest) -> [VibeRow] {
        let genreLevel: Level = request.seedArtists.isEmpty && request.seedSongs.isEmpty ? .lots : .little
        return request.genres.map { VibeRow(label: $0.capitalized, criterion: "genre: \($0)", level: genreLevel, why: "you said", source: .genre($0)) }
        + request.decades.map { VibeRow(label: "\($0)s", criterion: "era: \($0)s", level: .lots, why: "you said", source: .decade($0)) }
        + request.moods.map { VibeRow(label: $0.capitalized, criterion: "mood: \($0)", level: .lots, why: "you said", source: .mood($0)) }
    }

    /// A typed vibe; "90s" or "1990s" also searches that decade.
    static func typed(_ text: String) -> VibeRow {
        let label = text.prefix(1).uppercased() + text.dropFirst()
        let digits = text.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        if digits.hasSuffix("s"), let n = Int(digits.dropLast()), n % 10 == 0 {
            let decade = n >= 1900 ? n : n >= 30 ? 1900 + n : 2000 + n
            if (1920...2030).contains(decade) {
                return VibeRow(label: "\(decade)s", criterion: "era: \(decade)s", level: .lots, why: "you added", source: .decade(decade), touched: true)
            }
        }
        return VibeRow(label: label, criterion: text, level: .little, why: "you added", source: .custom, touched: true)
    }

    /// Adds AI rows whose wording isn't already listed.
    static func merge(_ base: [VibeRow], _ more: [VibeRow]) -> [VibeRow] {
        var out = base
        for r in more where !out.contains(where: { $0.label.lowercased() == r.label.lowercased() }) { out.append(r) }
        return out
    }
}

@Generable struct VibeFit: Codable, Sendable {
    @Guide(description: "Line numbers of songs that clearly match the STRONG criteria.")
    var strongFits: [Int]
    @Guide(description: "Line numbers of songs that clearly clash with the STRONG criteria.")
    var strongClashes: [Int]
    @Guide(description: "Line numbers of songs that clearly match the LIGHT criteria.")
    var lightFits: [Int]
    @Guide(description: "Line numbers of songs that clearly clash with the LIGHT criteria.")
    var lightClashes: [Int]
}

/// Works out the shared vibe, then nudges each candidate's score toward it.
struct VibeScreen {
    static let profileStep = "Find the shared vibe"
    static let fitStep = "Score songs against the vibe"
    /// Small batches stay inside the on-device context window.
    static let linesPerCall = 40
    static let maxCandidates = 240
    /// Strong criteria lead; light ones (most but not all bands) only lean.
    static let strongFit = 3.0, strongClash = -6.0
    static let lightFit = 1.0, lightClash = -1.5
    /// At or below this a song clashes with a strong criterion and may be cut.
    static let cutBelow = -4.5
    /// Nudges give up after this, so Siri's limit holds; the tape builds without them.
    static let timeLimit: Duration = .seconds(20)

    static let profileInstructions = """
    You know music well. From a spoken playlist request, work out what the named artists, songs and words have in common \
    across 15 criteria: tempo, energy, mood, danceability, loudness/aggression, style, era, vocals, instruments, \
    production, lyric themes, explicit lyrics, popularity, length and version type. \
    For each criterion give the value most of them share, whether the listener said it (spoken), and how many of the named artists \
    have it (sharedBy: their names exactly as listed; never songs). Leave the value nil when nothing points one way. \
    A spoken word sets the bar for every song: 'fast' means every song is uptempo or danceable. \
    Trust the listener's words over the artists when they disagree. \
    'Music from X films' or 'X movie soundtracks' means the songs those films used, not their orchestral score, \
    unless the listener says 'score'. Describe those songs' era and style.
    """

    static let fitInstructions = """
    You know music well. Judge songs against the listener's STRONG and LIGHT criteria separately. \
    List songs that clearly match or clearly clash with each group; leave unsure songs out. \
    Return only line numbers from the list.
    """

    @concurrent func profile(request: String, artists: [String], songs: [String]) async -> VibeProfile? {
        var prompt = "Request: \"\(request)\""
        if !artists.isEmpty { prompt += "\nArtists (catalog spelling): \(artists.joined(separator: "; "))" }
        if !songs.isEmpty { prompt += "\nSongs: \(songs.joined(separator: "; "))" }
        let instructions = Self.profileInstructions, step = Self.profileStep, ask = prompt
        guard let p = await waitAtMost(Self.timeLimit, {
            await AIAsk.respond(step, instructions: instructions, prompt: ask, as: VibeProfile.self)
        }) else { return nil }
        let t = p.tiers(artists: artists, request: request)
        log("Shared vibe: \(p.summary) · strong: \(t.strong.isEmpty ? "none" : t.strong.joined(separator: "; ")) · light: \(t.light.isEmpty ? "none" : t.light.joined(separator: "; "))")
        return p
    }

    /// Score nudges per song; empty when no criterion counts or the AI can't help.
    @concurrent func nudges(_ candidates: [Candidate], strong: [String], light: [String]) async -> [MusicItemID: Double] {
        guard !candidates.isEmpty, !strong.isEmpty || !light.isEmpty else { return [:] }
        let tiers = (strong: strong, light: light)
        // Named songs are never marked down, so they skip the check. Seed songs first.
        let candidates = candidates.filter { $0.source != .namedSong }
        let order: [CandidateSource] = [.namedSong, .seedTopSong, .similarTopSong]
        let sorted = candidates.sorted { a, b in
            let ia = order.firstIndex(of: a.source) ?? order.count, ib = order.firstIndex(of: b.source) ?? order.count
            return ia == ib ? a.rank < b.rank : ia < ib
        }
        let pool = Array(sorted.prefix(Self.maxCandidates))
        let header = "STRONG criteria:\n" + (tiers.strong.isEmpty ? "none" : tiers.strong.joined(separator: "\n"))
            + "\nLIGHT criteria:\n" + (tiers.light.isEmpty ? "none" : tiers.light.joined(separator: "\n"))
        let batches = stride(from: 0, to: pool.count, by: Self.linesPerCall).map { Array(pool[$0..<min($0 + Self.linesPerCall, pool.count)]) }
        // Batches report as they finish; at the time limit, keep what came back.
        let box = PartialResults<MusicItemID, Double>()
        let work = Task {
            await withTaskGroup(of: Void.self) { group in
                for batch in batches { group.addTask { await box.merge(await Self.score(batch, header: header)) } }
            }
            await box.finish()
        }
        let deadline = ContinuousClock.now + Self.timeLimit
        while await !box.done, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
        }
        if await !box.done {
            work.cancel()
            log("[WARN] Vibe check ran out of time; using the batches that finished")
        }
        let out = await box.values
        let up = out.values.filter { $0 > 0 }.count, down = out.values.filter { $0 <= Self.cutBelow }.count
        log("Vibe nudges: \(up) lifted, \(down) strong clashes, of \(pool.count) checked")
        return out
    }

    private static func score(_ lines: [Candidate], header: String) async -> [MusicItemID: Double] {
        var prompt = header + "\nSongs (line | artist | title | album | year | explicit | minutes):"
        for (i, c) in lines.enumerated() {
            let explicit = c.song.contentRating == .explicit ? "explicit" : "clean"
            let minutes = c.song.duration.map { String(format: "%.1f", $0 / 60) } ?? ""
            prompt += "\n\(i) | \(clean(c.artistName)) | \(clean(c.title)) | \(clean(c.song.albumTitle ?? "")) | \(c.year.map(String.init) ?? "") | \(explicit) | \(minutes)"
        }
        guard let r = await AIAsk.respond(fitStep, instructions: fitInstructions, prompt: prompt, as: VibeFit.self)
        else { return [:] }
        var out: [MusicItemID: Double] = [:]
        func apply(_ fits: [Int], _ clashes: [Int], _ up: Double, _ down: Double) {
            let f = Set(fits), c = Set(clashes)
            // A song listed as both in one group counts as neither there.
            for n in f.symmetricDifference(c) where lines.indices.contains(n) {
                out[lines[n].id, default: 0] += f.contains(n) ? up : down
            }
        }
        apply(r.strongFits, r.strongClashes, strongFit, strongClash)
        apply(r.lightFits, r.lightClashes, lightFit, lightClash)
        return out.filter { $0.value != 0 }
    }

    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
    }
}
