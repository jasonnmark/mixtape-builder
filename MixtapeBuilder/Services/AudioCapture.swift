import AVFoundation

/// Owns AVAudioEngine on a private queue. Engine calls do sync XPC to the
/// audio server and must never run on the main actor.
final class AudioCapture: @unchecked Sendable {
    struct CaptureError: LocalizedError { let msg: String; var errorDescription: String? { msg } }

    private let queue = DispatchQueue(label: "mixtape.audio.capture")
    private var engine: AVAudioEngine?

    /// Starts a fresh engine; `onBuffer` runs on the audio thread.
    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            queue.async {
                let engine = AVAudioEngine()
                let input = engine.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else {
                    cont.resume(throwing: CaptureError(msg: "No microphone input available."))
                    return
                }
                do {
                    // iOS 27 tap. Its buffer is a read-only value type, so copy
                    // it back into the AVAudioPCMBuffer the converter needs.
                    try input.installAudioTap(onBus: 0, bufferSize: 4096, format: format) { buffer, time in
                        onBuffer(AVAudioPCMBuffer(copying: buffer), time)
                    }
                } catch {
                    cont.resume(throwing: error)
                    return
                }
                engine.prepare()
                do {
                    try engine.start()
                    self.engine = engine
                    cont.resume()
                } catch {
                    input.removeTap(onBus: 0)
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                if let e = self.engine {
                    e.inputNode.removeTap(onBus: 0)
                    e.stop()
                }
                self.engine = nil
                cont.resume()
            }
        }
    }
}
