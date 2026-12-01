import AppKit
import CielCore
import Testing

@testable import CielApp

@MainActor @Suite
struct FilesWindowTests {
    private static let home = "/Users/ana"

    @Test func removingAnExclusionKeepsTheSamePathAsAFolder() {
        let code = Self.home + "/Code"
        withFiles(FileSettings(folders: [Self.home, code], exclusions: [code])) { files, preferences in
            #expect(files.folderRemoves[1].accessibilityLabel() == "Remove ~/Code from Folders")
            #expect(files.exclusionRemoves[0].accessibilityLabel() == "Remove ~/Code from Excluded")
            click(files.exclusionRemoves[0])
            #expect(preferences.fileSettings.folders == [Self.home, code])
            #expect(preferences.fileSettings.exclusions.isEmpty)
        }
        withFiles(FileSettings(folders: [Self.home, code], exclusions: [code])) { files, preferences in
            click(files.folderRemoves[1])
            #expect(preferences.fileSettings.folders == [Self.home])
            #expect(preferences.fileSettings.exclusions == [code])
        }
    }

    @Test func theModelButtonStaysPutWhileTheModelStatusChanges() {
        withFiles(FileSettings(folders: [Self.home])) { files, _ in
            var edges: Set<CGFloat> = []
            for state in [
                ModelState.notDownloaded, .downloading(fraction: 0.07), .downloading(fraction: 0.37),
                .downloading(fraction: 1), .verifying, .ready,
                .failed(ModelDownloadError.incomplete.localizedDescription),
                .failed(ModelDownloadError.mismatch.localizedDescription),
            ] {
                files.meaning.showForCheck(state)
                files.refresh()
                files.form.layoutSubtreeIfNeeded()
                let label = files.meaningStatus
                #expect(label.intrinsicContentSize.width <= label.frame.width + 0.5, "\(label.stringValue)")
                let button = files.meaningButton
                edges.insert(button.convert(button.bounds, to: files.form).minX)
            }
            #expect(edges.count == 1, "\(edges)")
        }
    }

    @Test func manyFoldersScrollAndKeepRebuildReachable() throws {
        let screen = try #require(NSScreen.main)
        let folders = (0..<80).map { Self.home + "/Folder \($0)" }
        try withFiles(FileSettings(folders: folders)) { files, _ in
            let window = try #require(files.window)
            files.content.layoutSubtreeIfNeeded()
            #expect(window.frame.height <= screen.visibleFrame.height)
            #expect(files.rebuildButton.enclosingScrollView === files.scroll)
            #expect(files.form.frame.height > files.scroll.frame.height)
            let rebuild = files.rebuildButton.convert(files.rebuildButton.bounds, to: files.form)
            #expect(files.form.bounds.contains(rebuild))
            #expect(!files.scroll.documentVisibleRect.contains(rebuild))
            files.rebuildButton.scrollToVisible(files.rebuildButton.bounds)
            #expect(files.scroll.documentVisibleRect.contains(rebuild))
        }
    }

    @Test func removingARowFocusesTheNearestRemoveThenTheAddButton() throws {
        let first = Self.home + "/A"
        let second = Self.home + "/B"
        try withFiles(FileSettings(folders: [Self.home], exclusions: [first, second])) { files, preferences in
            let window = try #require(files.window)
            #expect(files.folderRemoves.isEmpty)
            #expect(files.focusTarget(.folder(0)) === files.addFolderButton)
            click(files.exclusionRemoves[1])
            #expect(preferences.fileSettings.exclusions == [first])
            #expect(files.focusTarget(.exclusion(1)) === files.exclusionRemoves[0])
            expectFocus(files.exclusionRemoves[0], in: window)
            click(files.exclusionRemoves[0])
            #expect(files.exclusionRemoves.isEmpty)
            #expect(files.focusTarget(.exclusion(0)) === files.addExclusionButton)
            expectFocus(files.addExclusionButton, in: window)
            files.accessPopup.selectItem(at: 1)
            click(files.accessPopup)
            #expect(preferences.fileSettings.access == .folders)
            #expect(files.accessPopup.window === window)
            expectFocus(files.accessPopup, in: window)
        }
    }

    @Test func escapeClosesTheFilesWindow() {
        withFiles(FileSettings(folders: [Self.home])) { files, _ in
            var closed = false
            files.onClose = { closed = true }
            files.window?.cancelOperation(nil)
            #expect(closed)
            #expect(files.window?.isVisible == false)
        }
    }

    @Test func chosenFoldersReadUncheckedAllowedPartlyOrNotAllowed() {
        let lines: [(FileIndexStatus, String, FolderAccess.State)] = [
            (FileIndexStatus(), "Not checked", .unchecked),
            (FileIndexStatus(access: FolderAccess(state: .allowed)), "Allowed", .allowed),
            (FileIndexStatus(access: FolderAccess(denied: ["Downloads"])), "Partly allowed", .partly),
            (
                FileIndexStatus(access: FolderAccess(denied: ["Documents", "Downloads"], state: .denied)),
                "Not allowed", .denied
            ),
        ]
        for (status, text, state) in lines {
            let line = FilesController.accessLine(.folders, status: status)
            #expect(line.text == text)
            #expect(line.state == state)
        }
    }

    @Test func theAccessStatusNamesTheDeniedFolders() {
        withFiles(FileSettings(folders: [Self.home], access: .folders)) { files, _ in
            #expect(files.accessStatus.stringValue == "Not checked")
            #expect(files.accessButton.isHidden)
            #expect(files.accessStatus.toolTip == nil)
        }
        let denied = FileIndexStatus(
            phase: .ready, access: FolderAccess(denied: ["Documents", "Downloads"], state: .denied))
        withFiles(FileSettings(folders: [Self.home], access: .folders), status: denied) { files, _ in
            #expect(files.accessStatus.stringValue == "Not allowed")
            #expect(files.accessStatus.toolTip == "No access to Documents and Downloads")
            #expect(
                files.accessStatus.accessibilityLabel() == "Not allowed. No access to Documents and Downloads"
            )
            #expect(!files.accessButton.isHidden)
        }
    }

    @Test func aSwitchNameClicksTheSwitchButIsNotASecondControl() throws {
        try withEmptyDefaults { defaults in
            let controller = PreferencesController(
                title: "Test", size: NSSize(width: 480, height: 200), hotKeys: hotKeys(defaults))
            let toggle = MonochromeSwitch(frame: .zero)
            let line = try #require(controller.switchLine(toggle, "Search files") as? NSStackView)
            let name = try #require(line.views.last as? TextButton)
            #expect(!name.isAccessibilityElement())
            #expect(!name.acceptsFirstResponder)
            let before = toggle.state
            name.performClick(nil)
            #expect(toggle.state != before)
        }
    }

    @Test func theFilesButtonStaysPutAsTheIndexCountGrows() {
        withEmptyDefaults { defaults in
            let store = FileIndexStore(file: nil)
            let folder = FileManager.default.temporaryDirectory.appending(
                path: "ciel-settings-" + UUID().uuidString)
            let settings = SettingsController(
                hotKeys: hotKeys(defaults), speech: ModelStore(folder: folder), updater: Updater(),
                fileStore: store)
            var edges: Set<CGFloat> = []
            for status in [
                FileIndexStatus(), FileIndexStatus(phase: .ready, count: 48_210),
                FileIndexStatus(phase: .indexing, count: 10_000_000),
            ] {
                store.showForCheck(status)
                settings.refresh()
                settings.content.layoutSubtreeIfNeeded()
                let label = settings.fileStatus
                #expect(label.intrinsicContentSize.width <= label.frame.width + 0.5, "\(label.stringValue)")
                let button = settings.filesButton
                edges.insert(button.convert(button.bounds, to: settings.content).minX)
            }
            #expect(edges.count == 1, "\(edges)")
        }
    }

    private func withFiles(
        _ settings: FileSettings, status: FileIndexStatus? = nil,
        _ body: (FilesController, Preferences) throws -> Void
    ) rethrows {
        try withEmptyDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            preferences.fileSettings = settings
            let store = FileIndexStore(file: nil)
            if let status { store.showForCheck(status) }
            let files = FilesController(
                hotKeys: hotKeys(defaults), store: store, preferences: preferences, home: Self.home,
                open: { _ in })
            try body(files, preferences)
        }
    }

    private func hotKeys(_ defaults: UserDefaults) -> HotKeys {
        HotKeys(defaults: defaults, registrar: FakeHotKeyRegistrar(), onPress: { _ in }, onChange: {})
    }

    private func expectFocus(_ view: NSView, in window: NSWindow) {
        guard view.acceptsFirstResponder else { return }
        #expect(window.firstResponder === view)
    }
}

@MainActor
private func click(_ control: NSControl) {
    _ = (control.target as? NSObject)?.perform(control.action, with: control)
}
