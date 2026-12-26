import CielCore
import Foundation
import Testing

@testable import CielApp

@Suite("Meaning prune", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MeaningPruneTests {
    let folder: URL
    let file: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "ciel-prune-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathExtension("index")
    }

    func write(_ names: [String]) throws {
        for name in names { try Data().write(to: folder.appending(path: name)) }
    }

    func walked() -> FileIndex {
        var files = FileIndex(scope: FileScope(home: folder.path))
        _ = files.walk(lister: BulkLister())
        return files
    }

    func update(_ files: inout FileIndex) {
        _ = files.apply([FileEvent(path: folder.path, id: files.lastEventID + 1)], lister: BulkLister())
    }

    /// Waits for the pass of `files` and returns how many times the store went through every path.
    func pass(_ store: MeaningStore, _ files: FileIndex, pace: MeaningPace = .full) async -> Int {
        let before = await store.comparisons
        await store.sync(files, pace: pace)
        await store.worker?.value
        return await store.comparisons - before
    }

    func saved() throws -> Set<String> {
        let data = try Data(contentsOf: file)
        return Set(try MeaningIndex(decoding: data, model: ModelFile.embeddingGemma2.sha256).paths)
    }

    @Test(arguments: [MeaningPace.full, .paused(.lowPower)])
    func eachChangeAfterTheFirstPassReachesTheSavedIndexWithoutAPassOverEveryPath(pace: MeaningPace)
        async throws
    {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(["2024 taxes.pdf", "lisbon trip.heic", "notes.txt"])
        var files = walked()
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        await store.start(MeaningModel(embedder))
        #expect(await pass(store, files) == 1)

        try write(["new.txt"])
        update(&files)
        #expect(await pass(store, files, pace: pace) == 0)
        try FileManager.default.removeItem(at: folder.appending(path: "notes.txt"))
        update(&files)
        #expect(await pass(store, files, pace: pace) == 0)
        try FileManager.default.moveItem(
            at: folder.appending(path: "lisbon trip.heic"), to: folder.appending(path: "porto trip.heic"))
        update(&files)
        #expect(await pass(store, files, pace: pace) == 0)

        store.saveForQuit()
        let left = Set([folder.path + "/2024 taxes.pdf"])
        #expect(try saved() == (pace == .full ? Set(files.paths) : left))
        #expect(await pass(store, files) == 0)
        store.saveForQuit()
        #expect(try saved() == Set(files.paths))
        #expect(await embedder.documents == 5)
        #expect(store.stats.total == 3 && store.stats.embedded == 3)
        await store.turnOff()
    }

    func move(_ old: String, to new: String) throws {
        let target = folder.appending(path: new)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: folder.appending(path: old), to: target)
    }

    func makeTree() throws -> [String] {
        let names = ["tax.pdf", "a/trip.heic", "a/b/tax.pdf", "a/b/c/notes.txt", "a/b/c/d/trip.txt"]
        for name in names {
            let url = folder.appending(path: "Work/" + name)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        return names
    }

    /// Each saved row, so two files can be compared when their rows are in another order.
    func savedRows() throws -> [String: Data] {
        let data = try Data(contentsOf: file)
        let index = try MeaningIndex(decoding: data, model: ModelFile.embeddingGemma2.sha256)
        return Dictionary(
            uniqueKeysWithValues: index.paths.map { path in
                var row = index
                row.keep { $0 == path }
                return (path, row.encoded())
            })
    }

    /// The rows of a store that never saw the files before.
    func readAgain(_ files: FileIndex) async throws -> [String: Data] {
        try? FileManager.default.removeItem(at: file)
        let store = MeaningStore(file: file)
        await store.start(MeaningModel(TextEmbedder()))
        _ = await pass(store, files)
        store.saveForQuit()
        return try savedRows()
    }

    @Test(arguments: [false, true])
    func aMovedFolderIsSavedWithTheRowsThatTheModelWouldGiveAndReadsOnlyNewTexts(restart: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try makeTree()
        var files = walked()
        let embedder = TextEmbedder()
        var store = MeaningStore(file: file)
        await store.start(MeaningModel(embedder))
        _ = await pass(store, files)
        let first = Set(await embedder.texts)
        store.saveForQuit()
        try move("Work", to: "Home")
        if restart {
            files = walked()
            store = MeaningStore(file: file)
            await store.start(MeaningModel(embedder))
        } else {
            update(&files)
        }
        #expect(await pass(store, files) == (restart ? 1 : 0))
        #expect(store.stats.embedded == files.paths.count && store.stats.total == files.paths.count)
        let texts = Set(files.paths.map(MeaningSearch.document))
        let read = await embedder.texts.dropFirst(first.count)
        #expect(read.count == 5 && Set(read) == texts.subtracting(first))
        store.saveForQuit()
        let rows = try savedRows()
        #expect(Set(rows.keys) == Set(files.paths))
        #expect(try await readAgain(files) == rows)
    }

    @Test(arguments: [false, true])
    func aMoveWhereNoTextChangesIsSavedWithoutTheModel(full: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(
            at: folder.appending(path: "1/p/q"), withIntermediateDirectories: true)
        try write(["1/p/q/tax.pdf", "1/p/q/trip.heic"])
        try FileManager.default.createDirectory(
            at: folder.appending(path: "2/p/q"), withIntermediateDirectories: true)
        var files = walked()
        let embedder = TextEmbedder()
        let store = MeaningStore(file: file)
        await store.start(MeaningModel(embedder))
        _ = await pass(store, files)
        store.saveForQuit()
        let before = await embedder.texts.count
        for name in ["tax.pdf", "trip.heic"] { try move("1/p/q/" + name, to: "2/p/q/" + name) }
        if full {
            files = walked()
        } else {
            for name in ["1/p/q", "2/p/q"] {
                let event = FileEvent(path: folder.path + "/" + name, id: files.lastEventID + 1)
                _ = files.apply([event], lister: BulkLister())
            }
        }
        #expect(await pass(store, files) == (full ? 1 : 0))
        #expect(await embedder.texts.count == before)
        store.saveForQuit()
        #expect(try saved() == Set(files.paths))
        await store.turnOff()
    }

    @Test func anotherModelReadsEveryNameOfAMovedFolder() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try makeTree()
        let store = MeaningStore(file: file)
        await store.start(MeaningModel(TextEmbedder()))
        _ = await pass(store, walked())
        store.saveForQuit()
        try move("Work", to: "Home")
        let files = walked()
        let embedder = TextEmbedder()
        let other = MeaningStore(file: file, model: .parakeetUltra)
        await other.start(MeaningModel(embedder))
        _ = await pass(other, files)
        #expect(await embedder.texts.count == files.paths.count)
        await other.turnOff()
    }

    @Test func aFailedBatchKeepsItsNamesForTheNextPass() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(["2024 taxes.pdf", "notes.txt"])
        let files = walked()
        let store = MeaningStore(file: file)
        await store.start(MeaningModel(FailsOnceEmbedder()))
        #expect(await pass(store, files) == 1)
        #expect(store.stats.embedded == 0)
        #expect(await pass(store, files) == 0)
        #expect(store.stats.embedded == 2)
        await store.turnOff()
    }

    @Test func turningOffAndOnReadsEveryNameAgain() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(["2024 taxes.pdf", "notes.txt"])
        let files = walked()
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        for round in 1...2 {
            await store.start(MeaningModel(embedder))
            #expect(await pass(store, files) == 1)
            #expect(await embedder.documents == 2 * round)
            #expect(store.stats.embedded == 2)
            await store.turnOff()
        }
    }
}

/// Each byte of a text changes its vector, so a row that came from another text does not pass for the right one.
actor TextEmbedder: Embedder {
    private(set) var texts: [String] = []

    func prepare() {}

    nonisolated func close() async {}

    func embed(_ texts: [String]) async throws -> [[Float]] {
        self.texts += texts
        return texts.map { text in
            var state = text.utf8.reduce(UInt64(7)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
            return (0..<MeaningSearch.dimensions).map { _ in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Float(Int(state >> 40) % 2001 - 1000) / 1000
            }
        }
    }
}
