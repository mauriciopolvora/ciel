import Foundation
import os

/// Holds its first write until `finish`, so a test can act while a save is in progress.
final class SlowDisk: Sendable {
    private let gate = DispatchSemaphore(value: 0)
    private let writes = OSAllocatedUnfairLock(initialState: 0)

    var isWriting: Bool { writes.withLock { $0 } > 0 }

    @Sendable func write(_ data: Data, to file: URL) throws {
        let first = writes.withLock { count -> Bool in
            count += 1
            return count == 1
        }
        if first { gate.wait() }
        try data.write(to: file, options: .atomic)
    }

    /// Lets the held write finish after `work` had 200 polls to end without it. Work that waits for the write uses
    /// them all, so the timeout is the good case.
    @MainActor func finish(during work: @escaping @Sendable () async -> Void) async {
        let ended = OSAllocatedUnfairLock(initialState: false)
        let task = Task.detached {
            await work()
            ended.withLock { $0 = true }
        }
        try? await waitUntil(polls: 200) { ended.withLock { $0 } }
        gate.signal()
        await task.value
    }
}
