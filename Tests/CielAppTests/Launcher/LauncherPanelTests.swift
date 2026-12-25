import AppKit
import CielCore
import Testing

@testable import CielApp

@MainActor @Suite("Launcher panel", .timeLimit(.minutes(1)))
struct LauncherPanelTests {
    private static let refreshes = 10

    /// Shows the panel without making it key, because a window of another test that becomes key would close it.
    private func panel(_ source: CheckFileSource) -> LauncherPanel {
        let panel = LauncherPanel()
        panel.launcher.fileSource = source
        panel.launcher.setFileSearch(enabled: true)
        panel.orderFrontRegardless()
        return panel
    }

    private func source(held: Bool = false) -> CheckFileSource {
        let notes = FileMatch.entry(path: "/Users/ana/Documents/notes.txt", home: "/Users/ana")
        return CheckFileSource(["no": [notes]], held: held)
    }

    private func type(_ text: String, in panel: LauncherPanel) {
        panel.launcher.searchField.stringValue = text
        panel.launcher.updateResults()
    }

    /// Refreshes the hidden panel, and after each refresh waits for a later search of an open launcher. A search of the
    /// hidden panel would start first, so it would be in the queries of its source by then.
    private func refreshHidden(_ panel: LauncherPanel) async throws {
        let paceSource = source()
        let pace = self.panel(paceSource)
        defer { pace.dismiss() }
        type("no", in: pace)
        try await waitFor { await paceSource.queries.count == 1 }
        for refresh in 1...Self.refreshes {
            panel.searchFilesAgain()
            pace.searchFilesAgain()
            try await waitFor { await paceSource.queries.count == refresh + 1 }
        }
    }

    @Test func aHiddenLauncherDoesNotSearchItsLastQueryAgain() async throws {
        let source = source()
        let panel = panel(source)
        type("no", in: panel)
        try await waitUntil { panel.launcher.results.count == 1 }
        panel.dismiss()
        try #require(!panel.isVisible)
        try await refreshHidden(panel)
        #expect(await source.queries == ["no"])
        panel.launcher.reset()
        #expect(panel.launcher.searchField.stringValue.isEmpty)
        #expect(panel.launcher.results.isEmpty)
    }

    @Test func aLauncherClosedDuringASearchDoesNotStartItAgain() async throws {
        let source = source(held: true)
        let panel = panel(source)
        type("no", in: panel)
        try await waitFor { await source.queries == ["no"] }
        panel.dismiss()
        await source.release()
        try #require(!panel.isVisible)
        try await refreshHidden(panel)
        #expect(await source.queries == ["no"])
    }

    @Test func anOpenLauncherSearchesAgainOnEachRefresh() async throws {
        let source = source()
        let panel = panel(source)
        defer { panel.dismiss() }
        try #require(panel.isVisible)
        type("no", in: panel)
        try await waitUntil { panel.launcher.results.count == 1 }
        for refresh in 1...Self.refreshes {
            panel.searchFilesAgain()
            try await waitFor { await source.queries.count == refresh + 1 }
        }
    }
}
