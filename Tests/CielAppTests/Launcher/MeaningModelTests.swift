import CielCore
import Testing
import os

@testable import CielApp

@Suite("Meaning model", .timeLimit(.minutes(1)))
@MainActor
struct MeaningModelTests {
    @Test func aWakeWarmsTheModelOnceAndSaysWhatWokeItAndHowLongItTook() async throws {
        let clock = ManualTicker()
        let embedder = CountingEmbedder(holdsPrepare: true)
        let model = MeaningModel(embedder, ticker: clock.ticker)
        #expect(model.status == ModelLife())
        await model.wake(.launcher)
        #expect(model.status == ModelLife(phase: .warming, wake: .launcher))
        try await waitFor { await embedder.prepares == 1 }
        await model.wake(.settings)
        clock.advance(by: .milliseconds(812))
        await embedder.preparing.release()
        try await waitUntil { model.status.phase == .ready }
        #expect(model.status == ModelLife(phase: .ready, wake: .launcher, readyIn: .milliseconds(812)))
        await model.wake(.settings)
        #expect(await embedder.prepares == 1)
        #expect(model.status.wake == .launcher)
    }

    @Test func theModelFreesItsEmbedderAfterTwoIdleMinutesAndAQueryLoadsANewOne() async throws {
        let clock = ManualTicker()
        let made = OSAllocatedUnfairLock<[Made]>(initialState: [])
        let model = MeaningModel(ticker: clock.ticker) {
            let embedder = CountingEmbedder()
            made.withLock { $0.append(Made(embedder: embedder)) }
            return embedder
        }
        await model.wake(.embedding)
        try await waitUntil { model.status.phase == .ready && clock.deadlines == [MeaningModel.idleLimit] }
        clock.advance(by: MeaningModel.idleLimit - .seconds(1))
        #expect(model.status.phase == .ready)
        #expect(made.withLock { $0.first?.embedder } != nil)
        clock.advance(by: .seconds(1))
        try await waitUntil { model.status.phase == .asleep && made.withLock { $0.first?.embedder } == nil }
        #expect(model.status.wake == .embedding)
        #expect(try await model.query("tax").count == MeaningSearch.dimensions)
        #expect(made.withLock { $0.count } == 2)
        #expect(model.status == ModelLife(phase: .ready, wake: .search, readyIn: .zero))
    }

    @Test func eachUseStartsTheIdleMinutesAgain() async throws {
        let clock = ManualTicker()
        let embedder = CountingEmbedder()
        let model = MeaningModel(embedder, ticker: clock.ticker)
        await model.wake(.launcher)
        try await waitUntil { clock.deadlines == [MeaningModel.idleLimit] }
        clock.advance(by: .seconds(100))
        _ = try await model.documents(["title: a"], pace: .full)
        try await waitUntil { clock.deadlines == [.seconds(100) + MeaningModel.idleLimit] }
        clock.advance(by: .seconds(100))
        #expect(model.status.phase == .ready)
        clock.advance(by: .seconds(20))
        try await waitUntil { model.status.phase == .asleep }
        #expect(await embedder.prepares == 1)
    }

    @Test func aBatchWaitsWhileAQueryRunsAndForTwoQuietSecondsAfterIt() async throws {
        let clock = ManualTicker()
        let embedder = CountingEmbedder(holdsQueries: true)
        let model = MeaningModel(embedder, ticker: clock.ticker)
        let query = Task { try await model.query("tax") }
        try await waitFor { await embedder.queries == 1 }
        let batch = Task { try await model.documents(["title: a"], pace: .full) }
        for _ in 0..<100 { await Task.yield() }
        #expect(await embedder.documents == 0)
        await embedder.querying.release()
        _ = try await query.value
        try await waitUntil { clock.deadlines.contains(MeaningModel.quiet) }
        clock.advance(by: MeaningModel.quiet - .milliseconds(1))
        #expect(await embedder.documents == 0)
        clock.advance(by: .milliseconds(1))
        _ = try await batch.value
        #expect(await embedder.documents == 1)
    }

    @Test func aQueryRunsWhileABatchIsStillEmbedding() async throws {
        let embedder = CountingEmbedder(holdsDocuments: true)
        let model = MeaningModel(embedder, ticker: ManualTicker().ticker)
        let batch = Task { try await model.documents(["title: a"], pace: .full) }
        try await waitFor { await embedder.documents == 1 }
        #expect(try await model.query("tax").count == MeaningSearch.dimensions)
        await embedder.documenting.release()
        _ = try await batch.value
    }

    @Test func onBatteryTheNextBatchRestsThreeTimesAsLongAsTheLastOneTook() async throws {
        let clock = ManualTicker()
        let embedder = CountingEmbedder(holdsDocuments: true)
        let model = MeaningModel(embedder, ticker: clock.ticker)
        let first = Task { try await model.documents(["title: a"], pace: .gentle) }
        try await waitFor { await embedder.documents == 1 }
        clock.advance(by: .seconds(1))
        await embedder.documenting.release()
        _ = try await first.value
        let second = Task { try await model.documents(["title: b"], pace: .gentle) }
        try await waitUntil { clock.deadlines.contains(.seconds(4)) }
        clock.advance(by: .seconds(3))
        _ = try await second.value
        #expect(await embedder.documents == 2)
    }

    @Test func turningMeaningOffWhileTheModelWarmsLeavesItAsleepAndRunsNoMoreEmbedding() async throws {
        let clock = ManualTicker()
        let embedder = CountingEmbedder(holdsPrepare: true)
        let model = MeaningModel(embedder, ticker: clock.ticker)
        await model.wake(.settings)
        try await waitFor { await embedder.prepares == 1 }
        let joined = Task { try await model.query("tax") }
        for _ in 0..<100 { await Task.yield() }
        await model.unload()
        await embedder.preparing.release()
        await #expect(throws: MeaningModel.Retired.self) { try await joined.value }
        await #expect(throws: MeaningModel.Retired.self) { try await model.query("tax") }
        await #expect(throws: MeaningModel.Retired.self) {
            try await model.documents(["title: a"], pace: .full)
        }
        await model.wake(.launcher)
        #expect(model.status.phase == .asleep)
        #expect(await embedder.prepares == 1)
        #expect(await embedder.queries == 0)
        #expect(await embedder.documents == 0)
        #expect(clock.deadlines.isEmpty)
    }
}

struct Made: Sendable {
    weak var embedder: CountingEmbedder?
}

actor Latch {
    private var open: Bool
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(open: Bool) { self.open = open }

    func pass() async {
        guard !open else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        open = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

actor CountingEmbedder: Embedder {
    let preparing: Latch
    let querying: Latch
    let documenting: Latch
    private(set) var prepares = 0
    private(set) var queries = 0
    private(set) var documents = 0

    init(holdsPrepare: Bool = false, holdsQueries: Bool = false, holdsDocuments: Bool = false) {
        preparing = Latch(open: !holdsPrepare)
        querying = Latch(open: !holdsQueries)
        documenting = Latch(open: !holdsDocuments)
    }

    func prepare() async throws {
        prepares += 1
        await preparing.pass()
    }

    func embed(_ texts: [String]) async throws -> [[Float]] {
        let document = texts.first?.hasPrefix("title:") == true
        if document { documents += texts.count } else { queries += texts.count }
        await (document ? documenting : querying).pass()
        return try await AxisEmbedder().embed(texts)
    }
}
