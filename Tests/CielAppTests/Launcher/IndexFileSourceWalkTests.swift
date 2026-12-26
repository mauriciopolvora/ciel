import AppKit
import CielCore
import Foundation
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
        private let file: URL?

        private init(home: URL, file: URL?, closed: [String], denied: Set<String> = []) {
            self.home = home
            self.file = file
            lister = GatedLister(closed: closed, denied: denied)
            store = FileIndexStore(
                file: file, lister: lister,
                walker: { walk in
                    await withCheckedContinuation { done in
                        Thread.detachNewThread { done.resume(returning: walk()) }
                    }
                })
            lister.hold(while: { [weak store] in store?.isIndexing == true })
        }

        init(saves: Bool = false) throws {
            let temporary = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
            defer { free(temporary) }
            let home = URL(fileURLWithPath: String(cString: temporary))
                .appendingPathComponent("ciel-walk-\(UUID().uuidString)")
            self.init(
                home: home, file: saves ? home.appendingPathExtension("index") : nil,
                closed: [home.path + "/Code"])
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

        /// How many rows `query` finds at each folder that an access check opens.
        func rowsAtEachProbe(_ query: String) -> OSAllocatedUnfairLock<[Int]> {
            let rows = OSAllocatedUnfairLock(initialState: [Int]())
            lister.onProbe { [weak store] in
                let count = store?.search(query, usage: Usage()).count ?? 0
                rows.withLock { $0.append(count) }
            }
            return rows
        }

        func save(_ data: Data) throws { try data.write(to: #require(file)) }

        func savedFile() throws -> Data { try Data(contentsOf: #require(file)) }

        func savedIndex() throws -> FileIndex {
            let scope = FileSettings.standard(home: home.path).scope(home: home.path, fullDiskAllowed: true)
            return try FileIndex(decoding: savedFile(), scope: scope)
        }

        /// Indexes the whole home and quits, then launches again on `saved`, held before it lists any folder.
        @MainActor static func relaunched(
            denied: [String] = [], saved change: (HeldWalk) throws -> Data
        ) async throws -> HeldWalk {
            let first = try HeldWalk(saves: true)
            first.openAll()
            try await first.start()
            try await waitUntil { first.store.status.phase == .ready }
            first.store.saveForQuit()
            let saved = try change(first)
            await first.store.configure(nil, fullDiskAllowed: true, home: first.home.path)
            try first.save(saved)
            return await first.launched(denied: denied)
        }

        /// The next launch on the saved file, held before it lists any folder.
        func launched(denied: [String] = []) async -> HeldWalk {
            let next = HeldWalk(
                home: home, file: file, closed: [home.path, path("Code")], denied: Set(denied.map(path)))
            await next.store.configure(
                FileSettings.standard(home: home.path), fullDiskAllowed: true, home: home.path)
            return next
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

    /// Why a launch cannot replay the file events since the save.
    enum Gap: CaseIterable, Sendable {
        case journalReset, noJournal, noEventID, eventIDAhead

        fileprivate func save(_ walk: HeldWalk) throws -> Data {
            var index = try walk.savedIndex()
            switch self {
            case .journalReset: index.deviceUUID = "another journal"
            case .noJournal: index.deviceUUID = nil
            case .noEventID: index.lastEventID = 0
            case .eventIDAhead: index.lastEventID = .max
            }
            return try index.encoded()
        }
    }

    @Test(arguments: Gap.allCases)
    func aLaunchThatCannotReplayAnswersFromTheSavedIndexUntilTheWalkEnds(_ gap: Gap) async throws {
        let walk = try await HeldWalk.relaunched(saved: gap.save)
        defer { walk.openAll() }
        #expect(walk.store.isIndexing && walk.store.readyIndex == nil)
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

    enum Unusable: CaseIterable, Sendable {
        case otherExclusions, otherFormat, cut, empty, noIndex

        fileprivate func save(_ walk: HeldWalk) throws -> Data {
            var data = try walk.savedFile()
            switch self {
            case .otherExclusions:
                let settings = FileSettings.standard(home: walk.home.path)
                    .adding(exclusion: walk.path("Documents"))
                var index = FileIndex(scope: settings.scope(home: walk.home.path, fullDiskAllowed: true))
                _ = index.walk(lister: POSIXLister())
                #expect(index.contains(path: walk.path("Code/app/README.md")))
                return try index.encoded()
            case .otherFormat: data[8] &+= 1
            case .cut: data = data.prefix(data.count / 2)
            case .empty: data = Data()
            case .noIndex: data[0] &+= 1
            }
            return data
        }
    }

    @Test(arguments: Unusable.allCases)
    func aLaunchShowsNoRowsOfASavedIndexThatItCannotUse(_ file: Unusable) async throws {
        let walk = try await HeldWalk.relaunched(saved: file.save)
        defer { walk.openAll() }
        #expect(walk.store.isIndexing && !walk.store.isRescanning)
        #expect(walk.store.search("readme", usage: Usage()).isEmpty)
        #expect(await walk.search("readme", waitLimit: .milliseconds(200)).isEmpty)
        walk.openAll()
        #expect(await walk.search("readme") == [walk.path("Code/app/README.md")])
        await walk.stop()
    }

    @Test func aLaunchChecksAccessBeforeItShowsTheSavedNamesDuringTheWalk() async throws {
        let walk = try await HeldWalk.relaunched(denied: ["Documents"], saved: Gap.noJournal.save)
        defer { walk.openAll() }
        #expect(walk.store.isRescanning)
        #expect(walk.store.status.access.denied == ["Documents"])
        #expect(walk.store.search("ledger", usage: Usage()).isEmpty)
        #expect(await walk.search("readme") == [walk.path("Code/app/README.md")])
        await walk.stop()
    }

    @Test(arguments: ScopeChange.allCases)
    func aScopeChangeDuringTheWalkOfALaunchDropsTheSavedRowsAtOnce(_ change: ScopeChange) async throws {
        let walk = try await HeldWalk.relaunched(saved: Gap.noJournal.save)
        defer { walk.openAll() }
        #expect(
            walk.store.search("ledger", usage: Usage()).map(\.path) == [walk.path("Documents/ledger.txt")])
        await change.apply(to: walk)
        #expect(walk.store.search("ledger", usage: Usage()).isEmpty)
        #expect(await walk.search("ledger", waitLimit: .milliseconds(200)).isEmpty)
        await walk.stop()
    }

    /// The access check waits for the volume, so rows that it leaves in place stay for as long as the volume takes.
    @Test func aScopeChangeWithASavedIndexDropsTheOldRowsBeforeTheAccessCheck() async throws {
        let walk = try HeldWalk(saves: true)
        defer { walk.openAll() }
        try await walk.start()
        try await walk.finishThenHoldTheNextWalk()
        walk.store.saveForQuit()
        let excluded = try Unusable.otherExclusions.save(walk)
        await walk.store.rebuild()
        try walk.save(excluded)
        #expect(walk.store.search("ledger", usage: Usage()).count == 1)
        let rows = walk.rowsAtEachProbe("ledger")
        await ScopeChange.newExclusion.apply(to: walk)
        let found = rows.withLock { $0 }
        #expect(!found.isEmpty && found.allSatisfy { $0 == 0 })
        #expect(walk.store.isRescanning)
        #expect(await walk.search("readme") == [walk.path("Code/app/README.md")])
        await walk.stop()
    }

    @Test func aQuitDuringTheWalkKeepsTheSavedFileAndTheNextLaunchWalksAgain() async throws {
        let quit = try await HeldWalk.relaunched(saved: Gap.journalReset.save)
        defer { quit.openAll() }
        let saved = try quit.savedFile()
        try Data("x".utf8).write(to: URL(fileURLWithPath: quit.path("Code/app/budget.txt")))
        quit.store.saveForQuit()
        #expect(try quit.savedFile() == saved)
        let next = await quit.launched()
        defer { next.openAll() }
        #expect(next.store.isRescanning)
        #expect(await next.search("readme") == [next.path("Code/app/README.md")])
        next.openAll()
        try await waitUntil { next.store.status.phase == .ready }
        next.store.saveForQuit()
        #expect(try next.savedIndex().contains(path: next.path("Code/app/budget.txt")))
        #expect(try next.savedIndex().deviceUUID != "another journal")
        await quit.stop()
        await next.stop()
    }

    /// The saved index has a file that is gone and misses a new one. The meaning index must not follow it.
    @Test func theMeaningIndexWaitsForTheWalkOfALaunch() async throws {
        let walk = try await HeldWalk.relaunched(saved: Gap.noJournal.save)
        defer { walk.openAll() }
        try Data("x".utf8).write(to: URL(fileURLWithPath: walk.path("Code/app/budget.txt")))
        try FileManager.default.removeItem(atPath: walk.path("Code/app/README.md"))
        var disk = FileIndex(scope: try walk.savedIndex().scope)
        _ = disk.walk(lister: POSIXLister())
        let embedder = AxisEmbedder()
        let meaning = MeaningStore(file: nil)
        await meaning.start(MeaningModel(embedder))
        await meaning.sync(disk, pace: .full)
        try await waitUntil { meaning.stats.embedded == disk.count }
        await meaning.sync(walk.store.readyIndex, pace: .full)
        #expect(await walk.search("readme") == [walk.path("Code/app/README.md")])
        #expect(await walk.search("budget", waitLimit: .milliseconds(300)).isEmpty)
        walk.openAll()
        try await waitUntil { walk.store.status.phase == .ready }
        await meaning.sync(walk.store.readyIndex, pace: .full)
        try await waitUntil { meaning.stats.total == disk.count && meaning.stats.embedded == disk.count }
        #expect(await embedder.documents == disk.count)
        await meaning.turnOff()
        await walk.stop()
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

    private let probed = OSAllocatedUnfairLock<@Sendable () -> Void>(initialState: {})
    private let denied: Set<String>

    init(closed folders: [String], denied: Set<String> = []) {
        self.denied = denied
        for folder in folders { close(folder) }
    }

    /// Holds a closed folder only while this is true, because a file event lists folders on the actor of the store.
    func hold(while condition: @escaping @Sendable () -> Bool) { holds.withLock { $0 = condition } }

    func close(_ folder: String) { gates.withLock { $0[folder] = DispatchSemaphore(value: 0) } }

    func open(_ folder: String) { gates.withLock { $0.removeValue(forKey: folder) }?.signal() }

    func onProbe(_ action: @escaping @Sendable () -> Void) { probed.withLock { $0 = action } }

    /// Never waits at a closed folder, because an access check runs on the actor of the store.
    func probe(_ path: String) throws(ListError) {
        probed.withLock { $0 }()
        if denied.contains(path) { throw .denied }
        try POSIXLister().probe(path)
    }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        if let gate = gates.withLock({ $0[path] }), holds.withLock({ $0 })() {
            gate.wait()
            gate.signal()
        }
        if denied.contains(path) { throw .denied }
        return try POSIXLister().list(path)
    }
}
