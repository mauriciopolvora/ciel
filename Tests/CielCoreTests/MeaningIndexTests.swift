import CielCore
import Foundation
import Testing

@Suite("Meaning index")
struct MeaningIndexTests {
    let home = "/Users/ana"

    func axis(_ index: Int, _ weight: Float = 1) -> [Float] {
        var vector = [Float](repeating: 0, count: MeaningSearch.dimensions)
        vector[index] = weight
        return vector
    }

    func mix(_ first: Int, _ second: Int, _ share: Float) -> [Float] {
        var vector = axis(first, share)
        vector[second] = (1 - share * share).squareRoot()
        return vector
    }

    func index(_ vectors: [String: [Float]]) -> MeaningIndex {
        var index = MeaningIndex(model: "test.gguf")
        for (path, vector) in vectors.sorted(by: { $0.key < $1.key }) { index.insert(path, vector: vector) }
        return index
    }

    @Test func fileIndexPathsListEveryShownFileAndFolderButNotTheHomeOrACache() {
        let home = "/Users/ana"
        let scope = FileScope(home: home, protected: Set(FileScope.protectedFolders(home: home)))
        var index = FileIndex(scope: scope)
        _ = index.walk(
            lister: MemoryLister(home: home, ["Documents/Tax 2026.pdf", "code/site/node_modules/a.js"]))
        let shown = ["Documents", "Documents/Tax 2026.pdf", "code", "code/site"].map { home + "/" + $0 }
        #expect(Set(index.paths) == Set(shown))
        #expect(index.paths.count == shown.count)
        #expect(shown.allSatisfy(index.lists(path:)))
        let unlisted = [home, home + "/code/site/node_modules", home + "/code/site/node_modules/a.js"]
        #expect(!unlisted.contains(where: index.lists(path:)))
        #expect(!index.lists(path: home + "/Documents/Tax 2025.pdf"))
    }

    @Test func nearestRanksByCosine() async {
        let index = index(["/a": axis(0), "/b": mix(0, 1, 0.8), "/c": axis(1), "/d": mix(0, 2, 0.6)])
        let found = await index.nearest(to: axis(0), limit: 3)
        #expect(found.map(\.path) == ["/a", "/b", "/d"])
        #expect(abs(found[0].score - 1) < 0.01)
        #expect(abs(found[1].score - 0.8) < 0.01)
    }

    @Test func nearestSplitsALargeIndexAcrossCoresAndKeepsTheBest() async {
        var index = MeaningIndex(model: "test.gguf")
        for row in 0..<20_000 { index.insert("/f\(row)", vector: mix(row % 200, 255, 0.5)) }
        index.insert("/best", vector: axis(7))
        index.insert("/next", vector: mix(7, 255, 0.9))
        let found = await index.nearest(to: axis(7), limit: 2)
        #expect(found.map(\.path) == ["/best", "/next"])
    }

    @Test func insertingAPathAgainReplacesItsVector() async {
        var index = index(["/a": axis(0)])
        index.insert("/a", vector: axis(1))
        #expect(index.count == 1)
        #expect(await index.nearest(to: axis(1), limit: 1).first?.path == "/a")
    }

    @Test func keepDropsEveryOtherPathAndTheRestKeepTheirVectors() async throws {
        var index = index(["/a": axis(0), "/b": axis(1), "/c": axis(2), "/d": axis(3)])
        index.keep { $0 == "/b" || $0 == "/d" }
        #expect(index.paths == ["/b", "/d"])
        #expect(!index.contains("/a") && !index.contains("/c"))
        #expect(await index.nearest(to: axis(3), limit: 1).first?.path == "/d")
        #expect(await index.nearest(to: axis(1), limit: 1).first?.path == "/b")
        index.insert("/d", vector: axis(4))
        index.insert("/e", vector: axis(5))
        #expect(index.paths == ["/b", "/d", "/e"])
        #expect(await index.nearest(to: axis(4), limit: 1).first?.path == "/d")
        let decoded = try MeaningIndex(decoding: index.encoded(), model: "test.gguf")
        #expect(decoded == index)
    }

    @Test func nearestSkipsRowsOutsideTheListBeforeTheyTakeASlot() async {
        var index = MeaningIndex(model: "test.gguf")
        for row in 0..<30 { index.insert("/gone/\(row)", vector: axis(0)) }
        index.insert("/kept/close", vector: mix(0, 1, 0.9))
        index.insert("/kept/far", vector: mix(0, 1, 0.8))
        let found = await index.nearest(to: axis(0), limit: 2) { $0.hasPrefix("/kept/") }
        #expect(found.map(\.path) == ["/kept/close", "/kept/far"])
    }

    @Test func aCanceledNearestReturnsNothing() async {
        var index = MeaningIndex(model: "test.gguf")
        for row in 0..<20_000 { index.insert("/f\(row)", vector: axis(row % 200)) }
        let search = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await index.nearest(to: axis(7), limit: 2)
        }
        #expect(await search.value.isEmpty)
    }

    @Test func aVectorOfTheWrongWidthIsIgnored() {
        var index = MeaningIndex(model: "test.gguf")
        index.insert("/a", vector: [1, 0])
        #expect(index.count == 0)
    }

    @Test func encodingRoundTrips() async throws {
        let index = index(["/a": axis(0), "/b é": mix(1, 2, 0.3)])
        let decoded = try MeaningIndex(decoding: index.encoded(), model: "test.gguf")
        #expect(decoded == index)
        #expect(await decoded.nearest(to: axis(0), limit: 1).first?.path == "/a")
    }

    @Test func decodingRejectsAnotherModelOrADamagedFile() {
        let data = index(["/a": axis(0)]).encoded()
        #expect(throws: MeaningIndex.FormatError.header) {
            try MeaningIndex(decoding: data, model: "other.gguf")
        }
        #expect(throws: MeaningIndex.FormatError.truncated) {
            try MeaningIndex(decoding: data.dropLast(), model: "test.gguf")
        }
        #expect(throws: MeaningIndex.FormatError.truncated) {
            try MeaningIndex(decoding: data + [0], model: "test.gguf")
        }
        var wrongVersion = data
        wrongVersion[4] = 9
        #expect(throws: MeaningIndex.FormatError.header) {
            try MeaningIndex(decoding: wrongVersion, model: "test.gguf")
        }
    }

    @Test func documentNamesTheFileAndItsTwoNearestFolders() {
        #expect(
            MeaningSearch.document(path: "/Users/ana/Documents/Taxes/2025/invoice.pdf")
                == "title: invoice.pdf | text: Taxes / 2025")
        #expect(MeaningSearch.document(path: "/notes.txt") == "title: notes.txt | text: ")
        #expect(MeaningSearch.query("  holiday photos ") == "task: search result | query: holiday photos")
    }

    @Test func reduceKeepsTheFirstDimensionsAtUnitLength() {
        let reduced = MeaningSearch.reduce([3, 4] + [Float](repeating: 0, count: 766))
        #expect(reduced.count == MeaningSearch.dimensions)
        #expect(reduced.prefix(2) == [0.6, 0.8])
        #expect(MeaningSearch.reduce([1, 2]).isEmpty)
        #expect(MeaningSearch.reduce([Float](repeating: 0, count: 768)).isEmpty)
    }

    @Test func meaningRunsOnlyForThreeCharactersAndAnEmptyRowAndSaysWhyItSkips() {
        #expect(MeaningSearch.skip(query: "tax", names: 4) == nil)
        #expect(MeaningSearch.skip(query: " ta ", names: 0) == .shortQuery)
        #expect(MeaningSearch.skip(query: "ta", names: FileMatch.rowLimit) == .shortQuery)
        #expect(MeaningSearch.skip(query: "taxes", names: FileMatch.rowLimit) == .namesFilled)
    }

    @Test func meaningFillsOnlyTheEmptyRowsBelowTheNamesWithoutRepeatingOne() {
        let names = ["/Users/ana/tax.pdf", "/Users/ana/taxi.png"].map {
            FileMatch.entry(path: $0, home: home)
        }
        let meaning = [
            MeaningMatch(path: "/Users/ana/tax.pdf", score: 0.9),
            MeaningMatch(path: "/Users/ana/receipt.pdf", score: 0.8),
            MeaningMatch(path: "/Users/ana/far.pdf", score: MeaningSearch.threshold - 0.01),
            MeaningMatch(path: "/Users/ana/a.pdf", score: 0.7),
            MeaningMatch(path: "/Users/ana/b.pdf", score: 0.7),
            MeaningMatch(path: "/Users/ana/c.pdf", score: 0.7),
        ]
        let rows = MeaningSearch.blend(names: names, meaning: meaning, home: home)
        #expect(
            rows.map(\.path) == [
                "/Users/ana/tax.pdf", "/Users/ana/taxi.png", "/Users/ana/receipt.pdf", "/Users/ana/a.pdf",
                "/Users/ana/b.pdf",
            ])
    }

    @Test func meaningAddsNothingWhenTheNamesFillEveryRow() {
        let names = (0..<FileMatch.rowLimit).map { FileMatch.entry(path: "/Users/ana/\($0).txt", home: home) }
        let meaning = [MeaningMatch(path: "/Users/ana/other.txt", score: 1)]
        #expect(MeaningSearch.blend(names: names, meaning: meaning, home: home) == names)
    }
}
