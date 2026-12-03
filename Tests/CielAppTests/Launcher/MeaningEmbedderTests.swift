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
        let documents = MeaningBench.paths(200).map(MeaningSearch.document)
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
            let search = await MeaningBench.time {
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
        try MeaningBench.write(report, to: "meaning-bench")
    }

    @Test func wakeQueryAndBatchTimes() async throws {
        let url = try #require(MeaningBench.model)
        let asleep = MeaningBench.footprintMB()
        let model = MeaningModel { LlamaEmbedder(modelURL: url) }
        await model.wake(.launcher)
        let wake = try await MeaningBench.ready(model)
        let loaded = MeaningBench.footprintMB()
        let documents = MeaningBench.paths(72).map(MeaningSearch.document)
        var sixteen: [Duration] = []
        var eight: [Duration] = []
        for round in 0..<3 {
            let start = round * 24
            sixteen.append(
                try await MeaningBench.time {
                    _ = try await model.documents(Array(documents[start..<start + 16]), pace: .full)
                })
            eight.append(
                try await MeaningBench.time {
                    _ = try await model.documents(Array(documents[start + 16..<start + 24]), pace: .full)
                })
        }
        var warm: [Duration] = []
        for query in MeaningBench.queries {
            warm.append(try await MeaningBench.time { _ = try await model.query(MeaningSearch.query(query)) })
        }
        await model.unload()
        let unloaded = MeaningBench.footprintMB()
        let fresh = MeaningModel { LlamaEmbedder(modelURL: url) }
        let firstQuery = try await MeaningBench.time {
            await fresh.wake(.launcher)
            _ = try await fresh.query(MeaningSearch.query(MeaningBench.queries[0]))
        }
        let report: [String: Any] = [
            "wakeMs": MeaningBench.ms(wake), "reloadMs": MeaningBench.ms(try #require(fresh.status.readyIn)),
            "firstQueryAfterWakeMs": MeaningBench.ms(firstQuery),
            "warmQueryP50Ms": MeaningBench.percentile(warm, 0.5),
            "warmQueryP95Ms": MeaningBench.percentile(warm, 0.95),
            "batch16P50Ms": MeaningBench.percentile(sixteen, 0.5),
            "batch8P50Ms": MeaningBench.percentile(eight, 0.5),
            "footprintAsleepMB": asleep, "footprintLoadedMB": loaded, "footprintUnloadedMB": unloaded,
            "idleLimitSeconds": MeaningModel.idleLimit.components.seconds,
        ]
        await fresh.unload()
        try MeaningBench.write(report, to: "meaning-wake")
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

    static func ready(_ model: MeaningModel) async throws -> Duration {
        for _ in 0..<60_000 {
            if model.status.phase == .ready, let readyIn = model.status.readyIn { return readyIn }
            try await Task.sleep(for: .milliseconds(1))
        }
        throw WaitTimedOut()
    }

    static func footprintMB() -> Int {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        return Int(info.ri_phys_footprint / 1_048_576)
    }

    static func write(_ report: [String: Any], to name: String) throws {
        for key in report.keys.sorted() { print("MEANING BENCH \(key) \(report[key]!)") }
        let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        let output = URL(fileURLWithPath: ".build/performance/\(name).json")
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try json.write(to: output)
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
