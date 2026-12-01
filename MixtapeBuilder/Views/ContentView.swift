import SwiftUI
import MusicKit

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("deck.icon") private var cassetteIcon = 4
    @State private var text = MixtapeBuilderApp.prefill
    @State private var running = false
    @State private var alertMessage: String?
    @State private var authorized = MusicAuthorization.currentStatus == .authorized
    @State private var mixLog = MixLog.shared
    @State private var history: [MixRecord] = MixHistory.shared.all()
    @State private var missingIDs: Set<UUID> = []
    @State private var expanded: Set<UUID> = []
    @State private var choosing: PreparedMix?
    @State private var choosingVoice = false
    @State private var choosingAvoid: Set<String> = []
    @State private var choiceMade = false
    @State private var reviewing: PreparedMix?
    @State private var reviewAvoid: Set<String> = []
    @State private var reviewHandled = false
    /// Notepad shown over the record screen, so there's no flash.
    @State private var composeReview: PreparedMix?
    @State private var prepareTask: Task<Void, Never>?
    @State private var pendingReview: PreparedMix?
    @State private var handledListenRequests = 0
    @State private var busyRecord: UUID?
    /// Song on a tape being removed: tape ID and row.
    @State private var busySong: (id: UUID, index: Int)?
    /// Remove-and-ban question waiting on band or song.
    @State private var banAsk: (record: MixRecord, index: Int)?
    @State private var showSettings = false
    @State private var showQuickCheck = false
    @State private var composing = false
    @State private var composeText = ""
    @State private var listener = SpeechListener()
    @State private var appState = AppState.shared
    @FocusState private var fieldFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground()
                if Palette.retro {
                    DeckScreen(
                        running: running,
                        history: history,
                        missingIDs: missingIDs,
                        busyRecord: busyRecord,
                        expanded: expanded,
                        onTalk: { composeText = ""; composing = true },
                        onSettings: { showSettings = true },
                        onTest: { if AppSettings.debugMode { showQuickCheck = true } },
                        onPlay: { r in Task { await playExisting(r) } },
                        onRecreate: { r in Task { await recreate(r) } },
                        onToggle: { r in toggle(r) },
                        onRemove: { r in MixHistory.shared.remove(r.id); history = MixHistory.shared.all() },
                        songDetail: { r in AnyView(liner(r)) }
                    )
                    .deckPrompt(isPresented: Binding(get: { banAsk != nil }, set: { if !$0 { banAsk = nil } }),
                                title: "Remove and ban",
                                message: "Never play it again? Undo in Settings › Never play.",
                                buttons: banButtons)
                } else {
                    ScrollView {
                        VStack(spacing: 18) {
                            header
                            PanelCard(tint: Palette.primary) { requestCard }
                            mixtapes
                        }
                        .padding(16)
                        .padding(.bottom, 40)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
                // Hands-free (Siri) listening only; the compose screen has its own.
                if isListening && !composing {
                    ListeningOverlay(listener: listener, onDone: { listener.stopNow() }, onCancel: { listener.cancel() })
                        .transition(.opacity)
                        .zIndex(10)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: isListening)
            .toolbar(isListening || Palette.retro ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !Palette.retro {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape.fill") { showSettings = true }
                            .foregroundStyle(Palette.secondary)
                            .glow(Palette.secondary, radius: 4)
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) { SettingsView(authorized: $authorized) }
            .sheet(isPresented: $showQuickCheck) {
                NavigationStack {
                    QuickCheckView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showQuickCheck = false }
                            }
                        }
                }
            }
            .onAppear {
                #if DEBUG
                // Debug-only: `-compose` opens the request screen for screenshots.
                if ProcessInfo.processInfo.arguments.contains("-compose") {
                    composeText = MixtapeBuilderApp.prefill
                    composing = true
                }
                // Debug-only: `-liner` shows a sample open tape (not saved).
                if ProcessInfo.processInfo.arguments.contains("-liner") {
                    let demo = ReviewDemo.record
                    history = [demo] + history
                    expanded = [demo.id]
                }
                if ProcessInfo.processInfo.arguments.contains("-settings") { showSettings = true }
                // Debug-only: `-review` opens the review page with sample data.
                if ProcessInfo.processInfo.arguments.contains("-review") {
                    running = true
                    review(ReviewDemo.prepared)
                }
                #endif
            }
            .fullScreenCover(isPresented: $composing) {
                ComposeScreen(listener: listener, text: $composeText,
                              onCancel: {
                                  prepareTask?.cancel()
                                  composing = false
                              },
                              onBuild: { request in
                                  text = request
                                  build(fromCompose: true)
                              },
                              busy: running && composeReview == nil)
                // Swipe down returns to the record screen with the words kept.
                .sheet(item: $composeReview, onDismiss: {
                    if !reviewHandled { running = false }
                    reviewHandled = false
                }) { prepared in
                    reviewScreen(prepared, overCompose: true)
                }
            }
            .task(id: "\(cassetteIcon)-\(Palette.kind.rawValue)-\(scenePhase == .active)") {
                guard scenePhase == .active else { return }
                await AppIconController.shared.synchronize(selection: cassetteIcon, retro: Palette.retro)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    if authorized { Task { await refreshMissing() } }
                    startPendingSiriFlow()
                }
                if phase == .background, listener.isBusy { listener.cancel() }
            }
            .onChange(of: appState.listenRequests) { _, _ in startPendingSiriFlow() }
            // A Siri request that arrived while composing runs once the screen closes.
            .onChange(of: composing) { _, open in if !open { startPendingSiriFlow() } }
            .onReceive(NotificationCenter.default.publisher(for: .cloudSyncMerged)) { _ in
                history = MixHistory.shared.all()
                if authorized { Task { await refreshMissing() } }
            }
            .task {
                authorized = await MixPipeline.ensureAuthorized()
                if authorized { await refreshMissing() }
                startPendingSiriFlow()
            }
            .deckPrompt(isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } }),
                        title: "Mixtape", message: alertMessage,
                        buttons: text.isEmpty ? [PromptButton(title: "Got It", role: .primary)] : [
                            PromptButton(title: "Edit Request", role: .primary) {
                                if Palette.retro {
                                    // Reopen the request screen with the words kept.
                                    composeText = text
                                    Task { try? await Task.sleep(for: .milliseconds(250)); composing = true }
                                } else {
                                    Task { try? await Task.sleep(for: .milliseconds(250)); fieldFocused = true }
                                }
                            },
                            PromptButton(title: "OK", role: .cancel)
                        ])
            .sheet(item: $choosing, onDismiss: {
                // The review opens only once the sheet is fully gone.
                if let next = pendingReview {
                    pendingReview = nil
                    review(next, avoiding: choosingAvoid)
                } else if !choiceMade {
                    running = false
                }
                choiceMade = false
            }) { prepared in
                NameChoiceSheet(prepared: prepared) { decided in
                    choiceMade = true
                    let voice = choosingVoice
                    if voice {
                        choosing = nil
                        Task {
                            let settled = await MixPipeline.settle(decided)
                            Sounds.shared.startThinking()
                            await finishVoice(settled)
                            running = false
                        }
                    } else {
                        pendingReview = MixPipeline.settleNow(decided)
                        choosing = nil
                    }
                }
            }
            // A sheet, so a swipe down closes it.
            .sheet(item: $reviewing, onDismiss: {
                if !reviewHandled { running = false }
                reviewHandled = false
            }) { prepared in
                reviewScreen(prepared, overCompose: false)
            }
        }
        .preferredColorScheme(Palette.colorScheme)
        .tint(Palette.secondary)
    }

    // MARK: Pieces

    private var header: some View {
        Wordmark()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }

    private var isListening: Bool { listener.isBusy }

    private var requestCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Palette.retro ? "Side A · What should I play?" : "What should I play?")
                .sectionLabel(Palette.primary)
            if Palette.retro {
                TapeWindow(spinning: running)
                EQStrip(level: listener.level, active: isListening || running)
            }
            talkKey
            typingBlock
            if let latest = mixLog.lines.last {
                if Palette.retro, skinHas(.display) {
                    Text(latest.text)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(red: 0.62, green: 0.90, blue: 0.62))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .padding(.horizontal, 22)
                        .background { SkinImage(part: .display) }
                } else {
                    Text(latest.text)
                        .font(.caption.monospaced())
                        .foregroundStyle(Palette.retro ? Palette.dim : Palette.go.opacity(0.9))
                        .lineLimit(2)
                }
            }
            if case .failed(let why) = listener.state {
                Text(why).font(.caption).foregroundStyle(Palette.warn)
            }
            Text("Or say “Hey Siri, make Mixtape”")
                .font(.caption).foregroundStyle(Palette.dim)
        }
    }

    private var talkLabel: some View {
        HStack(spacing: 10) {
            Image(systemName: "mic.fill")
            Text("Talk")
        }
    }

    @ViewBuilder private var talkKey: some View {
        if Palette.retro, skinHas(.keyRecord) {
            Button { voiceFlow(prompt: false) } label: { EmptyView() }
                .buttonStyle(SkinKeyStyle(rest: .keyRecord, pressed: .keyRecordPressed))
                .disabled(running)
                .opacity(running ? 0.55 : 1)
                .accessibilityLabel("Record a new mixtape")
        } else if Palette.retro {
            Button { voiceFlow(prompt: false) } label: { talkLabel }
                .buttonStyle(DeckKeyStyle(tint: Palette.primary, height: 66, fontSize: 24))
                .disabled(running)
                .opacity(running ? 0.55 : 1)
        } else {
            Button { voiceFlow(prompt: false) } label: { talkLabel }
                .buttonStyle(ActionButtonStyle(tint: Palette.secondary))
                .disabled(running)
                .opacity(running ? 0.6 : 1)
        }
    }

    private var canBuild: Bool { !running && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var typingBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Eminem, M.I.A. and similar artists", text: $text, axis: .vertical)
                .lineLimit(2...4)
                .font(Palette.retro ? Palette.hand(22) : .body.weight(.medium))
                .foregroundStyle(Palette.text)
                .padding(Palette.retro ? 10 : 12)
                .background(Palette.fieldFill, in: RoundedRectangle(cornerRadius: Palette.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Palette.radius, style: .continuous)
                    .strokeBorder(Palette.retro
                                  ? Palette.text.opacity(fieldFocused ? 0.85 : 0.45)
                                  : Palette.secondary.opacity(fieldFocused ? 0.9 : 0.3),
                                  lineWidth: Palette.retro ? 1.2 : 1))
                .focused($fieldFocused)
                .submitLabel(.go)
                .onSubmit { build() }
            if Palette.retro, skinHas(.keyBuild) {
                Button { build() } label: { EmptyView() }
                    .buttonStyle(SkinKeyStyle(rest: .keyBuild, pressed: .keyBuildPressed))
                    .disabled(!canBuild)
                    .opacity(canBuild ? 1 : 0.55)
                    .overlay { if running { ProgressView().tint(Palette.onAccent) } }
                    .accessibilityLabel("Build and play")
            } else {
                Button {
                    build()
                } label: {
                    HStack(spacing: 10) {
                        if running { ProgressView().tint(Palette.onAccent) }
                        Text(running ? "Building…" : "Build & Play")
                    }
                }
                .buttonStyle(ActionButtonStyle(tint: Palette.retro ? Palette.go : Palette.primary))
                .disabled(!canBuild)
                .opacity(canBuild ? 1 : 0.55)
            }
        }
    }

    /// Siri asked us to listen: run once the scene is active and Music is allowed.
    private func startPendingSiriFlow() {
        guard appState.listenRequests > handledListenRequests else { return }
        guard scenePhase == .active, authorized, !running, !isListening, !composing else { return }
        handledListenRequests = appState.listenRequests
        voiceFlow(prompt: true)
    }

    /// Hands-free loop: start tone → listen → (spoken question) → thinking pings → done chime → play.
    private func voiceFlow(prompt: Bool) {
        guard !isListening else { return }
        if running { Task { await Sounds.shared.play(.error) }; return }
        fieldFocused = false
        running = true
        Task {
            var handedOff = false
            defer { if !handedOff { running = false } }
            let heard = await listener.listen()
            guard !heard.isEmpty else {
                if case .failed(let why) = listener.state { alertMessage = why }
                await Sounds.shared.play(.error)
                await AudioSessions.deactivate()
                return
            }
            text = heard
            Sounds.shared.startThinking()
            do {
                let prepared = try await MixPipeline().prepare(text: heard)
                if prepared.needsChoice {
                    // An uncertain name: stop the tones and ask on screen.
                    Sounds.shared.stopThinking()
                    await AudioSessions.deactivate()
                    handedOff = true
                    choosingVoice = true; choosingAvoid = []
                    choosing = prepared
                    return
                }
                await finishVoice(prepared)
            } catch {
                Sounds.shared.stopThinking()
                await Sounds.shared.play(.error)
                await AudioSessions.deactivate()
                alertMessage = error.localizedDescription
            }
        }
    }

    /// Voice requests: always build and play a new tape.
    private func finishVoice(_ prepared: PreparedMix) async {
        do {
            let r = try await MixPipeline().build(prepared, play: false)
            Sounds.shared.stopThinking()
            await Sounds.shared.play(.done)
            await AudioSessions.deactivate()
            await MixPipeline.play(songs: r.songs)
            await refreshMissing()
            if !r.missing.isEmpty { alertMessage = MixError.leftOut(r.missing).localizedDescription }
        } catch {
            Sounds.shared.stopThinking()
            await Sounds.shared.play(.error)
            await AudioSessions.deactivate()
            alertMessage = error.localizedDescription
        }
    }

    private var mixtapes: some View {
        VStack(alignment: .leading, spacing: Palette.retro ? 11 : 12) {
            HStack {
                Text(Palette.retro ? "Your tapes" : "Mixtapes").sectionLabel(Palette.secondary)
                Spacer()
                Text("\(history.count)").font(.caption.monospaced()).foregroundStyle(Palette.dim)
            }
            if history.isEmpty {
                PanelCard(tint: Palette.deep) {
                    Text("No mixtapes yet. Ask for one above.")
                        .foregroundStyle(Palette.dim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ForEach(history) { r in
                let missing = missingIDs.contains(r.id)
                if Palette.retro {
                    VStack(alignment: .leading, spacing: 8) {
                        JCardRow(title: r.playlistName,
                                 meta: metaLine(r, missing: missing),
                                 missing: missing,
                                 onTapLabel: { toggle(r) }) {
                            rowControl(r, missing: missing)
                        }
                        if expanded.contains(r.id) { songDetail(r) }
                    }
                } else {
                    PanelCard(tint: missing ? Palette.warn : Palette.deep) { mixRow(r, missing: missing) }
                }
            }
        }
    }

    private func metaLine(_ r: MixRecord, missing: Bool) -> String {
        missing
        ? "deleted · tap recreate"
        : "\(r.songIDs.count) songs · \(r.date.formatted(.dateTime.month().day())) · \(r.folder ?? "root")"
    }

    private func toggle(_ r: MixRecord) {
        withAnimation(.snappy) {
            if expanded.contains(r.id) { expanded.remove(r.id) } else { expanded.insert(r.id) }
        }
    }

    @ViewBuilder private func rowControl(_ r: MixRecord, missing: Bool) -> some View {
        if busyRecord == r.id {
            ProgressView().tint(Palette.secondary)
        } else if missing {
            Button("Recreate") { Task { await recreate(r) } }.buttonStyle(PillStyle(tint: Palette.warn))
        } else {
            if Palette.retro, skinHas(.buttonPlay) {
                Button { Task { await playExisting(r) } } label: { EmptyView() }
                    .buttonStyle(SkinIconStyle(rest: .buttonPlay, pressed: .buttonPlayPressed, side: 46))
                    .accessibilityLabel("Play \(r.playlistName)")
            } else {
                Button { Task { await playExisting(r) } } label: {
                    Image(systemName: "play.fill")
                        .font(.title3)
                        .foregroundStyle(Palette.retro ? Palette.cardFill : Palette.onAccent)
                        .padding(10)
                        .background(Palette.retro ? Palette.secondary : Palette.go, in: Circle())
                        .overlay(Circle().strokeBorder(Palette.text.opacity(Palette.retro ? 0.8 : 0), lineWidth: 1.4))
                        .glow(Palette.go, radius: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play \(r.playlistName)")
            }
        }
    }

    /// Track list, block menu and remove, shared by both themes.
    private func songDetail(_ r: MixRecord) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("“\(r.requestText)”")
                .font(.footnote)
                .foregroundStyle(Palette.retro ? Palette.dim : Palette.secondary.opacity(0.9))
                .padding(.bottom, 3)
            ForEach(Array(r.songLabels.enumerated()), id: \.offset) { i, s in
                let sep = s.range(of: " — ")
                let artist = sep.map { String(s[..<$0.lowerBound]) } ?? s
                let title = sep.map { String(s[$0.upperBound...]) } ?? ""
                Text("\(i + 1). \(s)")
                    .font(Palette.retro ? .system(size: 12, design: .monospaced) : .footnote)
                    .foregroundStyle(Palette.text.opacity(0.85))
                    .contextMenu {
                        if r.songLabels.count > 1 && busySong == nil {
                            Button("Remove from tape", systemImage: "minus.circle") { removeSong(r, i) }
                            if !title.isEmpty {
                                Button("Remove and ban \(artist)", systemImage: "person.slash", role: .destructive) {
                                    banAndRemove(r, i, .artist)
                                }
                                Button("Remove and ban “\(title)”", systemImage: "music.note.slash", role: .destructive) {
                                    banAndRemove(r, i, .song)
                                }
                            }
                        }
                    }
            }
            Text("Long-press a song to remove or ban it.").font(.caption2).foregroundStyle(Palette.dim)
            Text("Model: \(r.modelUsed)").font(.caption.monospaced()).foregroundStyle(Palette.dim).padding(.top, 4)
            Button("Make a new one from this request") { regenerate(r) }
                .buttonStyle(PillStyle(tint: Palette.secondary))
                .disabled(running || r.requestText.isEmpty)
                .padding(.top, 4)
            Button("Remove from history") {
                MixHistory.shared.remove(r.id)
                history = MixHistory.shared.all()
            }
            .buttonStyle(PillStyle(tint: Palette.primary))
            .padding(.top, 4)
        }
        .padding(.top, 4)
        .modifier(DetailBackdrop())
    }

    /// Deck and Forge: the printed cassette liner.
    private func liner(_ r: MixRecord) -> some View {
        TapeLiner(record: r, running: running,
                  busyIndex: busySong?.id == r.id ? busySong?.index : nil,
                  locked: busySong != nil,
                  onRemove: { i in removeSong(r, i) },
                  onAskBan: { i in banAsk = (r, i) },
                  onRegenerate: { regenerate(r) },
                  onRemoveTape: {
                      MixHistory.shared.remove(r.id)
                      history = MixHistory.shared.all()
                  })
    }

    /// Takes one song off a tape and its Apple Music playlist.
    private func removeSong(_ r: MixRecord, _ index: Int) {
        guard busySong == nil, r.songLabels.indices.contains(index) else { return }
        let label = r.songLabels[index]
        busySong = (r.id, index)
        Task {
            defer { busySong = nil }
            do {
                try await MixPipeline.removeSong(at: index, label: label, recordID: r.id)
            } catch {
                alertMessage = error.localizedDescription
            }
            history = MixHistory.shared.all()
        }
    }

    /// Lead artist of a credit: "Kanye West & JAY-Z" → "Kanye West".
    static func leadArtist(_ credit: String) -> String {
        var lead = credit
        for sep in [" & ", ", ", " feat. ", " feat ", " ft. ", " featuring ", " x ", " with "] {
            if let r = lead.range(of: sep, options: .caseInsensitive) { lead = String(lead[..<r.lowerBound]) }
        }
        let t = lead.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? credit : t
    }

    private var banButtons: [PromptButton] {
        guard let ask = banAsk, ask.record.songLabels.indices.contains(ask.index) else {
            return [PromptButton(title: "Cancel", role: .cancel)]
        }
        let parts = TapeLiner.split(ask.record.songLabels[ask.index])
        var out: [PromptButton] = []
        if let a = parts.artist.map(Self.leadArtist) {
            out.append(PromptButton(title: "Ban band: \(a)", role: .destructive) { banAndRemove(ask.record, ask.index, .artist) })
        }
        out.append(PromptButton(title: "Ban song: \(parts.title)", role: .destructive) { banAndRemove(ask.record, ask.index, .song) })
        out.append(PromptButton(title: "Cancel", role: .cancel))
        return out
    }

    /// Bans the band or the song, then removes it from this tape.
    private func banAndRemove(_ r: MixRecord, _ index: Int, _ kind: BlockEntry.Kind) {
        // Ban only when the removal will actually run.
        guard busySong == nil, r.songLabels.count > 1, r.songLabels.indices.contains(index) else { return }
        let parts = TapeLiner.split(r.songLabels[index])
        let lead = parts.artist.map(Self.leadArtist)
        switch kind {
        case .artist:
            guard let a = lead else { return }
            BlockList.shared.add(.artist, a); log("Banned band: \(a)")
        case .song, .album:
            BlockList.shared.add(.song, parts.title, artist: lead)
            log("Banned song: \(parts.title)\(lead.map { " by \($0)" } ?? "")")
        }
        removeSong(r, index)
    }

    private func mixRow(_ r: MixRecord, missing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.playlistName).font(.headline).foregroundStyle(Palette.text)
                    Text(metaLine(r, missing: false))
                        .font(.caption.monospaced()).foregroundStyle(Palette.dim)
                    if missing {
                        Text("Deleted from Apple Music").font(.caption.weight(.semibold)).foregroundStyle(Palette.warn)
                    }
                }
                Spacer()
                rowControl(r, missing: missing)
            }
            Button { toggle(r) } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded.contains(r.id) ? "chevron.up" : "chevron.down")
                    Text("“\(r.requestText)”").lineLimit(expanded.contains(r.id) ? nil : 1)
                }
                .font(.footnote).foregroundStyle(Palette.secondary.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            if expanded.contains(r.id) { songDetail(r) }
        }
    }

    // MARK: Actions

    private func refreshMissing() async {
        let recs = MixHistory.shared.all()
        history = recs
        let ids = recs.compactMap { $0.playlistID }
        let existing = await MixHistory.existingPlaylistIDs(ids)
        missingIDs = Set(recs.filter { $0.playlistID == nil || !existing.contains($0.playlistID!) }.map { $0.id })
    }

    /// The notepad, over the record screen or over the deck.
    private func reviewScreen(_ prepared: PreparedMix, overCompose: Bool) -> some View {
        ReviewScreen(prepared: prepared,
                     onEdit: { words in
                         reviewHandled = true
                         running = false
                         text = words
                         composeText = words
                         if overCompose { composeReview = nil; return }
                         reviewing = nil
                         Task {
                             try? await Task.sleep(for: .milliseconds(450))
                             if Palette.retro { composing = true } else { fieldFocused = true }
                         }
                     },
                     onCancel: { if overCompose { composeReview = nil } else { reviewing = nil } },
                     onBuild: { final in
                         reviewHandled = true
                         let avoid = reviewAvoid
                         if overCompose { composeReview = nil; composing = false } else { reviewing = nil }
                         Task { await buildNow(final, avoiding: avoid) }
                     })
    }

    private func build(fromCompose: Bool = false) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !running else { return }
        fieldFocused = false
        running = true
        prepareTask = Task {
            do {
                let prepared = try await MixPipeline().prepare(text: t)
                try Task.checkCancellation()
                if prepared.needsChoice {
                    choosingVoice = false; choosingAvoid = []
                    if fromCompose {
                        // The choice sheet lives on the deck; leave the recorder first.
                        composing = false
                        try? await Task.sleep(for: .milliseconds(450))
                    }
                    choosing = prepared         // sheet decides; running stays true
                } else if fromCompose && composing {
                    reviewAvoid = []
                    reviewHandled = false
                    composeReview = prepared
                } else {
                    review(prepared)
                }
            } catch is CancellationError {
                running = false
            } catch {
                running = false
                if fromCompose && composing {
                    composing = false
                    try? await Task.sleep(for: .milliseconds(450))
                }
                alertMessage = error.localizedDescription
            }
        }
    }

    /// Builds a fresh tape from an old tape's words.
    private func regenerate(_ r: MixRecord) {
        guard !running else { return }
        running = true
        busyRecord = r.id
        Task {
            defer { busyRecord = nil }
            do {
                log("Regenerating '\(r.playlistName)'")
                let prepared = try await MixPipeline().prepare(text: r.requestText, options: r.options ?? .current)
                if prepared.needsChoice {
                    choosingVoice = false; choosingAvoid = Set(r.songIDs)
                    choosing = prepared
                } else {
                    review(prepared, avoiding: Set(r.songIDs))
                }
            } catch {
                alertMessage = error.localizedDescription
                running = false
            }
        }
    }

    /// Opens the review page; running stays true until it builds or closes.
    private func review(_ prepared: PreparedMix, avoiding: Set<String> = []) {
        reviewAvoid = avoiding
        reviewHandled = false
        reviewing = prepared
    }

    private func buildNow(_ prepared: PreparedMix, avoiding: Set<String> = []) async {
        running = true
        do {
            let r = try await MixPipeline().build(prepared, play: true, avoiding: avoiding)
            log("Done: \(r.playlistName)")
            if !r.missing.isEmpty { alertMessage = MixError.leftOut(r.missing).localizedDescription }
        } catch {
            alertMessage = error.localizedDescription
        }
        await refreshMissing()
        running = false
    }

    private func playExisting(_ r: MixRecord) async {
        busyRecord = r.id
        do { try await MixPipeline.playExisting(r) } catch { alertMessage = error.localizedDescription }
        busyRecord = nil
    }

    private func recreate(_ r: MixRecord) async {
        busyRecord = r.id
        do { _ = try await MixPipeline.recreate(r) } catch { alertMessage = error.localizedDescription }
        await refreshMissing()
        busyRecord = nil
    }
}
