import Foundation

/// Conservative full-name matching. One shared word is never enough.
enum ArtistIdentity {
    static func normalize(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .split(separator: " ").joined(separator: " ")
    }

    static func distance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs), b = Array(rhs)
        var previous = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var row = [i + 1]
            for (j, y) in b.enumerated() {
                row.append(min(row[j] + 1, previous[j + 1] + 1, previous[j] + (x == y ? 0 : 1)))
            }
            previous = row
        }
        return previous[b.count]
    }

    static func isSpellingVariant(_ lhs: String, _ rhs: String) -> Bool {
        let a = normalize(lhs), b = normalize(rhs)
        if a == b { return true }
        let aw = a.split(separator: " "), bw = b.split(separator: " ")
        guard aw.count >= 2, aw.count == bw.count, min(a.count, b.count) >= 8 else { return false }
        return zip(aw, bw).allSatisfy { distance(String($0), String($1)) <= 1 } && distance(a, b) <= 1
    }
}
