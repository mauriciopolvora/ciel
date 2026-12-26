import CielCore
import Foundation
import Testing

@testable import CielApp

@Suite(.enabled(if: MeaningBench.model != nil), .serialized, .timeLimit(.minutes(10)))
struct MeaningEmbedderTests {
    @Test func cpuVectorsMatchTheReferenceRun() async throws {
        let reference = try MeaningBench.reference()
        let embedder = LlamaEmbedder(modelURL: try #require(MeaningBench.model), gpuLayers: 0)
        let together = try await embedder.embed(reference.texts)
        try #require(together.count == reference.vectors.count)
        for (index, text) in reference.texts.enumerated() {
            let alone = try await embedder.embed([text])
            #expect(MeaningBench.cosine(together[index], reference.vectors[index]) >= 0.99, "\(text)")
            #expect(MeaningBench.cosine(alone[0], together[index]) >= 0.999, "\(text)")
        }
    }

    @Test func moreNamesThanOneRunHoldsGiveOneVectorForEachName() async throws {
        let embedder = LlamaEmbedder(modelURL: try #require(MeaningBench.model))
        let documents = MeaningBench.paths(LlamaEmbedder.sequences + 2).map(MeaningSearch.document)
        let vectors = try await embedder.embed(documents)
        #expect(vectors.count == documents.count)
    }
}

enum MeaningBench {
    static let model = ProcessInfo.processInfo.environment["CIEL_MEANING_MODEL"].map(
        URL.init(fileURLWithPath:))

    struct Reference: Decodable {
        let texts: [String]
        let vectors: [[Float]]
    }

    static func reference() throws -> Reference {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: tests.appending(path: "Fixtures/meaning-reference.json"))
        return try JSONDecoder().decode(Reference.self, from: data)
    }

    static func paths(_ count: Int) -> [String] {
        let folders = [
            "Documents/Taxes/2024", "Pictures/Lisbon Trip", "Code/ciel/Sources/Ciel", "Downloads",
            "Desktop/Invoices", "Music/Playlists", "Documents/Work/Reports", "Movies/Family",
            "Documents/Health", "Library/Mobile Documents/Notes",
        ]
        let names = [
            "invoice-2024-03.pdf", "IMG_2041.HEIC", "LauncherView.swift", "receipt amazon.pdf",
            "quarterly report final v2.docx", "beach sunset.jpg", "budget 2025.xlsx", "meeting notes.md",
            "boarding pass.pdf", "lease agreement signed.pdf", "running mix.m3u", "blood test.pdf",
            "Screenshot 2025-04-02 at 10.31.22.png", "keynote talk.key", "README.md",
        ]
        return (0..<count).map { row in
            "/Users/ana/\(folders[row % folders.count])/\(row / folders.count) \(names[row % names.count])"
        }
    }

    static func cosine(_ one: [Float], _ two: [Float]) -> Float {
        guard one.count == two.count, !one.isEmpty else { return 0 }
        let dot = zip(one, two).reduce(0) { $0 + $1.0 * $1.1 }
        let norms = one.reduce(0) { $0 + $1 * $1 }.squareRoot() * two.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return norms > 0 ? dot / norms : 0
    }
}
