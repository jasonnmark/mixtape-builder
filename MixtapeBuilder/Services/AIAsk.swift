import Foundation
import FoundationModels

/// Collects results as they arrive, so a timeout keeps what finished.
actor PartialResults<Key: Hashable & Sendable, Value: Sendable> {
    private(set) var values: [Key: Value] = [:]
    private(set) var done = false
    func merge(_ part: [Key: Value]) { values.merge(part) { a, _ in a } }
    func finish() { done = true }
}

/// Runs `work` detached and stops waiting at the deadline, even if the AI ignores cancellation.
func waitAtMost<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async -> T?) async -> T? {
    let box = PartialResults<Int, T>()
    let task = Task { if let v = await work() { await box.merge([0: v]) }; await box.finish() }
    let deadline = ContinuousClock.now + limit
    while await !box.done, ContinuousClock.now < deadline, !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(150))
    }
    if await !box.done { task.cancel() }
    return await box.values[0]
}

/// One structured AI question: cloud first when allowed, then on-device. Nil on failure.
enum AIAsk {
    @concurrent static func respond<T: Generable & Encodable & Sendable>(
        _ step: String, instructions: String, prompt: String, as type: T.Type
    ) async -> T? {
        #if PCC_ENTITLED
        if MixPipeline.preferCloud {
            let model = PrivateCloudComputeLanguageModel()
            if model.isAvailable {
                let session = LanguageModelSession(model: model, dynamicInstructions: Instructions(instructions))
                if let r = await run(session, step, instructions, prompt, type, RequestParser.Engine.privateCloud.rawValue) {
                    return r
                }
            }
        }
        #endif
        if Task.isCancelled { return nil }
        guard case .available = SystemLanguageModel.default.availability else {
            log("[WARN] \(step) skipped: on-device model unavailable")
            return nil
        }
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
        return await run(session, step, instructions, prompt, type, RequestParser.Engine.onDevice.rawValue)
    }

    /// Debug: a plain-English question to one model, reply as text.
    @concurrent static func plain(_ prompt: String, instructions: String, cloud: Bool) async -> (text: String, engine: String, seconds: Double) {
        let started = Date()
        func done(_ t: String, _ e: String) -> (String, String, Double) { (t, e, Date().timeIntervalSince(started)) }
        do {
            if cloud {
                #if PCC_ENTITLED
                let model = PrivateCloudComputeLanguageModel()
                guard model.isAvailable else { return done("Cloud model unavailable: \(model.availability) (E413)", "Cloud") }
                let session = LanguageModelSession(model: model, dynamicInstructions: Instructions(instructions))
                return done(try await session.respond(to: prompt).content, RequestParser.Engine.privateCloud.rawValue)
                #else
                return done("This build can't use the cloud model. (E413)", "Cloud")
                #endif
            }
            guard case .available = SystemLanguageModel.default.availability else {
                return done("On-device model unavailable. (E413)", "On-device")
            }
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
            return done(try await session.respond(to: prompt).content, RequestParser.Engine.onDevice.rawValue)
        } catch {
            return done("Failed: \(error.localizedDescription) (E414)", cloud ? "Cloud" : "On-device")
        }
    }

    private static func run<T: Generable & Encodable & Sendable>(
        _ session: LanguageModelSession, _ step: String, _ instructions: String, _ prompt: String,
        _ type: T.Type, _ engine: String
    ) async -> T? {
        let started = Date()
        AILog.request(step, engine: engine, instructions: instructions, prompt: prompt)
        do {
            let r = try await session.respond(to: prompt, generating: type, options: GenerationOptions(samplingMode: .greedy))
            AILog.response(step, engine: engine, seconds: Date().timeIntervalSince(started), answer: r.content)
            return r.content
        } catch {
            AILog.failure(step, engine: engine, error: error)
            return nil
        }
    }
}
