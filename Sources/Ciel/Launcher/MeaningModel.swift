import CielCore
import Foundation
import os

struct Ticker: Sendable {
    let now: @Sendable () -> Duration
    let sleep: @Sendable (Duration) async throws -> Void

    static let system: Ticker = {
        let origin = ContinuousClock.now
        return Ticker(now: { origin.duration(to: .now) }, sleep: { try await Task.sleep(for: $0) })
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
    private var loading: Task<any Embedder, any Error>?
    private var retired = false
    private var users = 0
    private var queries = 0
    private var batching = false
    private var lastQuery: Duration?
    private var lastBatch: (end: Duration, spent: Duration)?
    private var waiting: [CheckedContinuation<Void, Never>] = []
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
        return try await use(.search) { try await $0.embed([text]).first ?? [] }
    }

    func documents(_ texts: [String], pace: MeaningPace) async throws -> [[Float]] {
        try await turn(pace)
        batching = true
        defer {
            batching = false
            resumeTurns()
        }
        let ticker = ticker
        let (vectors, began) = try await use(.embedding) { embedder in
            let began = ticker.now()
            return (try await embedder.embed(texts), began)
        }
        let end = ticker.now()
        lastBatch = (end, end - began)
        return vectors
    }

    func unload() {
        retired = true
        idle?.cancel()
        idle = nil
        embedder = nil
        show { $0.phase = .asleep }
        resumeTurns()
    }

    private func turn(_ pace: MeaningPace) async throws {
        while true {
            try Task.checkCancellation()
            guard !retired else { throw Retired() }
            if queries > 0 || batching {
                await withCheckedContinuation { waiting.append($0) }
                continue
            }
            let now = ticker.now()
            var until = lastQuery.map { $0 + Self.quiet } ?? now
            if let lastBatch { until = max(until, lastBatch.end + pace.rest(after: lastBatch.spent)) }
            guard until > now else { return }
            try await ticker.sleep(until - now)
        }
    }

    private func resumeTurns() {
        for continuation in waiting { continuation.resume() }
        waiting = []
    }

    private func use<T: Sendable>(
        _ reason: ModelLife.Wake, _ body: @Sendable (any Embedder) async throws -> T
    ) async throws -> T {
        guard !retired else { throw Retired() }
        users += 1
        idle?.cancel()
        defer {
            users -= 1
            rest()
        }
        let ready: any Embedder
        if let embedder {
            ready = embedder
        } else {
            ready = try await (loading ?? load(reason)).value
        }
        guard !retired else { throw Retired() }
        return try await body(ready)
    }

    private func load(_ reason: ModelLife.Wake) -> Task<any Embedder, any Error> {
        let began = ticker.now()
        show { $0 = ModelLife(phase: .warming, wake: reason) }
        let task = Task { [make] () async throws -> any Embedder in
            let embedder = make()
            do {
                try await embedder.prepare()
            } catch {
                self.loaded(nil, since: began)
                throw error
            }
            self.loaded(embedder, since: began)
            return embedder
        }
        loading = task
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
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}
