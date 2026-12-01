#if DEBUG
import Foundation
import MusicKit

/// Sample review data for simulator screenshots (no Apple Music there).
enum ReviewDemo {
    static var prepared: PreparedMix {
        let text = "Metallica, Iron Maiden and Linkin Park. Faster songs only from Linkin Park. Add The Trooper and Hail Storm. Fast, aggressive metal. Leave out Slayer."
        let request = MixRequest(seedArtists: ["Metallica", "Iron Maiden", "Linkin Park"], includeSimilar: true,
                                 excludedArtists: ["Slayer"], seedSongs: ["The Trooper"],
                                 artistQualities: [ArtistQuality(artist: "Linkin Park", quality: "faster")],
                                 decades: [], genres: ["metal"], moods: ["aggressive"], wantsHits: false,
                                 isApproximate: false, songCount: 30, destination: "", title: "After the Sirens")
        var p = PreparedMix(text: text, request: request, engine: "demo", options: MixOptions())
        p.names = [artist("Metallica", "3996865"), artist("Iron Maiden", "546381"), artist("Linkin Park", "148662"),
                   ResolvedName(heard: "Hail Storm", wanted: .artist, choices: [], pick: nil, confident: false)]
        return p
    }

    /// Sample tape for the liner; never saved.
    static var record: MixRecord {
        let p = prepared
        let labels = ["Metallica — One", "Iron Maiden — The Trooper (2015 Remaster)", "LINKIN PARK — Bleed It Out",
                      "Guns N' Roses — Welcome To The Jungle", "Slipknot — Duality", "Megadeth — Angry Again",
                      "Papa Roach — Last Resort", "Slayer — Raining Blood", "Motörhead — Ace of Spades",
                      "Pantera — Walk", "System Of A Down — Chop Suey!"]
        return MixRecord(id: UUID(), date: Date(), requestText: "Metallica, Iron Maiden, faster songs from Linkin Park, and similar bands.",
                         request: p.request, playlistName: "After the Sirens", playlistID: nil, folder: "Mixtapes",
                         songIDs: labels.indices.map { "demo\($0)" }, songLabels: labels, modelUsed: "demo")
    }

    private static func artist(_ name: String, _ id: String) -> ResolvedName {
        let json = #"{"id":"\#(id)","type":"artists","attributes":{"name":"\#(name)","url":"https://music.apple.com"}}"#
        let a = try? JSONDecoder().decode(Artist.self, from: Data(json.utf8))
        let choice = a.map { NameChoice(kind: .artist, artist: $0, song: nil, similarity: 1, rank: 0) }
        return ResolvedName(heard: name, wanted: .artist, choices: choice.map { [$0] } ?? [], pick: choice, confident: true)
    }
}
#endif
