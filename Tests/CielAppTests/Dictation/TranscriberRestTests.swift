import CielCore
import Foundation
import Testing
import os

@testable import CielApp

/// Each test acts from inside a load, a run or a free where the order matters, so no test blocks a thread.
@Suite("Speech model rest", .timeLimit(.minutes(1)))
@MainActor
struct TranscriberRestTests {
    private let clock = ManualTicker()
    private let models = StubModels()
    private let limit = TranscribeCppTranscriber.idleLimit
    private let speech = AudioClip(samples: [0.1, 0.2])

    @Test func theModelFreesAfterTheIdleTimeAndTheNextPressLoadsItAgain() async throws {
        let transcriber = makeTranscriber()
        try await transcriber.prepare()
        try await waitUntil { clock.deadlines == [limit] }
        clock.advance(by: limit - .seconds(1))
        await settle()
        #expect(models.log == .init(opened: 1, live: 1, mostLive: 1))
        clock.advance(by: .seconds(1))
        try await waitUntil { models.log.live == 0 }
        try await transcriber.prepare()
        #expect(try await transcriber.transcribe(speech) == StubModels.transcript)
        #expect(models.log == .init(opened: 2, live: 1, mostLive: 1, runs: 1))
    }

    @Test func aReleaseAfterTheRestLoadsTheModelWithoutAPrepare() async throws {
        let transcriber = makeTranscriber()
        try await restOnce(transcriber)
        #expect(try await transcriber.transcribe(speech) == StubModels.transcript)
        #expect(models.log == .init(opened: 2, live: 1, mostLive: 1, runs: 1))
        try await waitUntil { clock.deadlines == [limit * 2] }
    }

    @Test func eachLivePassStartsTheIdleTimeAgain() async throws {
        let transcriber = makeTranscriber()
        try await transcriber.prepare()
        try await waitUntil { clock.deadlines == [limit] }
        for pass in 1...4 {
            clock.advance(by: limit - .seconds(1))
            _ = try await transcriber.transcribe(speech)
            let end = (limit - .seconds(1)) * pass + limit
            try await waitUntil { clock.deadlines == [end] }
        }
        #expect(models.log == .init(opened: 1, live: 1, mostLive: 1, runs: 4))
    }

    @Test func anIdleTimeThatEndsDuringARunDoesNotFreeTheModel() async throws {
        let transcriber = makeTranscriber()
        try await transcriber.prepare()
        try await waitUntil { clock.deadlines == [limit] }
        models.onRun { [clock, limit] in clock.advance(by: limit) }
        _ = try await transcriber.transcribe(speech)
        try await waitUntil { clock.deadlines == [limit * 2] }
        await settle()
        #expect(models.log == .init(opened: 1, live: 1, mostLive: 1, runs: 1))
    }

    @Test func aPressAtTheInstantTheIdleTimeEndsAlwaysFindsOneModel() async throws {
        let transcriber = makeTranscriber()
        for _ in 0..<200 {
            try await transcriber.prepare()
            try await waitUntil { clock.deadlines == [clock.now + limit] }
            clock.advance(by: limit)
            #expect(try await transcriber.transcribe(speech) == StubModels.transcript)
        }
        #expect(models.log.runs == 200)
        #expect(models.log.mostLive == 1)
    }

    @Test func aPressDuringTheFreeWaitsForItAndThenLoadsTheModel() async throws {
        let transcriber = makeTranscriber()
        let press = OSAllocatedUnfairLock<Task<Void, any Error>?>(initialState: nil)
        models.onFree {
            press.withLock { $0 = $0 ?? Task { try await transcriber.prepare() } }
        }
        try await transcriber.prepare()
        try await waitUntil { clock.deadlines == [limit] }
        clock.advance(by: limit)
        try await waitUntil { press.withLock { $0 } != nil }
        try await press.withLock { $0 }?.value
        #expect(models.log == .init(opened: 2, live: 1, mostLive: 1))
    }

    @Test func aQuitDuringTheReloadFreesTheModelAndStopsTheIdleTime() async throws {
        let transcriber = makeTranscriber()
        try await restOnce(transcriber)
        // close() sets this flag first, and then waits for the load.
        models.onOpen { abort in abort.closed.withLock { $0 = true } }
        try await transcriber.prepare()
        await transcriber.close()
        #expect(models.log == .init(opened: 2, live: 0, mostLive: 1))
        try await waitUntil { clock.deadlines.isEmpty }
        await #expect(throws: CancellationError.self) { try await transcriber.prepare() }
        #expect(models.log.opened == 2)
    }

    @Test func aQuitAtRestReturnsAndLoadsNothing() async throws {
        let transcriber = makeTranscriber()
        try await restOnce(transcriber)
        await transcriber.close()
        #expect(models.log == .init(opened: 1, live: 0, mostLive: 1))
    }

    @Test func turningSpeechOffFreesTheModelWithoutTheIdleTime() async throws {
        var transcriber: TranscribeCppTranscriber? = makeTranscriber()
        try await transcriber?.prepare()
        try await waitUntil { clock.deadlines == [limit] }
        #expect(models.log.live == 1)
        transcriber = nil
        try await waitUntil { models.log.live == 0 }
    }

    @Test func aReloadThatFailsReachesTheUserAndTheNextOneWorks() async throws {
        let transcriber = makeTranscriber()
        try await restOnce(transcriber)
        models.failNextOpen()
        await #expect(throws: StubModels.Missing.self) { try await transcriber.transcribe(speech) }
        #expect(clock.deadlines.isEmpty)
        #expect(try await transcriber.transcribe(speech) == StubModels.transcript)
    }

    private func makeTranscriber() -> TranscribeCppTranscriber {
        TranscribeCppTranscriber(
            modelURL: URL(fileURLWithPath: "/stub.gguf"), ticker: clock.ticker,
            open: { [models] _, abort in try models.open(abort) })
    }

    private func restOnce(_ transcriber: TranscribeCppTranscriber) async throws {
        try await transcriber.prepare()
        try await waitUntil { clock.deadlines == [limit] }
        clock.advance(by: limit)
        try await waitUntil { models.log.live == 0 }
    }

    private func settle() async {
        for _ in 0..<100 { await Task.yield() }
    }
}

private final class StubModels: Sendable {
    struct Missing: Error {}

    struct Log: Equatable {
        var opened = 0
        var live = 0
        var mostLive = 0
        var runs = 0
    }

    private struct State {
        var log = Log()
        var fails = false
        var onOpen: @Sendable (AbortFlag) -> Void = { _ in }
        var onRun: @Sendable () -> Void = {}
        var onFree: @Sendable () -> Void = {}
    }

    static let transcript = Transcript(words: [SpokenWord(text: "hello", start: 0, end: 2)])
    private let state = OSAllocatedUnfairLock(initialState: State())

    var log: Log { state.withLock { $0.log } }

    func onOpen(_ act: @escaping @Sendable (AbortFlag) -> Void) { state.withLock { $0.onOpen = act } }
    func onRun(_ act: @escaping @Sendable () -> Void) { state.withLock { $0.onRun = act } }
    func onFree(_ act: @escaping @Sendable () -> Void) { state.withLock { $0.onFree = act } }
    func failNextOpen() { state.withLock { $0.fails = true } }

    func open(_ abort: AbortFlag) throws -> any SpeechSession {
        let act = try state.withLock { state in
            if state.fails {
                state.fails = false
                throw Missing()
            }
            state.log.opened += 1
            state.log.live += 1
            state.log.mostLive = max(state.log.mostLive, state.log.live)
            return state.onOpen
        }
        act(abort)
        return Session(models: self)
    }

    private final class Session: SpeechSession {
        private let models: StubModels

        init(models: StubModels) { self.models = models }

        deinit {
            models.state.withLock { $0.onFree }()
            models.state.withLock { $0.log.live -= 1 }
        }

        func run(_ samples: [Float]) throws -> Transcript {
            let act = models.state.withLock { state in
                state.log.runs += 1
                return state.onRun
            }
            act()
            return StubModels.transcript
        }
    }
}
