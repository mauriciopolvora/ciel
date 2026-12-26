import Foundation
import Testing

@testable import CielCore

/// `SearchEngine.search` ranks the whole catalog on each call. It is the oracle here: the index must return its rows in its order.
@Suite("Catalog index")
struct CatalogIndexTests {
    private struct Randomness: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    private static let names = [
        "Safari", "SAFARI", "safari", "Visual Studio Code", "VisualStudioCode", "Activity Monitor", "Photos",
        "1Password 7", "iA Writer", "X", "", " ", "-", "Café", "Cafe\u{301}", "CAFÉ Manager", "Übersicht",
        "U\u{308}bersicht", "Ångström", "\u{212B}ngstro\u{308}m", "Straße", "STRASSE", "Strasse", "ẞ",
        "İstanbul", "Istanbul", "ıstanbul", "Diyarbakır", "ﬁle ﬂow", "file flow", "微信", "网易云音乐", "メモ帳",
        "ﾒﾓ帳", "カ\u{3099}", "ガ", "카카오톡", "한글 뷰어", "\u{1112}\u{1161}\u{11AB}글", "\u{1112}\u{1161}",
        "🎧 Beats", "👩‍💻 Dev Box", "👩", "🇵🇹 Lisboa", "e\u{301}\u{302}tude", "e\u{302}\u{301}tude",
        "\u{301}", "\u{212A}elvin", "Kelvin", "a\u{37E}b", "a;b", "ΟΔΟΣ", "οδος", "οδοσ", "Ǆ",
        "Line\r\nBreak",
        "Line\nBreak", "No\u{A0}Break", "Zero\u{200B}Width", "नमस्ते", "ไทย", "עברית",
        String(repeating: "Long Name ", count: 40), String(repeating: "é", count: 90) + " z",
    ]
    private static let queries = [
        "a", "s", "sa", "saf", "safari", "SAFARI", "safrai", "vsc", "code visual", "sys set", "center",
        "application", "calclator", "left half", "café", "cafe\u{301}", "strasse", "straße", "istanbul",
        "ıstanbul", "İ", "微", "微信", "メモ", "ガ", "カ", "카카", "한", "\u{1112}\u{1161}", "\u{1112}", "👩", "👩‍💻",
        "\u{200D}", "🇵", "é", "e\u{301}\u{302}", "k", "\u{212A}", "\u{212A}elvin", ";", "\u{37E}",
        "a\u{37E}b",
        "οδος", "ς", "\r", "\r\n", "line break", "  Studio  Code ", "studio\u{A0}code", "-", "7", "1p", "",
        " \u{301}", "long name long name", String(repeating: "é", count: 90),
        "the quick brown fox jumps over the lazy dog and runs away now", "safari impossible",
        "Visual Studio Code Insiders Edition Application Collection", "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz",
    ]
    private static let kinds: [SearchEntry.Kind] = [.application, .window, .utility]

    private static func text(_ random: inout Randomness, pieces: Int) -> String {
        (0..<pieces).map { _ -> String in
            let name = names.randomElement(using: &random) ?? ""
            switch Int.random(in: 0..<5, using: &random) {
            case 0: return name
            case 1: return String(name.prefix(Int.random(in: 0...4, using: &random)))
            case 2: return String(name.unicodeScalars.prefix(3).map(Character.init))
            case 3: return name.uppercased() + " "
            default: return " " + name.lowercased()
            }
        }.joined()
    }

    private static func catalog(_ random: inout Randomness) -> [SearchEntry] {
        (0..<Int.random(in: 0...150, using: &random)).map { index in
            let title = text(&random, pieces: Int.random(in: 1...3, using: &random))
            return SearchEntry(
                id: "app\(index % 140)", title: title, subtitle: "",
                kind: kinds.randomElement(using: &random) ?? .application,
                name: Int.random(in: 0..<6, using: &random) == 0 ? text(&random, pieces: 1) : nil,
                keywords: Bool.random(using: &random) ? text(&random, pieces: 2) : "")
        }
    }

    private static func usage(_ random: inout Randomness) -> Usage {
        var usage = Usage()
        for _ in 0..<Int.random(in: 0...60, using: &random) {
            let id = "app\(Int.random(in: 0..<160, using: &random))"
            usage.counts[id] = Int.random(in: -1...40, using: &random)
            usage.lastUsed[id] = Double(Int.random(in: 0...5, using: &random))
            usage.picks.append(.init(query: SearchEngine.queryKey(query(&random)), id: id))
        }
        return usage
    }

    private static func query(_ random: inout Randomness) -> String {
        if Int.random(in: 0..<4, using: &random) == 0 { return queries.randomElement(using: &random) ?? "" }
        let query = text(&random, pieces: Int.random(in: 1...2, using: &random))
        let length = Int.random(in: 1...8, using: &random)
        return Bool.random(using: &random) ? String(query.prefix(length)) : query
    }

    private func expectSameRows(
        _ query: String, _ entries: [SearchEntry], _ index: CatalogIndex, kind: SearchEntry.Kind? = nil,
        limit: Int = 60, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let expected = SearchEngine.search(
            query, entries: entries, kind: kind, usage: index.usage, limit: limit)
        let found = index.search(query, kind: kind, limit: limit)
        #expect(
            found == expected, "\(query.debugDescription) \(String(describing: kind)) limit \(limit)",
            sourceLocation: sourceLocation)
    }

    @Test func theFastPathRunsInTheRegionOfTheMac() {
        #expect(CatalogIndex([], usage: Usage()).isCurrent)
    }

    @Test func randomQueriesOverRandomCatalogsFindTheRowsOfTheFullSearch() {
        var random = Randomness(state: 1)
        for _ in 0..<50 {
            let entries = Self.catalog(&random)
            var index = CatalogIndex(entries, usage: Self.usage(&random))
            #expect(index.isCurrent)
            for round in 0..<60 {
                if round == 30 { index.usage = Self.usage(&random) }
                let limit = [0, 1, 5, 60, 60, 60, 500].randomElement(using: &random) ?? 60
                let kind = Int.random(in: 0..<4, using: &random) == 0 ? Self.kinds.randomElement() : nil
                expectSameRows(Self.query(&random), entries, index, kind: kind, limit: limit)
            }
        }
    }

    @Test func eachWrittenQueryFindsTheRowsOfTheFullSearch() {
        let entries =
            Self.names.enumerated().map {
                SearchEntry(id: "app\($0)", title: $1, subtitle: "", kind: .application, keywords: $1)
            } + SearchEntry.commands + SearchEntry.utilities
        let index = CatalogIndex(entries, usage: Usage())
        for query in Self.queries + Self.names { expectSameRows(query, entries, index) }
    }

    @Test func eachRecordedQueryFindsTheRowsOfTheFullSearch() throws {
        let ranking = try SearchRankingTests()
        let index = CatalogIndex(ranking.entries, usage: Usage())
        #expect(!ranking.fixture.cases.isEmpty)
        for item in ranking.fixture.cases { expectSameRows(item.query, ranking.entries, index) }
    }

    @Test func equalTitlesKeepTheOrderOfTheCatalogAcrossTheRowLimit() {
        let entries = (0..<100).map {
            SearchEntry(
                id: "copy\($0)", title: ["Notes", "notes", "Nótes"][$0 % 3], subtitle: "", kind: .application)
        }
        let index = CatalogIndex(entries, usage: Usage())
        for limit in [1, 59, 60, 61, 100, 200] {
            expectSameRows("notes", entries, index, limit: limit)
            expectSameRows("no", entries, index, limit: limit)
        }
        #expect(index.search("no").count == 60)
        #expect(SearchEngine.search("no", entries: entries).count == 60)
    }

    /// Foundation can order these titles as a < b < c < a, so a stored order gives other rows than a sort does.
    @Test func titlesWithoutOneOrderKeepTheOrderOfTheFullSearch() {
        var random = Randomness(state: 2)
        let starts = [
            "한글", "\u{1112}\u{1161}\u{11AB}글", "한", "\u{1112}\u{1161}\u{11AB}", "Cafe\u{301}", "é",
            "e\u{301}",
        ]
        let titles = starts.flatMap { start in
            ["", " ", "  ", " 뷰어", " café", " cafe", "x", " x", " é", "1", " 1"].map { start + $0 }
        }
        for _ in 0..<10 {
            let entries = titles.shuffled(using: &random).map {
                SearchEntry(id: $0, title: $0, subtitle: "", kind: .application, keywords: "match")
            }
            let index = CatalogIndex(entries, usage: Usage())
            for limit in [1, 10, 60, 200] { expectSameRows("match", entries, index, limit: limit) }
        }
    }

    /// The Greek question mark is equal to a semicolon in Swift, and its bytes are not.
    @Test func aCachedEntryWithTextInAnotherFormFindsTheRowsOfTheFullSearch() throws {
        let row = """
            [{"id": "app", "title": "a\u{37E}b", "subtitle": "", "kind": "application",
            "searchable": "a\u{37E}b", "normalizedTitle": "a\u{37E}b"}]
            """
        let entries = try JSONDecoder().decode([SearchEntry].self, from: Data(row.utf8))
        let index = CatalogIndex(entries, usage: Usage())
        for query in [";", "a;", "a;b", "\u{37E}", "b"] {
            #expect(index.search(query).count == 1, "\(query)")
            expectSameRows(query, entries, index)
        }
    }

    @Test func anotherRegionTurnsTheStoredTitleOrderOff() {
        let entries = Self.names.map { SearchEntry(id: $0, title: $0, subtitle: "", kind: .application) }
        let index = CatalogIndex(entries, usage: Usage(), locale: Locale(identifier: "tlh_XX"))
        #expect(!index.isCurrent)
        for query in Self.queries { expectSameRows(query, entries, index) }
    }
}
