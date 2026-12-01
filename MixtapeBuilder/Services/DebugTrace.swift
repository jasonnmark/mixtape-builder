import Foundation
import os

final class DebugTrace: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [String]())
    func append(_ text: String) { storage.withLock { $0.append(text) } }
    var lines: [String] { storage.withLock { $0 } }
}

enum DebugContext {
    @TaskLocal static var trace: DebugTrace?
}
