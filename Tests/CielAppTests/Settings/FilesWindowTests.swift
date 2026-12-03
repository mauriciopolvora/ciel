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
            #expect(name.cell?.isAccessibilityElement() == false)
            #expect(!name.acceptsFirstResponder)
            let before = toggle.state
            name.performClick(nil)
            #expect(toggle.state != before)
        }
    }

    @Test func eachSectionIsOneGroupOfRows() {
        let code = Self.home + "/Code"
        withFiles(FileSettings(folders: [Self.home, code], exclusions: [code])) { files, _ in
            let groups = files.form.subviews.compactMap { $0 as? SurfaceView }.filter(\.isGroup)
            #expect(groups.map(\.frame.height) == [2, 3, 2, 3].map { CGFloat($0) * Theme.rowHeight })
            let sections: [[NSView]] = [
                [files.accessPopup, files.accessStatus, files.accessButton],
                files.folderRemoves + [files.addFolderButton],
                files.exclusionRemoves + [files.addExclusionButton],
                [files.indexStatus, files.updatedStatus, files.rebuildButton],
            ]
            for (box, views) in zip(groups, sections) {
                for view in views { #expect(Self.group(of: view) === box) }
            }
        }
    }

    @Test func rebuildIsDimmedAndOffWhileTheIndexIsNotReady() {
        let indexing = FileIndexStatus(phase: .indexing, count: 10)
        withFiles(FileSettings(folders: [Self.home]), status: indexing) { files, _ in
            #expect(!files.rebuildButton.isEnabled)
            #expect(Self.alpha(of: files.rebuildButton) == 0.5)
        }
        let ready = FileIndexStatus(phase: .ready, count: 10)
        withFiles(FileSettings(folders: [Self.home]), status: ready) { files, _ in
            #expect(files.rebuildButton.isEnabled)
            #expect(Self.alpha(of: files.rebuildButton) == 1)
        }
    }

    @Test func eachSettingsStatusStartsAtTheControlEdgeAndItsButtonStaysPut() {
        withEmptyDefaults { defaults in
            let store = FileIndexStore(file: nil)
            let folder = FileManager.default.temporaryDirectory.appending(
                path: "ciel-settings-" + UUID().uuidString)
            let speech = ModelStore(folder: folder)
            let meaning = ModelStore(model: .embeddingGemma2, folder: folder)
            let settings = SettingsController(
                hotKeys: hotKeys(defaults), speech: speech, meaning: meaning, updater: Updater(),
                fileStore: store)
            let content = settings.content
            var fileEdges: Set<CGFloat> = []
            for status in [
                FileIndexStatus(), FileIndexStatus(phase: .ready, count: 48_210),
                FileIndexStatus(phase: .indexing, count: 10_000_000),
            ] {
                store.showForCheck(status)
                settings.refresh()
                content.layoutSubtreeIfNeeded()
                let label = settings.fileStatus
                #expect(label.intrinsicContentSize.width <= label.frame.width + 0.5, "\(label.stringValue)")
                #expect(Self.leading(of: label, in: content) == SettingsController.controlEdge)
                #expect(label.alignment == .left)
                let button = settings.filesButton
                fileEdges.insert(button.convert(button.bounds, to: content).minX)
            }
            #expect(fileEdges.count == 1, "\(fileEdges)")
            let rows: [(ModelStore, NSTextField, NSButton, NSView?)] = [
                (speech, settings.modelStatus, settings.modelButton, nil),
                (meaning, settings.meaningStatus, settings.meaningButton, settings.meaningSwitch),
            ]
            for (model, label, button, toggle) in rows {
                var edges: Set<CGFloat> = []
                for state in [
                    ModelState.notDownloaded, .downloading(fraction: 0.07), .downloading(fraction: 0.37),
                    .downloading(fraction: 1), .verifying, .ready,
                    .failed(ModelDownloadError.incomplete.localizedDescription),
                    .failed(ModelDownloadError.mismatch.localizedDescription),
                ] {
                    model.showForCheck(state)
                    settings.refresh()
                    content.layoutSubtreeIfNeeded()
                    let fits = label.intrinsicContentSize.width <= label.frame.width + 0.5
                    #expect(fits, "\(label.stringValue)")
                    let start = toggle.flatMap { Self.trailing(of: $0, in: content) }.map { $0 + 8 }
                    #expect(Self.leading(of: toggle ?? label, in: content) == SettingsController.controlEdge)
                    #expect(Self.leading(of: label, in: content) == start ?? SettingsController.controlEdge)
                    #expect(label.alignment == .left)
                    let names = [settings.modelButton, settings.meaningButton].map { $0.accessibilityLabel() }
                    #expect(names[0] != names[1], "\(names)")
                    edges.insert(button.convert(button.bounds, to: content).minX)
                }
                #expect(edges == fileEdges, "\(edges)")
            }
        }
    }

    @Test func settingsScrollsWhenTheScreenIsShorterThanIt() {
        withEmptyDefaults { defaults in
            let folder = FileManager.default.temporaryDirectory.appending(
                path: "ciel-settings-" + UUID().uuidString)
            let settings = SettingsController(
                hotKeys: hotKeys(defaults), speech: ModelStore(folder: folder),
                meaning: ModelStore(model: .embeddingGemma2, folder: folder), updater: Updater(),
                fileStore: FileIndexStore(file: nil))
            #expect(settings.content.enclosingScrollView === settings.window?.contentView)
            let full = settings.fittedSize(in: nil)
            #expect(full == settings.window?.frameRect(forContentRect: settings.content.bounds).size)
            let short = NSRect(x: 0, y: 0, width: 1024, height: 400)
            #expect(settings.fittedSize(in: short) == NSSize(width: full.width, height: 400))
            #expect(settings.fittedSize(in: NSRect(x: 0, y: 0, width: 1024, height: 4000)) == full)
            guard let window = settings.window, let scroll = window.contentView as? NSScrollView else {
                Issue.record("Settings has no scroll view")
                return
            }
            window.setFrame(settings.fitted(window.frame, in: short), display: false)
            #expect(window.frame.height == 400 && window.frame.minY >= 0 && window.frame.maxY <= 400)
            scroll.layoutSubtreeIfNeeded()
            let about = settings.aboutButton.convert(settings.aboutButton.bounds, to: settings.content)
            #expect(scroll.documentVisibleRect.minY == 0)
            #expect(!scroll.documentVisibleRect.contains(about))
            settings.aboutButton.scrollToVisible(settings.aboutButton.bounds)
            #expect(scroll.documentVisibleRect.contains(about))
        }
    }

    private static func leading(of view: NSView, in content: NSView) -> CGFloat? {
        let rect = view.alignmentRect(forFrame: view.frame)
        return view.superview.map { $0.convert(rect, to: content).minX }
    }

    private static func trailing(of view: NSView, in content: NSView) -> CGFloat? {
        let rect = view.alignmentRect(forFrame: view.frame)
        return view.superview.map { $0.convert(rect, to: content).maxX }
    }

    private static func alpha(of button: NSButton) -> CGFloat? {
        let color = button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil)
        return (color as? NSColor)?.alphaComponent
    }

    private static func group(of view: NSView) -> SurfaceView? {
        var next = view.superview
        while let current = next {
            if let surface = current as? SurfaceView, surface.isGroup { return surface }
            next = current.superview
        }
        return nil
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
