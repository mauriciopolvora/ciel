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

    @Test func benchmark() async throws {
        let embedder = LlamaEmbedder(modelURL: try #require(MeaningBench.model))
        let load = try await MeaningBench.time { try await embedder.prepare() }
        let documents = MeaningBench.paths(2_000).map(MeaningSearch.document)
        let tokens = try await embedder.tokenCount(documents)
        var vectors: [[Float]] = []
        let embedding = try await MeaningBench.time { vectors = try await embedder.embed(documents) }
        try #require(vectors.count == documents.count)
        var index = MeaningIndex(model: "bench")
        for row in 0..<50_000 { index.insert("/bench/\(row)", vector: vectors[row % vectors.count]) }
        var total: [Duration] = []
        var nearest: [Duration] = []
        for query in MeaningBench.queries + MeaningBench.queries {
            var vector: [Float] = []
            let embed = try await MeaningBench.time {
                vector = try await embedder.embed([MeaningSearch.query(query)])[0]
            }
            var found: [MeaningMatch] = []
            let search = try await MeaningBench.time {
                found = await index.nearest(to: vector, limit: FileMatch.rowLimit * 2)
            }
            #expect(found.count == FileMatch.rowLimit * 2)
            total.append(embed + search)
            nearest.append(search)
        }
        let seconds = Double(MeaningBench.ms(embedding)) / 1000
        let report: [String: Any] = [
            "loadMs": MeaningBench.ms(load), "files": documents.count, "tokens": tokens,
            "filesPerSecond": Int(Double(documents.count) / seconds),
            "tokensPerSecond": Int(Double(tokens) / seconds), "entries": index.count,
            "queryP50Ms": MeaningBench.percentile(total, 0.5),
            "queryP95Ms": MeaningBench.percentile(total, 0.95),
            "nearestP50Ms": MeaningBench.percentile(nearest, 0.5),
            "nearestP95Ms": MeaningBench.percentile(nearest, 0.95), "gpuLayers": LlamaEmbedder.gpuLayers,
            "cores": ProcessInfo.processInfo.activeProcessorCount,
        ]
        for key in report.keys.sorted() { print("MEANING BENCH \(key) \(report[key]!)") }
        let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        let output = URL(fileURLWithPath: ".build/performance/meaning-bench.json")
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try json.write(to: output)
    }
}

enum MeaningBench {
    static let model = ProcessInfo.processInfo.environment["CIEL_MEANING_MODEL"].map(
        URL.init(fileURLWithPath:))
    static let queries = [
        "tax receipts", "holiday photos", "swift source code", "music for running", "monthly budget",
        "contract to sign", "wedding pictures", "meeting notes from last week", "flight tickets",
        "slides for the talk", "bank statement", "recipe for dinner", "kids school forms", "car insurance",
        "resume", "screenshots of the bug", "invoice from the designer", "apartment lease",
        "guitar tabs", "workout plan", "medical results", "birthday party", "conference badge",
        "project roadmap", "backup of the phone",
    ]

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

    static func time(_ work: () async throws -> Void) async rethrows -> Duration {
        let begin = ContinuousClock.now
        try await work()
        return ContinuousClock.now - begin
    }

    static func ms(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    static func percentile(_ samples: [Duration], _ share: Double) -> Double {
        let sorted = samples.sorted()
        let at = sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))].components
        let ms = Double(at.seconds) * 1000 + Double(at.attoseconds) / 1e15
        return (ms * 100).rounded() / 100
    }

    static func cosine(_ one: [Float], _ two: [Float]) -> Float {
        guard one.count == two.count, !one.isEmpty else { return 0 }
        let dot = zip(one, two).reduce(0) { $0 + $1.0 * $1.1 }
        let norms = one.reduce(0) { $0 + $1 * $1 }.squareRoot() * two.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return norms > 0 ? dot / norms : 0
    }
}
