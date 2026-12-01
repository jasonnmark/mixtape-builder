import Foundation
import MusicKit
import os

/// General likes and dislikes ("grunge", "whiny vocals") for every tape.
struct TasteEntry: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case like, avoid }
    var id: String { "\(kind.rawValue):\(text.lowercased())" }
    let kind: Kind
    let text: String
    var added: Date? = nil

    static func == (a: TasteEntry, b: TasteEntry) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

final class TasteList: Sendable {
    static let shared = TasteList()
    private static let key = "mixtape.tasteList"
    private let lock = OSAllocatedUnfairLock<[TasteEntry]?>(initialState: nil)
    /// Saved list exists but will not decode: never write over it.
    private let unreadable = OSAllocatedUnfairLock(initialState: false)

    func all() -> [TasteEntry] {
        lock.withLock { s in
            if s == nil {
                if let data = UserDefaults.standard.data(forKey: Self.key) {
                    if let list = try? JSONDecoder().decode([TasteEntry].self, from: data) {
                        s = list
                    } else {
                        s = []
                        unreadable.withLock { $0 = true }
                    }
                } else {
                    s = []
                }
            }
            return s!.sorted { ($0.added ?? .distantPast) < ($1.added ?? .distantPast) }
        }
    }

    func add(_ kind: TasteEntry.Kind, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !BlockList.norm(t).isEmpty else { return }
        let e = TasteEntry(kind: kind, text: t, added: Date())
        // Same words can't be both liked and avoided; the newest wins.
        mutate { list in
            list.removeAll { BlockList.norm($0.text) == BlockList.norm(t) }
            list.append(e)
        }
    }

    func remove(_ id: String) { mutate { $0.removeAll { $0.id == id } } }

    private func mutate(_ body: @Sendable (inout [TasteEntry]) -> Void) {
        _ = all()
        guard !unreadable.withLock({ $0 }) else {
            log("Likes & dislikes list could not be read; not saving changes (E303)")
            return
        }
        let data: Data? = lock.withLock { s in
            var list = s ?? []
            body(&list)
            s = list
            return try? JSONEncoder().encode(list)
        }
        if let data { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    // MARK: Generation

    /// Dislikes the request itself doesn't ask for ("grunge" is dropped from "some grunge").
    func avoids(for requestText: String) -> [String] {
        let said = " \(BlockList.norm(requestText)) "
        return all().filter { $0.kind == .avoid && !said.contains(" \(BlockList.norm($0.text)) ") }.map(\.text)
    }

    func likes() -> [String] { all().filter { $0.kind == .like }.map(\.text) }

    /// Apple genre name matching a dislike, e.g. "Grunge"; nil when none.
    static func avoidedGenre(_ song: Song, avoids: [String]) -> String? {
        let wanted = avoids.map(BlockList.norm).filter { !$0.isEmpty }
        for g in song.genreNames {
            let n = " \(BlockList.norm(g)) "
            if wanted.contains(where: { n.contains(" \($0) ") }) { return g }
        }
        return nil
    }

    /// Vibe-check lines: dislikes are strong, likes only lean.
    static func criteria(avoids: [String], likes: [String], namedArtists: [String]) -> (strong: [String], light: [String]) {
        let spare = namedArtists.isEmpty ? "" : "; songs by \(namedArtists.joined(separator: ", ")) never clash with this"
        return (avoids.map { "Not \($0) (the listener dislikes \($0)\(spare))" },
                likes.map { "Leans \($0) (the listener likes \($0))" })
    }
}
