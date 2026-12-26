import AppKit
import CielCore
import Testing
import os

@testable import CielApp

@MainActor @Suite("Index file source during a walk", .timeLimit(.minutes(1)))
struct IndexFileSourceWalkTests {
    /// A walk that lists the home, then waits at `Code` until the test opens it.
    ///
    /// WARNING: the walk runs on its own thread. The tasks of every test share one thread for each core, so on a runner
    /// with 3 cores a few held walks in that pool stop every other test.
    fileprivate struct HeldWalk {
        let home: URL
        let store: FileIndexStore
        private let lister: GatedLister

        init() throws {
            let temporary = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
            defer { free(temporary) }
            home = URL(fileURLWithPath: String(cString: temporary))
                .appendingPathComponent("ciel-walk-\(UUID().uuidString)")
            lister = GatedLister(closed: [home.path + "/Code"])
            store = FileIndexStore(
                file: nil, lister: lister,
                walker: { walk in
                    await withCheckedContinuation { done in
                        Thread.detachNewThread { done.resume(returning: walk()) }
                    }
                })
            lister.hold(while: { [weak store] in store?.isIndexing == true })
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent("Code/app"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
            for file in [
                "notes.txt", "Documents/ledger.txt", "Code/app/notes.txt", "Code/app/README.md",
            ] {
                try Data("x".utf8).write(to: home.appendingPathComponent(file))
            }
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_500_000_000)],
                ofItemAtPath: path("notes.txt"))
        }

        func path(_ file: String) -> String { home.path + "/" + file }

        /// Indexes the whole home, then holds the next walk before it lists any folder.
        @MainActor func finishThenHoldTheNextWalk() async throws {
            openAll()
            try await waitUntil { store.status.phase == .ready }
            lister.close(home.path)
            lister.close(path("Code"))
        }

        @MainActor func start() async throws {
            await store.configure(
                FileSettings.standard(home: home.path), fullDiskAllowed: true, home: home.path)
            try await waitUntil { !store.search("notes", usage: Usage()).isEmpty }
        }

        /// The default limit is longer than the time limit of this suite, so a search that only its limit ends fails.
        func search(_ query: String, waitLimit: Duration = .seconds(90)) async -> [String?] {
            await IndexFileSource(store: store, waitLimit: waitLimit).files(for: query, usage: Usage())
                .map(\.path)
        }

        func openAll() {
            lister.open(home.path)
            lister.open(path("Code"))
        }

        func stop() async {
            await store.configure(nil, fullDiskAllowed: true, home: home.path)
            try? FileManager.default.removeItem(at: home)
        }
    }

    @Test func aFirstWalkWithAMatchInAnIndexedFolderStillWaitsForTheEnd() async throws {
        let walk = try HeldWalk()
        defer { walk.openAll() }
        try await walk.start()
        #expect(!walk.store.isRescanning)
        let answered = OSAllocatedUnfairLock(initialState: false)
        let notes = Task {
            let found = await walk.search("notes")
            answered.withLock { $0 = true }
            return found
        }
        #expect(await walk.search("notes", waitLimit: .milliseconds(300)) == [walk.path("notes.txt")])
        #expect(!answered.withLock { $0 })
        #expect(walk.store.isIndexing)
        walk.openAll()
        #expect(await notes.value == [walk.path("Code/app/notes.txt"), walk.path("notes.txt")])
        await walk.stop()
    }

    /// Picks the second of two files during a rescan that finds a newer third one, then presses Return after it ends.
    @Test(arguments: [false, true])
    func thePickedFileStaysPickedAfterARescanUnlessItIsGone(deleted: Bool) async throws {
        let walk = try HeldWalk()
        defer { walk.openAll() }
        try await walk.start()
        try await walk.finishThenHoldTheNextWalk()
        let store = walk.store
        let view = LauncherView(
            frame: NSRect(x: 0, y: 0, width: LauncherView.width, height: LauncherView.initialHeight))
        var opened: [String?] = []
        view.onExecute = { entry, _ in opened.append(entry.path) }
        view.fileSource = IndexFileSource(store: store)
        view.setFileSearch(enabled: true)
        await store.rebuild()
        let last = OSAllocatedUnfairLock(initialState: store.status)
        store.observe {
            let status = store.status
            let previous = last.withLock { last in
                defer { last = status }
                return last
            }
            if status.changesResults(since: previous) { view.searchFilesAgain() }
        }
        view.searchField.stringValue = "notes"
        view.updateResults()
        try await waitUntil { view.results.count == 2 }
        #expect(store.isIndexing)
        #expect(view.results.map(\.path) == [walk.path("Code/app/notes.txt"), walk.path("notes.txt")])
        let down = #selector(NSResponder.moveDown(_:))
        #expect(view.control(view.searchField, textView: NSTextView(), doCommandBy: down))
        #expect(view.table.selectedRow == 1)
        try Data("x".utf8).write(to: URL(fileURLWithPath: walk.path("Code/notes.txt")))
        if deleted { try FileManager.default.removeItem(atPath: walk.path("notes.txt")) }
        walk.openAll()
        try await waitUntil { view.results.contains { $0.path == walk.path("Code/notes.txt") } }
        #expect(view.results.contains { $0.path == walk.path("notes.txt") } == !deleted)
        #expect(view.table.selectedRow == (deleted ? -1 : 2))
        view.executeSelected()
        #expect(opened == (deleted ? [] : [walk.path("notes.txt")]))
        await walk.stop()
    }

    @Test(arguments: [false, true])
    func aRescanOfTheSameFoldersAnswersFromTheOldIndexUntilItEnds(eventsDropped: Bool) async throws {
        let walk = try HeldWalk()
        defer { walk.openAll() }
        try await walk.start()
        try await walk.finishThenHoldTheNextWalk()
        if eventsDropped {
            let dropped = FileEvent(path: walk.home.path, flags: .userDropped, id: 1)
            await walk.store.receive([dropped], generation: walk.store.generation)
        } else {
            await walk.store.rebuild()
        }
        #expect(walk.store.status.phase == .indexing)
        #expect(walk.store.status.count == 0)
        #expect(walk.store.readyIndex == nil)
        #expect(await walk.search("readme") == [walk.path("Code/app/README.md")])
        try Data("x".utf8).write(to: URL(fileURLWithPath: walk.path("Code/app/budget.txt")))
        try FileManager.default.removeItem(atPath: walk.path("Code/app/README.md"))
        let budget = Task { await walk.search("budget") }
        #expect(await walk.search("budget", waitLimit: .milliseconds(300)).isEmpty)
        walk.openAll()
        #expect(await budget.value == [walk.path("Code/app/budget.txt")])
        try await waitUntil { walk.store.status.phase == .ready }
        #expect(walk.store.search("readme", usage: Usage()).isEmpty)
        await walk.stop()
    }

    @Test func aSecondRescanDuringTheFirstKeepsTheOldIndex() async throws {
        let walk = try HeldWalk()
        defer { walk.openAll() }
        try await walk.start()
        try await walk.finishThenHoldTheNextWalk()
        await walk.store.rebuild()
        await walk.store.rebuild()
        #expect(walk.store.isIndexing)
        #expect(await walk.search("readme") == [walk.path("Code/app/README.md")])
        await walk.stop()
    }

    enum ScopeChange: CaseIterable, Sendable {
        case removedFolder, newExclusion, fullDiskAccessOff

        @MainActor fileprivate func apply(to walk: HeldWalk) async {
            let settings = FileSettings.standard(home: walk.home.path)
            let next =
                switch self {
                case .removedFolder: FileSettings(folders: [walk.path("Code")])
                case .newExclusion: settings.adding(exclusion: walk.path("Documents"))
                case .fullDiskAccessOff: settings
                }
            await walk.store.configure(
                next, fullDiskAllowed: self != .fullDiskAccessOff, home: walk.home.path)
        }
    }

    @Test(arguments: ScopeChange.allCases, [false, true])
    func aScopeChangeDropsTheOldRowsAtOnce(_ change: ScopeChange, duringARescan: Bool) async throws {
        let walk = try HeldWalk()
        defer { walk.openAll() }
        try await walk.start()
        try await walk.finishThenHoldTheNextWalk()
        if duringARescan { await walk.store.rebuild() }
        #expect(
            walk.store.search("ledger", usage: Usage()).map(\.path) == [walk.path("Documents/ledger.txt")])
        await change.apply(to: walk)
        #expect(walk.store.search("ledger", usage: Usage()).isEmpty)
        #expect(await walk.search("ledger", waitLimit: .milliseconds(200)).isEmpty)
        walk.openAll()
        try await waitUntil { walk.store.status.phase == .ready }
        #expect(walk.store.search("ledger", usage: Usage()).isEmpty)
        #expect(walk.store.search("readme", usage: Usage()).map(\.path) == [walk.path("Code/app/README.md")])
        await walk.stop()
    }

    @Test(arguments: ScopeChange.allCases)
    func aRebuildAfterAScopeChangeKeepsTheOldRowsOut(_ change: ScopeChange) async throws {
        let walk = try HeldWalk()
        defer { walk.openAll() }
        try await walk.start()
        try await walk.finishThenHoldTheNextWalk()
        await change.apply(to: walk)
        await walk.store.rebuild()
        #expect(walk.store.isIndexing)
        #expect(walk.store.search("ledger", usage: Usage()).isEmpty)
        #expect(await walk.search("ledger", waitLimit: .milliseconds(200)).isEmpty)
        walk.openAll()
        try await waitUntil { walk.store.status.phase == .ready }
        #expect(walk.store.search("ledger", usage: Usage()).isEmpty)
        #expect(walk.store.search("readme", usage: Usage()).map(\.path) == [walk.path("Code/app/README.md")])
        await walk.stop()
    }
}

private final class GatedLister: DirectoryLister {
    private let gates = OSAllocatedUnfairLock(initialState: [String: DispatchSemaphore]())
    private let holds = OSAllocatedUnfairLock<@Sendable () -> Bool>(initialState: { false })

    init(closed folders: [String]) {
        for folder in folders { close(folder) }
    }

    /// Holds a closed folder only while this is true, because a file event lists folders on the actor of the store.
    func hold(while condition: @escaping @Sendable () -> Bool) { holds.withLock { $0 = condition } }

    func close(_ folder: String) { gates.withLock { $0[folder] = DispatchSemaphore(value: 0) } }

    func open(_ folder: String) { gates.withLock { $0.removeValue(forKey: folder) }?.signal() }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        if let gate = gates.withLock({ $0[path] }), holds.withLock({ $0 })() {
            gate.wait()
            gate.signal()
        }
        return try POSIXLister().list(path)
    }
}
