import Foundation
import FoundationModels
import MusicKit

@Generable struct QualityPicks: Codable, Sendable {
    @Guide(description: "Line numbers of the songs that fit the describing word, best first.")
    var lines: [Int]
}

/// "Faster songs by Linkin Park": the AI picks which of the artist's songs fit.
struct QualityPicker {
    static let step = "Pick songs that fit a describing word"
    static let maxLines = 60
    /// Fewer fits than this: keep the artist's usual songs instead.
    static let minPicks = 3

    static let instructions = """
    You know music well. From one artist's songs, choose every song that fits the listener's describing word or vibe \
    (for example 'faster' means high tempo and intensity; 'early' means their first albums). \
    Return only line numbers from the list.
    """

    /// Songs that fit, in the AI's order; nil when it can't help or too few fit.
    @concurrent func pick(_ songs: [Song], artist: String, quality: String) async -> [Song]? {
        let lines = Array(songs.prefix(Self.maxLines))
        guard lines.count > Self.minPicks else { return nil }
        var prompt = "Artist: \(artist)\nDescribing word or vibe: \(quality)\nSongs (line | title | album | year):"
        for (i, s) in lines.enumerated() {
            let year = s.releaseDate.map { String(Calendar.current.component(.year, from: $0)) } ?? ""
            prompt += "\n\(i) | \(Self.clean(s.title)) | \(Self.clean(s.albumTitle ?? "")) | \(year)"
        }
        guard let r = await AIAsk.respond(Self.step, instructions: Self.instructions, prompt: prompt, as: QualityPicks.self)
        else { return nil }
        var seen = Set<Int>()
        let picked = r.lines.filter { lines.indices.contains($0) && seen.insert($0).inserted }.map { lines[$0] }
        guard picked.count >= Self.minPicks else {
            log("\(artist): only \(picked.count) '\(quality)' songs; using usual songs")
            return nil
        }
        log("\(artist): \(picked.count) '\(quality)' songs picked by AI")
        return picked
    }

    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
    }
}
