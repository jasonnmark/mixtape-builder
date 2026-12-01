import Foundation
import MusicKit
import os

/// One built mixtape. Song catalog IDs allow recreation after deletion.
struct MixRecord: Codable, Identifiable, Sendable, Equatable {
    let id: UUID
    let date: Date
    let requestText: String
    let request: MixRequest
    var playlistName: String
    var playlistID: String?
    var folder: String?
    var songIDs: [String]
    var songLabels: [String]
    let modelUsed: String

    /// Songs per genre family, for the J-card stripe. Older records have none.
    var genreTally: [String: Int]? = nil
    /// Median release year, which sets how dark the stripe prints.
    var medianYear: Int? = nil
    /// Last edit, for iCloud merges. Older records have none.
    var updated: Date? = nil
    /// Dials used, so regenerate matches. Older records have none.
    var options: MixOptions? = nil

    /// Newest change wins when two devices disagree.
    var stamp: Date { updated ?? date }

    static func == (a: MixRecord, b: MixRecord) -> Bool { a.id == b.id && a.playlistID == b.playlistID && a.playlistName == b.playlistName && a.songIDs == b.songIDs }
}

/// JSON-file history of every mixtape built. Shared by app and intent.
final class MixHistory: Sendable {
    static let shared = MixHistory()

    private let lock = OSAllocatedUnfairLock<[MixRecord]?>(initialState: nil)
    /// Deleted record IDs and when, so iCloud does not bring them back.
    private let tombs = OSAllocatedUnfairLock<[String: Date]>(initialState: MixHistory.loadTombstones())
    private static let tombKey = "mixtape.history.deleted"

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MixtapeBuilder", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    /// Saved history exists but will not decode: never write over it.
    private let unreadable = OSAllocatedUnfairLock(initialState: false)
    private var isUnreadable: Bool { unreadable.withLock { $0 } }

    /// Newest first.
    func all() -> [MixRecord] {
        lock.withLock { state in
            if state == nil {
                if let data = try? Data(contentsOf: fileURL) {
                    if let list = try? JSONDecoder().decode([MixRecord].self, from: data) {
                        state = list
                    } else {
                        state = []
                        unreadable.withLock { $0 = true }
                    }
                } else {
                    state = []
                }
            }
            return state!.sorted { $0.date > $1.date }
        }
    }

    func add(_ r: MixRecord) { mutate { $0.append(r) } }

    func update(_ r: MixRecord) {
        var edited = r
        edited.updated = Date()
        let r = edited
        mutate { list in
            // A record deleted meanwhile stays deleted.
            if let i = list.firstIndex(where: { $0.id == r.id }) { list[i] = r }
        }
    }

    func remove(_ id: UUID) {
        let snapshot = tombs.withLock { t in
            t[id.uuidString] = Date()
            return t
        }
        Self.saveTombstones(snapshot)
        mutate { $0.removeAll { $0.id == id } }
    }

    func record(id: UUID) -> MixRecord? { all().first { $0.id == id } }

    private func mutate(_ body: @Sendable (inout [MixRecord]) -> Void) {
        _ = all()
        guard !isUnreadable else {
            log("Mixtape history could not be read; not saving changes (E302)")
            return
        }
        lock.withLock { state in
            var list = state ?? []
            body(&list)
            state = list
            if let d = try? JSONEncoder().encode(list) { try? d.write(to: fileURL, options: .atomic) }
        }
        Task { @MainActor in CloudSync.shared.schedulePush() }
    }

    // MARK: iCloud

    /// Newest first; CloudSync trims to fit iCloud's 1 MB cap. Nil while unreadable.
    func cloudSnapshot() -> (records: [MixRecord], deleted: [String: Date])? {
        let records = all()
        guard !isUnreadable else { return nil }
        let deleted = tombs.withLock { t in
            Dictionary(uniqueKeysWithValues: t.sorted { $0.value > $1.value }.prefix(1000).map { ($0.key, $0.value) })
        }
        return (records, deleted)
    }

    /// Adds or updates from another device; removes only what it deleted. True if anything changed.
    func merge(remote: [MixRecord], deleted: [String: Date]) -> Bool {
        _ = all()
        guard !isUnreadable else { return false }
        let (tomb, grew) = tombs.withLock { t in
            var grew = false
            for (k, v) in deleted where (t[k] ?? .distantPast) < v { t[k] = v; grew = true }
            return (t, grew)
        }
        if grew { Self.saveTombstones(tomb) }
        @Sendable func dead(_ r: MixRecord) -> Bool { (tomb[r.id.uuidString].map { $0 >= r.stamp }) ?? false }

        return lock.withLock { state in
            var byID = Dictionary((state ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.stamp >= b.stamp ? a : b })
            var changed = false
            for r in remote where !dead(r) {
                if let mine = byID[r.id] {
                    if r.stamp > mine.stamp { byID[r.id] = r; changed = true }
                } else {
                    byID[r.id] = r
                    changed = true
                }
            }
            for (id, r) in byID where dead(r) {
                byID[id] = nil
                changed = true
            }
            guard changed else { return false }
            let list = Array(byID.values)
            state = list
            if let d = try? JSONEncoder().encode(list) { try? d.write(to: fileURL, options: .atomic) }
            return true
        }
    }

    private static func loadTombstones() -> [String: Date] {
        UserDefaults.standard.data(forKey: tombKey)
            .flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
    }

    private static func saveTombstones(_ t: [String: Date]) {
        if let d = try? JSONEncoder().encode(t) { UserDefaults.standard.set(d, forKey: tombKey) }
    }

    // MARK: Library checks

    /// Which of these library playlist IDs still exist.
    @concurrent static func existingPlaylistIDs(_ ids: [String]) async -> Set<String> {
        guard !ids.isEmpty else { return [] }
        var req = MusicLibraryRequest<Playlist>()
        req.filter(matching: \.id, memberOf: ids.map { MusicItemID($0) })
        req.limit = ids.count
        do {
            let resp = try await req.response()
            return Set(resp.items.map { $0.id.rawValue })
        } catch {
            log("Playlist existence check failed: \(error.localizedDescription)")
            return Set(ids) // don't offer Recreate on a transient failure
        }
    }

    static func libraryPlaylist(id: String) async -> Playlist? {
        var req = MusicLibraryRequest<Playlist>()
        req.filter(matching: \.id, equalTo: MusicItemID(id))
        return try? await req.response().items.first
    }

    /// Catalog songs for stored IDs, in stored order.
    @concurrent static func songs(for ids: [String]) async -> [Song] {
        var byID: [String: Song] = [:]
        for chunk in stride(from: 0, to: ids.count, by: 100).map({ Array(ids[$0..<min($0 + 100, ids.count)]) }) {
            let req = MusicCatalogResourceRequest<Song>(matching: \.id, memberOf: chunk.map { MusicItemID($0) })
            if let resp = try? await req.response() {
                for s in resp.items { byID[s.id.rawValue] = s }
            }
        }
        return ids.compactMap { byID[$0] }
    }
}
