import Foundation

extension Notification.Name {
    /// Posted on the main thread after iCloud changed local mixtapes or blocks.
    static let cloudSyncMerged = Notification.Name("mixtape.cloudSyncMerged")
}

/// Mirrors mixtapes, block list and settings through iCloud key-value storage.
/// Merges by ID; deletions travel as dated tombstones so they stay deleted.
@MainActor
final class CloudSync {
    static let shared = CloudSync()

    private let kvs = NSUbiquitousKeyValueStore.default
    private var started = false
    private var applyingRemote = false
    private var pushTask: Task<Void, Never>?

    /// Preferences that follow the user. Device-only keys stay out.
    static let settingKeys = [
        "mixtape.artistReach", "mixtape.familiarity", "mixtape.defaultSongCount", "mixtape.namedArtistSongs",
        "mix.options.v1", "mixtape.folderName", "mixtape.theme", "mixtape.preferCloud",
        "deck.controlsMaterial", "deck.mixtapesMaterial", "deck.stripePalette",
        "deck.labelMaterial", "deck.icon",
    ]

    nonisolated static let historyKey = "history.v1"
    nonisolated static let historyDeletedKey = "history.deleted.v1"
    nonisolated static let blocksKey = "blocks.v2"
    nonisolated static let blocksDeletedKey = "blocks.deleted.v2"
    private static let settingsPrefix = "settings."

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: kvs, queue: nil
        ) { note in
            let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            Task { @MainActor in
                if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
                    log("iCloud sync storage is full; older mixtapes stay on this device (E310)")
                }
                CloudSync.shared.pull()
            }
        }
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: nil
        ) { _ in Task { @MainActor in CloudSync.shared.pushSettings() } }
        kvs.synchronize()
        pull()
        schedulePush()
    }

    // MARK: Pull

    func pull() {
        applyingRemote = true
        defer { applyingRemote = false }

        let d = UserDefaults.standard
        for key in Self.settingKeys {
            guard let remote = kvs.object(forKey: Self.settingsPrefix + key) else { continue }
            if !Self.same(d.object(forKey: key), remote) { d.set(remote, forKey: key) }
        }

        var changed = false
        if let data = kvs.data(forKey: Self.historyKey).flatMap(Self.inflate),
           let remote = try? JSONDecoder().decode([MixRecord].self, from: data) {
            let deleted = Self.decodeTombstones(kvs.data(forKey: Self.historyDeletedKey))
            changed = MixHistory.shared.merge(remote: remote, deleted: deleted) || changed
        }
        if let data = kvs.data(forKey: Self.blocksKey),
           let remote = try? JSONDecoder().decode([BlockEntry].self, from: data) {
            let deleted = Self.decodeTombstones(kvs.data(forKey: Self.blocksDeletedKey))
            changed = BlockList.shared.merge(remote: remote, deleted: deleted) || changed
        }
        if changed { NotificationCenter.default.post(name: .cloudSyncMerged, object: nil) }
        // Each device writes whole values, so always send back the merged union.
        schedulePush()
    }

    // MARK: Push

    /// Coalesce bursts of edits into one upload.
    func schedulePush() {
        pushTask?.cancel()
        pushTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            await self.pushData()
        }
    }

    /// Encoding and compression run off the main thread; only the writes come back.
    private func pushData() async {
        let history = MixHistory.shared.cloudSnapshot()
        let blocks = BlockList.shared.cloudSnapshot()
        let payload = await Task.detached(priority: .utility) { () -> [String: Data] in
            var out: [String: Data] = [:]
            if let history {
                out[Self.historyKey] = Self.packHistory(history.records)
                out[Self.historyDeletedKey] = Self.encode(history.deleted)
            }
            if let blocks {
                out[Self.blocksKey] = Self.encode(blocks.entries)
                out[Self.blocksDeletedKey] = Self.encode(blocks.deleted)
            }
            return out
        }.value
        guard !Task.isCancelled else { return }
        // Identical bytes are never re-sent, so two devices settle instead of ping-ponging.
        for (key, data) in payload where kvs.data(forKey: key) != data {
            kvs.set(data, forKey: key)
        }
        pushSettings()
    }

    func pushSettings() {
        guard !applyingRemote else { return }
        let d = UserDefaults.standard
        for key in Self.settingKeys {
            guard let local = d.object(forKey: key) else { continue }
            if !Self.same(kvs.object(forKey: Self.settingsPrefix + key), local) {
                kvs.set(local, forKey: Self.settingsPrefix + key)
            }
        }
    }

    // MARK: Helpers

    /// iCloud's whole store is 1 MB; history gets at most this, newest first.
    nonisolated private static let historyBudget = 600_000

    /// Sorted keys: the same data must give the same bytes on every device.
    nonisolated private static func encode<T: Encodable>(_ value: T) -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return try? e.encode(value)
    }

    /// Newest first; trims the oldest until it fits the budget.
    nonisolated private static func packHistory(_ records: [MixRecord]) -> Data? {
        var keep = records
        while true {
            guard let json = encode(keep), let packed = deflate(json) else { return nil }
            if packed.count <= historyBudget || keep.count <= 1 { return packed }
            // Jump straight to roughly the right count instead of 10% steps.
            let ratio = Double(historyBudget) / Double(packed.count) * 0.95
            keep = Array(keep.prefix(max(1, min(keep.count - 1, Int(Double(keep.count) * ratio)))))
        }
    }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (x as NSObject, y as NSObject): x.isEqual(y)
        default: false
        }
    }

    /// iCloud key-value storage caps out at 1 MB; LZFSE keeps history well under.
    nonisolated private static func deflate(_ data: Data) -> Data? {
        try? (data as NSData).compressed(using: .lzfse) as Data
    }

    private static func inflate(_ data: Data) -> Data? {
        try? (data as NSData).decompressed(using: .lzfse) as Data
    }

    private static func decodeTombstones(_ data: Data?) -> [String: Date] {
        data.flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
    }
}
