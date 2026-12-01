import Foundation
import MusicKit
import os

/// Never-play list: artists, songs, albums. Matched case-insensitively.
struct BlockEntry: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case artist, song, album }
    var id: String {
        let base = "\(kind.rawValue):\(text.lowercased())"
        return artist.map { "\(base)|\($0.lowercased())" } ?? base
    }
    let kind: Kind
    let text: String
    /// When added, so a later re-add beats an older iCloud delete.
    var added: Date? = nil
    /// Song bans from a tape: only this artist's version. Nil = any artist.
    var artist: String? = nil

    /// "One — Metallica" for artist-tied song bans.
    var display: String { artist.map { "\(text) — \($0)" } ?? text }

    static func == (a: BlockEntry, b: BlockEntry) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

final class BlockList: Sendable {
    static let shared = BlockList()
    private static let key = "mixtape.blockList"
    private let lock = OSAllocatedUnfairLock<[BlockEntry]?>(initialState: nil)
    private let tombs = OSAllocatedUnfairLock<[String: Date]>(initialState: BlockList.loadTombstones())
    private static let tombKey = "mixtape.blockList.deleted"
    /// Saved list exists but will not decode: never write over it.
    private let unreadable = OSAllocatedUnfairLock(initialState: false)
    private var isUnreadable: Bool { unreadable.withLock { $0 } }

    func all() -> [BlockEntry] {
        lock.withLock { s in
            if s == nil {
                if let data = UserDefaults.standard.data(forKey: Self.key) {
                    if let list = try? JSONDecoder().decode([BlockEntry].self, from: data) {
                        s = list
                    } else {
                        s = []
                        unreadable.withLock { $0 = true }
                    }
                } else {
                    s = []
                }
            }
            return s!.sorted { ($0.kind.rawValue, $0.text.lowercased()) < ($1.kind.rawValue, $1.text.lowercased()) }
        }
    }

    func add(_ kind: BlockEntry.Kind, _ text: String, artist: String? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !Self.norm(t).isEmpty else { return }
        let a = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        let e = BlockEntry(kind: kind, text: t, added: Date(), artist: (a?.isEmpty ?? true) ? nil : a)
        mutate { list in if !list.contains(where: { $0.id == e.id }) { list.append(e) } }
    }

    func remove(_ id: String) {
        let snapshot = tombs.withLock { t in
            t[id] = Date()
            return t
        }
        Self.saveTombstones(snapshot)
        mutate { $0.removeAll { $0.id == id } }
    }

    // MARK: iCloud

    /// Nil while the saved list is unreadable, so nothing half-empty goes up.
    func cloudSnapshot() -> (entries: [BlockEntry], deleted: [String: Date])? {
        let entries = all()
        guard !isUnreadable else { return nil }
        return (entries, tombs.withLock { $0 })
    }

    /// Adds from another device; removes only what it deleted. True if anything changed.
    func merge(remote: [BlockEntry], deleted: [String: Date]) -> Bool {
        _ = all()
        guard !isUnreadable else { return false }
        let (tomb, grew) = tombs.withLock { t in
            var grew = false
            for (k, v) in deleted where (t[k] ?? .distantPast) < v { t[k] = v; grew = true }
            return (t, grew)
        }
        if grew { Self.saveTombstones(tomb) }
        @Sendable func dead(_ e: BlockEntry) -> Bool { (tomb[e.id].map { $0 >= (e.added ?? .distantPast) }) ?? false }

        // Drop deleted entries first, so a newer re-add from the other device survives.
        let data: Data? = lock.withLock { s in
            let old = s ?? []
            var list = old.filter { !dead($0) }
            var changed = list.count != old.count
            for e in remote where !dead(e) {
                if let i = list.firstIndex(where: { $0.id == e.id }) {
                    if (e.added ?? .distantPast) > (list[i].added ?? .distantPast) { list[i] = e; changed = true }
                } else {
                    list.append(e)
                    changed = true
                }
            }
            guard changed else { return nil }
            s = list
            return try? JSONEncoder().encode(list)
        }
        guard let data else { return false }
        UserDefaults.standard.set(data, forKey: Self.key)
        return true
    }

    private static func loadTombstones() -> [String: Date] {
        UserDefaults.standard.data(forKey: tombKey)
            .flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
    }

    private static func saveTombstones(_ t: [String: Date]) {
        if let d = try? JSONEncoder().encode(t) { UserDefaults.standard.set(d, forKey: tombKey) }
    }

    /// UserDefaults writes stay outside the lock; they post notifications to main.
    private func mutate(_ body: @Sendable (inout [BlockEntry]) -> Void) {
        _ = all()
        guard !isUnreadable else {
            log("Never-play list could not be read; not saving changes (E301)")
            return
        }
        let data: Data? = lock.withLock { s in
            var list = s ?? []
            body(&list)
            s = list
            return try? JSONEncoder().encode(list)
        }
        if let data { UserDefaults.standard.set(data, forKey: Self.key) }
        Task { @MainActor in CloudSync.shared.schedulePush() }
    }

    // MARK: Matching

    /// Case/diacritic-folded letters, digits and single spaces; keeps non-Latin scripts.
    static func norm(_ s: String) -> String {
        s.replacingOccurrences(of: ".", with: "")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: #"[^\p{L}\p{N} ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Whole-word phrase match: "cher" ≠ "cherry glazerr", "kanye west" ⊂ "kanye west jay z".
    private static func containsPhrase(_ haystack: String, _ needle: String) -> Bool {
        guard !needle.isEmpty, !haystack.isEmpty else { return false }
        return " \(haystack) ".contains(" \(needle) ")
    }

    func isBlockedArtist(_ name: String) -> Bool {
        let n = Self.norm(name)
        return all().contains { $0.kind == .artist && Self.containsPhrase(n, Self.norm($0.text)) }
    }

    /// Reason string if the song is blocked, else nil.
    func reason(for song: Song) -> String? {
        let artist = Self.norm(song.artistName)
        let title = Self.norm(song.title)
        let album = Self.norm(song.albumTitle ?? "")
        for e in all() {
            let t = Self.norm(e.text)
            switch e.kind {
            case .artist: if Self.containsPhrase(artist, t) { return "blocked artist \(e.text)" }
            case .song:
                guard title == t else { continue }
                if let a = e.artist, !Self.containsPhrase(artist, Self.norm(a)) { continue }
                return "blocked song \(e.display)"
            case .album: if album == t { return "blocked album \(e.text)" }
            }
        }
        return nil
    }
}
