import Foundation
import Observation

/// In-app progress log shared by the UI and the intent. Persisted so Siri runs are visible later.
@MainActor
@Observable
final class MixLog {
    static let shared = MixLog()

    struct Line: Identifiable, Codable {
        var id = UUID()
        var time = Date()
        let text: String
    }

    private(set) var lines: [Line] = []
    nonisolated private static let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MixtapeBuilder", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("log.json")
    }()

    private init() {
        if let d = try? Data(contentsOf: Self.fileURL), let saved = try? JSONDecoder().decode([Line].self, from: d) {
            lines = saved
        }
    }

    func add(_ text: String) {
        // ISO-style stamp so editors colour it as a log.
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        lines.append(Line(text: "\(f.string(from: Date())) \(text)"))
        if lines.count > 1500 { lines.removeFirst(lines.count - 1500) }
        schedulePersist()
    }

    func clear() { lines.removeAll(); schedulePersist() }

    private var persistTask: Task<Void, Never>?

    /// Coalesce bursts of log lines into one write.
    private func schedulePersist() {
        persistTask?.cancel()
        let snapshot = lines
        let url = Self.fileURL
        persistTask = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let d = try? JSONEncoder().encode(snapshot) else { return }
            try? d.write(to: url, options: .atomic)
        }
    }
}

/// AI exchanges, tagged and written as JSON so a log viewer colours them.
enum AILog {
    static func request(_ step: String, engine: String, instructions: String, prompt: String) {
        log("[DEBUG] AI REQUEST → \(engine) · \(step)\n" + json(["instructions": instructions, "prompt": prompt]))
    }
    static func response(_ step: String, engine: String, seconds: Double, answer: some Encodable) {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        let body = (try? e.encode(answer)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"(not encodable)\""
        log("[INFO] AI RESPONSE ← \(engine) · \(step) · \(String(format: "%.1f", seconds)) s\n" + body)
    }
    static func failure(_ step: String, engine: String, error: any Error) {
        log("[ERROR] AI FAILED ✗ \(engine) · \(step): \"\(error.localizedDescription)\"")
    }
    private static func json(_ fields: [String: String]) -> String {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(fields)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

/// Set while a trial run must not repeat its log lines.
enum LogMute { @TaskLocal static var on = false }

func log(_ text: String) {
    if LogMute.on { return }
    if let trace = DebugContext.trace { trace.append(text); return }
    print("🎵 \(text)")
    Task { @MainActor in MixLog.shared.add(text) }
}
