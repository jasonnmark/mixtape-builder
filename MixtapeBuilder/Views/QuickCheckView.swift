import SwiftUI

/// Runs a handful of requests end to end and shows what each one produced.
/// Nothing is saved to Apple Music and nothing plays.
struct QuickCheckView: View {
    struct Outcome: Identifiable {
        let id = UUID()
        let text: String
        var engine = ""
        var request: MixRequest?
        /// Names as first matched, before any stand-in choice.
        var names: [ResolvedName] = []
        var tracks: [Candidate] = []
        var found = 0
        var error: String?
        var trace: [String] = []
        var seconds = 0.0
        var verdict = "Unrated"
        var note = ""
    }

    /// A request to try, with what a good result looks like.
    struct Example: Identifiable {
        let id = UUID()
        var text: String
        var name: String? = nil
        var goal: String? = nil
        var on = true
    }

    /// Kept from the retired Test Lab, plus today's problem cases.
    static let defaults: [Example] = [
        Example(text: "make me a mix tape with artists like tori amos, regina spector, and brandi carlile"),
        Example(text: "songs by Earth, Wind & Fire"),
        Example(text: "songs by Tape"),
        Example(text: "make me a mix tape with Tori Amos"),
        Example(text: "songs by Florence and the Machine"),
        Example(text: "artists like Tori Amos but no PJ Harvey"),
        Example(text: "mellow acoustic music for cooking"),
        Example(text: "upbeat jazz"),
        Example(text: "songs by M.I.A."),
        Example(text: "songs by No Doubt"),
        Example(text: "Make me a playlist of ska and punk music from the late 90s, and also add in some earlier songs that inspired this music such as cherry-bomb by the runnaways, and any newer songs with a similar vibe like the interuptors", name: "Ska & punk: roots to revival", goal: "Main mix: late-1990s ska and punk (use 1997–1999 as the test convention). Include Cherry Bomb by The Runaways as an explicit older-song exception. Include newer music such as The Interrupters. Preserve the main era without filtering out the requested exceptions. A broad artist mix. Misspellings are intentional. Song selection, influence and scoped date exceptions are not yet automatically scored."),
        Example(text: "Popular upbeat Songs from the 60s and 70s, including some folk songs", name: "60s / 70s radio with folk", goal: "Recognizable upbeat songs spanning both decades, with some folk mixed in. Folk is a portion of the playlist, not a requirement for every track. No artist should dominate."),
        Example(text: "Beastie Boys Run DMC and similar rap artists from the late 80s and early 90s. Focus on songs that broke through to radio mainstream, but also some undeground hits that are considered game-changers. Maybe NWA or Public Enemy. Make it a wide mix of different artists", name: "Rap breakthroughs: radio & underground", goal: "Separate Beastie Boys and Run DMC despite the missing separator. Treat NWA and Public Enemy as suggestions, not four mandatory anchors. Focus on 1987–1993 (test convention), mixing radio breakthroughs and influential underground tracks. Do not reduce the underground request to a popularity-only ranking. Many distinct artists. 'undeground' is intentionally misspelled."),
        Example(text: "Late-night trip-hop like Portishead, Massive Attack, and morcheeba. Keep it dark and mellow, mostly 90s, with a few newer discoveries. No live versions.", name: "After-hours trip-hop", goal: "Moody trip-hop with a 1990s center and a few newer discoveries. Avoid treating 'late-night' as an era. Exclude live recordings. Inferred musical traits must not replace the explicit dark/mellow request."),
        Example(text: "Make a 25-song road trip playlist with Fleetwood Mac, Tom Petty, Lucinda Williams, and similar artists. Rock and Americana from the 70s through the 90s, with no Eagles.", name: "Road trip: rock & Americana", goal: "25 songs, a balanced rock/Americana blend across the entire 1970–1999 range, including the 1980s. No Eagles. Music by Lucinda Williams must not be discarded merely for country-adjacent metadata."),
        Example(text: "Soul and funk for a party, with Earth, Wind & Fire, Parliament, and Sharon Jones and the Dap-Kings. Mix classics with newer songs, but no disco.", name: "Soul / funk across generations", goal: "Preserve both punctuation-bearing band names. Mix older and newer soul/funk suitable for a party. Disco is excluded, not a requested genre. Do not assume an unspoken decade or similar-artist instruction."),
        Example(text: "Find lesser-known indie folk artists for a mellow acoustic cooking mix. Mostly artists I haven't heard before, not just the big names, and no Bon Iver.", name: "Small-name indie folk discoveries", goal: "No required seed artists: Bon Iver is an exclusion. Find mellow acoustic indie folk suitable for cooking. Favor discovery, while distinguishing unknown-to-me from less popular and acknowledging missing popularity evidence."),
        Example(text: "Make me 20 songs for an evening that starts with mellow acoustic folk and gradually builds into energetic indie rock. No live recordings and no artist more than twice.", name: "An evening that builds", goal: "20 songs. Start with mellow acoustic folk and end with energetic indie rock, with a gradual transition. The descriptors apply to different parts of the sequence, not all tracks simultaneously. No live recordings. Maximum two songs per artist."),
        Example(text: "Make a mixtape with artists like Tori Amos, Regina Spector and Brandy Carlisle.", goal: "Brandi Carlile and Regina Spektor resolve despite dictation spelling. Each named artist gets an equal share; no ★ on artists that were not named."),
        Example(text: "Make me a playlist of Eminem, Lincoln Park, MIA, and similar artists.", goal: "Linkin Park and M.I.A. resolve."),
        Example(text: "Upbeat campfire songs with acoustic guitar, classics like Country Road and Wagon Wheel, no country music.", goal: "Country Roads and Wagon Wheel are on the tape as named songs. No country-genre filler. Campfire playlists only if named for campfire."),
        Example(text: "Songs by Billie Eilish and Bush.", goal: "Billie Eilish the artist (not a song). Bush the band (not Kate Bush)."),
        Example(text: "Make me a fun summer playlist with a Caribbean vibe."),
        Example(text: "Artists like Tori Amos and Zxqv Blorptone.", goal: "Tori Amos resolves; the nonsense name is reported as left out, never silently dropped."),
        Example(text: "Songs like Winter by Tori Amos and similar quiet piano songs.", goal: "Holiday check: Tori Amos's Winter is not a holiday song and must stay."),
        Example(text: "Indie folk for a December night, Sufjan Stevens and Bon Iver.", goal: "Holiday check: no Christmas songs (Sufjan has Christmas albums) unless asked."),
    ]

    @State private var requests = QuickCheckView.defaults
    @State private var options = MixOptions.current
    @State private var outcomes: [Outcome] = []
    @State private var running = false
    @State private var progress = ""
    @State private var copied = false

    var body: some View {
        List {
            Section("Options for this run") {
                Picker("Songs", selection: $options.songCount) {
                    ForEach(MixOptions.songChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                Picker("Exact matches", selection: $options.exactMatches) {
                    ForEach(MixOptions.exactChoices, id: \.self) { Text($0.map { "\($0)" } ?? "All").tag($0) }
                }
                LabeledContent("Indie ↔ Popular") { Slider(value: $options.popularity, in: -1...1) }
                LabeledContent("My Library ↔ New") { Slider(value: $options.freshness, in: -1...1) }
            }
            Section {
                Button(allOn ? "Turn all off" : "Turn all on") {
                    let target = !allOn
                    for i in requests.indices { requests[i].on = target }
                }
                ForEach($requests) { $r in
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: $r.on) {
                            Text(r.name ?? "Request").font(.caption.bold())
                        }
                        TextField("Request", text: $r.text, axis: .vertical).font(.callout)
                        if let goal = r.goal { Text("Good result: \(goal)").font(.caption2).foregroundStyle(.secondary) }
                    }
                }
                .onDelete { requests.remove(atOffsets: $0) }
                Button("Add a request") { requests.append(Example(text: "")) }
                Button(running ? progress : "Run \(selected.count) selected") { run() }
                    .bold().disabled(running || selected.isEmpty)
                if !outcomes.isEmpty {
                    Button(copied ? "Copied" : "Copy all results") {
                        UIPasteboard.general.string = report
                        copied = true
                    }
                }
            } header: { Text("Requests") } footer: {
                Text("Builds each tape as a draft. Nothing is added to Apple Music and nothing plays. Each takes about 10 seconds. Results also go to the main log. Rate each result, then Copy all results to share it.")
            }
            ForEach($outcomes) { $o in
                Section(o.text) { card($o) }
            }
        }
        .navigationTitle("Quick Check")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: One result

    @ViewBuilder private func card(_ o: Binding<Outcome>) -> some View {
        let v = o.wrappedValue
        if let error = v.error { Text(error).foregroundStyle(.red) }
        if let r = v.request {
            VStack(alignment: .leading, spacing: 6) {
                Text("Understood").font(.subheadline.bold())
                ForEach(v.names) { name in Text(Self.line(for: name)).font(.callout) }
                if v.names.isEmpty { Text("No artists or songs named").font(.callout).foregroundStyle(.secondary) }
                ForEach(Self.facts(r, engine: v.engine, seconds: v.seconds), id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            }
        }
        if !v.tracks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Tape: \(v.tracks.count) songs, chosen from \(v.found)").font(.subheadline.bold())
                Text(Self.breakdown(v)).font(.callout)
                Text("★ = an artist you named   ♪ = a song you named").font(.caption2).foregroundStyle(.secondary)
            }
            DisclosureGroup("All \(v.tracks.count) songs") {
                ForEach(Array(v.tracks.enumerated()), id: \.offset) { i, t in
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(i + 1). \(t.artistName) — \(t.title)").font(.caption)
                        Text(Self.why(t)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        DisclosureGroup("Searches and decisions") {
            ForEach(Array(v.trace.enumerated()), id: \.offset) { _, line in
                Text(line).font(.caption2.monospaced()).textSelection(.enabled)
            }
        }
        Picker("Your verdict", selection: o.verdict) {
            ForEach(["Unrated", "Good", "Okay", "Wrong"], id: \.self) { Text($0) }
        }
        TextField("What should it have done?", text: o.note, axis: .vertical).font(.callout)
    }

    static func line(for name: ResolvedName) -> String {
        let kind = name.wanted == .artist ? "Artist" : "Song"
        if name.confident, let pick = name.pick {
            let arrow = name.corrected ? "“\(name.heard)” → \(pick.title)" : pick.title
            return "✓ \(kind): \(arrow) (\(pick.subtitle), \(NameResolver.pct(pick.similarity)) match)"
        }
        if name.choices.isEmpty { return "✗ \(kind): “\(name.heard)” not found" }
        return "? \(kind): “\(name.heard)” would ask you: "
            + name.choices.map { "\($0.title) (\($0.subtitle), \(NameResolver.pct($0.similarity)))" }.joined(separator: " / ")
    }

    static func facts(_ r: MixRequest, engine: String, seconds: Double) -> [String] {
        var out: [String] = []
        if !r.moods.isEmpty { out.append("Moods: \(r.moods.joined(separator: ", "))") }
        if !r.genres.isEmpty { out.append("Genres: \(r.genres.joined(separator: ", "))") }
        if !r.decades.isEmpty { out.append("Decades: \(r.decades.map { "\($0)s" }.joined(separator: ", "))") }
        if !r.excludedGenres.isEmpty { out.append("Ruled out: \(r.excludedGenres.joined(separator: ", "))") }
        if !r.excludedArtists.isEmpty { out.append("Not these artists: \(r.excludedArtists.joined(separator: ", "))") }
        out.append("Similar artists: \(r.includeSimilar ? "yes" : "no") · Tape name: \(r.title)")
        out.append("Read by: \(engine) · \(String(format: "%.1f", seconds)) s")
        return out
    }

    /// "Tori Amos ×4 ★ · Fiona Apple ×2 …", biggest first.
    static func breakdown(_ o: Outcome) -> String {
        let named = Set((o.request?.seedArtists ?? []).map(ArtistIdentity.normalize))
        var order: [String] = [], counts: [String: Int] = [:], marks: [String: String] = [:]
        for t in o.tracks {
            let a = t.artistName
            if counts[a] == nil { order.append(a) }
            counts[a, default: 0] += 1
            let norm = ArtistIdentity.normalize(a)
            if t.source == .namedSong { marks[a] = (marks[a] ?? "") + "♪" }
            else if named.contains(where: { norm.contains($0) }) { marks[a] = marks[a] ?? "★" }
        }
        return order.sorted { counts[$0]! == counts[$1]! ? $0 < $1 : counts[$0]! > counts[$1]! }
            .map { "\($0) ×\(counts[$0]!)\(marks[$0].map { " \($0)" } ?? "")" }.joined(separator: " · ")
    }

    static func why(_ t: Candidate) -> String {
        let source: String
        switch t.source {
        case .namedSong: source = "you named this song"
        case .seedTopSong: source = "artist you named"
        case .similarTopSong: source = "similar to \(t.support > 1 ? "\(t.support) of your artists" : "one of your picks")"
        case .decadePlaylist: source = "decade playlist"
        case .genrePlaylist: source = "playlist “\(t.referenceName ?? "")”"
        case .librarySearch: source = "your library"
        }
        return ([source] + t.reasons).joined(separator: " · ")
    }

    // MARK: Running

    private var allOn: Bool { requests.allSatisfy(\.on) }
    private var selected: [Example] { requests.filter { $0.on && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } }

    private func run() {
        let texts = selected.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let runOptions = options
        running = true; copied = false; outcomes = []
        Task {
            defer { running = false; progress = "" }
            for (i, text) in texts.enumerated() {
                progress = "Running \(i + 1) of \(texts.count)…"
                let outcome = await Self.check(text, options: runOptions)
                outcomes.append(outcome)
                Self.copyToLog(outcome, number: i + 1)
            }
        }
    }

    private static func check(_ text: String, options: MixOptions) async -> Outcome {
        let trace = DebugTrace()
        let start = Date()
        var o = await DebugContext.$trace.withValue(trace) { () -> Outcome in
            var o = Outcome(text: text)
            do {
                var prepared = try await MixPipeline().prepare(text: text, options: options)
                o.engine = prepared.engine
                o.names = prepared.names
                if prepared.needsChoice {
                    // Stand in for the listener: take the first choice offered.
                    for i in prepared.names.indices where prepared.names[i].needsChoice {
                        prepared.names[i].pick = prepared.names[i].choices.first
                    }
                    log("Quick Check took the first choice for each uncertain name")
                    prepared = await MixPipeline.settle(prepared)
                }
                o.request = prepared.request
                let selection = try await MixPipeline().select(prepared)
                o.tracks = selection.picked
                o.found = selection.candidateCount
            } catch {
                o.error = error.localizedDescription
            }
            return o
        }
        o.trace = trace.lines
        o.seconds = Date().timeIntervalSince(start)
        return o
    }

    /// Quick Check results also go to the main log (per-song score lines left out).
    private static func copyToLog(_ o: Outcome, number: Int) {
        var lines = ["[INFO] QUICK CHECK \(number): \"\(o.text)\""]
        if let e = o.error { lines.append("[ERROR] Quick Check \(number): \(e)") }
        lines += o.names.map(line(for:))
        if let r = o.request { lines += facts(r, engine: o.engine, seconds: o.seconds) }
        if !o.tracks.isEmpty { lines.append("Tape: \(o.tracks.count) songs from \(o.found): \(breakdown(o))") }
        lines += o.trace.filter { !$0.hasPrefix("Score ") && !$0.hasPrefix("Candidates: ") }
        lines.append("[INFO] QUICK CHECK \(number) END")
        for l in lines { MixLog.shared.add(l) }
    }

    /// Plain text of every result, for pasting into a message.
    private var report: String {
        outcomes.enumerated().map { i, o in
            var lines = ["=== \(i + 1). \(o.text)", "Options: \(options.summary)", "Verdict: \(o.verdict)\(o.note.isEmpty ? "" : " — \(o.note)")"]
            if let e = o.error { lines.append("ERROR: \(e)") }
            lines += o.names.map(Self.line(for:))
            if let r = o.request { lines += Self.facts(r, engine: o.engine, seconds: o.seconds) }
            if !o.tracks.isEmpty {
                lines.append("Tape: \(o.tracks.count) songs from \(o.found): \(Self.breakdown(o))")
                lines += o.tracks.enumerated().map { "\($0 + 1). \($1.artistName) — \($1.title) [\(Self.why($1))]" }
            }
            lines.append("-- log --")
            lines += o.trace
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}
