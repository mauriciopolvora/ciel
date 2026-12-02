import os

@testable import CielApp

final class ManualTicker: Sendable {
    private struct Sleeper {
        let id: Int
        let until: Duration
        let wake: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Duration.zero
        var issued = 0
        var sleepers: [Sleeper] = []
        var cancelled: Set<Int> = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var ticker: Ticker {
        Ticker(now: { [self] in now }, sleep: { [self] in try await nap($0) })
    }

    var now: Duration { state.withLock { $0.now } }

    var deadlines: [Duration] { state.withLock { $0.sleepers.map { $0.until }.sorted() } }

    func advance(by step: Duration) {
        let due = state.withLock { state -> [Sleeper] in
            state.now += step
            let now = state.now
            defer { state.sleepers.removeAll { $0.until <= now } }
            return state.sleepers.filter { $0.until <= now }
        }
        for sleeper in due { sleeper.wake.resume() }
    }

    private func nap(_ duration: Duration) async throws {
        let id = state.withLock { state -> Int in
            state.issued += 1
            return state.issued
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, any Error>) in
                let early = state.withLock { state -> Result<Void, any Error>? in
                    if state.cancelled.remove(id) != nil { return .failure(CancellationError()) }
                    guard duration > .zero else { return .success(()) }
                    state.sleepers.append(Sleeper(id: id, until: state.now + duration, wake: wake))
                    return nil
                }
                if let early { wake.resume(with: early) }
            }
        } onCancel: {
            let sleeper = state.withLock { state -> Sleeper? in
                guard let index = state.sleepers.firstIndex(where: { $0.id == id }) else {
                    state.cancelled.insert(id)
                    return nil
                }
                return state.sleepers.remove(at: index)
            }
            sleeper?.wake.resume(throwing: CancellationError())
        }
    }
}
