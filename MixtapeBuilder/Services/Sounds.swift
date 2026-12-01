import AVFoundation
import Foundation

/// Bundled cue tones: start, thinking pings, done, error.
@MainActor
final class Sounds {
    static let shared = Sounds()
    enum Cue: String, Sendable { case start, think, done, error }

    private let bank = ToneBank()
    private var thinkingTask: Task<Void, Never>?

    private init() { bank.preload() }

    /// Plays a cue; returns when it has finished.
    func play(_ cue: Cue) async {
        let seconds = await bank.play(cue)
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    /// Soft ping every ~2.5 s until stopped.
    func startThinking() {
        stopThinking()
        thinkingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.play(.think)
                try? await Task.sleep(for: .milliseconds(2500))
            }
        }
    }

    func stopThinking() {
        thinkingTask?.cancel()
        thinkingTask = nil
        bank.stop(.think)
    }
}

/// AVAudioPlayer calls block on the audio server; keep them off main.
private final class ToneBank: @unchecked Sendable {
    private let queue = DispatchQueue(label: "mixtape.sounds", qos: .userInitiated)
    private var players: [Sounds.Cue: AVAudioPlayer] = [:]
    private var loaded = false

    func preload() { queue.async { self.load() } }

    /// Starts the cue; returns its length in seconds.
    func play(_ cue: Sounds.Cue) async -> TimeInterval {
        await withCheckedContinuation { cont in
            queue.async {
                self.load()
                guard let p = self.players[cue] else { cont.resume(returning: 0); return }
                p.currentTime = 0
                p.volume = cue == .think ? 0.5 : 0.9
                p.play()
                cont.resume(returning: p.duration)
            }
        }
    }

    func stop(_ cue: Sounds.Cue) { queue.async { self.players[cue]?.stop() } }

    /// Runs on `queue` only.
    private func load() {
        guard !loaded else { return }
        loaded = true
        for cue in [Sounds.Cue.start, .think, .done, .error] {
            if let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav"),
               let p = try? AVAudioPlayer(contentsOf: url) {
                p.prepareToPlay()
                players[cue] = p
            }
        }
    }
}
