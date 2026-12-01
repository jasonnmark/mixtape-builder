import Foundation
import MusicKit
import Observation

@MainActor @Observable
final class TestLabStore {
    var cases: [LabCase] = []
    var runs: [LabRun] = []
    var running = false
    var progress = ""
    var persistenceError: String?
    private struct Archive: Codable { var cases: [LabCase]; var runs: [LabRun]; var suiteVersion: Int? = nil }
    private let url: URL

    init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MixtapeBuilder")
        url = directory.appendingPathComponent("test-lab-v1.json")
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                let saved = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: url))
                cases = saved.cases; runs = saved.runs
                if (saved.suiteVersion ?? 1) < LabCase.suiteVersion {
                    cases = LabCase.upgrading(cases)
                    save()
                }
            } catch { persistenceError = "Could not read saved tests: \(error.localizedDescription)" }
        } else { cases = LabCase.fixtures }
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Archive(cases: cases, runs: runs, suiteVersion: LabCase.suiteVersion)).write(to: url, options: .atomic)
            persistenceError = nil
        } catch { persistenceError = error.localizedDescription }
    }

    func upsert(_ test: LabCase) {
        if let index = cases.firstIndex(where: { $0.id == test.id }) { cases[index] = test }
        else { cases.append(test) }
        save()
    }

    var casesReport: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(data: (try? encoder.encode(cases)) ?? Data(), encoding: .utf8) ?? "[]"
    }
    func importCases(_ text: String) {
        do {
            let incoming = try JSONDecoder().decode([LabCase].self, from: Data(text.utf8))
            guard incoming.count <= 200, incoming.allSatisfy({ !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.text.count < 4000 }) else { throw CocoaError(.fileReadCorruptFile) }
            for test in incoming {
                if let index = cases.firstIndex(where: { $0.id == test.id }) { cases[index] = test }
                else { cases.append(test) }
            }
            save()
        } catch { persistenceError = "Test import failed: \(error.localizedDescription)" }
    }
    var leaderboard: [String] {
        Dictionary(grouping: runs, by: { "\($0.backend.rawValue) · \($0.engine.rawValue)" }).map { label, results in
            let ratings = results.compactMap { ["Bad": 1, "Meh": 2, "Good": 3, "Great": 4][$0.playlistRating] }
            let checks = results.flatMap(\.checks)
            let average = ratings.isEmpty ? "unrated" : String(format: "%.1f/4", Double(ratings.reduce(0, +)) / Double(ratings.count))
            return "\(label): \(checks.filter(\.passed).count)/\(checks.count) checks; \(results.filter { $0.error != nil }.count) errors; playlist \(average) (\(ratings.count) ratings)"
        }.sorted()
    }

    var report: String { runs.map(\.report).joined(separator: "\n\n") }

    func run(_ tests: [LabCase], backend: LabBackend, engines: [DiscoveryEngine], catalog: Bool) async {
        guard !running else { return }
        running = true
        defer { running = false; progress = "" }
        for test in tests {
            for engine in engines {
                guard !Task.isCancelled else { return }
                progress = "\(backend.rawValue) · \(engine.rawValue): \(test.text)"
                let trace = DebugTrace()
                var result = LabRun(test: test, backend: backend, engine: engine)
                result.catalogRequested = catalog
                let start = Date()
                await DebugContext.$trace.withValue(trace) {
                    do {
                        let mixOptions = MixOptions.current
                        log("Options: \(mixOptions.summary)")
                        log("Options: greedy; engine \(engine.rawValue); full catalog \(catalog)")
                        let parsed = try await RequestParser().testParse(test.text, engine: backend.parserEngine)
                        let request = parsed.request
                        result.extractedRequest = request
                        log("Sanitized extraction: \(String(data: try JSONEncoder().encode(request), encoding: .utf8) ?? "")")
                        result.requestedCount = request.effectiveSongCount
                        result.checks = test.checks(for: request)
                        if let goals = test.listeningGoals { log("Listening goals (not automatically scored): \(goals)") }
                        try Task.checkCancellation()
                        guard catalog else { result.stage = "Extraction complete"; return }
                        result.stage = "Catalog authorization"
                        guard await MixPipeline.ensureAuthorized() else { throw MixError.notAuthorized }
                        result.stage = "Artist resolution"
                        var genres = request.genres
                        var resolved: [String] = []
                        var resolvedByName: [String: Artist] = [:]
                        for name in request.seedArtists {
                            try Task.checkCancellation()
                            if let artist = await CandidateBuilder().findArtist(named: name) {
                                resolved.append(artist.name)
                                resolvedByName[ArtistIdentity.normalize(name)] = artist
                                genres.append(contentsOf: artist.genreNames ?? [])
                                log("Artist evidence [\(artist.id)] \(artist.name): \(artist.genreNames ?? [])")
                            } else { log("Unresolved reference: \(name)") }
                        }
                        result.resolvedArtistNames = resolved
                        result.catalogGenres = Array(Set(genres)).sorted()
                        if test.expectationsEnabled && !test.resolvedArtists.isEmpty {
                            result.checks.append(LabCheck(field: "Resolved artists", expected: LabCase.values(test.resolvedArtists), actual: resolved))
                        }
                        log("Supported genre evidence: \(Array(Set(genres)).sorted()); explicit moods: \(request.moods)")
                        var candidates: [Candidate] = []
                        if engine != .descriptors {
                            result.stage = "Neighbor / explicit search"
                            candidates = await CandidateBuilder().gather(for: request, resolvedArtists: resolvedByName, options: mixOptions)
                        }
                        if engine != .neighbors {
                            result.stage = "Style planning"
                            let queries = try await StylePlanner().queries(genres: Array(Set(genres)).sorted(), moods: request.moods, backend: backend)
                            result.styleQueries = queries
                            var styleRequest = request
                            styleRequest.seedArtists = []
                            styleRequest.includeSimilar = false
                            styleRequest.genres = []
                            styleRequest.moods = queries
                            result.stage = "Descriptor search"
                            let styleCandidates = await CandidateBuilder().gather(for: styleRequest, options: mixOptions)
                            for candidate in styleCandidates {
                                if let index = candidates.firstIndex(where: { $0.id == candidate.id }) {
                                    candidates[index].evidence.append(contentsOf: candidate.evidence)
                                } else { candidates.append(candidate) }
                            }
                        }
                        try Task.checkCancellation()
                        result.candidateCount = candidates.count
                        result.retrievedCandidates = candidates.map {
                            LabTrack(id: $0.id.rawValue, artistID: $0.artistKey, artist: $0.artistName,
                                     title: $0.title, score: $0.score, source: $0.source.rawValue,
                                     reasons: $0.reasons + $0.evidence)
                        }
                        log("Candidates: \(candidates.map { "\($0.id)|\($0.artistName)|\($0.title)|\($0.evidence)" }.joined(separator: "\n"))")
                        result.stage = "Taste and selection"
                        let taste = await TasteProfile().signals(for: candidates)
                        try Task.checkCancellation()
                        let picked = Ranker().rank(candidates, signals: taste, request: request, options: mixOptions)
                        result.tracks = picked.map { LabTrack(id: $0.id.rawValue, artistID: $0.artistKey, artist: $0.artistName, title: $0.title, score: $0.score, source: $0.source.rawValue, reasons: $0.reasons + $0.evidence) }
                        let maxCount = result.maximumArtistCount
                        let cap = max(2, mixOptions.exactBudget(total: request.effectiveSongCount))
                        result.checks.append(LabCheck(field: "Artist cap", expected: ["true"], actual: [String(maxCount <= cap)]))
                        result.checks.append(LabCheck(field: "Unique track IDs", expected: [String(picked.count)], actual: [String(Set(picked.map(\.id)).count)]))
                        result.checks.append(LabCheck(field: "Requested count", expected: [String(request.effectiveSongCount)], actual: [String(picked.count)]))
                        result.stage = "Complete (draft only)"
                    } catch {
                        result.error = error is CancellationError ? "Cancelled" : error.localizedDescription
                        log("Failed at \(result.stage): \(result.error ?? "")")
                    }
                }
                result.trace = trace.lines
                result.seconds = Date().timeIntervalSince(start)
                runs.insert(result, at: 0)
                save()
            }
        }
    }
}
