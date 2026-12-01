import CielCore
import Foundation
import Testing

@testable import CielApp

@Suite("Meaning store", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MeaningStoreTests {
    let folder: URL
    let file: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "ciel-meaning-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathExtension("index")
    }

    func paths(_ names: [String]) throws -> [String] {
        try names.map { name in
            let url = folder.appending(path: name)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
            return url.path
        }
    }

    func walked(excluding excluded: [String] = []) -> FileIndex {
        let scope = FileScope(home: folder.path, exclusions: excluded.map { folder.path + "/" + $0 })
        var index = FileIndex(scope: scope)
        _ = index.walk(lister: BulkLister())
        return index
    }

    func saved() throws -> MeaningIndex {
        try MeaningIndex(decoding: Data(contentsOf: file), model: ModelFile.embeddingGemma2.sha256)
    }

    func waitFor(_ condition: () async -> Bool) async throws {
        for _ in 0..<3000 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        throw WaitTimedOut()
    }

    @Test func onPowerItEmbedsEveryFileAndFillsTheEmptyRowsBelowTheNames() async throws {
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let files = try paths(["2024 taxes.pdf", "lisbon trip.heic", "notes.txt"])
        await store.start(embedder)
        await store.sync(walked(), onAC: true)
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        #expect(await embedder.documents == 3)
        let names = [FileMatch.entry(path: files[2], home: folder.path)]
        let rows = await store.search("tax", names: names, home: folder.path)
        #expect(rows.map(\.path) == [files[2], files[0]])
        #expect(await store.search("ta", names: names, home: folder.path) == names)
        let index = try MeaningIndex(
            decoding: Data(contentsOf: file), model: ModelFile.embeddingGemma2.sha256)
        #expect(index.count == 3)
        await store.turnOff()
    }

    @Test func onBatteryItEmbedsNoFileButAQueryStillRuns() async throws {
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        _ = try paths(["2024 taxes.pdf"])
        await store.start(embedder)
        await store.sync(walked(), onAC: false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await embedder.documents == 0)
        #expect(await store.search("taxes", names: [], home: folder.path).isEmpty)
        #expect(await embedder.queries == 0)
        await store.turnOff()
    }

    @Test func aRemovedFileLeavesTheIndexAndTurningOffDeletesIt() async throws {
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let files = try paths(["2024 taxes.pdf", "lisbon trip.heic"])
        await store.start(embedder)
        await store.sync(walked(), onAC: true)
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        try FileManager.default.removeItem(at: file)
        try FileManager.default.removeItem(atPath: files[0])
        await store.sync(walked(), onAC: true)
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        let index = try MeaningIndex(
            decoding: Data(contentsOf: file), model: ModelFile.embeddingGemma2.sha256)
        #expect(index.paths == [files[1]])
        #expect(await embedder.documents == 2)
        await store.turnOff()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(await store.search("taxes", names: [], home: folder.path).isEmpty)
    }

    @Test func aSavedIndexComesBackWithoutEmbeddingAgain() async throws {
        let files = try paths(["2024 taxes.pdf"])
        let first = MeaningStore(file: file)
        await first.start(AxisEmbedder())
        await first.sync(walked(), onAC: true)
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        let embedder = AxisEmbedder()
        let second = MeaningStore(file: file)
        await second.start(embedder)
        await second.sync(walked(), onAC: true)
        let rows = await second.search("tax", names: [], home: folder.path)
        #expect(rows.map(\.path) == files)
        #expect(await embedder.documents == 0)
        await second.turnOff()
    }

    @Test func onBatteryAnExcludedOrRenamedFileLeavesTheRowsAndTheSavedIndex() async throws {
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let files = try paths(["2024 taxes.pdf", "Private/tax return.pdf", "lisbon trip.heic"])
        await store.start(embedder)
        await store.sync(walked(), onAC: true)
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        #expect(try Set(saved().paths).isSuperset(of: files))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(
            atPath: files[0], toPath: folder.appending(path: "2024 levies.pdf").path)
        await store.sync(walked(excluding: ["Private"]), onAC: false)
        #expect(await store.search("tax", names: [], home: folder.path).isEmpty)
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        #expect(try saved().paths == [files[2]])
        #expect(await embedder.documents == 4)
        await store.turnOff()
    }

    @Test func aRelaunchOnBatteryWithAnOlderIndexShowsOnlyFilesInTheScope() async throws {
        let files = try paths(["2024 taxes.pdf", "Private/tax return.pdf"])
        let first = MeaningStore(file: file)
        await first.start(AxisEmbedder())
        await first.sync(walked(), onAC: true)
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        let embedder = AxisEmbedder()
        let second = MeaningStore(file: file)
        await second.start(embedder)
        #expect(await second.search("tax", names: [], home: folder.path).isEmpty)
        await second.sync(walked(excluding: ["Private"]), onAC: false)
        let rows = await second.search("tax", names: [], home: folder.path)
        #expect(rows.map(\.path) == [files[0]])
        #expect(await embedder.documents == 0)
        await second.turnOff()
    }

    @Test(arguments: [false, true])
    func aQueryThatOutlivesTurningOffShowsOnlyTheNames(turnedBackOn: Bool) async throws {
        _ = try paths(["2024 taxes.pdf"])
        let embedder = HeldEmbedder(holdsDocuments: false)
        let store = MeaningStore(file: file)
        await store.start(embedder)
        await store.sync(walked(), onAC: true)
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        let names = [FileMatch.entry(path: folder.path + "/notes.txt", home: folder.path)]
        let home = folder.path
        let search = Task { await store.search("tax", names: names, home: home) }
        try await waitFor { await embedder.queries == 1 }
        await store.turnOff()
        if turnedBackOn {
            await store.start(AxisEmbedder())
            await store.sync(walked(), onAC: true)
        }
        await embedder.release()
        #expect(await search.value == names)
        await store.turnOff()
    }

    @Test func unpluggingDuringARebuildStopsTheBatchInFlight() async throws {
        _ = try paths((0..<24).map { "note \($0).txt" })
        let embedder = HeldEmbedder(holdsDocuments: true)
        let store = MeaningStore(file: file)
        await store.start(embedder)
        await store.sync(walked(), onAC: true)
        try await waitFor { await embedder.documents == MeaningStore.chunk }
        await store.sync(nil, onAC: true)
        await store.sync(nil, onAC: false)
        await embedder.release()
        await store.sync(walked(), onAC: false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await embedder.documents == MeaningStore.chunk)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await store.turnOff()
    }
}

actor HeldEmbedder: Embedder {
    private(set) var documents = 0
    private(set) var queries = 0
    private let holdsDocuments: Bool
    private var released = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(holdsDocuments: Bool) {
        self.holdsDocuments = holdsDocuments
    }

    func embed(_ texts: [String]) async throws -> [[Float]] {
        let document = texts.first?.hasPrefix("title:") == true
        if document { documents += texts.count } else { queries += texts.count }
        if document == holdsDocuments, !released { await withCheckedContinuation { waiting.append($0) } }
        return try await AxisEmbedder().embed(texts)
    }

    func release() {
        released = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

actor AxisEmbedder: Embedder {
    private(set) var documents = 0
    private(set) var queries = 0

    func embed(_ texts: [String]) async throws -> [[Float]] {
        for text in texts {
            if text.hasPrefix("title:") { documents += 1 } else { queries += 1 }
        }
        return texts.map { text in
            let lower = text.lowercased()
            var vector = [Float](repeating: 0, count: MeaningSearch.dimensions)
            vector[lower.contains("tax") ? 0 : lower.contains("trip") ? 1 : 2] = 1
            return vector
        }
    }
}
