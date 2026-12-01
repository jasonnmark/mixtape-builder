import Foundation
import FoundationModels

/// Turns spoken text into a MixRequest. Cloud model → on-device model → rules.
struct RequestParser {
    enum Engine: String { case privateCloud = "Private Cloud Compute", onDevice = "On-device", rules = "Rules" }

    struct Outcome { let request: MixRequest; let engine: Engine }

    static let instructions = """
    You convert a spoken music request into structured fields.
    Copy COMPLETE artist names exactly as spoken; do not shorten or correct spelling. Catalog resolution handles spelling.
    Preserve band names containing punctuation: Earth, Wind & Fire is ONE artist.
    'make me a mix tape' is an instruction, not an artist. 'songs by Tape' names Tape.
    Put artist names after 'no', 'without', or 'exclude' in excludedArtists, not seedArtists.
    A genre or style after 'no', 'without', 'not too much' ('no country music') goes in excludedGenres, never excludedArtists or genres.
    Song titles named as examples ('songs like Wagon Wheel', 'include Country Roads') go in seedSongs, never seedArtists. If spoken as 'X by Y', write 'X by Y'.
    A name after 'artists like', 'bands like', or 'songs by' is an artist, even when a song shares that name.
    A describing word before 'songs' is not a title: 'faster songs by Linkin Park', 'Linkin Park's faster songs', 'some upbeat Beatles songs' make the band a seedArtist and add {artist, quality} to artistQualities ('faster', 'upbeat'); seedSongs and moods stay empty.
    'X and the Y' is ONE band (Amyl and the Sniffers, Florence and the Machine); never split it.
    'artists like A, B, and C' makes all three seeds and includeSimilar true.
    'similar', 'like them', 'and artists like that' means includeSimilar = true.
    'the 60s', 'sixties', '1970s' become decades [1960], [1970].
    'on the living room', 'in the kitchen', 'on the HomePod' means destination is that room or speaker name; otherwise destination is empty.
    Only fill a field if the listener literally said it. Leave decades, genres, moods, and destination EMPTY unless spoken.
    Never infer a genre or era from an artist's style. Never add a destination that was not spoken.
    title is a short, fun playlist name based on the request; never just 'Mixtape', 'Mix' or 'Playlist'.
    """

    @concurrent func parse(_ text: String, preferCloud: Bool) async -> Outcome {
        if preferCloud, let r = await parseWithCloud(text) { return Outcome(request: r, engine: .privateCloud) }
        if let r = await parseOnDevice(text) { return Outcome(request: r, engine: .onDevice) }
        return Outcome(request: RulesParser.parse(text), engine: .rules)
    }

    /// Touching PrivateCloudComputeLanguageModel without the entitlement is a fatal error.
    static var cloudEntitled: Bool {
        #if PCC_ENTITLED
        true
        #else
        false
        #endif
    }

    /// Explicit backend for comparisons: never conceal a failure with a fallback.
    @concurrent func testParse(_ text: String, engine: Engine) async throws -> Outcome {
        if engine == .rules { return Outcome(request: RulesParser.parse(text), engine: .rules) }
        try Task.checkCancellation()
        let result = engine == .onDevice ? await parseOnDevice(text) : await parseWithCloud(text)
        try Task.checkCancellation()
        guard let result else { throw CocoaError(.featureUnsupported) }
        return Outcome(request: result, engine: engine)
    }

    private func parseWithCloud(_ text: String) async -> MixRequest? {
        #if PCC_ENTITLED
        let model = PrivateCloudComputeLanguageModel()
        guard model.isAvailable else {
            log("Cloud model unavailable: \(model.availability)")
            return nil
        }
        do {
            let session = LanguageModelSession(model: model, dynamicInstructions: Instructions(Self.instructions))
            let prompt = "Request: \"\(NameClarifier.softened(text))\"", started = Date()
            AILog.request("Read the request", engine: Engine.privateCloud.rawValue, instructions: Self.instructions, prompt: prompt)
            let response = try await session.respond(to: prompt, generating: MixRequest.self,
                                                     options: GenerationOptions(samplingMode: .greedy))
            AILog.response("Read the request", engine: Engine.privateCloud.rawValue,
                           seconds: Date().timeIntervalSince(started), answer: response.content)
            return sanitize(response.content, original: text)
        } catch {
            AILog.failure("Read the request", engine: Engine.privateCloud.rawValue, error: error)
            return nil
        }
        #else
        return nil
        #endif
    }

    private func parseOnDevice(_ text: String) async -> MixRequest? {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else {
            log("On-device model unavailable: \(model.availability)")
            return nil
        }
        do {
            let session = LanguageModelSession(model: model, instructions: Self.instructions)
            let prompt = "Request: \"\(NameClarifier.softened(text))\"", started = Date()
            AILog.request("Read the request", engine: Engine.onDevice.rawValue, instructions: Self.instructions, prompt: prompt)
            let response = try await session.respond(to: prompt, generating: MixRequest.self,
                                                     options: GenerationOptions(samplingMode: .greedy))
            AILog.response("Read the request", engine: Engine.onDevice.rawValue,
                           seconds: Date().timeIntervalSince(started), answer: response.content)
            return sanitize(response.content, original: text)
        } catch {
            AILog.failure("Read the request", engine: Engine.onDevice.rawValue, error: error)
            return nil
        }
    }

    /// Drop anything the model invented: every field must be traceable to the spoken text.
    private func sanitize(_ r: MixRequest, original: String) -> MixRequest {
        var out = r
        let rules = RulesParser.parse(original)
        let spoken = Self.normalize(original)

        // "Linkin Park's faster songs": the rules parser's "Linkin Park'S Faster" must not win.
        let qualified = Set(out.artistQualities.map { ArtistIdentity.normalize($0.artist) })
        // Keep extraction verbatim even if the model corrected a dictation typo.
        out.seedArtists = out.seedArtists.map { name in
            if qualified.contains(ArtistIdentity.normalize(name)) { return name }
            if let match = rules.seedArtists.first(where: { ArtistIdentity.isSpellingVariant(name, $0) }) { return match }
            let completions = rules.seedArtists.filter { ArtistIdentity.normalize($0).hasPrefix(ArtistIdentity.normalize(name) + " ") }
            return completions.count == 1 ? completions[0] : name
        }
        out.seedArtists = out.seedArtists.filter { name in
            Self.mentioned(name, in: spoken) &&
            !(ArtistIdentity.normalize(name) == "tape" && !rules.seedArtists.contains { ArtistIdentity.normalize($0) == "tape" }) &&
            (qualified.contains(ArtistIdentity.normalize(name)) || !rules.seedArtists.contains {
                ArtistIdentity.normalize($0).hasPrefix(ArtistIdentity.normalize(name) + " ")
            })
        }
        out.excludedArtists = Array(Set(rules.excludedArtists + out.excludedArtists.filter { Self.mentioned($0, in: spoken) })).sorted()
        out.seedArtists.removeAll { name in out.excludedArtists.contains { ArtistIdentity.normalize($0) == ArtistIdentity.normalize(name) } }
        out.genres = out.genres.filter { Self.mentioned($0, in: spoken) }
        out.moods = out.moods.filter { Self.mentioned($0, in: spoken) }
        // "No country music" is a style, not an artist called Country Music.
        let styles = out.excludedArtists.filter { GenreGate.isGenre(Self.genreWord($0)) }
        out.excludedArtists.removeAll { styles.contains($0) }
        // "No Kid Rock" names an artist; it does not rule out rock.
        let modelNames = (out.seedArtists + out.seedSongs + out.excludedArtists).map(Self.normalize)
        let ruleStyles = rules.excludedGenres.filter { g in
            !modelNames.contains { (" " + $0 + " ").contains(" " + Self.normalize(g) + " ") }
        }
        out.excludedGenres = Array(Set((out.excludedGenres + styles + ruleStyles)
            .map { GenreGate.knownGenre(in: Self.genreWord($0)) }
            .filter { !$0.isEmpty && Self.mentioned($0, in: spoken) })).sorted()
        out.genres.removeAll { g in out.excludedGenres.contains { Self.genreWord($0) == Self.genreWord(g) } }
        // A spoken holiday word must survive, or the holiday filter removes the whole tape.
        if !HolidayFilter.requested(out), let word = HolidayFilter.askWords.first(where: { (" " + spoken + " ").contains(" " + $0 + " ") }) {
            out.moods.append(word)
        }
        out.seedSongs = out.seedSongs.filter { Self.mentioned($0, in: spoken) }
        // Listed as both: the artist reading wins ("Billie Eilish").
        out.seedSongs.removeAll { s in out.seedArtists.contains { ArtistIdentity.normalize($0) == ArtistIdentity.normalize(s) } }
        // Numbers and eras come from the deterministic parser only.
        out.decades = rules.decades
        out.songCount = rules.songCount
        out.wantsHits = out.wantsHits && rules.wantsHits
        out.isApproximate = rules.isApproximate
        // A genre or mood word is never an artist name.
        let banned = Set(RulesParser.genreWords + RulesParser.moodWords)
        out.seedArtists = out.seedArtists.filter { !banned.contains($0.lowercased().trimmingCharacters(in: .whitespaces)) }
        // Destination must be spoken word-for-word.
        if !out.destination.isEmpty, !Self.mentioned(out.destination, in: spoken, exact: true) { out.destination = "" }
        if out.destination.isEmpty { out.destination = rules.destination }
        out.includeSimilar = rules.includeSimilar || (out.includeSimilar && (spoken.contains("similar") || spoken.contains("like")))

        // A describing word must be spoken and belong to a kept artist.
        out.artistQualities = out.artistQualities.compactMap { q in
            guard Self.mentioned(q.quality, in: spoken, exact: true),
                  let a = out.seedArtists.first(where: {
                      ArtistIdentity.normalize($0) == ArtistIdentity.normalize(q.artist) || ArtistIdentity.isSpellingVariant($0, q.artist)
                  }) else { return nil }
            return ArtistQuality(artist: a, quality: q.quality)
        }

        if out.isEmpty { out = rules }
        if out.title.trimmingCharacters(in: .whitespaces).isEmpty { out.title = rules.title }
        return out
    }

    private static func normalize(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: #"[^a-z0-9 ]"#, with: "", options: .regularExpression)
    }

    /// "Country music" → "country".
    static func genreWord(_ phrase: String) -> String {
        phrase.lowercased().replacingOccurrences(of: #"\s+(music|songs|stuff|tunes)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static let stopWords: Set<String> = ["the", "and", "of", "a", "an", "by"]

    /// True if the phrase was spoken: short phrases must match fully,
    /// longer ones need at least half their real words.
    private static func mentioned(_ phrase: String, in spoken: String, exact: Bool = false) -> Bool {
        let words = normalize(phrase).split(separator: " ").map(String.init).filter { !$0.isEmpty && !stopWords.contains($0) }
        guard !words.isEmpty else { return false }
        let spokenWords = Set(spoken.split(separator: " ").map(String.init))
        let hits = words.filter { spokenWords.contains($0) }.count
        if exact || words.count <= 2 { return hits == words.count }
        return hits * 2 >= words.count
    }
}

/// Deterministic fallback parser.
enum RulesParser {
    static let genreWords = ["hip hop", "hip-hop", "rap", "rock", "pop", "jazz", "blues", "country", "metal", "punk",
                             "disco", "funk", "soul", "r&b", "reggae", "electronic", "edm", "house", "techno",
                             "classical", "acoustic", "folk", "indie", "alternative", "grunge", "motown", "ska", "latin"]
    static let moodWords = ["chill", "workout", "party", "focus", "sleep", "happy", "sad", "upbeat", "mellow",
                            "energetic", "high energy", "energy", "relaxing", "driving", "dinner", "cooking"]
    static let decadeWords: [String: Int] = ["fifties": 1950, "sixties": 1960, "seventies": 1970, "eighties": 1980,
                                             "nineties": 1990, "two thousands": 2000, "aughts": 2000, "twenty tens": 2010]

    /// Whole-word, case-insensitive containment.
    static func hasWord(_ text: String, _ phrase: String) -> Bool {
        let esc = NSRegularExpression.escapedPattern(for: phrase)
        return text.range(of: #"(?<![a-z0-9])"# + esc + #"(?![a-z0-9])"#, options: .regularExpression) != nil
    }

    static func stripWord(_ text: String, _ phrase: String) -> String {
        let esc = NSRegularExpression.escapedPattern(for: phrase)
        return text.replacingOccurrences(of: #"(?<![a-z0-9])"# + esc + #"(?![a-z0-9])"#, with: " ", options: .regularExpression)
    }

    static func parse(_ raw: String) -> MixRequest {
        var text = raw.lowercased()
            .replacingOccurrences(of: "hey siri", with: "")
            .replacingOccurrences(of: #"^\s*play\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Dictation adds sentence breaks ("MIA. An artist…"); they separate names.
        // Titles and initials ("Dr. Dre", "M.I.A.") keep their period.
        text = text.replacingOccurrences(of: #"(?<![a-z0-9])(mr|mrs|ms|dr|st|jr|sr|vs|[a-z])\.(?=\s)"#,
                                          with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"[.!?;]+(?=\s|$)"#, with: ",", options: .regularExpression)

        var excluded: [String] = []
        // "No country" rules out a style; other "no X" may be a band (No Doubt).
        var excludedGenres: [String] = []
        for g in genreWords.sorted(by: { $0.count > $1.count }) {
            let pattern = #"(?<![a-z0-9])(?:no|without|not too much|too much|not a lot of)\s+"#
                + NSRegularExpression.escapedPattern(for: g) + #"(?:\s+(?:music|songs|stuff))?(?![a-z0-9])"#
            if let r = text.range(of: pattern, options: .regularExpression) {
                excludedGenres.append(g)
                text.replaceSubrange(r, with: ",")
            }
        }
        if let range = text.range(of: #"\b(?:but no|but not|without|excluding|exclude)\s+(.+)$"#, options: .regularExpression) {
            let phrase = String(text[range]).replacingOccurrences(of: #"^(?:but no|but not|without|excluding|exclude)\s+"#, with: "", options: .regularExpression)
            excluded = parse("songs by " + phrase).seedArtists
            text.removeSubrange(range)
        }
        // Protect known punctuation-bearing names before generic separator handling.
        let protectedNames = ["earth, wind & fire": "earthwindfiretoken", "earth wind and fire": "earthwindfiretoken", "earth wind & fire": "earthwindfiretoken"]
        for (name, token) in protectedNames { text = text.replacingOccurrences(of: name, with: token) }

        // Destination: trailing "on/in the <room>". Playback words are never rooms.
        var destination = ""
        if let m = text.range(of: #"\b(?:on|in|to) (?:the |my )?([a-z ]+?)(?: speakers?| homepods?)?$"#, options: .regularExpression) {
            let phrase = String(text[m])
            let room = phrase
                .replacingOccurrences(of: #"^(?:on|in|to) (?:the |my )?"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?: speakers?| homepods?)$"#, with: "", options: .regularExpression)
            let notRooms = ["shuffle", "repeat", "order", "background", "loop", "radio", "random", "a row"]
            let isDecade = room.range(of: #"\d0s?$"#, options: .regularExpression) != nil || decadeWords.keys.contains(where: { room.contains($0) })
            if notRooms.contains(where: { hasWord(room, $0) }) {
                text.removeSubrange(m)                  // "on shuffle" is not an artist either
            } else if !isDecade {
                destination = room.capitalized
                text.removeSubrange(m)
            }
        }

        let includeSimilar = ["similar", "like them", "like that", "like these", "like this", "related", "something like", "bands like", "artists like", "music like"]
            .contains(where: { hasWord(text, $0) })
        let wantsHits = ["hits", "top songs", "top 40", "best of", "greatest", "popular"].contains(where: { hasWord(text, $0) })
        let isApproximate = ["somewhat", "kind of", "sort of", "kinda", "sorta", "ish", "sounding", "sound like",
                             "vibe", "vibes", "adjacent", "flavored", "flavoured", "esque", "leaning"]
            .contains(where: { hasWord(text, $0) })

        var decades: [Int] = []
        for (w, d) in decadeWords where hasWord(text, w) { decades.append(d) }
        if let regex = try? NSRegularExpression(pattern: #"\b(19|20)?(\d0)'?s\b|\b(19|20)(\d)0\b"#) {
            for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let r2 = Range(m.range(at: 2), in: text), let two = Int(text[r2]) {
                    var century = 1900
                    if let r1 = Range(m.range(at: 1), in: text), let c = Int(text[r1]) { century = c * 100 }
                    else if two <= 20 { century = 2000 }
                    decades.append(century + two)
                } else if let r3 = Range(m.range(at: 3), in: text), let r4 = Range(m.range(at: 4), in: text),
                          let c = Int(text[r3]), let d = Int(text[r4]) {
                    decades.append(c * 100 + d * 10)   // "2010" → 2010s
                }
            }
        }
        decades = Array(Set(decades)).sorted()

        var songCount = 0
        if let m = text.range(of: #"\b(\d{1,3}) songs?\b"#, options: .regularExpression),
           let n = Int(text[m].split(separator: " ").first ?? "") { songCount = n }

        let genres = genreWords.filter { hasWord(text, $0) }
        let moods = moodWords.filter { hasWord(text, $0) }

        // Artists: strip known phrases (whole words), then split on separators.
        var artistText = text
        let phrases = ["top songs", "top 40", "songs by", "music by", "tracks by", "stuff by", "songs from", "music from", "songs of",
                       "and similar artists", "and similar", "similar artists", "and artists like that", "artists like that",
                       "and bands like them", "bands like them", "bands like that", "like them", "like that", "like these",
                       "like this", "something like", "sounds like", "some", "hits", "the best of", "best of", "greatest",
                       "popular", "for me", "please", "a mix of", "mix of", "a mix", "mix", "a playlist of", "playlist",
                       "mixtape", "mix tape", "make me", "make", "give me", "i want", "i'd like", "that has", "that have",
                       "that sounds", "that sound", "sounds like", "sound like", "sounding", "something", "somewhat",
                       "kind of", "sort of", "kinda", "sorta", "a bit", "vibe", "vibes", "flavored", "flavoured",
                       "adjacent", "leaning", "esque", "like",
                       "with a similar", "with similar", "a similar", "similar", "energy level",
                       "an artist", "artist",
                       "for dinner", "for cooking", "for working out", "for a party", "for driving", "for sleep", "for focus",
                       "music", "songs", "tracks", "stuff", "bands", "artists", "it"]
        for w in phrases.sorted(by: { $0.count > $1.count }) { artistText = stripWord(artistText, w) }
        for d in decades { artistText = stripWord(artistText, "\(d)") }
        artistText = artistText.replacingOccurrences(of: #"\b(19|20)?\d0'?s\b"#, with: " ", options: .regularExpression)
        for w in decadeWords.keys { artistText = stripWord(artistText, w) }
        for g in genres { artistText = stripWord(artistText, g) }
        for m in moods { artistText = stripWord(artistText, m) }
        // Keep "X and the Y" / "X of the Y" together; split elsewhere.
        artistText = artistText.replacingOccurrences(of: #"\b(and|&) the\b"#, with: " AND_THE ", options: .regularExpression)
        artistText = artistText.replacingOccurrences(of: #"\bof the\b"#, with: " OF_THE ", options: .regularExpression)
        artistText = artistText.replacingOccurrences(of: #"\b(from|and|by|with|top|best|play|for|plus|\d+)\b"#, with: ",", options: .regularExpression)
        let artists = artistText
            .components(separatedBy: CharacterSet(charactersIn: ",&"))
            .map { $0.replacingOccurrences(of: "AND_THE", with: "and the").replacingOccurrences(of: "OF_THE", with: "of the") }
            .map { $0.replacingOccurrences(of: #"^\s*the\s+"#, with: "", options: .regularExpression) }
            .map { $0.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",;:!?'\" ")) }
            .filter { $0.count > 1 && !["an", "the", "some", "any"].contains($0) }
            .map { $0 == "earthwindfiretoken" ? "Earth, Wind & Fire" : $0.capitalized }

        var titleParts: [String] = []
        if !artists.isEmpty { titleParts.append(artists.prefix(2).joined(separator: " & ")) }
        if !decades.isEmpty { titleParts.append(decades.map { String(format: "%02ds", $0 % 100) }.joined(separator: " & ")) }
        if !genres.isEmpty { titleParts.append(genres.first!.capitalized) }
        if !moods.isEmpty { titleParts.append(moods.first!.capitalized) }
        if includeSimilar { titleParts.append("& Friends") }
        let title = titleParts.isEmpty ? "Mixtape" : titleParts.joined(separator: " ") + " Mix"

        return MixRequest(seedArtists: artists, includeSimilar: includeSimilar, excludedArtists: excluded,
                          excludedGenres: excludedGenres, decades: decades, genres: genres,
                          moods: moods, wantsHits: wantsHits, isApproximate: isApproximate, songCount: songCount,
                          destination: destination, title: title)
    }
}
