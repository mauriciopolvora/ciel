import CielCore
import Testing

@testable import CielApp

/// The launcher searches the catalog index when it is built, and the whole catalog until then. Both must show the same rows.
@MainActor @Suite("Launcher catalog index")
struct LauncherIndexTests {
    private let state = LauncherState()
    private let applications = ["Notes", "Notion", "Nova", "Café Notes", "카카오톡 Notes"].map {
        SearchEntry(id: "app." + $0, title: $0, subtitle: "Applications", kind: .application)
    }
    private let update = SearchEntry(
        id: "notice.update", title: "Notes Update", subtitle: "Ciel", kind: .utility)

    private func expectRowsOfTheFullSearch(
        _ entries: [SearchEntry], usage: Usage = Usage(), sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let expected = SearchEngine.search(state.query, entries: entries, kind: state.filter, usage: usage)
        #expect(!expected.isEmpty, sourceLocation: sourceLocation)
        #expect(state.results == expected, sourceLocation: sourceLocation)
    }

    private func start(_ query: String = "no") async {
        state.updateEntries(applications)
        await state.indexing?.value
        state.setQuery(query)
        #expect(state.index != nil)
        expectRowsOfTheFullSearch(applications)
    }

    @Test func rowsAreTheSameBeforeAndAfterTheIndexIsBuilt() async {
        state.updateEntries(applications)
        state.setQuery("no")
        #expect(state.index == nil)
        expectRowsOfTheFullSearch(applications)
        await state.indexing?.value
        #expect(state.index != nil)
        state.setQuery("not")
        expectRowsOfTheFullSearch(applications)
    }

    @Test func aNewCatalogIsSearchedAtOnceAndAfterItsIndexIsBuilt() async {
        await start()
        let changed = Array(applications.dropFirst()) + SearchEntry.commands
        state.updateEntries(changed)
        #expect(state.index == nil)
        expectRowsOfTheFullSearch(changed)
        await state.indexing?.value
        for query in ["not", "no", "center", "n"] {
            state.setQuery(query)
            expectRowsOfTheFullSearch(changed)
        }
        #expect(state.index != nil)
    }

    @Test func aBuildOfAnOlderCatalogNeverReplacesANewerOne() async {
        state.updateEntries(
            (0..<5000).map {
                SearchEntry(id: "app\($0)", title: "Notes \($0)", subtitle: "", kind: .application)
            })
        let older = state.indexing
        let newer = Array(applications.prefix(1))
        state.updateEntries(newer)
        await state.indexing?.value
        await older?.value
        state.setQuery("no")
        #expect(state.index != nil)
        expectRowsOfTheFullSearch(newer)
    }

    @Test func aRecordedUseChangesTheOrderWithoutANewIndex() async {
        await start()
        let build = state.indexing
        for usage in [
            Usage(counts: ["app.Nova": 9]), Usage(lastUsed: ["app.Café Notes": 5]),
            Usage(picks: [.init(query: "nov", id: "app.Notion")]), Usage(),
        ] {
            state.updateUsage(usage)
            #expect(state.index != nil)
            #expect(state.indexing == build)
            expectRowsOfTheFullSearch(applications, usage: usage)
        }
    }

    @Test func aUseRecordedWhileTheIndexIsBuiltCounts() async {
        let usage = Usage(counts: ["app.Nova": 9])
        state.updateEntries(applications)
        state.updateUsage(usage)
        await state.indexing?.value
        #expect(state.index != nil)
        state.setQuery("no")
        expectRowsOfTheFullSearch(applications, usage: usage)
        #expect(state.results.first?.id == "app.Nova")
    }

    @Test func aNoticeAppearsAndGoesAtOnceAndAfterTheIndexIsBuiltAgain() async {
        await start("notes")
        state.setNotice(update)
        #expect(state.index == nil)
        expectRowsOfTheFullSearch(applications + [update])
        await state.indexing?.value
        #expect(state.index != nil)
        for query in ["no", "notes", "notes update", "nova"] {
            state.setQuery(query)
            expectRowsOfTheFullSearch(applications + [update])
        }
        state.setNotice(nil)
        #expect(state.index == nil)
        expectRowsOfTheFullSearch(applications)
        await state.indexing?.value
        state.setQuery("notes")
        #expect(state.index != nil)
        expectRowsOfTheFullSearch(applications)
    }

    @Test func aNoticeTakesOneOfTheSixtyRows() async {
        let many = (0..<80).map {
            SearchEntry(id: "app\($0)", title: "Notes \($0)", subtitle: "", kind: .application)
        }
        state.updateEntries(many)
        state.setNotice(update)
        await state.indexing?.value
        state.setQuery("notes")
        #expect(state.index != nil)
        expectRowsOfTheFullSearch(many + [update])
        let used = Usage(counts: [update.id: 9])
        state.updateUsage(used)
        expectRowsOfTheFullSearch(many + [update], usage: used)
        #expect(state.results.count == 60)
        #expect(state.results.first?.id == update.id)
    }

    @Test func theFilterAndFileSearchKeepTheRowsOfTheFullSearch() async {
        let entries = applications + SearchEntry.commands + SearchEntry.utilities
        state.updateEntries(entries)
        state.setNotice(update)
        await state.indexing?.value
        state.setQuery("n")
        state.setFilesEnabled(true)
        for filter in [1, 2, 0] {
            state.selectFilter(filter)
            expectRowsOfTheFullSearch(entries + [update])
        }
        state.setFilesEnabled(false)
        expectRowsOfTheFullSearch(entries + [update])
        #expect(state.index != nil)
    }
}
