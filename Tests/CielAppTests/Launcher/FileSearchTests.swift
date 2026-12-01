import AppKit
import CielCore
import Testing
import os

@testable import CielApp

private let applications = [
    SearchEntry(id: "notes", title: "Notes", subtitle: "Applications", kind: .application),
    SearchEntry(id: "notion", title: "Notion", subtitle: "Applications", kind: .application),
]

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

    @Test func theFirstRowIsSelectedWhenFilesArriveWithNoAppMatch() {
        let state = LauncherState()
        state.setFilesEnabled(true)
        state.updateEntries(applications)
        state.setQuery("tax")
        #expect(state.selectedIndex == nil)
        state.receiveFiles([file("tax 2026.pdf")], for: "tax")
        #expect(state.selectedEntry?.id == file("tax 2026.pdf").id)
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
        #expect(heights.last == 76 + 3 * Theme.rowHeight)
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
        view.folderAccess = { FolderAccess(readable: ["Desktop"], denied: ["Downloads"]) }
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
        var access = FolderAccess(readable: ["Desktop"], denied: ["Downloads"])
        view.folderAccess = { access }
        type("no", in: view)
        try await waitUntil { view.fileLine.stringValue == "No access to Downloads" }
        access = FolderAccess(readable: ["Desktop", "Downloads"])
        view.searchFilesAgain()
        #expect(view.fileLine.isHidden)
    }

    @Test func aPendingSearchDropsItsNoteWhenAccessChanges() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        var access = FolderAccess(readable: ["Desktop"], denied: ["Downloads"])
        view.folderAccess = { access }
        type("no", in: view)
        try await waitUntil { view.fileLine.stringValue == "No access to Downloads" }
        type("not", in: view)
        #expect(view.fileLine.stringValue == "No access to Downloads")
        access = FolderAccess(readable: ["Desktop", "Downloads"])
        view.searchFilesAgain()
        #expect(view.fileLine.isHidden)
    }

    @Test func folderStatusAsksUntilTheFirstCheckEnds() {
        #expect(FolderStatus(enabled: false, access: nil) == .off)
        #expect(FolderStatus(enabled: true, access: nil) == .asking)
        #expect(FolderStatus(enabled: true, access: FolderAccess()) == .allowed)
        #expect(FolderStatus(enabled: true, access: FolderAccess(readable: ["Desktop"])) == .allowed)
        #expect(FolderStatus(enabled: true, access: FolderAccess(denied: ["Downloads"])) == .denied)
        let partly = FolderAccess(readable: ["Desktop"], denied: ["Downloads"])
        #expect(FolderStatus(enabled: true, access: partly) == .partly)
    }

    @Test func anEmptyAnswerWithADeniedFolderSaysSoBelowTheApps() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        view.folderAccess = { FolderAccess(readable: ["Desktop"], denied: ["Documents", "Downloads"]) }
        type("no", in: view)
        try await waitUntil { view.fileLine.stringValue == "No access to Documents and Downloads" }
        #expect(!view.fileLine.isHidden)
        #expect(view.results.map(\.id) == ["notes", "notion"])
    }

    @Test func anEmptyAnswerWithEveryFolderOpenShowsNoNote() async throws {
        let source = CheckFileSource(held: false)
        let view = launcher(source)
        view.folderAccess = { FolderAccess(readable: ["Desktop", "Documents", "Downloads"]) }
        type("no", in: view)
        try await waitForQueries(source, ["no"])
        try await Task.sleep(for: .milliseconds(500))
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
        view.folderAccess = { FolderAccess(readable: ["Desktop", "Documents", "Downloads"]) }
        type("zq", in: view)
        try await waitUntil { !view.emptyTitle.isHidden }
        #expect(view.emptyDetail.stringValue == detail)
        #expect(await source.queries == (enabled ? ["zq"] : []))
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

@Suite("Spotlight file source", .timeLimit(.minutes(1)))
struct SpotlightFileSourceTests {
    @Test func aRunningQueryDoesNotHoldBackItsReplacement() async throws {
        let started = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        let slowEnded = OSAllocatedUnfairLock(initialState: false)
        let slowWasCurrent = OSAllocatedUnfairLock(initialState: [Bool]())
        let source = SpotlightFileSource { text, home, isCurrent in
            guard text.contains(#""slow*""#) else {
                return [FileMatch.Candidate(path: home + "/Documents/fast notes.txt", lastUsed: 0)]
            }
            slowWasCurrent.withLock { $0.append(isCurrent()) }
            started.signal()
            _ = gate.wait(timeout: .now() + 5)
            slowWasCurrent.withLock { $0.append(isCurrent()) }
            slowEnded.withLock { $0 = true }
            return []
        }
        let slow = Task { await source.files(for: "slow", usage: Usage()) }
        let didStart = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: started.wait(timeout: .now() + 5) == .success)
            }
        }
        try #require(didStart)
        let fast = await source.files(for: "fast", usage: Usage())
        #expect(!slowEnded.withLock { $0 })
        gate.signal()
        #expect(fast.map(\.title) == ["fast notes.txt"])
        #expect(await slow.value.isEmpty)
        #expect(slowWasCurrent.withLock { $0 } == [true, false])
    }

    @Test func cancelingAStartedRequestStopsItsQuery() async throws {
        let started = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        let wasCurrent = OSAllocatedUnfairLock(initialState: [Bool]())
        let source = SpotlightFileSource { _, home, isCurrent in
            wasCurrent.withLock { $0.append(isCurrent()) }
            started.signal()
            _ = gate.wait(timeout: .now() + 5)
            wasCurrent.withLock { $0.append(isCurrent()) }
            return [FileMatch.Candidate(path: home + "/Documents/notes.txt", lastUsed: 0)]
        }
        let request = Task { await source.files(for: "notes", usage: Usage()) }
        let didStart = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: started.wait(timeout: .now() + 5) == .success)
            }
        }
        try #require(didStart)
        request.cancel()
        gate.signal()
        #expect(await request.value.isEmpty)
        #expect(wasCurrent.withLock { $0 } == [true, false])
    }

    @Test func aCanceledRequestRunsNoQuery() async {
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let source = SpotlightFileSource { _, home, _ in
            runs.withLock { $0 += 1 }
            return [FileMatch.Candidate(path: home + "/Documents/notes.txt", lastUsed: 0)]
        }
        let canceled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await source.files(for: "notes", usage: Usage())
        }
        #expect(await canceled.value.isEmpty)
        #expect(runs.withLock { $0 } == 0)
        #expect(await source.files(for: "notes", usage: Usage()).map(\.title) == ["notes.txt"])
    }
}

@Suite("Folder access store", .timeLimit(.minutes(1)))
struct FolderAccessStoreTests {
    private func makeStore(_ probed: OSAllocatedUnfairLock<[String]>) -> FolderAccessStore {
        FolderAccessStore(
            isFolder: { path in
                probed.withLock { $0.append(path) }
                return true
            },
            opens: { path in
                probed.withLock { $0.append(path) }
                return !path.hasSuffix("Downloads")
            })
    }

    @Test func aCheckThatTurningOffReplacedTouchesNoFolder() async {
        let probed = OSAllocatedUnfairLock(initialState: [String]())
        let store = makeStore(probed)
        let round = store.begin()
        store.forget()
        #expect(await store.check(round, home: "/Users/ana") == nil)
        #expect(probed.withLock { $0 }.isEmpty)
        #expect(store.current == nil)
    }

    @Test func turningOffDuringTheCheckOpensNoFurtherFolder() async {
        let opened = OSAllocatedUnfairLock(initialState: [String]())
        let turnOff = OSAllocatedUnfairLock<FolderAccessStore?>(initialState: nil)
        let store = FolderAccessStore(
            isFolder: { _ in
                turnOff.withLock { store in
                    store?.forget()
                    store = nil
                }
                return true
            },
            opens: { path in
                opened.withLock { $0.append(path) }
                return true
            })
        turnOff.withLock { $0 = store }
        let round = store.begin()
        #expect(await store.check(round, home: "/Users/ana") == nil)
        #expect(opened.withLock { $0 }.isEmpty)
        #expect(store.current == nil)
    }

    @Test func onlyTheNewestCheckPublishes() async {
        let probed = OSAllocatedUnfairLock(initialState: [String]())
        let store = makeStore(probed)
        let older = store.begin()
        let newer = store.begin()
        #expect(await store.check(older, home: "/Users/ana") == nil)
        #expect(store.current == nil)
        let access = await store.check(newer, home: "/Users/ana")
        #expect(access?.denied == ["Downloads"])
        #expect(store.current == access)
    }
}
