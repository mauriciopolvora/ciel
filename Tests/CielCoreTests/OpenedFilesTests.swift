import Foundation
import Testing

@testable import CielCore

@Suite("Opened files in a search")
struct OpenedFilesTests {
    static func opened(_ times: [String: Double]) -> Usage {
        Usage(
            lastUsed: Dictionary(
                uniqueKeysWithValues: times.map { ("file:\(FileIndexTests.home)/\($0)", $1) }))
    }

    @Test func aCanceledSearchDoesNotLookUpTheOpenedFiles() async {
        let index = FileIndexTests.indexed(["plan.txt"])
        var usage = Self.opened(["plan.txt": 1])
        usage.picks = [FileIndexTests.pick("plan", "plan.txt")]
        let search = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return index.search("plan", usage: usage).count
        }
        #expect(await search.value == 0)
    }

    @Test func aDeletedOpenedFileLeavesItsRowToTheNextOpenedFile() {
        let paths = (10..<70).map { "plan \($0).txt" }
        var times = Dictionary(uniqueKeysWithValues: (60..<70).map { ("plan \($0).txt", Double($0)) })
        times["plan gone.txt"] = 1000
        times["old/plan 69.txt"] = 1001
        let wanted = (65..<70).reversed().map { "plan \($0).txt" }
        #expect(FileIndexTests.ranked(paths, "plan", usage: Self.opened(times)) == wanted)
    }

    @Test func anOpenedFileIsFoundByAQueryWithATypo() {
        let paths = (10..<70).map { "plan \($0).txt" }
        let usage = Self.opened(["plan 69.txt": 1])
        #expect(FileIndexTests.ranked(paths, "plqn", usage: usage).first == "plan 69.txt")
    }

    @Test func aRowFollowsTheUsageAndThenTheIndex() {
        let paths = (10..<70).map { "plan \($0).txt" }
        let home = FileIndexTests.home
        var index = FileIndexTests.indexed(paths)
        var usage = Self.opened(["plan 69.txt": 1])
        #expect(index.search("plan", usage: usage).first?.title == "plan 69.txt")
        usage.lastUsed["file:\(home)/plan 68.txt"] = 2
        #expect(index.search("plan", usage: usage).first?.title == "plan 68.txt")
        let fewer = paths.filter { $0 != "plan 68.txt" }
        _ = index.reconcile(directory: home, lister: MemoryLister(home: home, fewer))
        #expect(index.search("plan", usage: usage).first?.title == "plan 69.txt")
        _ = index.reconcile(directory: home, lister: MemoryLister(home: home, paths))
        #expect(index.search("plan", usage: usage).first?.title == "plan 68.txt")
    }

    @Test func aPickCountsWhenTheLastUseHasAnotherUnicodeSpelling() {
        let (composed, decomposed) = ("r\u{E9}sum\u{E9} b.txt", "re\u{301}sume\u{301} b.txt")
        var usage = Self.opened([composed: 1])
        usage.picks = [FileIndexTests.pick("res", decomposed)]
        #expect(
            FileIndexTests.ranked(["res.txt", decomposed], "res", usage: usage) == ["res.txt", decomposed])
        #expect(
            FileIndexTests.ranked(["rest.txt", decomposed], "res", usage: usage) == [decomposed, "rest.txt"])
    }

    @Test(arguments: 0..<12)
    func theRankFromTheNameAloneIsNeverWorseThanTheRealRank(seed: Int) {
        var staged = StagedSearches(seed: seed)
        let ranks = staged.ranks(queries: 200)
        #expect(ranks.compared > 100)
        #expect(ranks.worse == [])
    }

    @Test(arguments: [
        ("plan.txt", "plan.txt"), ("plan.txt", "plan"), ("a plan.txt", "plan"), ("plan b.txt", "plan b"),
        ("plan.txt", "plqn"), ("invoice.pdf", "invioce"), ("a invoice.pdf", "invocie"),
        ("r\u{E9}sum\u{E9}.pdf", "resume"), ("re\u{301}sume\u{301}.pdf", "resume"),
        ("r\u{E9}sum\u{E9}.pdf", "re\u{301}sum"), ("re\u{301}sume\u{301}.pdf", "r\u{E9}sum\u{E9}.pdf"),
        ("plan/", "plan"), ("plan.old/", "plan"), ("plan.old/", "plan.old"),
    ])
    func theRankFromTheNameAloneIsNotWorseInAnEdgeCase(path: String, query: String) throws {
        let index = FileIndexTests.indexed([path, "copy/" + path])
        let name = path.hasSuffix("/") ? String(path.dropLast()) : path
        let usage = Self.opened([name: 5, "copy/" + name: 5])
        let parsed = NameQuery(query, loose: false)
        var opened = OpenedNames(query: parsed)
        for (id, time) in usage.lastUsed {
            let node = try #require(index.node(forID: id))
            let row = try #require(index.ranked(node, parsed, learned: 0, usage: usage))
            let best = opened.best(id, recency: time)
            #expect(try #require(best) < row)
        }
        let first = index.search(query, usage: usage, limit: 1).map(\.path)
        #expect(first == [FileIndexTests.home + "/" + name])
    }

    @Test(arguments: 0..<12)
    func theRowsAreThoseOfASearchThatLooksUpEveryOpenedFile(seed: Int) {
        var staged = StagedSearches(seed: seed)
        #expect(staged.differences(queries: 40) == [])
    }
}

extension FileIndex {
    /// The search before `rows`, which looked up every opened file for each query.
    func searchWithEveryLookup(_ query: String, usage: Usage, limit: Int) -> [SearchEntry] {
        let parsed = NameQuery(query, loose: false)
        guard limit > 0, !parsed.isEmpty else { return [] }
        let key = SearchEngine.queryKey(query)
        var learned: [UInt32: Int] = [:]
        var candidates = Set(
            names.search(parsed, limit: limit + Self.slack, order: order).map { UInt32($0.index) })
        for pick in usage.picks where pick.query.hasPrefix(key) {
            guard let node = node(forID: pick.id) else { continue }
            learned[node, default: 0] += 1
            candidates.insert(node)
        }
        for id in usage.lastUsed.keys {
            if let node = node(forID: id) { candidates.insert(node) }
        }
        let ranked = candidates.compactMap { node -> Ranked? in
            guard flags[Int(node)].isDisjoint(with: Flags.unlisted),
                let score = names.score(Int(node), parsed)
            else { return nil }
            let path = path(of: node)
            return Ranked(
                path: path, exact: names.isWhole(Int(node), parsed), learned: learned[node, default: 0],
                score: score, file: !flags[Int(node)].contains(.directory),
                recency: usage.lastUsed["file:" + path] ?? mtime(node), depth: depth(of: node))
        }
        return ranked.sorted(by: <).prefix(limit).map { FileMatch.entry(path: $0.path, home: scope.home) }
    }
}

/// Random trees, histories and queries that both searches answer.
struct StagedSearches {
    static let names = [
        "plan.txt", "Plan.txt", "PLAN.TXT", "plan", "plan b.txt", "Search.swift", "search",
        "SearchView.swift",
        "research notes.md", "r\u{E9}sum\u{E9}.pdf", "re\u{301}sume\u{301}.pdf", "resume.pdf", "отчёт.pdf",
        "договор 2024.pdf", "写真.jpg", "写真 2.jpg", "보고서.pdf", "Straße.txt", "tsconfig.json", "tsconfig",
        "Tax.app", "invoice 2024.pdf", "Invoice 2024-03 Acme.pdf", "archive.tar.gz",
    ]
    /// A tree with few names has more matches than the matcher keeps, so its rows need the opened files.
    private let kinds: Int
    private var state: UInt64
    private var index: FileIndex
    private var paths: [String] = []

    init(seed: Int) {
        kinds = seed % 2 == 0 ? 5 : Self.names.count
        state = UInt64(seed)
        index = FileIndex(scope: FileScope(home: FileIndexTests.home, protected: FileIndexTests.everything))
        let deep = (0..<14).map { "level \($0)" }.joined(separator: "/")
        let folders = ["", "Downloads/", "code/", "code/search/", "code/plan.txt/", "Work/plan/", deep + "/"]
        for _ in 0..<300 { paths.append("Downloads/" + name()) }
        for _ in 0..<120 { paths.append(folders[next(folders.count)] + name()) }
        walk()
    }

    private mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }

    private mutating func name() -> String {
        let name = Self.names[next(kinds)]
        return next(2) == 0 ? name : name.replacingOccurrences(of: ".", with: " \(next(400)).")
    }

    private mutating func walk() {
        let times = Dictionary(paths.map { ($0, Double(next(4))) }, uniquingKeysWith: max)
        _ = index.walk(lister: MemoryLister(home: FileIndexTests.home, paths, mtimes: times))
    }

    private mutating func openedPath() -> String {
        let path = paths[next(paths.count)]
        switch next(12) {
        case 0: return path.split(separator: "/").dropLast().joined(separator: "/")
        case 1: return "moved/" + path
        case 2: return path + ".old"
        case 3: return path.replacingOccurrences(of: "/", with: "//")
        case 4: return path + "/"
        case 5: return path.decomposedStringWithCanonicalMapping
        default: return path
        }
    }

    private mutating func usage() -> Usage {
        var usage = Usage(lastUsed: ["app:plan": 9, "file:": 9, "file:/": 9, "file:plan.txt": 9])
        for _ in 0..<next(80) {
            usage.lastUsed["file:\(FileIndexTests.home)/\(openedPath())"] = Double(next(6))
        }
        for _ in 0..<next(30) {
            let path = openedPath()
            let key = SearchEngine.queryKey(String((path.split(separator: "/").last ?? "").prefix(next(6))))
            usage.picks.append(FileIndexTests.pick(key, path))
        }
        return usage
    }

    private mutating func query() -> String {
        var letters = Array(name())
        switch next(6) {
        case 0: return "zzqxk"
        case 1: letters.remove(at: next(letters.count))
        case 2: letters.removeFirst(next(letters.count))
        case 3: letters.swapAt(0, next(letters.count))
        default: break
        }
        return String(letters.prefix(1 + next(letters.count + 1)))
    }

    /// Compares, for each opened file that a lookup finds, the rank from its name with the rank of its row.
    mutating func ranks(queries: Int) -> (compared: Int, worse: [String]) {
        var (compared, worse) = (0, [String]())
        let histories = (0..<8).map { _ in usage() }
        for turn in 0..<queries {
            let (query, usage) = (query(), histories[turn % 8])
            let parsed = NameQuery(query, loose: false)
            var opened = OpenedNames(query: parsed)
            // An id with an empty part is not one that Ciel records, and its row has another time.
            for (id, time) in usage.lastUsed where !id.contains("//") && !id.hasSuffix("/") {
                guard let node = index.node(forID: id),
                    let row = index.ranked(node, parsed, learned: 0, usage: usage)
                else { continue }
                compared += 1
                if let best = opened.best(id, recency: time), best < row { continue }
                worse.append("\(query), \(id)")
            }
        }
        return (compared, worse)
    }

    /// Each query runs on the tree, then again after files went away and the index followed.
    mutating func differences(queries: Int) -> [String] {
        var found: [String] = []
        let histories = (0..<4).map { _ in usage() }
        for round in 0..<2 {
            for usage in histories {
                for _ in 0..<queries / 8 {
                    let (query, limit) = (query(), [1, 5, 60][next(3)])
                    let old = index.searchWithEveryLookup(query, usage: usage, limit: limit)
                    let new = index.search(query, usage: usage, limit: limit)
                    if old.map({ Array($0.id.utf8) }) != new.map({ Array($0.id.utf8) }) {
                        found.append("round \(round), \(query), \(limit) rows")
                    }
                }
            }
            let before = paths
            paths = before.filter { _ in next(4) != 0 }
            walk()
        }
        return found
    }
}
