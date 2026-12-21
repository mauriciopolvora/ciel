import Foundation
import os

/// Holds its first write until `finish`, so a test can act while a save is in progress.
///
/// WARNING: run each call that can wait for the held write with `onThread`, and never wait for it inside an actor. The
/// tasks of every test share one thread for each core. On a runner with 3 cores the model tests use 2 of them, so one
/// blocked task makes each poll of every test wait for a model batch.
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

    static func onThread(_ work: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { done in
            Thread.detachNewThread {
                work()
                done.resume()
            }
        }
    }

    /// Lets the held write finish after `work` had 50 polls to end without it. Returns whether `work` waited.
    @MainActor func finish(during work: @escaping @Sendable () async -> Void) async -> Bool {
        let ended = OSAllocatedUnfairLock(initialState: false)
        let task = Task {
            await work()
            ended.withLock { $0 = true }
        }
        let waited = (try? await waitUntil(polls: 50) { ended.withLock { $0 } }) == nil
        gate.signal()
        await task.value
        return waited
    }
}
