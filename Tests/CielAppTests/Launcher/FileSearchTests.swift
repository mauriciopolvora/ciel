import AppKit
import CielCore
import Testing
import os

@testable import CielApp

private let applications = [
    SearchEntry(id: "notes", title: "Notes", subtitle: "Applications", kind: .application),
    SearchEntry(id: "notion", title: "Notion", subtitle: "Applications", kind: .application),
]

private final class HeldMeaningSource: FileSearching {
    let found: [SearchEntry]
    let meaning: [SearchEntry]
    let asked = OSAllocatedUnfairLock(initialState: false)
    private let gate = Gate()

    init(files: [SearchEntry], meaning: [SearchEntry]) {
        found = files
        self.meaning = meaning
    }

    func files(for query: String, usage: Usage) async -> [SearchEntry] { found }

    func meaning(for query: String, names: [SearchEntry]) async -> MeaningResult {
        asked.withLock { $0 = true }
        await gate.wait()
        guard !Task.isCancelled else { return MeaningResult(names, meaning: .stopped) }
        return MeaningResult(names: names, blended: names + meaning, milliseconds: 7)
    }

    func release() async { await gate.open() }
}

private actor Gate {
    private var opened = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !opened else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        opened = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

private func file(_ name: String) -> SearchEntry {
    FileMatch.entry(path: "/Users/ana/Documents/" + name, home: "/Users/ana")
}

@MainActor @Suite("Launcher file phase")
struct LauncherFileStateTests {
    @Test func appResultsArePresentWhileFilesArePending() {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.updateEntries(applications)
        state.setQuery("no")
        #expect(state.results.map(\.id) == ["notes", "notion"])
        #expect(state.fileSearch == .searching(key: "no", carried: []))
        state.receiveFiles([file("notes.txt")], for: "no")
        #expect(state.results.map(\.id) == ["notes", "notion", file("notes.txt").id])
    }

    @Test func aStaleAnswerIsDropped() {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.updateEntries(applications)
        state.setQuery("no")
        state.setQuery("not")
        #expect(state.receiveFiles([file("notebook.txt")], for: "no").isEmpty)
        #expect(state.results.map(\.id) == ["notes", "notion"])
        #expect(state.fileSearch == .searching(key: "not", carried: []))
    }

    @Test func selectionStaysOnTheSameAppWhenFilesArrive() {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.updateEntries(applications)
        state.setQuery("no")
        state.moveSelection(1)
        let change = state.receiveFiles([file("notes.txt")], for: "no")
        #expect(change.resultsChanged)
        #expect(!change.selectionChanged)
        #expect(state.selectedEntry?.id == "notion")
    }

    @Test func aSelectedFileThatTheNewAnswerDropsClearsTheSelection() {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.updateEntries(applications)
        state.setQuery("tax")
        state.receiveFiles([file("tax 2025.pdf"), file("tax 2026.pdf")], for: "tax")
        state.setQuery("tax 2")
        state.moveSelection(1)
        #expect(state.selectedEntry?.id == file("tax 2026.pdf").id)
        let change = state.receiveFiles([file("tax 2025.pdf")], for: "tax 2")
        #expect(change.selectionChanged)
        #expect(state.selectedIndex == nil)
        state.updateEntries(applications + SearchEntry.commands)
        #expect(state.selectedIndex == nil)
        state.setQuery("tax 20")
        #expect(state.selectedIndex == 0)
    }

    @Test func noFileSearchUnderAppsOrWindowsOrForOneCharacter() {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.updateEntries(applications)
        state.setQuery("n")
        #expect(state.fileSearch == .off)
        state.setQuery("no")
        state.selectFilter(1)
        #expect(state.fileSearch == .off)
        state.selectFilter(2)
        #expect(state.fileSearch == .off)
        state.selectFilter(0)
        #expect(state.fileSearch == .searching(key: "no", carried: []))
    }

    @Test func carriedRowsFilterByTheNewTokens() {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.setQuery("re")
        state.receiveFiles([file("report.txt"), file("readme.md"), file("tax-return.pdf")], for: "re")
        state.setQuery("rep")
        #expect(state.fileSearch == .searching(key: "rep", carried: [file("report.txt")]))
        #expect(state.results == [file("report.txt")])
        state.setQuery("rep 2026")
        #expect(state.fileSearch == .searching(key: "rep 2026", carried: []))
    }

    @Test func rescansAndUsageUpdatesKeepTheFileRowsOfTheCurrentKey() {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.updateEntries(applications)
        state.setQuery("no")
        state.receiveFiles([file("notes.txt")], for: "no")
        state.updateEntries(applications + SearchEntry.commands)
        state.updateUsage(Usage(counts: ["notion": 3]))
        #expect(state.fileSearch == .done(key: "no", files: [file("notes.txt")]))
        #expect(state.results.last == file("notes.txt"))
    }

    @Test func droppingMeaningKeepsTheFileNameRowsAndUnselectsAMeaningRow() {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.updateEntries(applications)
        state.setQuery("no")
        state.receiveFiles([file("notes.txt")], for: "no")
        state.receiveMeaning([file("notes.txt"), file("journal.md")], for: "no")
        #expect(state.results.map(\.id) == ["notes", "notion", file("notes.txt").id, file("journal.md").id])
        state.searchFilesAgain()
        #expect(state.results.last == file("journal.md"))
        state.moveSelection(3)
        #expect(state.selectedEntry == file("journal.md"))
        let change = state.dropMeaning()
        #expect(change.resultsChanged && change.selectionChanged)
        #expect(state.results.map(\.id) == ["notes", "notion", file("notes.txt").id])
        #expect(state.selectedIndex == nil)
        #expect(!state.meaningPending)
        #expect(state.receiveMeaning([file("journal.md")], for: "no").isEmpty)
    }

    private func meaningOnly() -> LauncherState {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.updateEntries(applications)
        state.setQuery("plan")
        state.receiveFiles([], for: "plan", meaningFollows: true)
        #expect(state.meaningPending)
        state.receiveMeaning([file("budget.xlsx"), file("roadmap.md")], for: "plan")
        #expect(!state.meaningPending)
        state.moveSelection(1)
        state.searchFilesAgain()
        return state
    }

    @Test func meaningRowsWithNothingAboveThemOpenNoHairline() {
        let state = meaningOnly()
        #expect(state.results == state.meaning)
        #expect(state.meaningStart == nil)
    }

    @Test func aRefreshKeepsThePickedMeaningRowUntilTheNextMeaningAnswer() {
        let state = meaningOnly()
        state.receiveFiles([], for: "plan", meaningFollows: true)
        #expect(state.results == [file("budget.xlsx"), file("roadmap.md")])
        #expect(state.selectedEntry == file("roadmap.md"))
        #expect(state.meaningPending)
        let change = state.receiveMeaning([file("budget.xlsx"), file("roadmap.md")], for: "plan")
        #expect(change.fileSearchChanged && !change.selectionChanged)
        #expect(state.selectedEntry == file("roadmap.md"))
    }

    @Test func aMeaningRowThatTurnsIntoANameMatchStaysPicked() {
        let state = meaningOnly()
        state.receiveFiles([file("roadmap.md")], for: "plan", meaningFollows: true)
        #expect(state.results == [file("roadmap.md"), file("budget.xlsx")])
        #expect(state.selectedEntry == file("roadmap.md"))
    }

    @Test func aPickedMeaningRowThatTheRefreshDropsLeavesNoSelection() {
        let state = meaningOnly()
        state.receiveFiles([], for: "plan", meaningFollows: true)
        state.receiveMeaning([file("budget.xlsx")], for: "plan")
        #expect(state.results == [file("budget.xlsx")])
        #expect(state.selectedIndex == nil)
    }

    @Test func aDroppedPickStaysUnselectedWhenTheMeaningAnswerFillsAnEmptyList() {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.updateEntries(applications)
        state.setQuery("plan")
        state.receiveFiles([file("plan.md")], for: "plan", meaningFollows: true)
        state.receiveMeaning([file("plan.md")], for: "plan")
        #expect(state.selectedEntry == file("plan.md"))
        state.searchFilesAgain()
        state.receiveFiles([], for: "plan", meaningFollows: true)
        #expect(state.results.isEmpty && state.selectedIndex == nil)
        state.receiveMeaning([file("roadmap.md")], for: "plan")
        #expect(state.results == [file("roadmap.md")])
        #expect(state.selectedIndex == nil)
        state.setQuery("plans")
        state.receiveFiles([file("plans.md")], for: "plans")
        #expect(state.selectedIndex == 0)
    }

    @Test func aNewQuerySelectsTheFirstRowWhenItsMeaningLands() {
        let state = meaningOnly()
        state.setQuery("plans")
        #expect(state.meaning.isEmpty && !state.meaningPending)
        state.receiveFiles([], for: "plans", meaningFollows: true)
        state.receiveMeaning([file("budget.xlsx"), file("roadmap.md")], for: "plans")
        #expect(state.selectedIndex == 0)
    }
}

@MainActor @Suite("Launcher file search", .timeLimit(.minutes(1)))
struct LauncherFileSearchTests {
    private func launcher(_ source: CheckFileSource, enabled: Bool = true) -> LauncherView {
        let view = LauncherView(
            frame: NSRect(x: 0, y: 0, width: LauncherView.width, height: LauncherView.initialHeight))
        view.fileSource = source
        view.update(entries: applications, usage: Usage())
        view.setFileSearch(enabled: enabled)
        return view
    }

    private func withBundledFonts(_ body: () throws -> Void) rethrows {
        Typography.load(fonts: TypographyTests.fonts)
        defer { Typography.load(fonts: nil) }
        try body()
    }

    private func inkBaseline(of view: NSView, in root: NSView) throws -> CGFloat {
        let scale = 2
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale,
                pixelsHigh: Int(view.bounds.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = NSSize(width: Int(view.bounds.width), height: Int(view.bounds.height))
        view.cacheDisplay(in: NSRect(origin: .zero, size: bitmap.size), to: bitmap)
        let rows = 0..<bitmap.pixelsHigh
        let columns = 0..<bitmap.pixelsWide
        let alpha = { (x: Int, y: Int) in bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        let inked = columns.filter { x in rows.contains { alpha(x, $0) > 0.05 } }
        let span = (inked.last ?? 0) - (inked.first ?? 0) + 1
        let underline = Set(rows.filter { y in columns.filter { alpha($0, y) > 0.05 }.count * 4 > span * 3 })
        let glyph = { (x: Int) in rows.filter { !underline.contains($0) && alpha(x, $0) > 0.05 } }
        let peak = columns.flatMap { x in glyph(x).map { alpha(x, $0) } }.max() ?? 1
        let first = try #require(columns.first { !glyph($0).isEmpty })
        let foot = (first..<first + 2 * scale).compactMap { x in
            glyph(x).last.map { CGFloat($0) + alpha(x, $0) / peak }
        }
        let bottom = try #require(foot.max())
        let frame = view.convert(view.bounds, to: root)
        return (root.isFlipped ? frame.minY : -frame.maxY) + bottom / CGFloat(scale)
    }

    private func type(_ text: String, in view: LauncherView) {
        view.searchField.stringValue = text
        view.updateResults()
    }

    private func waitForQueries(_ source: CheckFileSource, _ expected: [String]) async throws {
        for _ in 0..<3000 {
            if await source.queries == expected { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        throw WaitTimedOut()
    }

    @Test func appRowsShowAtOnceAndFilesLandBelowThemWithoutMovingSelection() async throws {
        let source = CheckFileSource(["no": [file("notes.txt")]])
        let view = launcher(source)
        var heights: [CGFloat] = []
        view.onHeightChange = { heights.append($0) }
        type("no", in: view)
        #expect(view.results.map(\.id) == ["notes", "notion"])
        let down = #selector(NSResponder.moveDown(_:))
        #expect(view.control(view.searchField, textView: NSTextView(), doCommandBy: down))
        try await waitForQueries(source, ["no"])
        #expect(view.results.count == 2)
        await source.release()
        try await waitUntil { view.results.count == 3 }
        #expect(view.results.last?.id == file("notes.txt").id)
        #expect(view.results[view.table.selectedRow].id == "notion")
        #expect(view.fileLine.isHidden)
        #expect(heights.last == LauncherView.listChrome + 3 * Theme.rowHeight)
    }

    @Test func aLateMeaningRowLandsBelowTheFileRowsWithoutMovingSelection() async throws {
        let source = HeldMeaningSource(files: [file("notes.txt")], meaning: [file("journal.md")])
        let view = launcher(CheckFileSource())
        view.fileSource = source
        view.setMeaning(enabled: true)
        type("no", in: view)
        let down = #selector(NSResponder.moveDown(_:))
        #expect(view.control(view.searchField, textView: NSTextView(), doCommandBy: down))
        try await waitUntil { view.results.count == 3 }
        try await waitUntil { source.asked.withLock { $0 } }
        #expect(view.results.count == 3)
        await source.release()
        try await waitUntil { view.results.count == 4 }
        #expect(view.results.map(\.id) == ["notes", "notion", file("notes.txt").id, file("journal.md").id])
        #expect(view.results[view.table.selectedRow].id == "notion")
    }

    @Test func aHairlineOpensTheMeaningRowsWithoutTakingARowOrADigitKey() async throws {
        let source = HeldMeaningSource(files: [file("notes.txt")], meaning: [file("journal.md")])
        let view = launcher(CheckFileSource())
        view.fileSource = source
        view.setMeaning(enabled: true)
        type("no", in: view)
        try await waitUntil { source.asked.withLock { $0 } }
        func rules() -> [Bool] {
            (0..<view.table.numberOfRows).map {
                let row = view.table.rowView(atRow: $0, makeIfNecessary: true) as? ResultRow
                return row.map { !$0.meaningRule.isHidden } ?? false
            }
        }
        #expect(rules() == [false, false, false])
        await source.release()
        try await waitUntil { view.results.count == 4 }
        #expect(view.table.numberOfRows == view.results.count)
        #expect(rules() == [false, false, false, true])
        let row = try #require(view.table.rowView(atRow: 3, makeIfNecessary: true) as? ResultRow)
        row.layoutSubtreeIfNeeded()
        let line = row.convert(row.meaningRule.frame, to: view.table)
        #expect(line.height == 1)
        #expect(line.minY == view.table.rect(ofRow: 3).minY)
        #expect(view.table.rect(ofRow: 3).minY == 3 * Theme.rowHeight)
        var opened: [String] = []
        view.onExecute = { entry, _ in opened.append(entry.id) }
        view.execute(at: 3)
        #expect(opened == [file("journal.md").id])
        view.setMeaning(enabled: false)
        try await waitUntil { view.results.count == 3 }
        #expect(rules() == [false, false, false])
    }

    @Test func theNamePassIsLoggedWhenNamesArriveAndTheMeaningPassWhenItEnds() async throws {
        let source = HeldMeaningSource(files: [file("notes.txt")], meaning: [file("journal.md")])
        let view = launcher(CheckFileSource())
        view.history = SearchHistory()
        view.fileSource = source
        view.setMeaning(enabled: true)
        type("no", in: view)
        try await waitUntil { source.asked.withLock { $0 } }
        let named = try #require(view.history.log.entries.first)
        #expect(named.query == "no" && named.name.count == 1 && named.meaning == .searching)
        await source.release()
        try await waitUntil { view.history.log.entries.first?.meaning != .searching }
        #expect(view.history.log.entries.map(\.meaning) == [.ran(.init(count: 1, milliseconds: 7))])
        let held = HeldMeaningSource(files: [file("notes.txt")], meaning: [file("journal.md")])
        view.fileSource = held
        type("tax", in: view)
        try await waitUntil { held.asked.withLock { $0 } }
        type("", in: view)
        await held.release()
        try await waitUntil { view.history.log.entries.first?.meaning != .searching }
        #expect(view.history.log.entries.map(\.query) == ["tax", "no"])
        #expect(view.history.log.entries.first?.meaning == .stopped)
    }

    @Test func aMeaningPassThatEndsDuringTheIndicatorHoldKeepsItsOutcomeAfterANewQuery() async throws {
        let source = HeldMeaningSource(files: [file("notes.txt")], meaning: [file("journal.md")])
        let view = launcher(CheckFileSource())
        view.history = SearchHistory()
        view.fileSource = source
        view.setMeaning(enabled: true)
        type("tax", in: view)
        try await waitUntil {
            source.asked.withLock { $0 } && view.fileLine.stringValue == "Searching files…"
        }
        await source.release()
        try await waitUntil { view.history.log.entries.first?.meaning != .searching }
        let next = HeldMeaningSource(files: [], meaning: [])
        view.fileSource = next
        type("zz", in: view)
        try await waitUntil { next.asked.withLock { $0 } }
        #expect(view.history.log.entries.map(\.query) == ["zz", "tax"])
        #expect(view.history.log.entries.last?.meaning == .ran(.init(count: 1, milliseconds: 7)))
        #expect(view.history.log.entries.first?.meaning == .searching)
        await next.release()
    }

    @Test func turningMeaningOffClearsItsRowsKeepsTheFileRowsAndDropsALateAnswer() async throws {
        let source = HeldMeaningSource(files: [file("notes.txt")], meaning: [file("journal.md")])
        let view = launcher(CheckFileSource())
        view.history = SearchHistory()
        view.fileSource = source
        view.setMeaning(enabled: true)
        type("no", in: view)
        await source.release()
        try await waitUntil { view.results.count == 4 }
        view.setMeaning(enabled: false)
        #expect(view.results.map(\.id) == ["notes", "notion", file("notes.txt").id])
        let held = HeldMeaningSource(files: [file("notes.txt")], meaning: [file("journal.md")])
        view.fileSource = held
        view.setMeaning(enabled: true)
        type("not", in: view)
        try await waitUntil { held.asked.withLock { $0 } }
        view.setMeaning(enabled: false)
        await held.release()
        try await waitUntil { view.history.log.entries.first?.meaning != .searching }
        #expect(view.results.map(\.id) == ["notes", "notion", file("notes.txt").id])
    }

    @Test func noMatchesWaitsForTheMeaningAnswer() async throws {
        let source = HeldMeaningSource(files: [], meaning: [])
        let view = launcher(CheckFileSource())
        view.fileSource = source
        view.setMeaning(enabled: true)
        type("zq", in: view)
        try await waitUntil { source.asked.withLock { $0 } }
        #expect(view.results.isEmpty)
        #expect(view.emptyTitle.isHidden)
        try await waitUntil { !view.fileLine.isHidden }
        #expect(view.fileLine.stringValue == "Searching files…")
        let shown = try #require(view.indicatorShownAt)
        await source.release()
        try await waitUntil { !view.emptyTitle.isHidden }
        #expect(ContinuousClock.now >= shown + .milliseconds(300))
        #expect(view.results.isEmpty)
        #expect(view.fileLine.isHidden)
    }

    @Test func aQueryWithMeaningOffNeverAsksForIt() async throws {
        let source = HeldMeaningSource(files: [file("notes.txt")], meaning: [file("journal.md")])
        let view = launcher(CheckFileSource())
        view.fileSource = source
        view.setMeaning(enabled: true)
        view.setMeaning(enabled: false)
        type("no", in: view)
        try await waitUntil { view.results.count == 3 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!source.asked.withLock { $0 })
        #expect(view.results.count == 3)
    }

    @Test func noMatchesWaitsForTheFileSearchAndTheIndicatorTakesItsPlace() async throws {
        let source = CheckFileSource()
        let view = launcher(source)
        type("zq", in: view)
        #expect(view.results.isEmpty)
        #expect(view.emptyTitle.isHidden)
        #expect(view.fileLine.isHidden)
        try await waitUntil { !view.fileLine.isHidden }
        #expect(view.emptyTitle.isHidden)
        #expect(view.table.numberOfRows == 0)
        await source.release()
        try await waitUntil { !view.emptyTitle.isHidden }
        #expect(view.fileLine.isHidden)
    }

    @Test func aReplacedSelectedFileLeavesNoRowSelectedAndReturnOpensNothing() async throws {
        let source = CheckFileSource([
            "tax": [file("tax 2025.pdf"), file("tax 2026.pdf")],
            "tax 2": [file("tax 2025.pdf"), file("tax 2027.pdf")],
        ])
        let view = launcher(source)
        var opened: [SearchEntry] = []
        view.onExecute = { entry, _ in opened.append(entry) }
        type("tax", in: view)
        await source.release()
        try await waitUntil { view.results.count == 2 }
        type("tax 2", in: view)
        let down = #selector(NSResponder.moveDown(_:))
        #expect(view.control(view.searchField, textView: NSTextView(), doCommandBy: down))
        try #require(view.table.selectedRow >= 0)
        #expect(view.results[view.table.selectedRow].id == file("tax 2026.pdf").id)
        try await waitUntil { view.results.last?.id == file("tax 2027.pdf").id }
        #expect(view.table.selectedRow == -1)
        view.executeSelected()
        #expect(opened.isEmpty)
    }

    @Test func onlyTheLastKeyOfATypedRunIsSearched() async throws {
        let source = CheckFileSource(["notes": [file("notes.txt")]])
        let view = launcher(source)
        for text in ["no", "not", "note", "notes"] { type(text, in: view) }
        await source.release()
        try await waitUntil { view.results.count == 2 }
        #expect(await source.queries == ["notes"])
        #expect(view.results.last?.id == file("notes.txt").id)
    }

    @Test func fileRowsShowWithNoWaitAndTheMeaningPassStarts40MillisecondsLater() async throws {
        let clock = ManualTicker()
        let source = HeldMeaningSource(files: [file("notes.txt")], meaning: [file("journal.md")])
        let view = launcher(CheckFileSource())
        view.ticker = clock.ticker
        view.fileSource = source
        view.setMeaning(enabled: true)
        type("no", in: view)
        try await waitUntil { view.results.count == 3 }
        try await waitUntil { clock.deadlines == [.milliseconds(40)] }
        #expect(!source.asked.withLock { $0 })
        clock.advance(by: .milliseconds(40))
        try await waitUntil { source.asked.withLock { $0 } }
        await source.release()
        try await waitUntil { view.results.last?.id == file("journal.md").id }
    }

    @Test func aNameSearchLongerThan40MillisecondsAddsNoWaitBeforeTheMeaningPass() async throws {
        let clock = ManualTicker()
        let source = CheckFileSource(["no": [file("notes.txt")]], meanings: ["no": [file("journal.md")]])
        let view = launcher(source)
        view.ticker = clock.ticker
        view.setMeaning(enabled: true)
        type("no", in: view)
        try await waitForQueries(source, ["no"])
        clock.advance(by: .milliseconds(50))
        await source.release()
        try await waitUntil { view.results.last?.id == file("journal.md").id }
        #expect(clock.now == .milliseconds(50))
    }

    @Test func aNewKeyBeforeTheMeaningPassStopsItAndNeverAsksForItsMeaning() async throws {
        let clock = ManualTicker()
        let source = HeldMeaningSource(files: [file("notes.txt")], meaning: [file("journal.md")])
        let view = launcher(CheckFileSource())
        view.history = SearchHistory()
        view.ticker = clock.ticker
        view.fileSource = source
        view.setMeaning(enabled: true)
        type("no", in: view)
        try await waitUntil { !clock.deadlines.isEmpty }
        #expect(view.history.log.entries.map(\.meaning) == [.searching])
        let next = HeldMeaningSource(files: [], meaning: [])
        view.fileSource = next
        type("zz", in: view)
        try await waitUntil { view.history.log.entries.map(\.meaning) == [.searching, .stopped] }
        #expect(view.history.log.entries.map(\.query) == ["zz", "no"])
        try await waitUntil { !clock.deadlines.isEmpty }
        clock.advance(by: .milliseconds(40))
        try await waitUntil { next.asked.withLock { $0 } }
        #expect(!source.asked.withLock { $0 })
        await next.release()
    }

    @Test func searchFilesOffRunsNoQueryAndShowsOnlyApps() async throws {
        let source = CheckFileSource(["no": [file("notes.txt")]], held: false)
        let view = launcher(source, enabled: false)
        type("no", in: view)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await source.queries.isEmpty)
        #expect(view.results.map(\.id) == ["notes", "notion"])
        #expect(view.fileLine.isHidden)
    }

    @Test func turningSearchFilesOnSearchesTheTypedQuery() async throws {
        let source = CheckFileSource(["no": [file("notes.txt")]], held: false)
        let view = launcher(source, enabled: false)
        type("no", in: view)
        view.setFileSearch(enabled: true)
        try await waitUntil { view.results.count == 3 }
        #expect(await source.queries == ["no"])
    }

    @Test func newFolderAccessSearchesTheTypedQueryAgain() async throws {
        let source = CheckFileSource(["no": [file("notes.txt")]], held: false)
        let view = launcher(source)
        type("no", in: view)
        try await waitUntil { view.results.count == 3 }
        view.searchFilesAgain()
        try await waitForQueries(source, ["no", "no"])
        #expect(view.results.count == 3)
    }

    @Test func theAccessNoteStaysWhileTheNextKeyIsSearched() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        view.folderAccess = { FolderAccess(denied: ["Downloads"]) }
        type("no", in: view)
        try await waitUntil { view.fileLine.stringValue == "No access to Downloads" }
        type("not", in: view)
        #expect(view.fileLine.stringValue == "No access to Downloads")
        #expect(!view.fileLine.isHidden)
        #expect(view.emptyDetail.isHidden)
    }

    @Test func aHeldAccessNoteGoesWhenAccessChanges() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        var access = FolderAccess(denied: ["Downloads"])
        view.folderAccess = { access }
        type("no", in: view)
        try await waitUntil { view.fileLine.stringValue == "No access to Downloads" }
        access = FolderAccess()
        view.searchFilesAgain()
        #expect(view.fileLine.isHidden)
    }

    @Test func aPendingSearchDropsItsNoteWhenAccessChanges() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        var access = FolderAccess(denied: ["Downloads"])
        view.folderAccess = { access }
        type("no", in: view)
        try await waitUntil { view.fileLine.stringValue == "No access to Downloads" }
        type("not", in: view)
        #expect(view.fileLine.stringValue == "No access to Downloads")
        access = FolderAccess()
        view.searchFilesAgain()
        #expect(view.fileLine.isHidden)
    }

    @Test func theIndexStatusNamesThePhaseAndTheCount() {
        #expect(FileIndexStatus().summary == "Off")
        #expect(FileIndexStatus(phase: .indexing).summary == "Indexing…")
        #expect(FileIndexStatus(phase: .indexing, count: 1200).summary == "Indexing… 1,200")
        #expect(FileIndexStatus(phase: .ready, count: 1).summary == "1 file")
        #expect(FileIndexStatus(phase: .ready, count: 48_210).summary == "48,210 files")
    }

    @Test func anOpenQueryIsSearchedAgainWhenTheIndexIsReadyOrChangesOrAccessChanges() {
        let now = Date()
        let indexing = FileIndexStatus(phase: .indexing, count: 10)
        let ready = FileIndexStatus(phase: .ready, count: 10, updated: now)
        #expect(!FileIndexStatus(phase: .indexing, count: 20).changesResults(since: indexing))
        #expect(ready.changesResults(since: indexing))
        #expect(!ready.changesResults(since: ready))
        #expect(FileIndexStatus(phase: .ready, count: 11, updated: now + 1).changesResults(since: ready))
        let denied = FileIndexStatus(
            phase: .ready, count: 10, updated: now, access: FolderAccess(denied: ["Documents"]))
        #expect(denied.changesResults(since: ready))
        #expect(
            !FileIndexStatus(phase: .ready, count: 10, updated: now, fullDiskAllowed: true).changesResults(
                since: ready))
    }

    @Test func fullDiskAccessReadsAllowedOrNotAllowed() {
        let allowed = FileIndexStatus(fullDiskAllowed: true)
        let open = FilesPane.accessLine(.fullDisk, status: allowed)
        #expect(open.text == "Allowed" && open.state == .allowed)
        let closed = FilesPane.accessLine(.fullDisk, status: FileIndexStatus())
        #expect(closed.text == "Not allowed" && closed.state == .denied)
    }

    @Test func anEmptyAnswerWithADeniedFolderSaysSoBelowTheApps() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        view.folderAccess = { FolderAccess(denied: ["Documents", "Downloads"]) }
        type("no", in: view)
        try await waitUntil { view.fileLine.stringValue == "No access to Documents and Downloads" }
        #expect(!view.fileLine.isHidden)
        #expect(view.results.map(\.id) == ["notes", "notion"])
    }

    @Test func anAccessNoteBesideResultsOffersAllowAccessWithReturnLeftToTheResult() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        var asked = 0
        var opened: [String] = []
        view.onAllowAccess = { asked += 1 }
        view.onExecute = { entry, _ in opened.append(entry.id) }
        view.folderAccess = { FolderAccess(denied: ["Downloads"]) }
        type("no", in: view)
        try await waitUntil { view.fileLine.stringValue == "No access to Downloads" }
        try withBundledFonts {
            view.fileLine.font = Theme.voice(15)
            view.allowAccessButton.text = view.allowAccessButton.text
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            #expect(!view.allowAccessButton.isHidden)
            #expect(view.allowAccessButton.frame.minX >= view.fileLine.frame.maxX)
            let note = try inkBaseline(of: view.fileLine, in: view)
            let link = try inkBaseline(of: view.allowAccessButton, in: view)
            #expect(abs(note - link) <= 0.75, "note \(note), link \(link)")
        }
        let field = NSTextView()
        #expect(
            view.control(
                view.searchField, textView: field, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(opened == ["notes"])
        #expect(asked == 0)
        let option = #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))
        #expect(view.control(view.searchField, textView: field, doCommandBy: option))
        #expect(asked == 1)
        #expect(
            view.control(view.searchField, textView: field, doCommandBy: #selector(NSResponder.insertTab(_:)))
        )
        #expect(view.filter == .application)
    }

    @Test(arguments: [6, 7, 8])
    func theAccessNoteAndOptionReturnStayBelowAnyNumberOfResults(count: Int) async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        view.update(
            entries: (1...count).map {
                SearchEntry(
                    id: "note\($0)", title: "Note \($0)", subtitle: "Applications", kind: .application)
            }, usage: Usage())
        var height = LauncherView.initialHeight
        view.onHeightChange = {
            height = $0
            view.setFrameSize(NSSize(width: LauncherView.width, height: $0))
        }
        var asked = 0
        var opened: [String] = []
        view.onAllowAccess = { asked += 1 }
        view.onExecute = { entry, _ in opened.append(entry.id) }
        view.folderAccess = { FolderAccess(denied: ["Downloads"]) }
        type("no", in: view)
        try await waitUntil { view.fileLine.stringValue == "No access to Downloads" }
        view.layoutSubtreeIfNeeded()
        #expect(view.results.count == count)
        #expect(!view.fileLine.isHidden)
        #expect(!view.allowAccessButton.isHidden)
        let list = try #require(view.table.enclosingScrollView).frame
        #expect(list.height == CGFloat(min(count, 6)) * Theme.rowHeight)
        #expect(view.fileLine.frame.minY >= list.maxY)
        #expect(view.allowAccessButton.frame.maxY <= height)
        #expect(height <= LauncherView.listChrome + 7 * Theme.rowHeight)
        let field = NSTextView()
        let first = try #require(view.results.first).id
        #expect(
            view.control(
                view.searchField, textView: field, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(opened == [first])
        #expect(asked == 0)
        let option = #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))
        #expect(view.control(view.searchField, textView: field, doCommandBy: option))
        #expect(asked == 1)
        #expect(
            view.control(view.searchField, textView: field, doCommandBy: #selector(NSResponder.insertTab(_:)))
        )
        #expect(view.filter == .application)
    }

    @Test func theSelectedRowStaysInViewWhenTheAccessNoteTakesARow() async throws {
        let source = CheckFileSource()
        let view = launcher(source)
        view.update(
            entries: (1...8).map {
                SearchEntry(
                    id: "note\($0)", title: "Note \($0)", subtitle: "Applications", kind: .application)
            }, usage: Usage())
        view.onHeightChange = { view.setFrameSize(NSSize(width: LauncherView.width, height: $0)) }
        view.folderAccess = { FolderAccess(denied: ["Downloads"]) }
        type("no", in: view)
        try await waitForQueries(source, ["no"])
        let down = #selector(NSResponder.moveDown(_:))
        for _ in 0..<6 { #expect(view.control(view.searchField, textView: NSTextView(), doCommandBy: down)) }
        #expect(view.table.selectedRow == 6)
        await source.release()
        try await waitUntil { view.fileLine.stringValue == "No access to Downloads" }
        view.layoutSubtreeIfNeeded()
        let clip = try #require(view.table.enclosingScrollView).contentView.bounds
        #expect(view.table.selectedRow == 6)
        #expect(clip.contains(view.table.rect(ofRow: 6)), "clip \(clip)")
    }

    @Test func anEmptyAnswerWithEveryFolderOpenShowsNoNote() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        view.history = SearchHistory()
        view.folderAccess = { FolderAccess() }
        type("no", in: view)
        try await waitUntil { !view.history.log.entries.isEmpty && view.indicatorShownAt == nil }
        #expect(view.fileLine.isHidden)
    }

    @Test func noMatchesNamesTheDeniedFolders() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        view.folderAccess = { FolderAccess(denied: ["Downloads"]) }
        type("zq", in: view)
        try await waitUntil { !view.emptyTitle.isHidden }
        #expect(view.emptyDetail.stringValue == "No access to Downloads")
    }

    @Test(arguments: [
        (true, "Try another app, file or window command."),
        (false, "Try another app name or window command."),
    ])
    func noMatchesNamesFilesOnlyWhenAFileSearchRan(enabled: Bool, detail: String) async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source, enabled: enabled)
        view.folderAccess = { FolderAccess() }
        type("zq", in: view)
        try await waitUntil { !view.emptyTitle.isHidden }
        #expect(view.emptyDetail.stringValue == detail)
        #expect(await source.queries == (enabled ? ["zq"] : []))
    }

    @Test func returnOnNoMatchesWithABlockedFolderAllowsAccess() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        var asked = 0
        var opened: [SearchEntry] = []
        view.onAllowAccess = { asked += 1 }
        view.onExecute = { entry, _ in opened.append(entry) }
        view.folderAccess = { FolderAccess(denied: ["Downloads"]) }
        type("zq", in: view)
        try await waitUntil { !view.allowAccessButton.isHidden }
        let enter = #selector(NSResponder.insertNewline(_:))
        #expect(view.control(view.searchField, textView: NSTextView(), doCommandBy: enter))
        #expect(asked == 1)
        #expect(opened.isEmpty)
    }

    @Test func theNoMatchesNoteStaysWhileTheNextKeyIsSearched() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        view.folderAccess = { FolderAccess(denied: ["Downloads"]) }
        type("zq", in: view)
        try await waitUntil { !view.emptyTitle.isHidden }
        type("zqx", in: view)
        #expect(view.emptyTitle.isHidden)
        #expect(!view.emptyDetail.isHidden)
        #expect(view.emptyDetail.stringValue == "No access to Downloads")
    }

    @Test func resetCancelsTheFileSearch() async throws {
        let source = CheckFileSource(["no": [file("notes.txt")]])
        let view = launcher(source)
        type("no", in: view)
        try await waitForQueries(source, ["no"])
        view.reset()
        await source.release()
        try await Task.sleep(for: .milliseconds(400))
        #expect(view.results.isEmpty)
        #expect(view.fileLine.isHidden)
    }
}

@MainActor @Suite("File index store", .serialized, .timeLimit(.minutes(1)))
struct FileIndexStoreTests {
    private func home() throws -> URL {
        let temporary = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(temporary) }
        let base = URL(fileURLWithPath: String(cString: temporary))
            .appendingPathComponent("ciel-index-\(UUID().uuidString)")
        for folder in ["Code/app", "Code/app/node_modules/left", ".hidden", "Library/Caches"] {
            try FileManager.default.createDirectory(
                at: base.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for file in [
            "Code/app/README.md", "Code/app/node_modules/left/README.md", ".hidden/README.md",
            "Library/Caches/README.md", "notes.txt",
        ] {
            try Data("x".utf8).write(to: base.appendingPathComponent(file))
        }
        return base
    }

    private func ready(_ store: FileIndexStore) async throws {
        try await waitUntil { store.status.phase == .ready }
    }

    @Test func aWalkFindsTheReadmeAndSkipsDependenciesHiddenFoldersAndLibrary() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = FileIndexStore(file: home.appendingPathComponent("files.index"), lister: POSIXLister())
        await store.configure(FileSettings.standard(home: home.path), fullDiskAllowed: true, home: home.path)
        try await ready(store)
        let found = store.search("readme", usage: Usage()).map(\.path)
        #expect(found == [home.path + "/Code/app/README.md"])
        #expect(store.search("notes", usage: Usage()).count == 1)
        await store.configure(nil, fullDiskAllowed: true, home: home.path)
    }

    @Test func aRelaunchWithTheSavedIndexIsReadyAtOnceAndTurningOffDeletesIt() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".ciel/files.index")
        let settings = FileSettings.standard(home: home.path)
        let first = FileIndexStore(file: file, lister: POSIXLister())
        await first.configure(settings, fullDiskAllowed: true, home: home.path)
        try await ready(first)
        first.saveForQuit()
        #expect(FileManager.default.fileExists(atPath: file.path))
        await first.configure(nil, fullDiskAllowed: true, home: home.path)
        #expect(first.status.phase == .off)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await first.configure(settings, fullDiskAllowed: true, home: home.path)
        try await ready(first)
        first.saveForQuit()
        let second = FileIndexStore(file: file, lister: POSIXLister())
        await second.configure(settings, fullDiskAllowed: true, home: home.path)
        #expect(second.status.phase == .ready)
        #expect(second.search("readme", usage: Usage()).count == 1)
        await first.configure(nil, fullDiskAllowed: true, home: home.path)
        await second.configure(nil, fullDiskAllowed: true, home: home.path)
    }

    @Test func aRelaunchChecksAccessBeforeItShowsTheSavedNames() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: home.appendingPathComponent("Documents/plan.txt"))
        let file = home.appendingPathComponent(".ciel/files.index")
        let settings = FileSettings.standard(home: home.path)
        let first = FileIndexStore(file: file, lister: POSIXLister())
        await first.configure(settings, fullDiskAllowed: true, home: home.path)
        try await ready(first)
        #expect(first.search("plan", usage: Usage()).count == 1)
        first.saveForQuit()
        let second = FileIndexStore(file: file, lister: DenyingLister(denied: [home.path + "/Documents"]))
        await second.configure(settings, fullDiskAllowed: true, home: home.path)
        #expect(second.status.phase == .ready)
        #expect(second.status.access.denied == ["Documents"])
        #expect(second.search("plan", usage: Usage()).isEmpty)
        #expect(second.search("readme", usage: Usage()).count == 1)
        await first.configure(nil, fullDiskAllowed: true, home: home.path)
        await second.configure(nil, fullDiskAllowed: true, home: home.path)
    }

    @Test func fullDiskAccessIsRecordedWhileFileSearchIsOff() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = FileIndexStore(file: home.appendingPathComponent("files.index"), lister: POSIXLister())
        await store.configure(nil, fullDiskAllowed: true, home: home.path)
        #expect(store.status.phase == .off)
        #expect(store.status.fullDiskAllowed)
        await store.configure(nil, fullDiskAllowed: false, home: home.path)
        #expect(!store.status.fullDiskAllowed)
    }

    @Test func aNewFileIsFoundWithoutAWalk() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = FileIndexStore(file: home.appendingPathComponent("files.index"), lister: POSIXLister())
        await store.configure(FileSettings.standard(home: home.path), fullDiskAllowed: true, home: home.path)
        try await ready(store)
        try Data("x".utf8).write(to: home.appendingPathComponent("Code/app/CHANGELOG.md"))
        try await waitUntil(polls: 10000) { !store.search("changelog", usage: Usage()).isEmpty }
        await store.configure(nil, fullDiskAllowed: true, home: home.path)
    }

    private struct Saved {
        let home: URL
        let file: URL
        let store: FileIndexStore
        let clock = ManualTicker()
        let settings: FileSettings
        let ignored: FileEvent

        init(
            home: URL, lister: any DirectoryLister = POSIXLister(),
            writer: @escaping FileWriter = { try $0.write(to: $1, options: .atomic) }
        ) {
            self.home = home
            file = home.appendingPathExtension("index")
            store = FileIndexStore(file: file, lister: lister, ticker: clock.ticker, writer: writer)
            settings = FileSettings.standard(home: home.path)
            ignored = FileEvent(
                path: home.path + "/Library/Application Support/Chat",
                id: FileEventStream.currentEventID() + 1_000_000)
        }

        func index() throws -> FileIndex {
            try FileIndex(
                decoding: Data(contentsOf: file),
                scope: settings.scope(home: home.path, fullDiskAllowed: true))
        }

        func fileNumber() throws -> Int? {
            try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        }

        func start() async {
            await store.configure(settings, fullDiskAllowed: true, home: home.path)
        }

        func receive(_ event: FileEvent) async {
            await store.receive([event], generation: store.generation)
        }

        func receiveNextIgnored() async -> UInt64 {
            await receive(FileEvent(path: ignored.path, id: ignored.id + 1))
            return ignored.id + 1
        }

        func add(_ name: String) async throws -> String {
            let added = home.path + "/Code/app/" + name
            try Data("x".utf8).write(to: URL(fileURLWithPath: added))
            await receive(FileEvent(path: home.path + "/Code/app", id: ignored.id - 1))
            return added
        }

        func saveDocument(second: Int) async throws {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 + Double(second))],
                ofItemAtPath: home.path + "/Code/app/README.md")
            await receive(FileEvent(path: home.path + "/Code/app", id: ignored.id - 1))
        }

        @MainActor func firstSave() async throws {
            try await waitUntil { clock.deadlines.contains(FileIndexStore.newIndexSaveDelay) }
            clock.advance(by: FileIndexStore.newIndexSaveDelay)
            try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        }

        @MainActor func nextSave() async throws -> Duration {
            let due = clock.now + FileIndexStore.saveDelay
            try await waitUntil { clock.deadlines == [due] }
            return due
        }

        func addPlan(in name: String = "Documents") throws -> (folder: String, file: String) {
            let folder = home.path + "/" + name
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: URL(fileURLWithPath: folder + "/plan.txt"))
            return (folder, folder + "/plan.txt")
        }

        /// Sends an event 2 seconds before the save, which must not postpone it.
        @MainActor func expectSoonSave(of store: FileIndexStore, clock: ManualTicker, without path: String)
            async throws
        {
            let due = clock.now + FileIndexStore.newIndexSaveDelay
            try await waitUntil { clock.deadlines == [due] }
            clock.advance(by: FileIndexStore.newIndexSaveDelay - .seconds(2))
            await store.receive([ignored], generation: store.generation)
            #expect(try index().contains(path: path))
            clock.advance(by: .seconds(2))
            try await waitUntil { (try? index().contains(path: path)) == false }
        }

        func stop() async {
            await store.configure(nil, fullDiskAllowed: true, home: home.path)
            try? FileManager.default.removeItem(at: home)
        }
    }

    @Test(arguments: [false, true])
    func ignoredEventsSaveOnlyTheEventIDAfterFiveMinutesOrOnQuit(quits: Bool) async throws {
        let saved = Saved(home: try home())
        await saved.start()
        try await saved.firstSave()
        let (number, before) = (try saved.fileNumber(), try saved.index())
        #expect(before.lastEventID < saved.ignored.id)
        await saved.receive(saved.ignored)
        _ = try await saved.nextSave()
        #expect(try saved.index().lastEventID < saved.ignored.id)
        if quits {
            saved.store.saveForQuit()
        } else {
            saved.clock.advance(by: FileIndexStore.saveDelay)
        }
        try await waitUntil { (try? saved.index().lastEventID) == saved.ignored.id }
        #expect(try saved.fileNumber() == number)
        #expect(try saved.index().updated == before.updated)
        await saved.stop()
    }

    @Test func aChangedFolderSavesTheWholeIndexAfterFiveMinutesAlsoWhenIgnoredEventsFollow() async throws {
        let saved = Saved(home: try home())
        await saved.start()
        try await saved.firstSave()
        let number = try saved.fileNumber()
        let added = try await saved.add("CHANGELOG.md")
        let due = try await saved.nextSave()
        await saved.receive(saved.ignored)
        saved.clock.advance(by: FileIndexStore.saveDelay - .seconds(1))
        #expect(saved.clock.deadlines == [due])
        #expect(try saved.fileNumber() == number)
        saved.clock.advance(by: .seconds(1))
        try await waitUntil { (try? saved.index().contains(path: added)) == true }
        #expect(try saved.fileNumber() != number)
        #expect(try saved.index().lastEventID == saved.ignored.id)
        await saved.stop()
    }

    @Test func changesEveryTwoSecondsStillSaveAfterFiveMinutes() async throws {
        let saved = Saved(home: try home())
        await saved.start()
        try await saved.firstSave()
        let number = try saved.fileNumber()
        try await saved.saveDocument(second: 0)
        let due = try await saved.nextSave()
        for second in stride(from: 2, to: 300, by: 2) {
            saved.clock.advance(by: .seconds(2))
            try await saved.saveDocument(second: second)
        }
        #expect(saved.clock.deadlines == [due])
        #expect(try saved.fileNumber() == number)
        saved.clock.advance(by: .seconds(2))
        try await waitUntil { (try? saved.fileNumber()) != number }
        await saved.stop()
    }

    @Test func aDocumentSavedEveryMinuteWritesTheIndexTwelveTimesAnHour() async throws {
        let writes = OSAllocatedUnfairLock(initialState: 0)
        let saved = Saved(home: try home()) { data, file in
            try data.write(to: file, options: .atomic)
            writes.withLock { $0 += 1 }
        }
        await saved.start()
        try await saved.firstSave()
        try await waitUntil { writes.withLock { $0 } == 1 }
        for minute in 0..<60 {
            try await saved.saveDocument(second: minute * 60)
            try await waitUntil { !saved.clock.deadlines.isEmpty }
            let due = try #require(saved.clock.deadlines.first)
            let before = writes.withLock { $0 }
            saved.clock.advance(by: .seconds(60))
            guard due <= saved.clock.now else { continue }
            try await waitUntil { writes.withLock { $0 } > before }
        }
        #expect(writes.withLock { $0 } == 1 + 12)
        await saved.stop()
    }

    @Test func aStoreThatReopensWithoutAQuitReplaysFromTheOldEventID() async throws {
        let saved = Saved(home: try home())
        await saved.start()
        try await saved.firstSave()
        let old = try saved.index().lastEventID
        let added = try await saved.add("CHANGELOG.md")
        _ = try await saved.nextSave()
        await saved.receive(saved.ignored)
        #expect(try saved.index().lastEventID == old)
        #expect(try !saved.index().contains(path: added))
        let reopened = FileIndexStore(file: saved.file, lister: POSIXLister(), ticker: ManualTicker().ticker)
        await reopened.configure(saved.settings, fullDiskAllowed: true, home: saved.home.path)
        let replaying = try #require(reopened.readyIndex)
        #expect(replaying.lastEventID >= old)
        #expect(replaying.lastEventID < saved.ignored.id - 1)
        await reopened.configure(nil, fullDiskAllowed: true, home: saved.home.path)
        await saved.stop()
    }

    @Test func ignoredEventsDuringTheFirstWalkStillSaveTheWalkedIndex() async throws {
        let lister = HeldLister()
        let saved = Saved(home: try home(), lister: lister)
        await saved.start()
        try await waitUntil { !lister.listed.isEmpty }
        await saved.receive(saved.ignored)
        lister.release()
        try await saved.firstSave()
        #expect(try saved.index().contains(path: saved.home.path + "/notes.txt"))
        #expect(try saved.index().lastEventID == saved.ignored.id)
        await saved.stop()
    }

    @Test func aChangeJoinsTheSaveOfIgnoredEventsAndTheNextEventStartsANewFiveMinutes() async throws {
        let saved = Saved(home: try home())
        await saved.start()
        try await saved.firstSave()
        await saved.receive(saved.ignored)
        let due = try await saved.nextSave()
        saved.clock.advance(by: FileIndexStore.saveDelay - .seconds(1))
        let added = try await saved.add("CHANGELOG.md")
        #expect(saved.clock.deadlines == [due])
        saved.clock.advance(by: .seconds(1))
        try await waitUntil { (try? saved.index().contains(path: added)) == true }
        _ = await saved.receiveNextIgnored()
        _ = try await saved.nextSave()
        await saved.stop()
    }

    @Test func anOlderCopyOfTheIndexFileNeverGetsANewerEventID() async throws {
        let saved = Saved(home: try home())
        await saved.start()
        try await saved.firstSave()
        let older = try Data(contentsOf: saved.file)
        let added = try await saved.add("CHANGELOG.md")
        saved.store.saveForQuit()
        #expect(try saved.index().contains(path: added))
        try older.write(to: saved.file, options: .atomic)
        let id = await saved.receiveNextIgnored()
        saved.store.saveForQuit()
        #expect(try saved.index().lastEventID == id)
        #expect(try saved.index().contains(path: added))
        await saved.stop()
    }

    @Test func aDeleteWaitsForTheSaveInProgress() async throws {
        let disk = SlowDisk()
        let saved = Saved(home: try home(), writer: disk.write)
        await saved.start()
        try await ready(saved.store)
        let store = saved.store
        let quit = Task { await SlowDisk.onThread { store.saveForQuit() } }
        try await waitUntil { disk.isWriting }
        #expect(await disk.finish { await SlowDisk.onThread { store.deleteFile() } })
        await quit.value
        #expect(!FileManager.default.fileExists(atPath: saved.file.path))
        await saved.stop()
    }

    @Test func aDeletedIndexFileComesBackWithTheNextEventID() async throws {
        let saved = Saved(home: try home())
        await saved.start()
        try await saved.firstSave()
        try FileManager.default.removeItem(at: saved.file)
        await saved.receive(saved.ignored)
        saved.store.saveForQuit()
        #expect(try saved.index().contains(path: saved.home.path + "/notes.txt"))
        await saved.stop()
    }

    @Test func turningOffStopsTheWalkAndPublishesNothing() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let lister = HeldLister()
        let store = FileIndexStore(file: home.appendingPathComponent("files.index"), lister: lister)
        await store.configure(FileSettings.standard(home: home.path), fullDiskAllowed: true, home: home.path)
        try await waitUntil { !lister.listed.isEmpty }
        await store.configure(nil, fullDiskAllowed: true, home: home.path)
        lister.release()
        try await Task.sleep(for: .milliseconds(500))
        #expect(!lister.listed.contains { $0.hasPrefix(home.path + "/Code") })
        #expect(store.status.phase == .off)
        #expect(store.search("readme", usage: Usage()).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("files.index").path))
    }

    @Test func aRecheckListsAFolderThatAccessOpenedLater() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: home.appendingPathComponent("Documents/plan.txt"))
        let lister = DenyingLister(denied: [home.path + "/Documents"])
        let store = FileIndexStore(file: nil, lister: lister)
        await store.configure(FileSettings.standard(home: home.path), fullDiskAllowed: true, home: home.path)
        try await ready(store)
        #expect(store.status.access.denied == ["Documents"])
        #expect(store.search("plan", usage: Usage()).isEmpty)
        lister.allow()
        await store.recheck()
        #expect(store.status.access.denied.isEmpty)
        #expect(store.search("plan", usage: Usage()).count == 1)
        await store.configure(nil, fullDiskAllowed: true, home: home.path)
    }

    @Test(arguments: [false, true])
    func namesOfAFolderThatLosesAccessLeaveTheSavedIndexAfterFiveSeconds(eventFirst: Bool) async throws {
        let lister = DenyingLister(denied: [])
        let saved = Saved(home: try home(), lister: lister)
        let plan = try saved.addPlan()
        await saved.start()
        try await saved.firstSave()
        await saved.receive(saved.ignored)
        _ = try await saved.nextSave()
        lister.deny(plan.folder)
        if eventFirst { await saved.receive(FileEvent(path: plan.folder, id: saved.ignored.id - 1)) }
        await saved.store.recheck()
        try await saved.expectSoonSave(of: saved.store, clock: saved.clock, without: plan.file)
        await saved.stop()
    }

    @Test(arguments: ["Documents", "Documents/Work"])
    func anEventInASubfolderThatCannotBeReadTakesItsNamesOutAfterFiveSeconds(denied: String) async throws {
        let lister = DenyingLister(denied: [])
        let saved = Saved(home: try home(), lister: lister)
        let plan = try saved.addPlan(in: "Documents/Work")
        await saved.start()
        try await saved.firstSave()
        await saved.receive(saved.ignored)
        _ = try await saved.nextSave()
        lister.deny(saved.home.path + "/" + denied)
        await saved.receive(FileEvent(path: plan.folder, id: saved.ignored.id - 1))
        try await saved.expectSoonSave(of: saved.store, clock: saved.clock, without: plan.file)
        await saved.stop()
    }

    @Test func aNewFolderThatCannotBeReadSavesAfterFiveMinutes() async throws {
        let lister = DenyingLister(denied: [])
        let saved = Saved(home: try home(), lister: lister)
        await saved.start()
        try await saved.firstSave()
        lister.deny(saved.home.path + "/Private")
        _ = try saved.addPlan(in: "Private")
        await saved.receive(FileEvent(path: saved.home.path, id: saved.ignored.id - 1))
        #expect(saved.store.readyIndex?.contains(path: saved.home.path + "/Private") == true)
        _ = try await saved.nextSave()
        await saved.stop()
    }

    @Test func namesOfAFolderThatLostAccessBeforeTheLaunchLeaveTheSavedIndexAfterFiveSeconds() async throws {
        let saved = Saved(home: try home())
        let plan = try saved.addPlan()
        await saved.start()
        try await saved.firstSave()
        let clock = ManualTicker()
        let next = FileIndexStore(
            file: saved.file, lister: DenyingLister(denied: [plan.folder]), ticker: clock.ticker)
        await next.configure(saved.settings, fullDiskAllowed: true, home: saved.home.path)
        try await saved.expectSoonSave(of: next, clock: clock, without: plan.file)
        await next.configure(nil, fullDiskAllowed: true, home: saved.home.path)
        await saved.stop()
    }

    @Test func aRecheckThatOnlyFindsNewNamesSavesAfterFiveMinutes() async throws {
        let saved = Saved(home: try home())
        let plan = try saved.addPlan()
        let lister = DenyingLister(denied: [plan.folder])
        let store = FileIndexStore(file: saved.file, lister: lister, ticker: saved.clock.ticker)
        await store.configure(saved.settings, fullDiskAllowed: true, home: saved.home.path)
        try await ready(store)
        try await saved.firstSave()
        lister.allow()
        await store.recheck()
        #expect(store.readyIndex?.contains(path: plan.file) == true)
        _ = try await saved.nextSave()
        await store.configure(nil, fullDiskAllowed: true, home: saved.home.path)
        await saved.stop()
    }

    @Test func aCanceledSearchReturnsNothingFromAReadyIndex() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = FileIndexStore(file: nil, lister: POSIXLister())
        await store.configure(FileSettings.standard(home: home.path), fullDiskAllowed: true, home: home.path)
        try await ready(store)
        let source = IndexFileSource(store: store)
        #expect(await source.files(for: "readme", usage: Usage()).count == 1)
        let task = Task { await source.files(for: "readme", usage: Usage()) }
        task.cancel()
        #expect(await task.value.isEmpty)
        await store.configure(nil, fullDiskAllowed: true, home: home.path)
    }

    @Test func anExclusionLeavesItsFilesOut() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = FileIndexStore(file: home.appendingPathComponent("files.index"), lister: POSIXLister())
        let settings = FileSettings.standard(home: home.path).adding(exclusion: home.path + "/Code")
        await store.configure(settings, fullDiskAllowed: true, home: home.path)
        try await ready(store)
        #expect(store.search("readme", usage: Usage()).isEmpty)
        await store.configure(nil, fullDiskAllowed: true, home: home.path)
    }
}

@Suite("Index file source", .timeLimit(.minutes(1)))
struct IndexFileSourceTests {
    @Test func aSearchDuringTheFirstWalkGivesUpAtTheLimit() async {
        let store = FileIndexStore(file: nil, lister: POSIXLister())
        store.showForCheck(FileIndexStatus(phase: .indexing))
        let source = IndexFileSource(store: store, waitLimit: .milliseconds(300))
        let start = ContinuousClock.now
        #expect(await source.files(for: "readme", usage: Usage()).isEmpty)
        #expect(ContinuousClock.now - start >= .milliseconds(300))
    }
}

private final class HeldLister: DirectoryLister {
    private let gate = DispatchSemaphore(value: 0)
    private let paths = OSAllocatedUnfairLock(initialState: [String]())

    var listed: [String] { paths.withLock { $0 } }

    func release() { gate.signal() }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        if paths.withLock({ listed in
            listed.append(path)
            return listed.count == 1
        }) {
            gate.wait()
        }
        return try POSIXLister().list(path)
    }
}

private final class DenyingLister: DirectoryLister {
    private let denied: OSAllocatedUnfairLock<Set<String>>

    init(denied: Set<String>) { self.denied = OSAllocatedUnfairLock(initialState: denied) }

    func allow() { denied.withLock { $0 = [] } }

    func deny(_ folder: String) { denied.withLock { _ = $0.insert(folder) } }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        if denied.withLock({ $0.contains { path == $0 || path.hasPrefix($0 + "/") } }) { throw .denied }
        return try POSIXLister().list(path)
    }
}
