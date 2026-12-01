import Foundation
import FoundationModels

/// "Faster songs by Linkin Park": which of an artist's songs to prefer.
@Generable(description: "A describing word the listener put on one named artist's songs.")
struct ArtistQuality: Codable, Sendable, Equatable {
    @Guide(description: "The artist name exactly as written in seedArtists.")
    var artist: String
    @Guide(description: "The describing word or phrase as spoken, e.g. 'faster', 'early', 'sad'.")
    var quality: String
}

/// Structured intent parsed from a spoken request.
@Generable(description: "A music playlist request parsed from spoken text.")
struct MixRequest: Codable, Sendable {
    @Guide(description: "Artist or band names the listener explicitly asked for. Empty if none.")
    var seedArtists: [String]

    @Guide(description: "True if the listener asked for similar, related, or 'like these' artists.")
    var includeSimilar: Bool

    @Guide(description: "Artist names explicitly excluded, such as no PJ Harvey. Empty otherwise.")
    var excludedArtists: [String] = []

    @Guide(description: "Song titles the listener named as examples, such as 'songs like Wagon Wheel'. Write 'Title by Artist' if the artist was spoken. Empty if none.")
    var seedSongs: [String] = []

    @Guide(description: "Describing words put on a named artist's songs, e.g. 'faster songs by Linkin Park'. Empty otherwise.")
    var artistQualities: [ArtistQuality] = []

    @Guide(description: "Genres or styles the listener ruled out, such as 'no country'. Empty otherwise.")
    var excludedGenres: [String] = []

    @Guide(description: "Decades as four-digit start years, e.g. 1960 for 'the 60s'. Empty unless a decade was literally spoken.")
    var decades: [Int]

    @Guide(description: "Genres literally spoken, e.g. 'hip hop', 'disco'. Empty if none were spoken; never infer from artists.")
    var genres: [String]

    @Guide(description: "Mood or activity words, e.g. 'chill', 'workout'. Empty if none.")
    var moods: [String]

    @Guide(description: "True if the listener asked for hits, top songs, or best-of.")
    var wantsHits: Bool

    @Guide(description: "True if the listener hedged the style: somewhat, kind of, sort of, -ish, sounding, vibe.")
    var isApproximate: Bool

    @Guide(description: "Requested number of songs, or 0 if not stated.", .range(0...200))
    var songCount: Int

    @Guide(description: "Speaker or room name only if the listener literally said 'on/in the <room>'. Empty otherwise.")
    var destination: String

    @Guide(description: "A short playlist title, 2 to 5 words, describing the mix.")
    var title: String
}

extension MixRequest {
    /// Saved mixtapes must survive new fields being added, or history is lost.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seedArtists = (try? c.decode([String].self, forKey: .seedArtists)) ?? []
        excludedArtists = (try? c.decode([String].self, forKey: .excludedArtists)) ?? []
        seedSongs = (try? c.decode([String].self, forKey: .seedSongs)) ?? []
        artistQualities = (try? c.decode([ArtistQuality].self, forKey: .artistQualities)) ?? []
        excludedGenres = (try? c.decode([String].self, forKey: .excludedGenres)) ?? []
        includeSimilar = (try? c.decode(Bool.self, forKey: .includeSimilar)) ?? false
        decades = (try? c.decode([Int].self, forKey: .decades)) ?? []
        genres = (try? c.decode([String].self, forKey: .genres)) ?? []
        moods = (try? c.decode([String].self, forKey: .moods)) ?? []
        wantsHits = (try? c.decode(Bool.self, forKey: .wantsHits)) ?? false
        isApproximate = (try? c.decode(Bool.self, forKey: .isApproximate)) ?? false
        songCount = (try? c.decode(Int.self, forKey: .songCount)) ?? 0
        destination = (try? c.decode(String.self, forKey: .destination)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
    }
}

extension MixRequest {
    var effectiveSongCount: Int { songCount > 0 ? min(songCount, 200) : MixOptions.current.songCount }

    var isEmpty: Bool {
        seedArtists.isEmpty && seedSongs.isEmpty && decades.isEmpty && genres.isEmpty && moods.isEmpty
    }

    /// True when only named artists can supply songs.
    var artistsOnly: Bool {
        !seedArtists.isEmpty && !includeSimilar && seedSongs.isEmpty && decades.isEmpty && genres.isEmpty && moods.isEmpty
    }

    /// Model titles like "Mixtape" say nothing; name the tape after its contents.
    var readableTitle: String {
        let generic: Set<String> = ["", "mixtape", "mix tape", "mix", "playlist", "my mixtape", "my mix", "new mixtape"]
        guard generic.contains(ArtistIdentity.normalize(title)) else { return title }
        var names = seedArtists
        if names.isEmpty { names = seedSongs.map { NameResolver.baseTitle($0) } }
        if names.isEmpty { names = (moods + genres).map { $0.capitalized } }
        guard !names.isEmpty else { return "Mixtape" }
        let shown = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " +\(names.count - 3)" : "")
        return includeSimilar && !seedArtists.isEmpty ? shown + " & Friends" : shown
    }

    var summary: String {
        var parts: [String] = []
        if !seedArtists.isEmpty { parts.append(seedArtists.joined(separator: ", ")) }
        if !seedSongs.isEmpty { parts.append(seedSongs.map { "♪ \($0)" }.joined(separator: ", ")) }
        if includeSimilar { parts.append("+ similar") }
        if !decades.isEmpty { parts.append(decades.map { "\($0)s" }.joined(separator: "/")) }
        if !genres.isEmpty { parts.append(genres.joined(separator: ", ")) }
        if !moods.isEmpty { parts.append(moods.joined(separator: ", ")) }
        if !excludedGenres.isEmpty { parts.append("no " + excludedGenres.joined(separator: ", no ")) }
        if !destination.isEmpty { parts.append("→ \(destination)") }
        return parts.joined(separator: " · ")
    }
}
