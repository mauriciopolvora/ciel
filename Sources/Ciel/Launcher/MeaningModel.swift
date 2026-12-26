import CielCore
import Foundation
import os

struct Ticker: Sendable {
    let now: @Sendable () -> Duration
    let sleep: @Sendable (Duration) async throws -> Void

    static let system: Ticker = {
        let origin = Now.instant
        return Ticker(now: { origin.duration(to: Now.instant) }, sleep: { try await Task.sleep(for: $0) })
    }()
}

actor MeaningModel {
    struct Retired: Error {}

    static let idleLimit: Duration = .seconds(120)
    static let quiet: Duration = .seconds(2)
    static let changed = Notification.Name("CielMeaningModelChanged")

    private let make: @Sendable () -> any Embedder
    private let ticker: Ticker
    private let idleLimit: Duration
    private nonisolated let life = OSAllocatedUnfairLock(initialState: ModelLife())
    private var embedder: (any Embedder)?
    private var loading: (made: any Embedder, task: Task<any Embedder, any Error>)?
    private var closing: Task<Void, Never>?
    private var retired: Bool { closing != nil }
    private(set) var users = 0
    private var queries = 0
    private var batching = false
    private var lastQuery: Duration?
    private var lastBatch: (end: Duration, spent: Duration)?
    private var waiting: [Int: (turn: CheckedContinuation<Void, Never>, alarm: Task<Void, Never>?)] = [:]
    private var turns = 0
    private var idle: Task<Void, Never>?
    private var idleRound = 0

    init(
        ticker: Ticker = .system, idleLimit: Duration = MeaningModel.idleLimit,
        make: @escaping @Sendable () -> any Embedder
    ) {
        self.ticker = ticker
        self.idleLimit = idleLimit
        self.make = make
    }

    init(_ embedder: any Embedder, ticker: Ticker = .system, idleLimit: Duration = MeaningModel.idleLimit) {
        self.init(ticker: ticker, idleLimit: idleLimit) { embedder }
    }

    nonisolated var status: ModelLife { life.withLock { $0 } }

    func wake(_ reason: ModelLife.Wake) {
        if embedder != nil { return rest() }
        if loading == nil, !retired { _ = load(reason) }
    }

    func query(_ text: String) async throws -> [Float] {
        queries += 1
        defer {
            queries -= 1
            lastQuery = ticker.now()
            if queries == 0 { resumeTurns() }
        }
        let ready = try await use(.search)
        defer { release() }
        return try await ready.embed([text]).first ?? []
    }

    func documents(_ texts: [String], pace: MeaningPace) async throws -> [[Float]] {
        try await turn(pace)
        batching = true
        defer {
            batching = false
            resumeTurns()
        }
        let ready = try await use(.embedding)
        let began = ticker.now()
        defer {
            let end = ticker.now()
            lastBatch = (end, end - began)
            release()
        }
        return try await ready.embed(texts)
    }

    /// Returns when llama.cpp has freed the model, also for a second caller. ggml aborts the exit of a process that
    /// still has a model on the GPU.
    func close() async {
        if closing == nil {
            let open = loading?.made ?? embedder
            closing = Task { await open?.close() }
            embedder = nil
            idle?.cancel()
            idle = nil
            show { $0.phase = .asleep }
            resumeTurns()
        }
        await closing?.value
    }

    var waitingBatches: Int { waiting.count }

    private func turn(_ pace: MeaningPace) async throws {
        while true {
            try Task.checkCancellation()
            guard !retired else { throw Retired() }
            let now = ticker.now()
            var until = lastQuery.map { $0 + Self.quiet } ?? now
            if let lastBatch { until = max(until, lastBatch.end + pace.rest(after: lastBatch.spent)) }
            let busy = queries > 0 || batching
            guard busy || until > now else { return }
            await pause(for: busy ? nil : until - now)
        }
    }

    private func pause(for delay: Duration?) async {
        turns += 1
        let id = turns
        let ticker = ticker
        let alarm = delay.map { delay in
            Task {
                guard (try? await ticker.sleep(delay)) != nil else { return }
                self.resume(id)
            }
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiting[id] = ($0, alarm) }
        } onCancel: {
            Task { await self.resume(id) }
        }
    }

    private func resume(_ id: Int) {
        guard let waiter = waiting.removeValue(forKey: id) else { return }
        waiter.alarm?.cancel()
        waiter.turn.resume()
    }

    private func resumeTurns() {
        for id in waiting.keys { resume(id) }
    }

    private func use(_ reason: ModelLife.Wake) async throws -> any Embedder {
        guard !retired else { throw Retired() }
        users += 1
        idle?.cancel()
        do {
            let ready: any Embedder
            if let embedder {
                ready = embedder
            } else {
                ready = try await (loading?.task ?? load(reason)).value
            }
            guard !retired else { throw Retired() }
            return ready
        } catch {
            release()
            throw error
        }
    }

    private func release() {
        users -= 1
        rest()
    }

    private func load(_ reason: ModelLife.Wake) -> Task<any Embedder, any Error> {
        let began = ticker.now()
        show { $0 = ModelLife(phase: .warming, wake: reason) }
        let made = make()
        let task = Task { () async throws -> any Embedder in
            do {
                try await made.prepare()
            } catch {
                if error as? EmbedderError == .load {
                    ModelStore.loadFailed(ModelFile.embeddingGemma2.fileName)
                }
                self.loaded(nil, since: began)
                throw error
            }
            self.loaded(made, since: began)
            return made
        }
        loading = (made, task)
        return task
    }

    private func loaded(_ loaded: (any Embedder)?, since began: Duration) {
        loading = nil
        guard let loaded, !retired else {
            show { $0.phase = .asleep }
            return
        }
        embedder = loaded
        let readyIn = ticker.now() - began
        show {
            $0.phase = .ready
            $0.readyIn = readyIn
        }
        rest()
    }

    private func rest() {
        idle?.cancel()
        idle = nil
        guard users == 0, embedder != nil, !retired else { return }
        idleRound += 1
        let round = idleRound
        idle = Task { [ticker, idleLimit] in
            guard (try? await ticker.sleep(idleLimit)) != nil else { return }
            self.sleepIfIdle(round)
        }
    }

    private func sleepIfIdle(_ round: Int) {
        guard round == idleRound, users == 0, loading == nil else { return }
        idle = nil
        embedder = nil
        show { $0.phase = .asleep }
    }

    private func show(_ change: @Sendable (inout ModelLife) -> Void) {
        life.withLock(change)
        // WARNING: a post waits for its main queue observers, and a quit can hold the main queue until close() returns.
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: self) }
    }
}
