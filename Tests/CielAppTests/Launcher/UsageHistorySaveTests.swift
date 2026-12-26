import CielCore
import Foundation
import Testing
import os

@testable import CielApp

@MainActor @Suite
struct UsageHistorySaveTests {
    private let clock = ManualTicker()
    private let writes = OperationQueue()

    @Test func anOpenIsInMemoryAtOnceAndOnDiskAfterTheDelay() async throws {
        try await withSuite { suite, history in
            history.record("safari", query: "Saf", at: Date(timeIntervalSince1970: 100))
            #expect(
                history.usage
                    == Usage(
                        counts: ["safari": 1], lastUsed: ["safari": 100],
                        picks: [Usage.Pick(query: "saf", id: "safari")]))
            #expect(Self.stored(suite) == Usage())
            try await endOfDelay()
            try await waitUntil { Self.stored(suite) == history.usage }
        }
    }

    @Test func opensInOneDelayShareOneWrite() async throws {
        try await withSuite { suite, history in
            history.record("safari")
            try await waitUntil { clock.deadlines == [UsageHistory.saveDelay] }
            for index in 0..<9 { history.record("app\(index)", query: "app") }
            #expect(clock.deadlines == [UsageHistory.saveDelay])
            #expect(Self.stored(suite) == Usage())
            clock.advance(by: UsageHistory.saveDelay)
            try await waitUntil { Self.stored(suite) == history.usage }
            #expect(history.usage.counts.count == 10)
            #expect(clock.deadlines.isEmpty)
            history.record("safari")
            try await endOfDelay()
            try await waitUntil { Self.stored(suite).counts["safari"] == 2 }
        }
    }

    @Test func aQuitRightAfterAnOpenSavesIt() async throws {
        try await withSuite { suite, history in
            history.record("safari", query: "saf")
            history.saveForQuit()
            #expect(Self.stored(suite) == history.usage)
            history.record("finder", query: "fin")
            #expect(Self.stored(suite) == history.usage)
            #expect(Self.stored(suite).counts == ["safari": 1, "finder": 1])
        }
    }

    @Test func aWriteThatDidNotStartBeforeTheQuitNeverLands() async throws {
        try await withSuite { suite, history in
            writes.isSuspended = true
            history.record("safari", query: "saf")
            try await endOfDelay()
            try await waitUntil { writes.operationCount == 1 }
            history.record("finder", query: "fin")
            history.saveForQuit()
            #expect(Self.stored(suite) == history.usage)
            writes.isSuspended = false
            try await waitUntil { writes.operationCount == 0 }
            #expect(Self.stored(suite) == history.usage)
        }
    }

    @Test func aWriteThatRunsDuringTheQuitLandsBeforeTheFinalSave() async throws {
        let suite = "ciel.usage-save.test." + UUID().uuidString
        defer { UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite) }
        let slow = SlowStore()
        let history = UsageHistory(
            defaults: SettingsStore(SlowStore.Quit(slow, suite: suite)),
            reopen: { SettingsStore(SlowStore.Background(slow, suite: suite)) }, writes: writes,
            sleep: clock.ticker.sleep)
        history.record("safari", query: "saf")
        try await endOfDelay()
        try await waitUntil { slow.isHolding }
        history.record("finder", query: "fin")
        history.saveForQuit()
        #expect(Self.stored(suite) == history.usage)
        try await waitUntil { writes.operationCount == 0 }
        #expect(Self.stored(suite) == history.usage)
    }

    @Test func aWriteThatLandsAfterTheQuitGaveUpKeepsTheNewestOpen() async throws {
        try await withSuite { suite, _ in
            let slow = SlowStore()
            let history = UsageHistory(
                defaults: SettingsStore(UserDefaults(suiteName: suite)!),
                reopen: { SettingsStore(SlowStore.Background(slow, suite: suite)) }, writes: writes,
                sleep: clock.ticker.sleep)
            history.record("safari", query: "saf")
            try await endOfDelay()
            try await waitUntil { slow.isHolding }
            history.record("finder", query: "fin")
            history.saveForQuit()
            history.record("notes", query: "not")
            #expect(Self.stored(suite) == history.usage)
            slow.letGo()
            try await waitUntil { writes.operationCount == 0 }
            #expect(Self.stored(suite) == history.usage)
        }
    }

    /// A write waits for the main queue observers of the settings, and a quit can hold the main queue until it ends.
    @Test func aQuitEndsWhileABackgroundWriteWaitsForAnObserver() async throws {
        try await withSuite { suite, history in
            let observer = HeldObserver(of: writes)
            history.record("safari", query: "saf")
            try await endOfDelay()
            try await waitUntil { observer.isHolding }
            history.record("finder", query: "fin")
            history.saveForQuit()
            #expect(Self.stored(suite) == history.usage)
            observer.letGo()
            try await waitUntil { observer.hasEnded && writes.operationCount == 0 }
            #expect(Self.stored(suite) == history.usage)
        }
    }

    @Test func anOpenDuringABackgroundWriteIsSavedAfterTheNextDelay() async throws {
        try await withSuite { suite, history in
            let observer = HeldObserver(of: writes)
            history.record("safari", query: "saf")
            try await endOfDelay()
            try await waitUntil { observer.isHolding }
            history.record("safari", query: "saf")
            observer.letGo()
            try await endOfDelay()
            try await waitUntil { Self.stored(suite) == history.usage }
            #expect(history.usage.counts == ["safari": 2])
        }
    }

    @Test func aCrashBeforeTheWriteLosesOnlyTheOpensOfTheDelay() async throws {
        try await withSuite { suite, history in
            history.record("safari", query: "saf")
            let saved = history.usage
            try await endOfDelay()
            try await waitUntil { Self.stored(suite) == saved }
            history.record("finder", query: "fin")
            #expect(history.usage != saved)
            #expect(Self.stored(suite) == saved)
        }
    }

    @Test func anOldCielReadsWhatItWouldHaveWritten() async throws {
        try await withSuite { suite, history in
            let oracle = "ciel.usage-oracle.test." + UUID().uuidString
            let defaults = UserDefaults(suiteName: oracle)!
            defer { defaults.removePersistentDomain(forName: oracle) }
            let old = WriteOnEveryOpen(defaults: defaults)
            let queries: [String?] = ["Saf", "  First   T ", nil, "é", "", "f", "saf", "É"]
            for step in 0..<700 {
                let id = "file:/Users/ana/Documents/\(step * 7 % 130).pdf"
                let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(step) * 0.25)
                old.record(id, query: queries[step % 8], at: date)
                history.record(id, query: queries[step % 8], at: date)
                if step == 300 {
                    try await endOfDelay()
                    try await waitUntil { Self.stored(suite) == history.usage }
                    #expect(try Self.file(suite) == Self.file(oracle))
                }
            }
            history.saveForQuit()
            #expect(try Self.file(suite) == Self.file(oracle))
        }
    }

    private func withSuite(_ body: (String, UsageHistory) async throws -> Void) async throws {
        let suite = "ciel.usage-save.test." + UUID().uuidString
        defer { UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite) }
        try await body(
            suite,
            UsageHistory(
                defaults: SettingsStore(emptySuite: suite), writes: writes, sleep: clock.ticker.sleep))
    }

    private func endOfDelay() async throws {
        try await waitUntil { !clock.deadlines.isEmpty }
        clock.advance(by: UsageHistory.saveDelay)
    }

    /// What a relaunch reads.
    private static func stored(_ suite: String) -> Usage {
        UsageHistory(defaults: SettingsStore(UserDefaults(suiteName: suite)!)).usage
    }

    /// The stored values with their types, in the order of their keys.
    private static func file(_ suite: String) throws -> String {
        let defaults = UserDefaults(suiteName: suite)!
        let values = ["usage", "lastUsed", "picks"].compactMap { key in
            defaults.object(forKey: key).map { (key, $0) }
        }
        let data = try PropertyListSerialization.data(
            fromPropertyList: Dictionary(uniqueKeysWithValues: values), format: .xml, options: 0)
        return String(decoding: data, as: UTF8.self)
    }
}

/// Holds the first background write before it reaches the store, until `letGo`. A quit holds the main thread, so `Quit`
/// lets the write go when the quit uses the store.
private final class SlowStore: Sendable {
    private enum Phase { case waiting, holding, released }
    private let phase = OSAllocatedUnfairLock(initialState: Phase.waiting)
    private let gate = DispatchSemaphore(value: 0)

    var isHolding: Bool { phase.withLock { $0 == .holding } }

    private func hold() {
        let first = phase.withLock { phase -> Bool in
            guard phase == .waiting else { return false }
            phase = .holding
            return true
        }
        if first { gate.wait() }
    }

    func letGo() {
        let held = phase.withLock { phase -> Bool in
            guard phase == .holding else { return false }
            phase = .released
            return true
        }
        if held { gate.signal() }
    }

    final class Background: UserDefaults {
        private let slow: SlowStore

        init(_ slow: SlowStore, suite: String) {
            self.slow = slow
            super.init(suiteName: suite)!
        }

        override func set(_ value: Any?, forKey key: String) {
            slow.hold()
            super.set(value, forKey: key)
        }
    }

    final class Quit: UserDefaults {
        private let slow: SlowStore

        init(_ slow: SlowStore, suite: String) {
            self.slow = slow
            super.init(suiteName: suite)!
        }

        override func dictionary(forKey key: String) -> [String: Any]? {
            defer { slow.letGo() }
            return super.dictionary(forKey: key)
        }

        override func set(_ value: Any?, forKey key: String) {
            super.set(value, forKey: key)
            if key == "picks" { slow.letGo() }
        }
    }
}

/// Holds the first background write of `writes` when it tells the observers of the settings, until `letGo`.
@MainActor private final class HeldObserver {
    private enum Phase { case waiting, holding, ended }
    private let phase = OSAllocatedUnfairLock(initialState: Phase.waiting)
    private let gate = DispatchSemaphore(value: 0)
    private let cleanup: Cleanup

    var isHolding: Bool { phase.withLock { $0 == .holding } }
    var hasEnded: Bool { phase.withLock { $0 == .ended } }

    init(of writes: OperationQueue) {
        let token = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: nil
        ) { [phase, gate] _ in
            guard OperationQueue.current === writes else { return }
            let first = phase.withLock { phase -> Bool in
                guard phase == .waiting else { return false }
                phase = .holding
                return true
            }
            guard first else { return }
            gate.wait()
            phase.withLock { $0 = .ended }
        }
        cleanup = Cleanup { NotificationCenter.default.removeObserver(token) }
    }

    func letGo() { gate.signal() }
}

/// `UsageHistory` of Ciel before the delayed write.
private final class WriteOnEveryOpen {
    private let defaults: UserDefaults
    private var usage = Usage()

    init(defaults: UserDefaults) { self.defaults = defaults }

    func record(_ id: String, query: String?, at date: Date) {
        usage.counts[id] = min(Int.max - 1, max(0, usage.counts[id, default: 0])) + 1
        usage.lastUsed[id] = date.timeIntervalSince1970
        defaults.set(usage.counts, forKey: "usage")
        defaults.set(usage.lastUsed, forKey: "lastUsed")
        guard let key = query.map(SearchEngine.queryKey), !key.isEmpty else { return }
        usage.picks.append(Usage.Pick(query: key, id: id))
        usage.picks.removeFirst(max(0, usage.picks.count - UsageHistory.pickLimit))
        defaults.set(usage.picks.map { ["query": $0.query, "id": $0.id] }, forKey: "picks")
    }
}
