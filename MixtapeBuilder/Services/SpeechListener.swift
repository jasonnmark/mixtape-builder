import Foundation
import Speech
import AVFoundation
import AudioToolbox
import CoreMedia
import Observation
import UIKit

/// On-device voice capture (SpeechAnalyzer). Stops after a pause in speech.
@MainActor
@Observable
final class SpeechListener {
    enum State: Equatable { case idle, starting, listening, finished, failed(String) }

    private(set) var state: State = .idle
    private(set) var transcript = ""
    private(set) var level: Float = 0
    /// What the overlay shows while starting ("Downloading speech model 42%").
    private(set) var statusText = ""

    var pauseSeconds: Double = 2.5
    var maxSeconds: Double = 45
    /// Manual mode safety cap; Stop normally ends it.
    var manualMaxSeconds: Double = 600

    var isBusy: Bool { state == .starting || state == .listening }

    private let capture = AudioCapture()
    private var generation = 0
    private var finalizedText = ""
    private var volatileText = ""
    private var doneSignal: CheckedContinuation<Void, Never>?
    private var silenceTimer: Task<Void, Never>?
    private var maxTimer: Task<Void, Never>?
    private var cancelled = false
    /// Manual mode: no pause timeout; ends on stopNow/cancel.
    private var manual = false
    private var stopRequested = false
    /// Model download in flight, so Cancel can abort the startup phase.
    private var modelTask: Task<Void, any Error>?
    private var activeAnalyzer: SpeechAnalyzer?
    private var activeInput: AsyncStream<AnalyzerInput>.Continuation?
    private var interruptionObserver: (any NSObjectProtocol)?

    init() {
        // A call or Siri taking the mic ends the session instead of a 20 s wait.
        // iOS 27 replaced the interruption notification. The old "began" meant
        // another app took the audio: system-sourced, with an interruption
        // context. Source alone would also catch a media services reset.
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: .main) { [weak self] note in
            guard let context = note.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext,
                  context.source == .system, context.interruptionContext != nil else { return }
            Task { @MainActor in
                guard let self, self.isBusy else { return }
                log("Audio interrupted")
                if self.transcript.isEmpty { self.cancel() } else { self.stopNow() }
            }
        }
    }

    /// Isolated so it can read the main-actor token it is unregistering.
    isolated deinit {
        if let o = interruptionObserver { NotificationCenter.default.removeObserver(o) }
    }
    private var lastVolatileEnd: CMTime = .zero

    struct ListenError: LocalizedError { let msg: String; var errorDescription: String? { msg } }

    /// Listens once and returns what was said ("" if nothing / cancelled).
    /// manual: no pause timeout; ends on stopNow(), cancel() or error.
    func listen(manual: Bool = false) async -> String {
        guard !isBusy else { return "" }
        generation += 1
        let gen = generation
        cancelled = false
        self.manual = manual
        stopRequested = false
        state = .starting
        statusText = "Checking microphone…"
        transcript = ""; finalizedText = ""; volatileText = ""; level = 0; lastVolatileEnd = .zero

        guard await AVAudioApplication.requestRecordPermission() else {
            state = .failed("Microphone access denied. Enable it in Settings → Mixtape. (E410)")
            return ""
        }
        guard gen == generation, !cancelled else { state = .idle; return "" }

        do {
            let (available, locale) = await Task.detached {
                (SpeechTranscriber.isAvailable,
                 await SpeechTranscriber.supportedLocale(equivalentTo: .current) ?? Locale(identifier: "en_US"))
            }.value
            guard available else { throw ListenError(msg: "Speech recognition isn't available on this device. (E412)") }
            guard gen == generation, !cancelled else { state = .idle; statusText = ""; return "" }
            let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)

            statusText = "Loading speech model…"
            if let warm = Self.prewarmTask { _ = try? await warm.value }   // join the launch download
            let dl = Task { [weak self] in
                try await Self.ensureModel(for: transcriber, locale: locale) { pct in
                    self?.statusText = "Downloading speech model \(pct)%"
                }
            }
            modelTask = dl
            try await dl.value
            modelTask = nil
            guard gen == generation, !cancelled else { state = .idle; statusText = ""; return "" }

            statusText = "Starting microphone…"
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            activeAnalyzer = analyzer
            nonisolated(unsafe) let converter = try await AnalyzerInputConverter.converter(compatibleWith: [transcriber])
            try await AudioSessions.configure()
            guard gen == generation, !cancelled else { state = .idle; statusText = ""; return "" }

            let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
            activeInput = cont
            let resultsTask = Task { [weak self] in
                do {
                    for try await r in transcriber.results {
                        let t = String(r.text.characters)
                        let final = r.isFinal
                        let range = r.range
                        await MainActor.run { self?.apply(t, final: final, range: range, gen) }
                    }
                } catch where !(error is CancellationError) {
                    log("Transcriber: \(error.localizedDescription)")
                } catch {}
            }
            try await analyzer.start(inputSequence: stream)

            try await capture.start { [weak self] buffer, time in
                let rms = Self.rms(buffer)
                if let inputs = try? converter.convert(buffer, at: time) {
                    for i in inputs { cont.yield(i) }
                }
                Task { @MainActor in
                    guard let self, self.generation == gen else { return }
                    self.level = rms
                }
            }
            guard gen == generation, !cancelled else { await capture.stop(); state = .idle; statusText = ""; return "" }
            state = .listening
            statusText = ""
            // "Ready" cue: our start tone + haptic.
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            await Sounds.shared.play(.start)
            log("Listening…")

            // Wait for silence, max time, Done, or Cancel.
            await withCheckedContinuation { c in
                // Stop/Cancel tapped before listening began: end now.
                if cancelled || (manual && stopRequested) { c.resume(); return }
                doneSignal = c
                let limit = manual ? max(manualMaxSeconds, 300) : maxSeconds
                maxTimer = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(limit))
                    guard !Task.isCancelled else { return }
                    self?.signalDone(gen)
                }
            }

            stopTimers()
            await capture.stop()
            level = 0
            (try? converter.flush())?.forEach { cont.yield($0) }
            cont.finish()
            if cancelled {
                await analyzer.cancelAndFinishNow()
                resultsTask.cancel()   // results may never end if the analyzer hadn't started
            } else {
                try? await analyzer.finalizeAndFinishThroughEndOfInput()
            }
            // Never let a stuck results stream freeze the Talk button.
            _ = await withTaskGroup(of: Bool.self) { group in
                group.addTask { _ = await resultsTask.value; return true }
                group.addTask { try? await Task.sleep(for: .seconds(3)); resultsTask.cancel(); return false }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            activeInput = nil; activeAnalyzer = nil

            let text = cancelled ? "" : (finalizedText + " " + volatileText).trimmingCharacters(in: .whitespacesAndNewlines)
            transcript = text
            state = cancelled ? .idle : .finished
            log(text.isEmpty ? "Heard nothing" : "Heard: \(text)")
            return text
        } catch {
            stopTimers()
            await capture.stop()
            activeInput?.finish(); activeInput = nil
            if let a = activeAnalyzer { await a.cancelAndFinishNow(); activeAnalyzer = nil }
            level = 0
            statusText = ""
            if cancelled || error is CancellationError { state = .idle; return "" }
            if let e = error as? ListenError { state = .failed(e.msg) }
            else { state = .failed("Couldn't listen: \(error.localizedDescription) (E411)") }
            log("Listen failed: \(error.localizedDescription)")
            return ""
        }
    }

    /// Downloads/reserves the on-device model if needed. Safe to call early.
    static func ensureModel(for transcriber: SpeechTranscriber, locale: Locale,
                            progress: (@MainActor (Int) -> Void)? = nil) async throws {
        guard let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else { return }
        log("Downloading speech model for \(locale.identifier)…")
        let dl = Task { try await req.downloadAndInstall() }
        let poll = Task { @MainActor in
            while !Task.isCancelled {
                progress?(Int(req.progress.fractionCompleted * 100))
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        defer { poll.cancel() }
        try await withTaskCancellationHandler { try await dl.value } onCancel: { dl.cancel() }
        log("Speech model ready")
    }

    /// One shared download so prewarm and listen never both fetch the model.
    nonisolated(unsafe) static var prewarmTask: Task<Void, any Error>?

    /// Kick off the model download at launch so the first Talk isn't a wait.
    static func prewarm() {
        prewarmTask = Task.detached(priority: .utility) {
            guard SpeechTranscriber.isAvailable else { return }
            let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) ?? Locale(identifier: "en_US")
            let t = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
            try await ensureModel(for: t, locale: locale)
        }
    }

    /// Stop now and return what we have.
    func stopNow() {
        stopRequested = true
        signalDone(generation)
    }

    /// Clears a finished or failed run so a new screen starts clean.
    func reset() {
        guard !isBusy else { return }
        state = .idle
        transcript = ""
    }

    func cancel() {
        cancelled = true
        modelTask?.cancel()
        signalDone(generation)
    }

    // MARK: Private

    private func apply(_ text: String, final: Bool, range: CMTimeRange, _ gen: Int) {
        guard gen == generation, state == .listening else { return }
        let text = text.trimmingCharacters(in: .whitespaces)
        if final {
            finalizedText += (finalizedText.isEmpty ? "" : " ") + text
            volatileText = ""
            lastVolatileEnd = range.end
        } else {
            // A volatile result for a later time range means the previous
            // volatile phrase was silently finalized; keep it.
            if !volatileText.isEmpty, range.start >= lastVolatileEnd, lastVolatileEnd != .zero {
                finalizedText += (finalizedText.isEmpty ? "" : " ") + volatileText
            }
            volatileText = text
            lastVolatileEnd = range.end
        }
        let combined = (finalizedText + " " + volatileText).trimmingCharacters(in: .whitespaces)
        if combined != transcript {
            transcript = combined
            armSilenceTimer(gen)
        }
    }

    private func armSilenceTimer(_ gen: Int) {
        silenceTimer?.cancel()
        guard !manual, !transcript.isEmpty else { return }
        let pause = pauseSeconds
        silenceTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
            self?.signalDone(gen)
        }
    }

    private func signalDone(_ gen: Int) {
        guard gen == generation, let c = doneSignal else { return }
        doneSignal = nil
        c.resume()
    }

    private func stopTimers() {
        silenceTimer?.cancel(); silenceTimer = nil
        maxTimer?.cancel(); maxTimer = nil
    }

    nonisolated private static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        return min(1, sqrt(sum / Float(n)) * 8)
    }
}
