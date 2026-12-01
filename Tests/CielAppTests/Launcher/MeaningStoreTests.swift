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
            try Data().write(to: url)
            return url.path
        }
    }

    func walked() -> FileIndex {
        var index = FileIndex(scope: FileScope(home: folder.path))
        _ = index.walk(lister: BulkLister())
        return index
    }

    @Test func onPowerItEmbedsEveryFileAndFillsTheEmptyRowsBelowTheNames() async throws {
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let files = try paths(["2024 taxes.pdf", "lisbon trip.heic", "notes.txt"])
        await store.start(embedder)
        await store.sync(walked(), allowed: true)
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
        await store.sync(walked(), allowed: false)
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
        await store.sync(walked(), allowed: true)
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        try FileManager.default.removeItem(at: file)
        try FileManager.default.removeItem(atPath: files[0])
        await store.sync(walked(), allowed: true)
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
        await first.sync(walked(), allowed: true)
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        let embedder = AxisEmbedder()
        let second = MeaningStore(file: file)
        await second.start(embedder)
        await second.sync(walked(), allowed: true)
        let rows = await second.search("tax", names: [], home: folder.path)
        #expect(rows.map(\.path) == files)
        #expect(await embedder.documents == 0)
        await second.turnOff()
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
