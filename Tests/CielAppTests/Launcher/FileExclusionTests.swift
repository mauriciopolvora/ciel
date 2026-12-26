import CielCore
import Foundation
import Testing
import os

@testable import CielApp

@MainActor @Suite("File exclusions", .serialized, .timeLimit(.minutes(1)))
struct FileExclusionTests {
    let home: URL
    let file: URL
    let settings: FileSettings
    let excluded: FileSettings

    init() throws {
        let temporary = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(temporary) }
        home = URL(fileURLWithPath: String(cString: temporary))
            .appendingPathComponent("ciel-exclusion-\(UUID().uuidString)")
        file = home.appendingPathExtension("index")
        settings = FileSettings.standard(home: home.path)
        excluded = settings.adding(exclusion: home.path + "/Code")
        for folder in ["Code/app", "Plans"] {
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for name in ["Code/app/README.md", "Plans/budget.txt", "notes.txt"] { try write(name) }
    }

    private func write(_ name: String) throws {
        try Data("x".utf8).write(to: home.appendingPathComponent(name))
    }

    private func configure(_ store: FileIndexStore, _ settings: FileSettings?) async {
        await store.configure(settings, fullDiskAllowed: true, home: home.path)
    }

    private func ready(_ store: FileIndexStore) async throws {
        try await waitUntil { store.status.phase == .ready }
    }

    private func finish(_ stores: FileIndexStore...) async {
        for store in stores { await configure(store, nil) }
        try? FileManager.default.removeItem(at: home)
    }

    private func finds(_ store: FileIndexStore, _ query: String) -> Bool {
        !store.search(query, usage: Usage()).isEmpty
    }

    @Test func anAddedExclusionLeavesTheIndexReadyWithoutAWalk() async throws {
        let lister = FailingLister()
        let store = FileIndexStore(file: file, lister: lister)
        await configure(store, settings)
        try await ready(store)
        #expect(finds(store, "readme"))
        let before = store.status
        let observed = OSAllocatedUnfairLock(initialState: 0)
        store.observe { observed.withLock { $0 += 1 } }
        lister.failFromNowOn()
        await configure(store, excluded)
        let after = store.status
        #expect(after.phase == .ready && after.count < before.count && after.changesResults(since: before))
        #expect(!finds(store, "readme") && finds(store, "budget"))
        try await waitUntil { observed.withLock { $0 } > 0 }
        await finish(store)
    }

    @Test func theNarrowedIndexIsSavedAfterFiveSecondsAndOpensReadyAtTheNextLaunch() async throws {
        let clock = ManualTicker()
        let store = FileIndexStore(file: file, lister: BulkLister(), ticker: clock.ticker)
        await configure(store, settings)
        try await ready(store)
        store.saveForQuit()
        await configure(store, excluded)
        let scope = excluded.scope(home: home.path, fullDiskAllowed: true)
        let saved = { try? FileIndex(decoding: Data(contentsOf: file), scope: scope) }
        #expect(saved()?.count == nil)
        try await waitUntil { clock.deadlines == [FileIndexStore.newIndexSaveDelay] }
        clock.advance(by: FileIndexStore.newIndexSaveDelay)
        try await waitUntil { saved()?.count == store.status.count }
        let next = FileIndexStore(file: file, lister: BulkLister())
        await configure(next, excluded)
        #expect(next.status.phase == .ready)
        #expect(!finds(next, "readme") && finds(next, "budget"))
        await finish(store, next)
    }

    @Test func aFailedSaveOfTheNarrowedIndexIsTriedAgainFiveSecondsAfterTheNextEvent() async throws {
        let clock = ManualTicker()
        let failures = OSAllocatedUnfairLock(initialState: 0)
        let store = FileIndexStore(file: file, lister: BulkLister(), ticker: clock.ticker) { data, file in
            if failures.withLock({ $0 }) > 0 {
                failures.withLock { $0 += 1 }
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try data.write(to: file, options: .atomic)
        }
        await configure(store, settings)
        try await ready(store)
        store.saveForQuit()
        failures.withLock { $0 = 1 }
        await configure(store, excluded)
        try await waitUntil { clock.deadlines == [FileIndexStore.newIndexSaveDelay] }
        clock.advance(by: FileIndexStore.newIndexSaveDelay)
        try await waitUntil { failures.withLock { $0 } == 2 }
        failures.withLock { $0 = 0 }
        let ignored = FileEvent(
            path: home.path + "/Library/Application Support/Chat", id: FileEventStream.currentEventID())
        await store.receive([ignored], generation: store.generation)
        try await waitUntil { clock.deadlines == [FileIndexStore.newIndexSaveDelay * 2] }
        clock.advance(by: FileIndexStore.newIndexSaveDelay)
        let scope = excluded.scope(home: home.path, fullDiskAllowed: true)
        try await waitUntil {
            (try? FileIndex(decoding: Data(contentsOf: file), scope: scope))?.count == store.status.count
        }
        await finish(store)
    }

    @Test func theWatcherKeepsTheEventsOfOtherFoldersAndIgnoresTheExcludedOne() async throws {
        let store = FileIndexStore(file: file, lister: BulkLister())
        await configure(store, settings)
        try await ready(store)
        try write("Plans/before.txt")
        await configure(store, excluded)
        try write("Code/app/ignored.txt")
        try write("Plans/after.txt")
        try await waitUntil(polls: 10000) { finds(store, "before") && finds(store, "after") }
        let events = ["/Code/app", "/Code", ""].enumerated().map { number, path in
            FileEvent(path: home.path + path, id: FileEventStream.currentEventID() + UInt64(number))
        }
        await store.receive(events, generation: store.generation)
        #expect(!finds(store, "ignored") && !finds(store, "readme"))
        await finish(store)
    }

    @Test func anExclusionDuringAWalkStartsTheWalkAgain() async throws {
        let store = FileIndexStore(file: file, lister: BulkLister())
        let phases = await store.phases(afterEach: [settings, excluded], home: home.path)
        #expect(phases == [.indexing, .indexing])
        try await ready(store)
        #expect(!finds(store, "readme") && finds(store, "budget"))
        await finish(store)
    }

    @Test func aRemovedExclusionBringsTheFilesBack() async throws {
        let store = FileIndexStore(file: file, lister: BulkLister())
        await configure(store, settings)
        try await ready(store)
        await configure(store, excluded)
        #expect(!finds(store, "readme"))
        await configure(store, settings)
        try await ready(store)
        #expect(finds(store, "readme"))
        await finish(store)
    }

    @Test func theExcludedNamesLeaveTheMeaningIndex() async throws {
        let store = FileIndexStore(file: file, lister: BulkLister())
        let meaning = MeaningStore(file: nil)
        await configure(store, settings)
        try await ready(store)
        let before = try #require(store.readyIndex)
        await meaning.start(MeaningModel(AxisEmbedder()))
        await meaning.sync(before, pace: .full)
        try await waitUntil { meaning.stats.embedded == before.count }
        await configure(store, excluded)
        let after = try #require(store.readyIndex)
        #expect(after.count < before.count)
        await meaning.sync(after, pace: .full)
        try await waitUntil { meaning.stats.embedded == after.count }
        await meaning.turnOff()
        await finish(store)
    }
}

extension FileIndexStore {
    /// Runs on the actor from start to end, and a walk needs the actor to finish, so each change after the first one
    /// comes during a walk without a lister that holds a thread.
    fileprivate func phases(afterEach changes: [FileSettings], home: String) -> [FileIndexStatus.Phase] {
        changes.map { settings in
            configure(settings, fullDiskAllowed: true, home: home)
            return status.phase
        }
    }
}

/// Fails each listing once told to, so a walk can only end with an empty index.
///
/// WARNING: it must not wait instead. A late file event lists folders on the actor of the store, so a lister that waits
/// there stops the next `configure`. A failed listing leaves the index as it is.
private final class FailingLister: DirectoryLister {
    private let fails = OSAllocatedUnfairLock(initialState: false)

    func failFromNowOn() { fails.withLock { $0 = true } }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        if fails.withLock({ $0 }) { throw .failed(EIO) }
        return try BulkLister().list(path)
    }
}
