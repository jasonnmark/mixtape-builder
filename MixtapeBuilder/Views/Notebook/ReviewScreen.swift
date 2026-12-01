import SwiftUI
import MusicKit

/// After Build: what the app understood, editable before the tape is made.
struct ReviewScreen: View {
    let onEdit: (String) -> Void
    let onCancel: () -> Void
    let onBuild: (PreparedMix) -> Void

    @State private var draft: PreparedMix
    @State private var title: String
    @State private var titleEdited = false
    @State private var rows: [VibeRow]
    @State private var vibeLoading = true
    /// Bumped per load, so a cancelled load can't clear the newer one's spinner.
    @State private var vibeRun = 0
    @State private var similarRun = 0
    @State private var buildTask: Task<Void, Never>?
    @State private var similarOn: Bool
    @State private var similar: [SimilarPick]?
    @State private var similarLoading = false
    @State private var removedSimilar: Set<MusicItemID> = []
    @State private var adding: Adding?
    @State private var entry = ""
    @State private var resolving = false
    @State private var finishing = false
    @State private var vibeBounds: CGRect = .zero
    @FocusState private var titleFocused: Bool

    private enum Adding: Equatable { case artist, song, leaveOut, vibe, fix(String) }

    init(prepared: PreparedMix, onEdit: @escaping (String) -> Void, onCancel: @escaping () -> Void,
         onBuild: @escaping (PreparedMix) -> Void) {
        self.onEdit = onEdit; self.onCancel = onCancel; self.onBuild = onBuild
        _draft = State(initialValue: prepared)
        _title = State(initialValue: prepared.request.title)
        _rows = State(initialValue: VibeRow.spoken(in: prepared.request))
        let songsOnly = prepared.request.seedArtists.isEmpty && !prepared.request.seedSongs.isEmpty
        _similarOn = State(initialValue: prepared.request.includeSimilar || songsOnly)
    }

    var body: some View {
        ScrollView {
            page
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(red: 0.16, green: 0.14, blue: 0.13).ignoresSafeArea())
        .tint(NB.ink)
        .task(id: rosterKey) { await loadVibe() }
        .task(id: similarKey) { await loadSimilar() }
        .onChange(of: similarOn) { _, _ in retitle() }
        // Swiping away mid-build must not make or play a tape.
        .interactiveDismissDisabled(finishing)
        .onDisappear { buildTask?.cancel(); buildTask = nil }
    }

    /// Leaving mid-build stops it; nothing gets made or played.
    private func leave(_ action: () -> Void) {
        buildTask?.cancel()
        buildTask = nil
        finishing = false
        action()
    }

    // MARK: Page

    private var page: some View {
        VStack(alignment: .leading, spacing: 18) {
            topBar
            nameBlock
            requestBlock
            if !unmatched.isEmpty { unmatchedBlock }
            artistsBlock
            songsBlock
            leaveOutBlock
            similarBlock
            NBTiledLine(name: "nb-rule-ink", height: 2)
            vibeBlock
                .background(GeometryReader { g in
                    Color.clear.preference(key: VibeBoundsKey.self, value: g.frame(in: .named("paper")))
                })
            NBTiledLine(name: "nb-rule-ink", height: 2)
            controlsBlock
            buildButton
        }
        .padding(.leading, 33).padding(.trailing, 18)
        .padding(.top, 30).padding(.bottom, 28)
        .coordinateSpace(.named("paper"))
        .onPreferenceChange(VibeBoundsKey.self) { vibeBounds = $0 }
        .background { NBPaper(skip: vibeBounds) }
        .padding(.horizontal, 6)
    }

    private var topBar: some View {
        HStack(alignment: .top) {
            Button { leave(onCancel) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold))
                    Text("Back").font(NB.cabinSemi(16))
                }
                .foregroundStyle(NB.ink)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to the recorder")
            Spacer()
            NB.img("nb-cover-cassette").resizable().scaledToFit().frame(width: 66)
                .accessibilityHidden(true)
        }
        .padding(.bottom, -14)
    }

    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("MIXTAPE NAME").font(NB.arvo(14.5, .caption)).foregroundStyle(NB.secondary)
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                TextField("Mixtape name", text: $title, axis: .vertical)
                    .font(NB.arvo(31, .largeTitle)).foregroundStyle(NB.ink)
                    .focused($titleFocused)
                    .submitLabel(.done)
                    .onChange(of: title) { _, new in
                        // Return in a wrapping field types a newline; treat it as Done.
                        if new.contains("\n") { title = new.replacingOccurrences(of: "\n", with: ""); titleFocused = false }
                        if titleFocused { titleEdited = true }
                    }
                    .onSubmit { titleFocused = false }
                Button { titleFocused = true } label: {
                    NB.img("nb-edit").resizable().frame(width: 20, height: 20).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain).accessibilityLabel("Rename mixtape")
            }
            NBTiledLine(name: "nb-underline", height: 4).frame(maxWidth: 380)
        }
    }

    private var requestBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                NBHeading(title: "Your request")
                Spacer()
                Button { let words = draft.text; leave { onEdit(words) } } label: {
                    HStack(spacing: 6) {
                        NB.img("nb-edit").resizable().frame(width: 18, height: 18)
                        Text("Edit").font(NB.cabin(18)).foregroundStyle(NB.bodyInk)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit request")
            }
            Text("“\(draft.text)”").font(NB.cabin(18)).foregroundStyle(NB.bodyInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Names

    private var unmatched: [ResolvedName] { draft.names.filter { $0.missing && !$0.skipped } }

    private var unmatchedBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            NBHeading(title: "Words it couldn’t match")
            ForEach(unmatched) { name in
                if adding == .fix(name.id) {
                    NBEntry(prompt: name.wanted == .song ? "Song title" : "Artist name", text: $entry,
                            onSubmit: { fix(name) }, onCancel: { adding = nil })
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { wash(name.heard); Spacer(minLength: 8); fixSkip(name) }
                        VStack(alignment: .leading, spacing: 8) { wash(name.heard); fixSkip(name) }
                    }
                }
            }
        }
    }

    private func wash(_ s: String) -> some View {
        Text(s).font(NB.cabin(20)).foregroundStyle(NB.bodyInk)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background { NB.frame("nb-unmatched-wash") }
    }

    private func fixSkip(_ name: ResolvedName) -> some View {
        HStack(spacing: 12) {
            Button { entry = name.heard; adding = .fix(name.id) } label: {
                Text("Fix").font(NB.cabinSemi(19)).foregroundStyle(NB.red)
                    .padding(.horizontal, 16).frame(minWidth: 70, minHeight: 44)
                    .background { NB.frame("nb-fix").padding(.vertical, 3) }
            }
            .buttonStyle(.plain).accessibilityLabel("Fix \(name.heard)")
            Button { skip(name) } label: {
                Text("Skip").font(NB.cabinSemi(19)).foregroundStyle(NB.ink)
                    .padding(.horizontal, 14).frame(minWidth: 70, minHeight: 44)
                    .background { NB.frame("nb-chip").padding(.vertical, 3) }
            }
            .buttonStyle(.plain).accessibilityLabel("Skip \(name.heard)")
        }
        .disabled(resolving)
    }

    private var artistsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                NBHeading(title: "Artists")
                Text("Apple Music names").font(NB.cabin(15, .caption)).foregroundStyle(NB.secondary)
            }
            NBFlow {
                ForEach(draft.names.filter { $0.pick?.kind == .artist }) { name in
                    let artist = name.pick?.title ?? name.heard
                    NBChip(label: artist, qualifier: qualifier(for: artist)) { remove(name) }
                }
                if adding != .artist { NBAddChip(title: "Add artist") { start(.artist) } }
            }
            if adding == .artist { NBEntry(prompt: "Artist name", text: $entry, onSubmit: { add(.artist) }, onCancel: { adding = nil }) }
        }
    }

    private var songsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            NBHeading(title: "Songs you named", icon: "nb-songs", size: 18)
            NBFlow {
                ForEach(draft.names.filter { $0.pick?.kind == .song }) { name in
                    NBChip(label: name.pick?.title ?? name.heard) { remove(name) }
                }
                if adding != .song { NBAddChip(title: "Add song") { start(.song) } }
            }
            .padding(.leading, 36)
            if adding == .song { NBEntry(prompt: "Song title (by artist)", text: $entry, onSubmit: { add(.song) }, onCancel: { adding = nil }) }
        }
    }

    private var leaveOutBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            NBHeading(title: "Leave out", icon: "nb-exclude", size: 18)
            NBFlow {
                ForEach(draft.request.excludedArtists, id: \.self) { name in
                    NBChip(label: name) { draft.request.excludedArtists.removeAll { $0 == name } }
                }
                if adding != .leaveOut { NBAddChip(title: "Add") { start(.leaveOut) } }
            }
            .padding(.leading, 36)
            if adding == .leaveOut {
                NBEntry(prompt: "Artist to leave out", text: $entry, onSubmit: { addLeaveOut() }, onCancel: { adding = nil })
            }
        }
    }

    private var similarBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                NBHeading(title: "Similar artists", icon: "nb-similar", size: 18)
                Spacer()
                NBSwitch(label: "Similar artists", isOn: $similarOn)
            }
            if similarOn {
                if similarLoading && similar == nil {
                    loadingLine("Finding similar artists…")
                } else if similar == nil {
                    Text("Couldn’t reach Apple Music; they’ll be picked while building.")
                        .font(NB.cabin(16)).foregroundStyle(NB.secondary)
                } else if let similar {
                    let shown = similar.filter { s in !draft.request.excludedArtists.contains { ArtistIdentity.isSpellingVariant($0, s.artist.name) } }
                    if shown.isEmpty {
                        Text("None found for these artists.").font(NB.cabin(16)).foregroundStyle(NB.secondary)
                    } else {
                        NBFlow {
                            ForEach(shown) { s in
                                NBChip(label: s.artist.name) {
                                    removedSimilar.insert(s.id)
                                    self.similar?.removeAll { $0.id == s.id }
                                }
                            }
                        }
                        .padding(.leading, 36)
                    }
                }
            }
        }
    }

    // MARK: Vibe

    private var vibeBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("VIBE").font(NB.arvo(26, .title2)).foregroundStyle(NB.ink).accessibilityAddTraits(.isHeader)
                NBTiledLine(name: "nb-underline", height: 4).frame(width: 76)
                Text("Check what fits. Star what matters most.")
                    .font(NB.cabin(18)).foregroundStyle(NB.secondary)
                    .padding(.top, 6)
            }
            .padding(.bottom, 10)
            ForEach($rows) { $row in
                VibeLine(row: $row)
            }
            if vibeLoading { loadingLine("Working out the vibe…").padding(.vertical, 10) }
            if adding == .vibe {
                NBEntry(prompt: "e.g. sing-along, angry, 90s", text: $entry, onSubmit: { addVibe() }, onCancel: { adding = nil })
                    .padding(.top, 12)
            } else {
                NBAddChip(title: "Add vibe") { start(.vibe) }.padding(.top, 14)
            }
        }
    }

    private func loadingLine(_ s: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().tint(NB.ink)
            Text(s).font(NB.cabin(16)).foregroundStyle(NB.secondary)
        }
    }

    // MARK: Controls

    private var controlsBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            NBHeading(title: "Mix controls", icon: "nb-controls")
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 30) { songsField; exactField }
                VStack(alignment: .leading, spacing: 14) { songsField; exactField }
            }
            NBFader(label: "Indie to Popular", low: "Indie", high: "Popular", value: $draft.options.popularity)
            NBFader(label: "My Library to New", low: "My Library", high: "New", value: $draft.options.freshness)
        }
    }

    private var songChoices: [Int] {
        let c = MixOptions.songChoices
        return c.contains(draft.request.songCount) ? c : (c + [draft.request.songCount]).sorted()
    }

    private var songsField: some View {
        field("Songs", value: "\(draft.request.songCount)") {
            Picker("Songs", selection: Binding(get: { draft.request.songCount },
                                               set: { draft.request.songCount = $0; draft.options.songCount = $0 })) {
                ForEach(songChoices, id: \.self) { Text("\($0)").tag($0) }
            }
        }
    }

    private var exactField: some View {
        field("Exact matches", value: draft.options.exactMatches.map(String.init) ?? "All") {
            Picker("Exact matches", selection: $draft.options.exactMatches) {
                ForEach(MixOptions.exactChoices, id: \.self) { v in Text(v.map(String.init) ?? "All").tag(v) }
            }
        }
    }

    private func field<P: View>(_ label: String, value: String, @ViewBuilder picker: () -> P) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(NB.cabin(18)).foregroundStyle(NB.bodyInk)
            Menu { picker() } label: {
                Text(value).font(NB.cabin(21)).foregroundStyle(NB.bodyInk)
                    .frame(width: 104, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .frame(minHeight: 48)
                    .background { NB.frame("nb-field") }
            }
            .accessibilityLabel(label)
            .accessibilityValue(value)
        }
    }

    private var canBuild: Bool {
        draft.names.contains { $0.pick != nil }
            || rows.contains { r in
                guard r.level != .off else { return false }
                switch r.source { case .genre, .decade, .mood: return true; default: return false }
            }
    }

    private var buildButton: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !canBuild && !resolving {
                Text("Nothing here matched Apple Music yet. Add an artist or song above, or swipe down to change your words. (E407)")
                    .font(NB.cabinSemi(14)).foregroundStyle(NB.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            buildKey
        }
    }

    private var buildKey: some View {
        Button {
            // Set before the task starts, so a double tap builds once.
            guard !finishing else { return }
            finishing = true
            buildTask = Task { await build() }
        } label: {
            Text(finishing ? "FINISHING…" : "BUILD & PLAY")
        }
        .buttonStyle(NBBuildStyle(busy: finishing))
        .disabled(!canBuild || finishing || resolving)
        .padding(.top, 8)
        .accessibilityLabel("Build and play")
    }

    // MARK: Loading

    /// Who's named; the vibe and similar lists follow it.
    private var rosterKey: String { draft.namedArtists.joined(separator: "|") }
    private var similarKey: String { similarOn ? rosterKey + "|" + draft.names.compactMap { $0.pick?.song?.id.rawValue }.joined(separator: ",") : "off" }

    private func loadVibe() async {
        vibeRun += 1
        let run = vibeRun
        vibeLoading = true
        defer { if vibeRun == run { vibeLoading = false } }
        // Let rapid edits settle before asking the AI.
        try? await Task.sleep(for: .milliseconds(400))
        if Task.isCancelled { return }
        let artists = draft.namedArtists, text = draft.text
        let songs = draft.names.compactMap { $0.pick?.song }.map { "\($0.title) by \($0.artistName)" }
        guard let profile = await VibeScreen().profile(request: text, artists: artists, songs: songs),
              !Task.isCancelled else { return }
        let found = profile.rows(artists: artists, request: text)
        // AI rows the listener hasn't touched follow the new roster.
        rows.removeAll { $0.source == .trait && !$0.touched }
        rows = VibeRow.merge(rows, found)
        // Spoken decades already cover the era; no "1980s-1990s" twin.
        // Soundtrack decades date the films; an era row would cut their older songs.
        if NameClarifier.asksForSoundtrack(draft.text)
            || rows.contains(where: { if case .decade = $0.source { true } else { false } }) {
            rows.removeAll { $0.source == .trait && !$0.touched && $0.criterion.hasPrefix("era:") }
        }
    }

    private func loadSimilar() async {
        guard similarOn else { return }
        similarRun += 1
        let run = similarRun
        similarLoading = true
        defer { if similarRun == run { similarLoading = false } }
        var artists: [Artist] = []
        for n in draft.names { if let a = n.pick?.artist { artists.append(a) } }
        let songs = draft.names.compactMap { $0.pick?.song }
        var request = draft.request
        request.seedArtists = draft.names.filter { $0.pick?.kind == .artist }.compactMap { $0.pick?.title }
        let found = await CandidateBuilder().previewSimilar(artists: artists, namedSongs: songs, request: request)
        if Task.isCancelled { return }
        // Artists the listener removed stay removed; nil = lookup failed.
        similar = found?.filter { !removedSimilar.contains($0.id) }
    }

    // MARK: Edits

    private func qualifier(for artist: String) -> String? {
        guard let q = draft.request.artistQualities.first(where: { ArtistIdentity.normalize($0.artist) == ArtistIdentity.normalize(artist) })?.quality
        else { return nil }
        return q.lowercased().contains("song") ? "\(q) only" : "\(q) songs only"
    }

    private func start(_ what: Adding) { entry = ""; adding = what }

    /// Synchronous, so no edit can land between reading and writing the draft.
    private func resettle() {
        draft = MixPipeline.settleNow(draft)
        retitle()
    }

    /// The draft as it will be built: vibe rows and the similar switch applied.
    private var applied: PreparedMix {
        var p = draft
        let on = rows.filter { $0.level != .off }
        p.request.genres = on.compactMap { if case .genre(let g) = $0.source { g } else { nil } }
        p.request.decades = on.compactMap { if case .decade(let d) = $0.source { d } else { nil } }
        p.request.moods = on.compactMap { if case .mood(let m) = $0.source { m } else { nil } }
        p.request.includeSimilar = similarOn
        return p
    }

    /// Until renamed, the title follows who's named and the similar switch.
    private func retitle() {
        guard !titleEdited else { return }
        var r = applied.request
        if !r.seedArtists.isEmpty || !r.seedSongs.isEmpty { r.title = "" }
        title = r.readableTitle
    }

    private func remove(_ name: ResolvedName) {
        // Every entry for that name, so a duplicate can't keep it in.
        let pickID = name.pick?.id
        for i in draft.names.indices where draft.names[i].id == name.id || (pickID != nil && draft.names[i].pick?.id == pickID) {
            draft.names[i].pick = nil
            draft.names[i].skipped = true
        }
        resettle()
    }

    private func skip(_ name: ResolvedName) {
        guard let i = draft.names.firstIndex(where: { $0.id == name.id }) else { return }
        draft.names[i].skipped = true
        resettle()
    }

    /// Already listed under another entry: drop the new one.
    private func isDuplicate(_ r: ResolvedName, except index: Int?) -> Bool {
        guard let pid = r.pick?.id else { return false }
        return draft.names.indices.contains { $0 != index && !draft.names[$0].skipped && draft.names[$0].pick?.id == pid }
    }

    /// Typed names are deliberate, so the best match of the right kind is taken.
    private func resolveTyped(_ text: String, as kind: NameChoice.Kind) async -> ResolvedName {
        var r = await NameResolver().resolve(text, wanted: kind)
        if r.pick == nil { r.pick = r.choices.first { $0.kind == kind } }
        r.confident = true
        return r
    }

    private func add(_ what: Adding) {
        let text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { adding = nil; return }
        let kind: NameChoice.Kind = what == .song ? .song : .artist
        adding = nil; resolving = true
        Task {
            let r = await resolveTyped(text, as: kind)
            let same = draft.names.firstIndex(where: { $0.id == r.id })
            if !isDuplicate(r, except: same) {
                if let same { draft.names[same] = r } else { draft.names.append(r) }
            }
            resettle()
            resolving = false
        }
    }

    private func fix(_ name: ResolvedName) {
        let text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { adding = nil; return }
        adding = nil; resolving = true
        Task {
            let r = await resolveTyped(text, as: name.wanted)
            if let i = draft.names.firstIndex(where: { $0.id == name.id }) {
                // Fixed to someone already listed (or a second entry with the same id): just drop the word.
                if isDuplicate(r, except: i) || draft.names.indices.contains(where: { $0 != i && draft.names[$0].id == r.id }) {
                    draft.names[i].skipped = true
                } else {
                    draft.names[i] = r
                }
                // A word on the old name follows it to the new one.
                for q in draft.request.artistQualities.indices
                    where ArtistIdentity.normalize(draft.request.artistQualities[q].artist) == ArtistIdentity.normalize(name.heard) {
                    draft.request.artistQualities[q].artist = text
                }
            }
            resettle()
            resolving = false
        }
    }

    private func addLeaveOut() {
        let text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        adding = nil
        guard !text.isEmpty, !draft.request.excludedArtists.contains(where: { ArtistIdentity.isSpellingVariant($0, text) }) else { return }
        draft.request.excludedArtists.append(text)
    }

    private func addVibe() {
        let text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        adding = nil
        guard !text.isEmpty else { return }
        let new = VibeRow.typed(text)
        // Already listed (maybe unchecked): switch that row on instead.
        if let i = rows.firstIndex(where: { $0.label.lowercased() == new.label.lowercased() }) {
            if rows[i].level == .off { rows[i].level = new.level }
            rows[i].touched = true
        } else {
            rows.append(new)
        }
    }

    // MARK: Build

    private func build() async {
        // Wait (bounded) for lookups and lists so no edit is lost.
        let deadline = ContinuousClock.now + .seconds(25)
        while vibeLoading || resolving || (similarOn && similarLoading), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(150))
            if Task.isCancelled { return }
        }
        guard !Task.isCancelled else { return }
        resettle()
        var final = applied
        // Off normally means none; with Exact matches 0 the build still needs neighbours.
        final.similarPicks = similarOn ? similar : (draft.options.exactMatches == 0 ? nil : [])
        final.vibeRows = rows
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        final.request.title = name.isEmpty ? final.request.readableTitle : name
        buildTask = nil
        finishing = false
        onBuild(final)
    }
}

private struct VibeBoundsKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    // Siblings without the preference report .zero; keep the real one.
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { let n = nextValue(); if n != .zero { value = n } }
}

/// Checkbox + handwritten word, then a star; a pencil rule beneath.
private struct VibeLine: View {
    @Binding var row: VibeRow
    private func edited() { row.touched = true }

    var body: some View {
        let box = ["a", "b", "c", "d"][NB.pick(row.label, salt: "checkbox", count: 4)]
        let star = ["a", "b", "c", "d", "e", "f", "g"][NB.pick(row.label, salt: "star", count: 7)]
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    // Tick on → included; tick off also clears the star.
                    row.level = row.level == .off ? .little : .off
                    edited()
                } label: {
                    HStack(spacing: 16) {
                        NB.img("nb-checkbox-\(box)-\(row.level == .off ? "off" : "on")").resizable()
                            .frame(width: 29, height: 29)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(row.label + "\u{00A0}").font(NB.caveat(27))
                                .foregroundStyle(row.level == .off ? NB.secondary : NB.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.trailing, 8)   // Caveat's slant overhangs its box
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.label)
                .accessibilityValue(row.level == .off ? "skipped" : "included")
                .accessibilityHint(row.why)
                Button {
                    // Star on → prioritized (and included); star off → back to included.
                    row.level = row.level == .lots ? .little : .lots
                    edited()
                } label: {
                    NB.img("nb-star-\(star)-\(row.level == .lots ? "on" : "off")").resizable()
                        .frame(width: 31, height: 31)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Prioritize \(row.label)")
                .accessibilityValue(row.level == .lots ? "on" : "off")
            }
            .padding(.vertical, 4)
            NBPencilRule(variant: NB.pick(row.label, salt: "rule", count: 4), opacity: 0.65)
        }
    }
}
