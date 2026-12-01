import Foundation

/// Logs main-thread stalls over 1 s, only while Debug mode is on.
enum MainThreadWatchdog {
    nonisolated(unsafe) private static var started = false

    static func start() {
        guard AppSettings.debugMode, !started else { return }
        started = true
        let q = DispatchQueue(label: "mixtape.watchdog", qos: .utility)
        q.async {
            while true {
                let sem = DispatchSemaphore(value: 0)
                let t0 = Date()
                DispatchQueue.main.async { sem.signal() }
                if sem.wait(timeout: .now() + 1.0) == .timedOut {
                    sem.wait()
                    let secs = Date().timeIntervalSince(t0)
                    print("🎵 ⚠️ main thread was blocked for \(String(format: "%.1f", secs))s")
                    Task { @MainActor in MixLog.shared.add("⚠️ main thread blocked \(String(format: "%.1f", secs))s") }
                }
                Thread.sleep(forTimeInterval: 0.5)
                // Debug mode off: stop pinging; Settings restarts it.
                if !AppSettings.debugMode { started = false; return }
            }
        }
    }
}
