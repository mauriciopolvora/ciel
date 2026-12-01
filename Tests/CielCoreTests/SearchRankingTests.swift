import CielCore
import Foundation
import Testing

@Suite("App search ranking")
struct SearchRankingTests {
    struct Fixture: Decodable {
        struct Entry: Decodable {
            let id: String
            let title: String
            let kind: SearchEntry.Kind
            let keywords: String
        }

        struct Case: Decodable {
            let query: String
            let top: [String]
        }

        struct Accepted: Decodable {
            let query: String
            let top: String
            let reason: String
        }

        let catalog: [Entry]
        let cases: [Case]
        let accepted: [Accepted]
    }

    let fixture: Fixture
    let entries: [SearchEntry]

    init() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/app-search-ranking.json")
        fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        entries = fixture.catalog.map {
            SearchEntry(id: $0.id, title: $0.title, subtitle: "", kind: $0.kind, keywords: $0.keywords)
        }
    }

    @Test func eachTopResultIsTheRecordedOneOrAnAcceptedChange() {
        let accepted = Dictionary(uniqueKeysWithValues: fixture.accepted.map { ($0.query, $0.top) })
        for item in fixture.cases {
            let top = SearchEngine.search(item.query, entries: entries, limit: 1).first?.id
            #expect(top == accepted[item.query] ?? item.top.first, "\(item.query)")
        }
    }

    @Test func eachAcceptedChangeNamesARecordedQueryWithAnotherTopAndAReason() {
        let recorded = Dictionary(uniqueKeysWithValues: fixture.cases.map { ($0.query, $0.top.first) })
        for change in fixture.accepted {
            let old = recorded[change.query]
            #expect(old != nil, "\(change.query)")
            #expect(old != .some(change.top), "\(change.query)")
            #expect(!change.reason.isEmpty, "\(change.query)")
        }
    }

    @Test func theTopFiveKeepTheRecordedOrderInAtLeast76PercentOfPlaces() {
        var agreed = 0
        var places = 0
        for item in fixture.cases {
            let top = SearchEngine.search(item.query, entries: entries, limit: 5).map(\.id)
            places += max(top.count, item.top.count)
            agreed += zip(top, item.top).filter { $0 == $1 }.count
        }
        #expect(agreed * 100 >= places * 76, "\(agreed) of \(places)")
    }
}
