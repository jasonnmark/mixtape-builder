import Foundation
import FoundationModels
import MusicKit

@Generable struct SeasonalFlags {
    @Guide(description: "Line numbers of holiday or seasonal songs. Empty if none.")
    var holiday: [Int]
}

/// AI check for holiday songs the word filter misses.
struct HolidayScreen {
    static let step = "Screen holiday songs"
    static let maxLines = 80

    static let instructions = """
    You screen songs for an everyday playlist. Mark every song that is holiday or seasonal music: Christmas, Hanukkah and other winter-holiday songs, New Year's songs, carols, songs about Santa, and tracks from holiday albums. Do not mark a song only because its title has a word like holiday, winter, snow, gift or bells when it is not seasonal music. Return only the line numbers you mark.
    """

    /// IDs of songs the model flags as holiday music. Empty on any failure.
    @concurrent func flagged(_ candidates: [Candidate], preferCloud: Bool) async -> Set<MusicItemID> {
        let lines = Array(candidates.prefix(Self.maxLines))
        guard !lines.isEmpty else { return [] }
        let prompt = Self.prompt(for: lines)

        var reasons: [String] = []
        var flags: [Int]?
        if preferCloud {
            flags = await askCloud(prompt, reasons: &reasons)
        }
        if flags == nil {
            flags = await askOnDevice(prompt, reasons: &reasons)
        }
        guard let flags else {
            log("[WARN] Holiday check skipped: \(reasons.joined(separator: "; "))")
            return []
        }

        // Drop out-of-range and duplicate line numbers.
        var seen = Set<Int>(), hits: [Candidate] = []
        for n in flags where lines.indices.contains(n) && seen.insert(n).inserted {
            hits.append(lines[n])
        }
        let names = hits.map { "\($0.artistName) – \($0.title)" }.joined(separator: ", ")
        log("Holiday check flagged \(hits.count)" + (hits.isEmpty ? "" : ": \(names)"))
        return Set(hits.map(\.id))
    }

    static func prompt(for lines: [Candidate]) -> String {
        var out = "Songs (line | artist | title | album | year):"
        for (i, c) in lines.enumerated() {
            let year = c.year.map(String.init) ?? ""
            out += "\n\(i) | \(clean(c.artistName)) | \(clean(c.title)) | \(clean(c.song.albumTitle ?? "")) | \(year)"
        }
        return out
    }

    /// Pipes or newlines in names would break the columns.
    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
    }

    private func askCloud(_ prompt: String, reasons: inout [String]) async -> [Int]? {
        #if PCC_ENTITLED
        let model = PrivateCloudComputeLanguageModel()
        guard model.isAvailable else {
            reasons.append("cloud unavailable (\(model.availability))")
            return nil
        }
        let session = LanguageModelSession(model: model, dynamicInstructions: Instructions(Self.instructions))
        return await run(session, prompt: prompt, engine: RequestParser.Engine.privateCloud.rawValue, reasons: &reasons)
        #else
        reasons.append("cloud not entitled")
        return nil
        #endif
    }

    private func askOnDevice(_ prompt: String, reasons: inout [String]) async -> [Int]? {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else {
            reasons.append("on-device unavailable (\(model.availability))")
            return nil
        }
        let session = LanguageModelSession(model: model, instructions: Self.instructions)
        return await run(session, prompt: prompt, engine: RequestParser.Engine.onDevice.rawValue, reasons: &reasons)
    }

    private func run(_ session: LanguageModelSession, prompt: String, engine: String,
                     reasons: inout [String]) async -> [Int]? {
        let started = Date()
        AILog.request(Self.step, engine: engine, instructions: Self.instructions, prompt: prompt)
        do {
            let response = try await session.respond(to: prompt, generating: SeasonalFlags.self,
                                                     options: GenerationOptions(samplingMode: .greedy))
            AILog.response(Self.step, engine: engine, seconds: Date().timeIntervalSince(started),
                           answer: response.content.holiday)
            return response.content.holiday
        } catch {
            AILog.failure(Self.step, engine: engine, error: error)
            reasons.append("\(engine) failed (\(error.localizedDescription))")
            return nil
        }
    }
}
