import AppKit
import CielCore
import Testing

@testable import CielApp

@MainActor @Suite("Launcher category keys")
struct LauncherCategoryTests {
    @Test func tabCyclesAllAppsWindowsAndShiftTabReverses() {
        let view = LauncherView(
            frame: NSRect(x: 0, y: 0, width: LauncherView.width, height: LauncherView.initialHeight))
        let editor = NSTextView()
        func press(_ selector: Selector) -> SearchEntry.Kind? {
            #expect(view.control(view.searchField, textView: editor, doCommandBy: selector))
            return view.filter
        }
        let tab = #selector(NSResponder.insertTab(_:))
        let backtab = #selector(NSResponder.insertBacktab(_:))
        #expect([press(tab), press(tab), press(tab)] == [.application, .window, nil])
        #expect([press(backtab), press(backtab), press(backtab)] == [.window, .application, nil])
    }
}

@MainActor @Suite("Launcher list scrolling")
struct LauncherScrollTests {
    @Test func aScrollThatStopsBetweenRowsSettlesOnAWholeRowOnlyAfterTheFingerLifts() async throws {
        let view = LauncherView(
            frame: NSRect(x: 0, y: 0, width: LauncherView.width, height: LauncherView.initialHeight))
        view.onHeightChange = { view.setFrameSize(NSSize(width: LauncherView.width, height: $0)) }
        view.update(
            entries: (1...12).map {
                SearchEntry(
                    id: "note\($0)", title: "Note \($0)", subtitle: "Applications", kind: .application)
            }, usage: Usage())
        view.searchField.stringValue = "note"
        view.updateResults()
        view.layoutSubtreeIfNeeded()
        let scroll = try #require(view.table.enclosingScrollView)
        let clip = scroll.contentView
        #expect(view.results.count == 12)
        #expect(clip.bounds.height == 7 * Theme.rowHeight)
        clip.scroll(to: NSPoint(x: 0, y: 60))
        try await waitUntil { clip.bounds.origin.y == Theme.rowHeight }
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        clip.scroll(to: NSPoint(x: 0, y: 100))
        try await Task.sleep(for: .milliseconds(300))
        #expect(clip.bounds.origin.y == 100, "the list moved under the finger")
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        #expect(clip.bounds.origin.y == 2 * Theme.rowHeight)
    }
}
