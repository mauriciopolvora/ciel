import CielCore
import os

/// The file events that wait for the index. A take gets all of them, so a storm of small batches becomes a few large ones.
final class FileEventInbox: Sendable {
    let arrivals: AsyncStream<Void>
    private let arrived: AsyncStream<Void>.Continuation
    private let waiting = OSAllocatedUnfairLock(initialState: [FileEvent]())

    init() {
        (arrivals, arrived) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    func put(_ events: [FileEvent]) {
        waiting.withLock { $0 += events }
        arrived.yield()
    }

    func take() -> [FileEvent] {
        waiting.withLock { events in
            defer { events = [] }
            return events
        }
    }
}
