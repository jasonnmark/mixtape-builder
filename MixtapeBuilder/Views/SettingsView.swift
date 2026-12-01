import SwiftUI
import MusicKit
import FoundationModels

/// Setup + log, behind the gear. Printed as a cassette J-card.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var authorized: Bool
    @State private var preferCloud = MixPipeline.preferCloud
    @State private var mixLog = MixLog.shared
    @State private var folderChoice = AppSettings.folderName
    @State private var existingFolders: [String] = []
    @State private var newFolderName = ""
    @State private var theme: ThemeKind = ThemeStore.shared.kind
    @State private var debugMode = AppSettings.debugMode
    @State private var bannedCount = BlockList.shared.all().count
    @State private var tasteCount = TasteList.shared.all().count
    private static let newFolderTag = "\u{0}new"

    var body: some View {
        NavigationStack {
            JCardPage(title: "Settings", doneTitle: "Done", onDone: { dismiss() }) {
                look
                connections
                playlists
                debug
            }
            .task { if authorized { existingFolders = await PlaylistWriter.existingFolders() } }
            .onAppear { refreshCounts() }
            .onReceive(NotificationCenter.default.publisher(for: .cloudSyncMerged)) { _ in refreshCounts() }
        }
    }

    private func refreshCounts() {
        bannedCount = BlockList.shared.all().count
        tasteCount = TasteList.shared.all().count
    }

    // MARK: Sections

    @ViewBuilder private var look: some View {
        JCSection("Look")
        JCTabs(options: ThemeKind.allCases, selection: $theme, label: \.label)
            .onChange(of: theme) { _, v in ThemeStore.shared.kind = v }
        NavigationLink { MixtapeColorGuide() } label: { JCRow(label: "Mixtape color cheat sheet", disclosure: true) }
            .buttonStyle(.plain)
        NavigationLink { TextureLab() } label: { JCRow(label: "Texture Lab", disclosure: true) }
            .buttonStyle(.plain)
    }

    @ViewBuilder private var connections: some View {
        JCSection("Connections")
        if authorized {
            JCRow(label: "Apple Music", value: "Allowed")
        } else {
            Button {
                Task {
                    authorized = await MixPipeline.ensureAuthorized()
                    if authorized { existingFolders = await PlaylistWriter.existingFolders() }
                }
            } label: { JCRow(label: "Apple Music", value: "Not allowed · tap to allow", disclosure: true) }
            .buttonStyle(.plain)
            .accessibilityHint("Asks for Apple Music access")
        }
        JCRow(label: "On-device model", value: onDeviceStatus)
        JCRow(label: "Cloud model", value: cloudStatus)
        if RequestParser.cloudEntitled {
            Toggle("Prefer cloud model", isOn: $preferCloud)
                .toggleStyle(JCToggleStyle())
                .onChange(of: preferCloud) { _, v in MixPipeline.preferCloud = v }
        }
    }

    @ViewBuilder private var playlists: some View {
        JCSection("Playlists")
        Menu {
            Picker("Playlist folder", selection: $folderChoice) {
                Text("Library root (no folder)").tag("")
                ForEach(folderOptions, id: \.self) { Text($0).tag($0) }
                Text("New folder…").tag(Self.newFolderTag)
            }
        } label: {
            JCRow(label: "Playlist folder", value: folderLabel, disclosure: true)
        }
        .buttonStyle(.plain)
        .onChange(of: folderChoice) { _, v in
            if v != Self.newFolderTag { AppSettings.folderName = v; newFolderName = "" }
        }
        if folderChoice == Self.newFolderTag {
            JCEntry(placeholder: "Folder name", text: $newFolderName, action: "Use") { commitNewFolder() }
            Text("Still using: \(AppSettings.folderName.isEmpty ? "Library root" : AppSettings.folderName)")
                .font(JC.note).foregroundStyle(JC.secondary).fixedSize(horizontal: false, vertical: true)
        }
        NavigationLink { NeverPlayView(onChange: refreshCounts) } label: {
            JCRow(label: "Never play", value: bannedCount == 0 ? nil : "\(bannedCount)", disclosure: true)
        }
        .buttonStyle(.plain)
        NavigationLink { TasteView(onChange: refreshCounts) } label: {
            JCRow(label: "Likes & dislikes", value: tasteCount == 0 ? nil : "\(tasteCount)", disclosure: true)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var debug: some View {
        Spacer().frame(height: 18)
        JCRule()
        Toggle("Debug mode", isOn: $debugMode)
            .toggleStyle(JCToggleStyle())
            .onChange(of: debugMode) { _, v in
                AppSettings.debugMode = v
                MainThreadWatchdog.start()
            }
        Text("Shows the log, test tools, and slow-screen warnings.")
            .font(JC.note).foregroundStyle(JC.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        if debugMode {
            JCSection("Debug")
            NavigationLink { LayoutDebugView() } label: { JCRow(label: "Layout & materials", disclosure: true) }
                .buttonStyle(.plain)
            NavigationLink { QuickCheckView() } label: { JCRow(label: "Quick Check", disclosure: true) }
                .buttonStyle(.plain)
            NavigationLink { AskAIView() } label: { JCRow(label: "Ask the AI", disclosure: true) }
                .buttonStyle(.plain)
            logBlock
        }
    }

    private var logBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                Text("Log").font(JC.row)
                Spacer()
                Button("Copy") { UIPasteboard.general.string = mixLog.lines.map(\.text).joined(separator: "\n") }
                    .font(JC.value).frame(minHeight: 44)
                Button("Clear") { mixLog.clear() }
                    .font(JC.value).frame(minHeight: 44)
            }
            .foregroundStyle(JC.red)
            if mixLog.lines.isEmpty {
                Text("Nothing yet.").font(.caption.monospaced()).foregroundStyle(JC.secondary)
            }
            ForEach(mixLog.lines.reversed()) { line in
                Text(line.text).font(.caption.monospaced()).foregroundStyle(JC.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 8)
    }

    // MARK: Helpers

    private var folderLabel: String {
        if folderChoice == Self.newFolderTag { return "New folder…" }
        return AppSettings.folderName.isEmpty ? "Library root" : AppSettings.folderName
    }

    private var folderOptions: [String] {
        var opts = existingFolders
        let current = AppSettings.folderName
        if !current.isEmpty && !opts.contains(current) { opts.insert(current, at: 0) }
        return opts
    }

    private func commitNewFolder() {
        let n = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        AppSettings.folderName = n
        folderChoice = n
        newFolderName = ""
    }

    private var onDeviceStatus: String {
        switch SystemLanguageModel.default.availability {
        case .available: "Ready"
        case .unavailable(let r): Self.reason(r)
        }
    }

    static func reason(_ r: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch r {
        case .deviceNotEligible: "This device can't run it"
        case .appleIntelligenceNotEnabled: "Turn on Apple Intelligence in the Settings app"
        case .modelNotReady: "Still downloading; try again later"
        @unknown default: "Unavailable (\(r))"
        }
    }

    private var cloudStatus: String {
        #if PCC_ENTITLED
        let m = PrivateCloudComputeLanguageModel()
        return switch m.availability {
        case .available: "Ready"
        case .unavailable(let r): "Unavailable (\(r))"
        }
        #else
        return "Needs Apple's approval"
        #endif
    }
}

/// Bands, songs and albums Mixtape never plays.
struct NeverPlayView: View {
    var onChange: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var kind: BlockEntry.Kind = .artist
    @State private var text = ""
    @State private var blocked: [BlockEntry] = BlockList.shared.all()

    var body: some View {
        JCardPage(title: "Never play", doneTitle: "‹ Settings", onDone: { dismiss() }) {
            Text("Mixtape leaves these off every tape. Songs marked Suggest Less in Apple Music are already left out.")
                .font(JC.note).foregroundStyle(JC.secondary).fixedSize(horizontal: false, vertical: true)
            JCSection("Add")
            JCTabs(options: BlockEntry.Kind.allCases, selection: $kind, label: { $0.word })
            JCEntry(placeholder: kind == .artist ? "e.g. Nickelback" : kind == .song ? "Song title" : "Album title",
                    text: $text, action: "Ban") { add() }
            JCSection("Banned")
            if blocked.isEmpty {
                Text("Nothing banned yet. Swipe a song left on a tape to ban it.")
                    .font(JC.note).foregroundStyle(JC.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
            }
            ForEach(blocked) { e in
                JCListLine(tag: e.kind.word.uppercased(), text: e.display) {
                    BlockList.shared.remove(e.id)
                    refresh()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .cloudSyncMerged)) { _ in refresh() }
    }

    private func add() {
        BlockList.shared.add(kind, text)
        text = ""
        refresh()
    }

    private func refresh() {
        blocked = BlockList.shared.all()
        onChange()
    }
}

/// General likes and dislikes that steer every tape.
struct TasteView: View {
    var onChange: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var kind: TasteEntry.Kind = .avoid
    @State private var text = ""
    @State private var entries: [TasteEntry] = TasteList.shared.all()

    var body: some View {
        JCardPage(title: "Likes & dislikes", doneTitle: "‹ Settings", onDone: { dismiss() }) {
            Text("Genres or vibes, like “grunge” or “whiny vocals”. Dislikes are left out; likes are favored. Your request wins: asking for grunge plays grunge.")
                .font(JC.note).foregroundStyle(JC.secondary).fixedSize(horizontal: false, vertical: true)
            JCSection("Add")
            JCTabs(options: TasteEntry.Kind.allCases, selection: $kind, label: { $0 == .avoid ? "Dislike" : "Like" })
            JCEntry(placeholder: kind == .avoid ? "e.g. grunge" : "e.g. big guitar solos",
                    text: $text, action: "Add") { add() }
            section("Dislikes", .avoid)
            section("Likes", .like)
        }
    }

    @ViewBuilder private func section(_ title: String, _ k: TasteEntry.Kind) -> some View {
        JCSection(title)
        let list = entries.filter { $0.kind == k }
        if list.isEmpty {
            Text("None yet.").font(JC.note).foregroundStyle(JC.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
        }
        ForEach(list) { e in
            JCListLine(tag: k == .avoid ? "NO" : "YES", text: e.text) {
                TasteList.shared.remove(e.id)
                refresh()
            }
        }
    }

    private func add() {
        TasteList.shared.add(kind, text)
        text = ""
        refresh()
    }

    private func refresh() {
        entries = TasteList.shared.all()
        onChange()
    }
}

extension BlockEntry.Kind: Identifiable {
    public var id: String { rawValue }
    var word: String {
        switch self {
        case .artist: "Band"
        case .song: "Song"
        case .album: "Album"
        }
    }
}

extension TasteEntry.Kind: Identifiable {
    public var id: String { rawValue }
}
