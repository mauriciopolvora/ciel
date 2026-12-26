import CielCore
import Foundation
import Testing
import os

@testable import CielApp

@Suite("Meaning tail saves", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MeaningTailSaveTests {
    let folder: URL
    let file: URL
    let disk = CountedDisk()

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "ciel-tail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathExtension("index")
    }

    /// Starts a store and saves it with the three names of `folder` read.
    func started(_ embedder: AxisEmbedder = AxisEmbedder()) async throws -> MeaningStore {
        for name in ["2024 taxes.pdf", "lisbon trip.heic", "notes.txt"] { try add(name) }
        let store = MeaningStore(file: file, writer: disk.write, appender: disk.append)
        await store.start(MeaningModel(embedder))
        try await read(store)
        return store
    }

    func add(_ name: String) throws { try Data().write(to: folder.appending(path: name)) }

    func listed() -> FileIndex {
        var files = FileIndex(scope: FileScope(home: folder.path))
        _ = files.walk(lister: BulkLister())
        return files
    }

    func read(_ store: MeaningStore) async throws {
        await store.sync(listed(), pace: .full)
        await store.worker?.value
        store.saveForQuit()
    }

    func saved() throws -> Set<String> {
        let data = try Data(contentsOf: file)
        return Set(try MeaningIndex(decoding: data, model: ModelFile.embeddingGemma2.sha256).paths)
    }

    func clean(_ store: MeaningStore) async {
        await store.turnOff()
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func aNewAndARemovedNameAddTheirRecordsAndARelaunchReadsNoNameAgain() async throws {
        let store = try await started()
        #expect(disk.wholes == 1 && disk.tails.isEmpty)
        try add("new.txt")
        try await read(store)
        try FileManager.default.removeItem(at: folder.appending(path: "notes.txt"))
        try await read(store)
        store.saveForQuit()
        let path = folder.path.utf8.count
        #expect(disk.wholes == 1 && disk.tails == [path + 8 + 272, path + 10 + 12])
        #expect(try saved() == Set(listed().paths))

        let embedder = AxisEmbedder()
        let next = MeaningStore(file: file, writer: disk.write, appender: disk.append)
        await next.start(MeaningModel(embedder))
        try add("after.txt")
        try await read(next)
        #expect(await embedder.documents == 1)
        #expect(disk.wholes == 1 && disk.tails.count == 3)
        #expect(try saved() == Set(listed().paths))
        await clean(next)
    }

    @Test func aTornAppendReadsItsNamesAndOneRowAgainAndTheNextSaveIsWhole() async throws {
        let store = try await started()
        try add("new.txt")
        try await read(store)
        await store.close()
        let handle = try FileHandle(forUpdating: file)
        try handle.truncate(atOffset: handle.seekToEnd() - 5)
        try handle.close()

        let embedder = AxisEmbedder()
        let next = MeaningStore(file: file, writer: disk.write, appender: disk.append)
        await next.start(MeaningModel(embedder))
        try await read(next)
        #expect(await embedder.documents == 2)
        #expect(disk.wholes == 2)
        #expect(try saved() == Set(listed().paths))
        await clean(next)
    }

    @Test func aFullDiskLeavesTheFileAsItWasAndALaterSaveAddsEveryName() async throws {
        let store = try await started()
        let before = try Data(contentsOf: file)
        disk.isFull = true
        for name in ["one.txt", "two.txt"] {
            try add(name)
            try await read(store)
            #expect(try Data(contentsOf: file) == before)
        }
        #expect(disk.wholes == 1 && disk.tails.isEmpty)
        disk.isFull = false
        store.saveForQuit()
        #expect(disk.wholes == 1 && disk.tails.count == 1)
        #expect(try saved() == Set(listed().paths))
        await clean(store)
    }

    /// Each saved row, because an append and a whole file can have the same rows in another order.
    func savedRows() throws -> [String: Data] {
        let index = try MeaningIndex(
            decoding: Data(contentsOf: file), model: ModelFile.embeddingGemma2.sha256)
        return Dictionary(
            uniqueKeysWithValues: index.paths.map { path in
                var row = index
                row.keep { $0 == path }
                return (path, row.encoded())
            })
    }

    @Test(arguments: [false, true])
    func aMovedFolderAddsItsRecordsAndTheFileHasTheRowsOfAWholeOne(full: Bool) async throws {
        try FileManager.default.createDirectory(
            at: folder.appending(path: "1/p/q"), withIntermediateDirectories: true)
        for name in ["1/p/q/taxes.pdf", "1/p/q/trip.heic"] { try add(name) }
        var files = listed()
        let embedder = TextEmbedder()
        let store = MeaningStore(file: file, writer: disk.write, appender: disk.append)
        func save(_ files: FileIndex) async {
            await store.sync(files, pace: .full)
            await store.worker?.value
            store.saveForQuit()
        }
        await store.start(MeaningModel(embedder))
        await save(files)
        let names = await embedder.texts.count
        try FileManager.default.moveItem(
            at: folder.appending(path: "1"), to: folder.appending(path: "a longer name"))
        if full {
            files = listed()
        } else {
            _ = files.apply([FileEvent(path: folder.path, id: files.lastEventID + 1)], lister: BulkLister())
        }
        await save(files)
        #expect(await store.comparisons == (full ? 2 : 1))
        #expect(await embedder.texts.count < 2 * names)
        #expect(disk.wholes == 1 && disk.tails.count == 1)
        let appended = try savedRows()
        #expect(Set(appended.keys) == Set(files.paths))

        try FileManager.default.removeItem(at: file)
        let again = MeaningStore(file: file, writer: disk.write, appender: disk.append)
        await again.start(MeaningModel(TextEmbedder()))
        await again.sync(files, pace: .full)
        await again.worker?.value
        again.saveForQuit()
        #expect(disk.wholes == 2)
        #expect(try savedRows() == appended)
        await again.turnOff()
        await clean(store)
    }

    /// The many paths keep the comparison busy past the end of the save. When the comparison starts late the names are
    /// kept too, so a slow computer cannot fail this, and the rounds make up for one that starts late.
    @Test(arguments: 1...5)
    func aSaveThatFailsDuringAComparisonKeepsItsNamesForTheNextSave(round _: Int) async throws {
        let (events, event) = AsyncStream<Void>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        let store = MeaningStore(
            file: file, writer: disk.write,
            appender: { [disk] data, file, size in
                if disk.isFull {
                    event.yield()
                    gate.wait()
                }
                try disk.append(data, to: file, at: size)
            })
        await store.start(MeaningModel(AxisEmbedder()))
        func sync(_ names: [String], _ pace: MeaningPace) async {
            var files = FileIndex(scope: FileScope(home: folder.path))
            _ = files.walk(lister: NameLister(folder: folder.path, names: names))
            await store.sync(files, pace: pace)
        }
        await sync(["gone.txt", "kept.txt"], .full)
        await store.worker?.value
        store.saveForQuit()
        await sync(["gone.txt", "kept.txt", "waiting.txt"], .full)
        await store.worker?.value

        disk.isFull = true
        // The gate parks this thread, never one of the few that Swift's tasks share.
        Thread {
            store.saveForQuit()
            event.yield()
        }.start()
        var next = events.makeAsyncIterator()
        await next.next()
        await sync(["kept.txt", "waiting.txt"] + (0..<20_000).map { "\($0)" }, .paused(.lowPower))
        gate.signal()
        await next.next()
        await store.worker?.value
        disk.isFull = false
        store.saveForQuit()
        #expect(disk.wholes == 1 && disk.tails.count == 1)
        #expect(try saved() == Set(["kept.txt", "waiting.txt"].map { folder.appending(path: $0).path }))
        await clean(store)
    }

    @Test(arguments: [false, true])
    func aFileThatChangedOrWentSinceTheLastSaveIsWrittenWhole(isGone: Bool) async throws {
        let store = try await started()
        if isGone {
            try FileManager.default.removeItem(at: file)
        } else {
            try (Data(contentsOf: file) + [0]).write(to: file)
        }
        try add("new.txt")
        try await read(store)
        #expect(disk.wholes == 2 && disk.tails.isEmpty)
        #expect(try saved() == Set(listed().paths))
        await clean(store)
    }

    @Test func turningOffAndOnStartsAWholeFile() async throws {
        let store = try await started()
        await store.turnOff()
        await store.start(MeaningModel(AxisEmbedder()))
        try await read(store)
        #expect(disk.wholes == 2 && disk.tails.isEmpty)
        #expect(try saved() == Set(listed().paths))
        await clean(store)
    }
}

private struct NameLister: DirectoryLister {
    let folder: String
    let names: [String]

    func probe(_ path: String) throws(ListError) {}

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        path == folder ? names.map { DirectoryItem(name: $0, isDirectory: false, mtime: 1) } : []
    }
}

final class CountedDisk: Sendable {
    struct Full: Error {}

    private struct State {
        var wholes = 0
        var tails: [Int] = []
        var isFull = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    var wholes: Int { state.withLock { $0.wholes } }
    var tails: [Int] { state.withLock { $0.tails } }
    var isFull: Bool {
        get { state.withLock { $0.isFull } }
        set { state.withLock { $0.isFull = newValue } }
    }

    @Sendable func write(_ data: Data, to file: URL) throws {
        if isFull { throw Full() }
        try data.write(to: file, options: .atomic)
        state.withLock { $0.wholes += 1 }
    }

    @Sendable func append(_ data: Data, to file: URL, at size: Int) throws {
        if isFull { throw Full() }
        try MeaningFile.append(data, to: file, at: size)
        state.withLock { $0.tails.append(data.count) }
    }
}
