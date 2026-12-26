import CielCore
import Foundation
import Testing

@testable import CielApp

@Suite("Meaning record load", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MeaningRecordLoadTests {
    /// Half a record is what a crash during a save leaves. Refusing the file would read every name again.
    @Test func aFileThatEndsInHalfARecordReadsOneNameAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ciel-half-\(UUID().uuidString)")
        let file = folder.appendingPathExtension("index")
        defer { for url in [folder, file] { try? FileManager.default.removeItem(at: url) } }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["2024 taxes.pdf", "lisbon trip.heic", "notes.txt"] {
            try Data().write(to: folder.appending(path: name))
        }
        var files = FileIndex(scope: FileScope(home: folder.path))
        _ = files.walk(lister: BulkLister())
        let first = AxisEmbedder()
        let before = MeaningStore(file: file)
        await before.start(MeaningModel(first))
        await before.sync(files, pace: .full)
        await before.worker?.value
        await before.close()
        let saved = try Data(contentsOf: file)
        try (saved + Data([4, 0, 0, 0, 0x2F])).write(to: file)

        let second = AxisEmbedder()
        let after = MeaningStore(file: file)
        await after.start(MeaningModel(second))
        await after.sync(files, pace: .full)
        await after.worker?.value
        await after.close()
        #expect(await (first.documents, second.documents) == (3, 1))
        let index = try MeaningIndex(
            decoding: Data(contentsOf: file), model: ModelFile.embeddingGemma2.sha256)
        #expect(Set(index.paths) == Set(files.paths))
    }
}
