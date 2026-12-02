import CielCore
import Foundation
import Testing

@testable import CielApp

@Suite(.enabled(if: MeaningBench.model != nil), .serialized, .timeLimit(.minutes(10)))
struct MeaningRecallTests {
    struct Case {
        let query: String
        let kind: String
        let wanted: [String]
    }

    static let targets = [
        "Documents/Mentoring/anciios-mentorship.md", "Code/alpha-mentorship/README.md",
        "Documents/Invoices/Invoice 2024-02 Hooli.pdf", "Documents/Housing/Apartment Lease 2025.pdf",
        "Documents/Finance/Budget 2025.xlsx", "Documents/Travel/Passport scan.pdf",
        "Documents/Work/Resume Maria Silva.pdf", "Pictures/Screenshots/Screenshot 2025-04-02 at 10.31.png",
        "Documents/Taxes/IRS 1040 2024.pdf", "Downloads/Boarding Pass TAP Lisbon.pdf",
        "Documents/Health/Blood test March.pdf", "Documents/Work/Payslip November.pdf",
        "Pictures/Summer 2025/Algarve beach.jpg", "Documents/Talks/Keynote WWDC talk.key",
        "Documents/Car/Allianz auto policy.pdf", "Documents/Receipts/Amazon receipt headphones.pdf",
        "Documents/Casa/Fatura EDP Outubro.pdf", "Documents/Impostos/Declaracao IRS 2024.pdf",
        "Documents/Escola/Ficha de inscricao Joana.pdf", "Music/Treino/Corrida playlist.m3u",
    ]

    static let cases = [
        Case(query: "mentorship", kind: "exact", wanted: ["anciios-mentorship.md", "alpha-mentorship"]),
        Case(query: "invoice hooli", kind: "exact", wanted: ["Invoice 2024-02 Hooli.pdf"]),
        Case(query: "lease", kind: "exact", wanted: ["Apartment Lease 2025.pdf"]),
        Case(query: "budget", kind: "exact", wanted: ["Budget 2025.xlsx"]),
        Case(query: "payslip", kind: "exact", wanted: ["Payslip November.pdf"]),
        Case(query: "invocie", kind: "typo", wanted: ["Invoice 2024-02 Hooli.pdf"]),
        Case(query: "pasport", kind: "typo", wanted: ["Passport scan.pdf"]),
        Case(query: "resmue", kind: "typo", wanted: ["Resume Maria Silva.pdf"]),
        Case(query: "screnshot", kind: "typo", wanted: ["Screenshot 2025-04-02 at 10.31.png"]),
        Case(query: "mentori", kind: "typo", wanted: ["anciios-mentorship.md", "alpha-mentorship"]),
        Case(query: "tax papers", kind: "concept", wanted: ["IRS 1040 2024.pdf", "Declaracao IRS 2024.pdf"]),
        Case(query: "flight ticket", kind: "concept", wanted: ["Boarding Pass TAP Lisbon.pdf"]),
        Case(query: "doctor results", kind: "concept", wanted: ["Blood test March.pdf"]),
        Case(query: "rental contract", kind: "concept", wanted: ["Apartment Lease 2025.pdf"]),
        Case(query: "salary", kind: "concept", wanted: ["Payslip November.pdf"]),
        Case(query: "holiday photos", kind: "concept", wanted: ["Algarve beach.jpg"]),
        Case(query: "cv", kind: "concept", wanted: ["Resume Maria Silva.pdf"]),
        Case(query: "talk slides", kind: "concept", wanted: ["Keynote WWDC talk.key"]),
        Case(query: "car insurance", kind: "concept", wanted: ["Allianz auto policy.pdf"]),
        Case(query: "electricity bill", kind: "concept", wanted: ["Fatura EDP Outubro.pdf"]),
        Case(query: "running music", kind: "concept", wanted: ["Corrida playlist.m3u"]),
        Case(query: "mentoria", kind: "language", wanted: ["anciios-mentorship.md", "alpha-mentorship"]),
        Case(
            query: "fatura", kind: "language",
            wanted: ["Invoice 2024-02 Hooli.pdf", "Fatura EDP Outubro.pdf"]),
        Case(query: "recibo", kind: "language", wanted: ["Amazon receipt headphones.pdf"]),
        Case(query: "contrato de arrendamento", kind: "language", wanted: ["Apartment Lease 2025.pdf"]),
        Case(query: "passaporte", kind: "language", wanted: ["Passport scan.pdf"]),
        Case(query: "orcamento", kind: "language", wanted: ["Budget 2025.xlsx"]),
        Case(query: "ferias", kind: "language", wanted: ["Algarve beach.jpg"]),
        Case(query: "curriculo", kind: "language", wanted: ["Resume Maria Silva.pdf"]),
        Case(query: "school form", kind: "language", wanted: ["Ficha de inscricao Joana.pdf"]),
    ]

    @Test func nameMeaningAndBlendRecall() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "ciel-recall-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let distractors = MeaningBench.paths(200).map { $0.replacingOccurrences(of: "/Users/ana/", with: "") }
        for relative in Self.targets + distractors {
            let file = home.appending(path: relative)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        let scope = FileScope(home: home.path, protected: Set(FileScope.protectedFolders(home: home.path)))
        var files = FileIndex(scope: scope)
        _ = files.walk(lister: POSIXLister())
        try #require(Self.targets.allSatisfy { files.lists(path: home.path + "/" + $0) })
        let paths = files.paths.filter { !$0.hasSuffix("/") }
        let embedder = LlamaEmbedder(modelURL: try #require(MeaningBench.model))
        let vectors = try await embedder.embed(paths.map(MeaningSearch.document))
        var meaning = MeaningIndex(model: "recall")
        for (path, vector) in zip(paths, vectors) { meaning.insert(path, vector: vector) }

        var rows: [[String: Any]] = []
        var hits: [String: [String: Int]] = [:]
        var latency: [Duration] = []
        for test in Self.cases {
            let names = files.search(test.query, usage: Usage())
            var found: [MeaningMatch] = []
            let spent = try await MeaningBench.time {
                let vector = try await embedder.embed([MeaningSearch.query(test.query)])[0]
                found = await meaning.nearest(to: vector, limit: FileMatch.rowLimit * 2)
            }
            latency.append(spent)
            let blended =
                MeaningSearch.skip(query: test.query, names: names.count) == nil
                ? MeaningSearch.blend(names: names, meaning: found, home: home.path) : names
            let top = Array(found.prefix(FileMatch.rowLimit))
            let wanted = Set(test.wanted)
            let title = { (path: String) in String(path.split(separator: "/").last ?? "") }
            let score = found.first { wanted.contains(title($0.path)) }?.score
            let result: [String: Bool] = [
                "name": names.contains { wanted.contains($0.title) },
                "meaning": top.contains { wanted.contains(title($0.path)) },
                "meaningShown": top.contains {
                    wanted.contains(title($0.path)) && $0.score >= MeaningSearch.threshold
                },
                "blend": blended.prefix(FileMatch.rowLimit).contains { wanted.contains($0.title) },
            ]
            for (way, hit) in result {
                hits[test.kind, default: [:]][way, default: 0] += hit ? 1 : 0
                hits["all", default: [:]][way, default: 0] += hit ? 1 : 0
            }
            let rounded = { (value: Float?) -> Double in
                value.map { Double(($0 * 100).rounded() / 100) } ?? -1
            }
            var row: [String: Any] = result
            row["query"] = test.query
            row["kind"] = test.kind
            row["ms"] = MeaningBench.ms(spent)
            row["wantedScore"] = rounded(score)
            row["topMeaning"] = top.first.map { title($0.path) } ?? ""
            row["topScore"] = rounded(top.first?.score)
            rows.append(row)
        }
        var counts: [String: Int] = ["all": Self.cases.count]
        for test in Self.cases { counts[test.kind, default: 0] += 1 }
        let report: [String: Any] = [
            "files": paths.count, "threshold": Double(MeaningSearch.threshold), "cases": counts,
            "hitsAt5": hits, "queryP50Ms": MeaningBench.percentile(latency, 0.5),
            "queryP95Ms": MeaningBench.percentile(latency, 0.95), "queries": rows,
        ]
        for kind in hits.keys.sorted() {
            let ways = ["name", "meaning", "meaningShown", "blend"]
            let line = ways.map { "\($0) \(hits[kind]![$0, default: 0])" }
            print("MEANING RECALL \(kind) of \(counts[kind]!): \(line.joined(separator: ", "))")
        }
        let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        let output = URL(fileURLWithPath: ".build/performance/meaning-recall.json")
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try json.write(to: output)
        #expect(hits["all"]!["blend", default: 0] >= hits["all"]!["name", default: 0])
    }
}
