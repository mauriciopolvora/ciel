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
