import AppKit
import Carbon
import CielCore
import Testing

@testable import CielApp

@MainActor @Suite
struct FilesPaneTests {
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

    @Test func removingARowFocusesTheNearestRemoveThenTheAddButton() {
        let first = Self.home + "/A"
        let second = Self.home + "/B"
        withFiles(FileSettings(folders: [Self.home], exclusions: [first, second])) { files, preferences in
            let window = Self.window(files)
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
            let line = FilesPane.accessLine(.folders, status: status)
            #expect(line.text == text)
            #expect(line.state == state)
        }
    }

    @Test func theAccessStatusNamesTheDeniedFolders() {
        withFiles(FileSettings(folders: [Self.home], access: .folders)) { files, _ in
            #expect(files.accessStatus.stringValue == "Not checked")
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
        }
    }

    @Test func missingAccessShowsTheBannerThatOpensTheSettingsOfTheMode() {
        let denied = FileIndexStatus(
            phase: .ready, access: FolderAccess(denied: ["Desktop", "Documents"], state: .denied))
        for (mode, url) in [
            (FileAccessMode.fullDisk, FullDiskAccess.settings), (.folders, FullDiskAccess.folderSettings),
        ] {
            var opened: [URL] = []
            let open: @MainActor (URL) -> Void = { opened.append($0) }
            withFiles(FileSettings(folders: [Self.home], access: mode), status: denied, open: open) {
                files, _ in
                #expect(files.showsBanner)
                #expect(!files.banner.isHidden)
                #expect(files.banner.frame.height > 0)
                #expect(files.bannerText.stringValue == "Ciel can't search Desktop and Documents.")
                #expect(files.bannerHint.stringValue == mode.allowHint)
                #expect(files.body.frame.minY >= files.banner.frame.maxY)
                click(files.allowButton)
                #expect(opened == [url])
            }
        }
        let allowed = FileIndexStatus(phase: .ready, fullDiskAllowed: true)
        withFiles(FileSettings(folders: [Self.home]), status: allowed) { files, _ in
            #expect(!files.showsBanner)
            #expect(files.banner.isHidden)
        }
    }

    @Test(arguments: [false, true])
    func theBannerCollapsesWithMotionOnlyForAPointerChangeOfAccessThatLandsLater(pointer: Bool) {
        withEmptyDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            preferences.fileSettings = FileSettings(folders: [Self.home], access: .fullDisk)
            let store = FileIndexStore(file: nil)
            let denied = FileIndexStatus(
                phase: .ready, access: FolderAccess(denied: ["Documents"], state: .denied))
            let allowed = FileIndexStatus(phase: .ready, access: FolderAccess(state: .allowed))
            store.showForCheck(denied)
            let folder = FileManager.default.temporaryDirectory.appending(
                path: "ciel-files-" + UUID().uuidString)
            let files = FilesPane(
                store: store, meaning: ModelStore(model: .embeddingGemma2, folder: folder),
                preferences: preferences, home: Self.home, history: SearchHistory(),
                meaningStats: { MeaningStats() }, open: { _ in })
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: SettingsController.width, height: 900),
                styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = files.view
            files.pointerInput = { pointer }
            files.refresh()
            #expect(files.showsBanner)
            store.showForCheck(FileIndexStatus(phase: .ready, fullDiskAllowed: true))
            files.refresh()
            #expect(files.banner.isHidden, "a refresh no action caused collapsed with motion")
            store.showForCheck(denied)
            files.refresh()
            #expect(!files.banner.isHidden)
            files.accessPopup.selectItem(at: 1)
            click(files.accessPopup)
            #expect(preferences.fileSettings.access == .folders)
            #expect(files.showsBanner && !files.banner.isHidden)
            store.showForCheck(allowed)
            files.refresh()
            let moves = pointer && Theme.motion() != .still
            #expect(files.banner.isHidden == !moves, "pointer \(pointer)")
            #expect(files.banner.alphaValue == 1 || moves)
        }
    }

    @Test func anAccessLineThatIsNotAllowedAlwaysShowsTheBanner() {
        var opened: [URL] = []
        let open: @MainActor (URL) -> Void = { opened.append($0) }
        withFiles(FileSettings(folders: [Self.home]), status: FileIndexStatus(), open: open) {
            files, preferences in
            preferences.fileSearchEnabled = false
            files.refresh()
            #expect(files.accessStatus.stringValue == "Not allowed")
            #expect(files.showsBanner)
            #expect(!files.banner.isHidden)
            #expect(files.bannerText.stringValue == "Ciel doesn't have Full Disk Access.")
            click(files.allowButton)
            #expect(opened == [FullDiskAccess.settings])
        }
        for (mode, status) in [
            (FileAccessMode.fullDisk, FileIndexStatus(phase: .ready)),
            (.folders, FileIndexStatus(phase: .ready, access: FolderAccess(denied: ["Downloads"]))),
            (.folders, FileIndexStatus(access: FolderAccess(state: .denied))),
        ] {
            let line = FilesPane.accessLine(mode, status: status)
            #expect(line.state == .partly || line.state == .denied)
            #expect(FilesPane.banner(mode, status: status) != nil)
        }
        for (mode, status) in [
            (FileAccessMode.fullDisk, FileIndexStatus(phase: .ready, fullDiskAllowed: true)),
            (.folders, FileIndexStatus()),
            (.folders, FileIndexStatus(phase: .ready, access: FolderAccess(state: .allowed))),
        ] {
            #expect(FilesPane.banner(mode, status: status) == nil)
        }
    }

    @Test func theMeaningHelpCoversNoControlOfItsCardAndGivesFocusBack() throws {
        try withFiles(FileSettings(folders: [Self.home])) { files, _ in
            let window = Self.window(files)
            let card = try #require(files.infoButton.superview)
            let trigger = card.convert(files.infoButton.frame, to: files.view)
            #expect(trigger.width >= 24 && trigger.height >= 24)
            #expect(
                card.hitTest(
                    card.convert(
                        NSPoint(x: files.infoButton.frame.minX + 1, y: files.infoButton.frame.minY + 1),
                        to: card.superview)) === files.infoButton)
            window.makeFirstResponder(files.infoButton)
            click(files.infoButton)
            #expect(!files.tip.isHidden)
            #expect(files.watchesForClose)
            #expect(window.firstResponder === files.tip)
            for control in [files.modelButton, files.meaningSwitch, files.fileSwitch, files.rebuildButton] {
                let shown = try #require(control.superview).convert(control.frame, to: files.view)
                #expect(!files.tip.frame.intersects(shown))
            }
            files.closeTip(forClickAt: NSPoint(x: files.tip.frame.midX, y: files.tip.frame.midY))
            #expect(!files.tip.isHidden)
            files.closeTip(forClickAt: NSPoint(x: trigger.midX, y: trigger.midY))
            #expect(!files.tip.isHidden)
            #expect(files.hideTip())
            #expect(!files.watchesForClose)
            expectFocus(files.infoButton, in: window)
            click(files.infoButton)
            files.closeTip(forClickAt: NSPoint(x: 30, y: 30))
            #expect(files.tip.isHidden)
            #expect(!files.watchesForClose)
            click(files.infoButton)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            #expect(files.tip.isHidden)
            #expect(!files.watchesForClose)
        }
    }

    @Test func theMeaningHelpStaysBelowItsButtonWhenTheBannerPushesTheCardDown() throws {
        let store = FileIndexStore(file: nil)
        store.showForCheck(FileIndexStatus(phase: .ready, fullDiskAllowed: true))
        try withFiles(FileSettings(folders: [Self.home]), store: store) { files, _ in
            _ = Self.window(files)
            #expect(!files.showsBanner)
            click(files.infoButton)
            #expect(!files.tip.isHidden)
            store.showForCheck(
                FileIndexStatus(
                    phase: .ready, access: FolderAccess(denied: ["Desktop", "Documents"], state: .denied)))
            files.refresh()
            #expect(files.showsBanner)
            #expect(!files.tip.isHidden)
            let card = try #require(files.infoButton.superview)
            let below = card.convert(files.infoButton.frame, to: files.view)
            #expect(abs(files.tip.frame.minY - (below.maxY + 8)) < 0.5, "\(files.tip.frame) \(below)")
            for control in [files.modelButton, files.meaningSwitch, files.fileSwitch, files.rebuildButton] {
                let shown = try #require(control.superview).convert(control.frame, to: files.view)
                #expect(!files.tip.frame.intersects(shown))
            }
        }
    }

    @Test func theMeaningHelpOpensAboveItsButtonWhenThereIsNoRoomBelow() throws {
        let store = FileIndexStore(file: nil)
        store.showForCheck(FileIndexStatus(phase: .ready, fullDiskAllowed: true))
        try withFiles(FileSettings(folders: [Self.home]), store: store) { files, _ in
            let window = Self.window(files)
            window.setContentSize(NSSize(width: SettingsController.width, height: 300))
            click(files.infoButton)
            #expect(!files.tip.isHidden)
            let card = try #require(files.infoButton.superview)
            let button = card.convert(files.infoButton.frame, to: files.view)
            #expect(abs(files.tip.frame.maxY - (button.minY - 8)) < 0.5, "\(files.tip.frame) \(button)")
            #expect(files.view.visibleRect.contains(files.tip.frame))
        }
    }

    @Test func theMeaningHelpOpensBesideItsButtonWhenNeitherSideHasRoom() throws {
        let store = FileIndexStore(file: nil)
        store.showForCheck(FileIndexStatus(phase: .ready, fullDiskAllowed: true))
        try withFiles(FileSettings(folders: [Self.home]), store: store) { files, _ in
            let viewport = files.tip.frame.height + 40
            let scroll = NSScrollView(
                frame: NSRect(x: 0, y: 0, width: SettingsController.width, height: viewport))
            scroll.documentView = files.view
            let window = NSWindow(
                contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = scroll
            let card = try #require(files.infoButton.superview)
            let button = card.convert(files.infoButton.frame, to: files.view)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: button.midY - viewport / 2))
            scroll.reflectScrolledClipView(scroll.contentView)
            let shown = files.view.visibleRect
            #expect(button.maxY + 8 + files.tip.frame.height > shown.maxY)
            #expect(button.minY - 8 - files.tip.frame.height < shown.minY)
            click(files.infoButton)
            #expect(!files.tip.isHidden)
            #expect(files.tip.frame.minX >= button.maxX + 8, "\(files.tip.frame) \(button)")
            #expect(shown.contains(files.tip.frame), "\(files.tip.frame) \(shown)")
        }
    }

    @Test func aRefusalFromTheKeyboardRingsDownloadAtOnceAndRemovesTheRingWithoutAFade() async throws {
        let suite = "FilesPaneTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let files = pane(Preferences(defaults: defaults))
        files.meaningSwitch.state = .on
        let card = try #require(files.modelButton.superview)
        let before = card.subviews.count
        files.refuseMeaning(style: .still)
        #expect(files.meaningSwitch.state == .off)
        let ring = try #require(card.subviews.last as? FillView)
        #expect(card.subviews.count == before + 1)
        #expect(ring.layer?.animationKeys() == nil)
        #expect(ring.layer?.opacity == 1)
        #expect(files.modelButton.layer?.animation(forKey: "nudge") == nil)
        try await waitUntil { ring.superview == nil }
        files.meaningSwitch.state = .on
        files.refuseMeaning(style: .fade)
        let faded = try #require(card.subviews.last as? FillView)
        #expect(faded.layer?.animation(forKey: "ring") != nil)
        #expect(files.modelButton.layer?.animation(forKey: "nudge") == nil)
    }

    @Test(arguments: [ModelState.notDownloaded, .downloading(fraction: 0.2), .ready])
    func theDelayedNudgeLandsOnlyOnAStillOfferedDownload(_ next: ModelState) async throws {
        let suite = "FilesPaneTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        let files = pane(preferences)
        let window = NSWindow(
            contentRect: files.view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = files.view
        defer { window.close() }
        files.meaningSwitch.state = .on
        let card = try #require(files.modelButton.superview)
        card.wantsLayer = true
        card.layer?.speed = 0
        let before = card.subviews.count
        files.refuseMeaning(style: .full)
        #expect(files.meaningSwitch.state == .on)
        files.meaning.showForCheck(next)
        files.refresh()
        try await waitUntil { files.meaningSwitch.state == .off }
        let rang = card.subviews.count > before
        let nudged = files.modelButton.layer?.animation(forKey: "nudge") != nil
        #expect(rang == (next == .notDownloaded), "\(next) rang \(rang)")
        #expect(nudged == (next == .notDownloaded), "\(next) nudged \(nudged)")
        #expect(files.modelButton.title == next.status(for: files.meaning.model).action.rawValue)
        #expect(!preferences.meaningSearchEnabled)
    }

    private func pane(_ preferences: Preferences) -> FilesPane {
        preferences.fileSettings = FileSettings(folders: [Self.home])
        preferences.fileSearchEnabled = true
        let folder = FileManager.default.temporaryDirectory.appending(path: "ciel-files-" + UUID().uuidString)
        let files = FilesPane(
            store: FileIndexStore(file: nil), meaning: ModelStore(model: .embeddingGemma2, folder: folder),
            preferences: preferences, home: Self.home, history: SearchHistory(),
            meaningStats: { MeaningStats() },
            open: { _ in })
        files.announce = { _ in }
        files.refresh()
        return files
    }

    @Test func meaningSearchTurnsOnOnlyWithTheModelReady() throws {
        try withFiles(FileSettings(folders: [Self.home])) { files, preferences in
            var said: [String] = []
            files.announce = { said.append($0) }
            preferences.fileSearchEnabled = true
            files.refresh()
            files.meaningSwitch.state = .on
            click(files.meaningSwitch)
            #expect(!preferences.meaningSearchEnabled)
            #expect(files.meaningSwitch.state == .off)
            #expect(said == ["Download the meaning model first"])
            let card = try #require(files.modelButton.superview)
            let ring = try #require(card.subviews.last as? FillView)
            let word = files.modelButton.titleFrame
            #expect(ring.ring != nil && ring.frame.contains(word), "\(ring.frame) \(word)")
            #expect(abs(ring.frame.midX - word.midX) < 0.5 && abs(ring.frame.midY - word.midY) < 0.5)
            #expect(ring.frame.width <= word.width + 6.5 && word.width < files.modelButton.frame.width - 10)
            #expect(files.modelButton.frame.contains(word) && word.maxX > files.modelButton.frame.maxX - 5)
            let middle = NSPoint(x: files.modelButton.frame.midX, y: files.modelButton.frame.midY)
            #expect(card.hitTest(card.convert(middle, to: card.superview)) === files.modelButton)
            files.meaning.showForCheck(.ready)
            files.refresh()
            #expect(files.modelText.stringValue == "Model asleep")
            #expect(Self.baselineGap(files.modelText, files.modelButton) <= 1)
            #expect(files.modelButton.title == "Remove")
            #expect(files.meaningSwitch.state == .off)
            files.meaningSwitch.state = .on
            click(files.meaningSwitch)
            #expect(preferences.meaningSearchEnabled)
            #expect(files.meaningSwitch.state == .on)
            for state in [ModelState.notDownloaded, .downloading(fraction: 0.4), .failed("Download failed")] {
                files.meaning.showForCheck(state)
                files.refresh()
                #expect(files.meaningSwitch.state == .off, "\(state)")
                #expect(files.modelText.textColor != Theme.blocked, "\(state)")
            }
            #expect(preferences.meaningSearchEnabled)
        }
    }

    @Test(arguments: [
        (
            ModelLife(phase: .warming, wake: .launcher), MeaningPace.gentle,
            "Model warming up…\nWoke for the launcher", "Slower on battery"
        ),
        (
            ModelLife(phase: .ready, wake: .embedding, readyIn: .milliseconds(640)), .paused(.lowPower),
            "Model ready\nWoke to read file names, ready in 640\u{202F}ms", "Paused in Low Power Mode"
        ),
        (
            ModelLife(phase: .asleep, wake: .settings, readyIn: .milliseconds(2310)), .paused(.hot),
            "Model asleep\nWoke for Settings, ready in 2.3\u{202F}s", "Paused while the Mac cools down"
        ),
        (
            ModelLife(phase: .ready, wake: .search, readyIn: .milliseconds(90)), .full,
            "Model ready\nWoke for a search, ready in 90\u{202F}ms", ""
        ),
    ])
    func theMeaningCardSaysWhatTheModelDoesAndWhyEmbeddingIsSlowOrPaused(
        life: ModelLife, pace: MeaningPace, model: String, note: String
    ) {
        let stats = MeaningStats(embedded: 120, total: 4_000, pace: pace, model: life)
        withFiles(FileSettings(folders: [Self.home]), meaningStats: stats) { files, preferences in
            files.meaning.showForCheck(.ready)
            preferences.fileSearchEnabled = true
            preferences.meaningSearchEnabled = true
            files.refresh()
            #expect(files.modelText.stringValue == model)
            #expect(files.powerNote.stringValue == note)
            #expect(files.modelText.frame.height >= 30)
            #expect(files.modelText.frame.maxX <= files.modelButton.frame.minX)
            #expect(Self.baselineGap(files.modelText, files.modelButton) <= 1)
            let attributed = files.modelText.attributedStringValue
            let colors = [0, attributed.length - 1].map {
                attributed.attribute(.foregroundColor, at: $0, effectiveRange: nil) as? NSColor
            }
            #expect(colors == [Theme.text, Theme.secondary])
        }
    }

    @Test func theModelLineShowsEachModelChangeWithoutARefreshAndKeepsTheStatusInPlace() async throws {
        let suite = "ciel.saved-data.test." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let embedder = CountingEmbedder(holdsPrepare: true)
        let model = MeaningModel(embedder, ticker: ManualTicker().ticker)
        let folder = FileManager.default.temporaryDirectory.appending(path: "ciel-files-" + UUID().uuidString)
        let files = FilesPane(
            store: FileIndexStore(file: nil), meaning: ModelStore(model: .embeddingGemma2, folder: folder),
            preferences: Preferences(defaults: defaults), home: Self.home, history: SearchHistory(),
            meaningStats: { MeaningStats(model: model.status) }, meaningModel: { model }, open: { _ in })
        let window = Self.window(files)
        defer { window.close() }
        files.observeModel(true)
        files.meaning.showForCheck(.notDownloaded)
        files.refresh()
        #expect(files.modelText.stringValue.hasPrefix("Needs a "))
        let top = try Self.firstLineTop(of: files.modelText)
        files.meaning.showForCheck(.downloading(fraction: 0.42))
        files.refresh()
        #expect(files.modelText.stringValue == "Downloading… 42%")
        #expect(abs(try Self.firstLineTop(of: files.modelText) - top) <= 1)
        files.meaning.showForCheck(.ready)
        files.refresh()
        #expect(files.modelText.stringValue == "Model asleep")
        #expect(abs(try Self.firstLineTop(of: files.modelText) - top) <= 1)
        await model.wake(.settings)
        try await waitUntil { files.modelText.stringValue == "Model warming up…\nWoke for Settings" }
        #expect(abs(try Self.firstLineTop(of: files.modelText) - top) <= 1)
        await embedder.preparing.release()
        try await waitUntil {
            files.modelText.stringValue == "Model ready\nWoke for Settings, ready in 0\u{202F}ms"
        }
        #expect(abs(try Self.firstLineTop(of: files.modelText) - top) <= 1)
        files.observeModel(false)
        await model.close()
        files.observeModel(true)
        let other = MeaningModel(CountingEmbedder(), ticker: ManualTicker().ticker)
        let heard = Heard()
        let probe = NotificationCenter.default.observe(MeaningModel.changed) { _ in heard.posts += 1 }
        NotificationCenter.default.post(name: MeaningModel.changed, object: other)
        try await waitUntil { heard.posts == 1 }
        #expect(files.modelText.stringValue.hasPrefix("Model ready\n"))
        NotificationCenter.default.post(name: MeaningModel.changed, object: model)
        try await waitUntil { files.modelText.stringValue.hasPrefix("Model asleep\n") }
        withExtendedLifetime(probe) {}
    }

    @Test func settingsFollowsTheModelOnlyWhileTheFilesSectionIsOpen() {
        withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            #expect(!settings.files.observesModel)
            settings.open(.files, on: nil)
            defer { settings.close() }
            settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
            #expect(settings.files.observesModel)
            settings.open(.shortcuts, on: nil)
            #expect(!settings.files.observesModel)
            settings.open(.files, on: nil)
            #expect(settings.files.observesModel)
            settings.close()
            #expect(!settings.files.observesModel)
        }
    }

    @Test func searchFilesOffShowsMeaningOffAndKeepsTheChoiceForLater() {
        withFiles(FileSettings(folders: [Self.home])) { files, preferences in
            files.meaning.showForCheck(.ready)
            preferences.fileSearchEnabled = true
            preferences.meaningSearchEnabled = true
            files.refresh()
            #expect(files.meaningSwitch.state == .on && files.meaningSwitch.isEnabled)
            files.fileSwitch.state = .off
            click(files.fileSwitch)
            #expect(!preferences.fileSearchEnabled)
            #expect(files.meaningSwitch.state == .off && !files.meaningSwitch.isEnabled)
            #expect(files.meaningCount.textColor == Theme.secondary)
            #expect(files.meaningSwitch.accessibilityHelp() == "Turn on Search files first")
            #expect(preferences.meaningSearchEnabled)
            files.fileSwitch.state = .on
            click(files.fileSwitch)
            #expect(files.meaningSwitch.state == .on && files.meaningSwitch.isEnabled)
        }
    }

    @Test func removingTheMeaningModelTurnsMeaningSearchOff() {
        withEmptyDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            preferences.fileSearchEnabled = true
            preferences.meaningSearchEnabled = true
            let settings = Self.settings(defaults, preferences: preferences)
            settings.meaning.showForCheck(.ready)
            settings.refresh()
            #expect(settings.files.modelButton.title == "Remove")
            click(settings.files.modelButton)
            #expect(!preferences.meaningSearchEnabled)
            #expect(settings.files.meaningSwitch.state == .off)
            #expect(settings.meaning.state == .notDownloaded)
        }
    }

    @Test func theMeaningCaptionFitsItsCardAndTheHelpSaysWhatItCanFind() {
        let stats = MeaningStats(embedded: 9_999_998, total: 9_999_999)
        withFiles(FileSettings(folders: [Self.home]), meaningStats: stats) { files, _ in
            files.refresh()
            #expect(files.meaningCaption.stringValue == "of 9,999,999 file names ready")
            let needed = NSAttributedString(
                string: files.meaningCaption.stringValue, attributes: [.font: NSFont.systemFont(ofSize: 12)]
            ).size().width
            #expect(needed <= files.meaningCaption.frame.width)
            #expect(files.meaningCaption.frame.maxX <= files.column)
            let tip = Self.texts(in: files.tip)
            #expect(tip.contains("It can find IRS 1040 2024.pdf"), "\(tip)")
            #expect(
                !Self.descendants(of: files.tip).contains { $0 is FillView }, "the example sits on a fill")
            #expect(Self.descendants(of: files.tip).filter { $0 is Divider }.count == 2)
        }
    }

    @Test func theLogShowsEachSearchOrSaysThereIsNone() {
        withFiles(FileSettings(folders: [Self.home])) { files, _ in
            #expect(Self.texts(in: files.logBox).contains("No searches yet"))
        }
        let history = SearchHistory()
        history.record(
            SearchLog.Entry(
                query: "tax papers", name: .init(count: 0, milliseconds: 4),
                meaning: .ran(.init(count: 3, milliseconds: 38))))
        history.record(
            SearchLog.Entry(query: "safari", name: .init(count: 1, milliseconds: 2), meaning: .off))
        withFiles(FileSettings(folders: [Self.home]), history: history) { files, _ in
            let texts = Self.texts(in: files.logBox)
            for text in [
                "QUERY", "BY NAME", "BY MEANING", "tax papers", "0 files", "4\u{202F}ms", "3 files",
                "38\u{202F}ms",
                "safari", "1 file", "2\u{202F}ms", "off",
            ] {
                #expect(texts.contains(text), "\(texts)")
            }
            #expect(!texts.contains("No searches yet"))
            #expect(files.fileCaption.stringValue.hasSuffix(", last search 2\u{202F}ms"))
            #expect(files.fileCaption.frame.maxX <= files.rebuildButton.frame.minX)
            #expect(Self.baselineGap(files.fileCaption, files.rebuildButton) <= 1)
            let cell = Self.fields(in: files.logBox).first { $0.stringValue == "3 files" }
            #expect(cell?.accessibilityLabel() == "By meaning, 3 files, 38\u{202F}ms")
            #expect(cell?.toolTip == "3 files · 38\u{202F}ms")
        }
    }

    @Test func onlyTheMeaningCounterAndTheLedgerTimesSetDigitsInMonoAndEachUnitStaysWithItsValue() {
        let updated = Date(timeIntervalSince1970: 1_764_460_800)
        let status = FileIndexStatus(
            phase: .ready, count: 48_210, updated: updated,
            access: FolderAccess(denied: ["Desktop", "Documents", "Downloads", "Music"]))
        let life = ModelLife(phase: .ready, wake: .launcher, readyIn: .milliseconds(812))
        let stats = MeaningStats(embedded: 31_420, total: 48_210, bytes: 94_371_840, model: life)
        let history = SearchHistory()
        history.record(
            SearchLog.Entry(
                query: "tax papers", name: .init(count: 1_204, milliseconds: 4),
                meaning: .ran(.init(count: 3, milliseconds: 38))))
        withFiles(FileSettings(folders: [Self.home]), status: status, history: history, meaningStats: stats) {
            files, preferences in
            preferences.fileSearchEnabled = true
            files.meaning.showForCheck(.ready)
            files.refresh()
            let ledger = { (text: String) in Self.fields(in: files.logBox).first { $0.stringValue == text } }
            let ready: [(NSTextField?, String, [String])] = [
                (files.meaningCount, "31,420", ["31,420"]),
                (
                    files.fileCaption,
                    "files in ~ (4 folders blocked), updated \(FilesPane.updatedText(updated)), last search 4\u{202F}ms",
                    []
                ),
                (files.meaningCaption, "of 48,210 file names ready", []),
                (files.meaningSize, "90.0\u{202F}MB on disk", []),
                (files.modelText, "Model ready\nWoke for the launcher, ready in 812\u{202F}ms", []),
                (ledger("1204 files"), "1204 files", []),
                (ledger("4\u{202F}ms"), "4\u{202F}ms", ["4"]),
                (ledger("3 files"), "3 files", []),
                (ledger("38\u{202F}ms"), "38\u{202F}ms", ["38"]),
            ]
            for (field, text, mono) in ready {
                #expect(field?.stringValue == text, "\(Self.texts(in: files.logBox))")
                #expect(field.map { Self.monoRuns($0) } == mono, "\(text)")
            }
            for (state, text) in [
                (ModelState.notDownloaded, "Needs a 309.9\u{202F}MB model, on this Mac only."),
                (.downloading(fraction: 0.42), "Downloading… 42%"),
            ] {
                files.meaning.showForCheck(state)
                files.refresh()
                #expect(files.modelText.stringValue == text)
                #expect(Self.monoRuns(files.modelText).isEmpty, "\(text)")
            }
        }
    }

    private static func monoRuns(_ field: NSTextField) -> [String] {
        let text = field.attributedStringValue
        var runs: [String] = []
        text.enumerateAttribute(
            .font, in: NSRange(location: 0, length: text.length), options: []
        ) {
            font, range, _ in
            guard (font as? NSFont)?.isFixedPitch == true else { return }
            runs.append(text.attributedSubstring(from: range).string)
        }
        return runs
    }

    @Test func eachResultCellShowsItsWholeText() {
        let history = SearchHistory()
        history.record(
            SearchLog.Entry(
                query: "tax papers", name: .init(count: 999, milliseconds: 999),
                meaning: .ran(.init(count: 999, milliseconds: 999))))
        withFiles(FileSettings(folders: [Self.home]), history: history) { files, _ in
            let cells = Self.fields(in: files.logBox).filter {
                ["999 files", "999\u{202F}ms"].contains($0.stringValue)
            }
            #expect(cells.count == 4)
            for cell in cells {
                #expect(cell.frame.width >= cell.fittingSize.width, "\(cell.frame) \(cell.fittingSize)")
            }
        }
    }

    @Test func aSevenDigitFileCountFitsEitherSideOfTheSidebarBreakpoint() {
        Typography.load(fonts: TypographyTests.fonts)
        defer { Typography.load(fonts: nil) }
        let scroller = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        let windows: [(CGFloat, CGFloat)] = [(621, 32), (620, 24), (PreferencesController.minWidth, 24)]
        for (window, margin) in windows {
            for count in [0, 8_888_888] {
                let status = FileIndexStatus(phase: .ready, count: count)
                withFiles(FileSettings(folders: [Self.home]), status: status) { files, _ in
                    files.layout(
                        width: window - SettingsSidebar.width(for: window) - scroller, margin: margin)
                    let label = files.fileCount
                    let shown = "\(window) pt"
                    #expect(label.stringValue == FilesText.count(count), "\(shown)")
                    #expect(label.frame.width == files.column, "\(shown)")
                    #expect(ceil(label.cell?.cellSize.width ?? .infinity) <= label.frame.width, "\(shown)")
                    let size = label.font?.pointSize ?? 0
                    if count == 0 {
                        let asked = Typography.font(.number, size: margin < 32 ? 60 : 84).pointSize
                        #expect(size == asked, "\(shown)")
                    } else {
                        #expect(size >= 40, "\(shown) shrank the count to \(size) pt")
                    }
                }
            }
        }
    }

    @Test func theDrawnFontNamesTheFaceAndAxesOfTheFilesCount() {
        Typography.load(fonts: TypographyTests.fonts)
        defer { Typography.load(fonts: nil) }
        withFiles(FileSettings(folders: [Self.home]), status: FileIndexStatus(phase: .ready, count: 1_204)) {
            files, _ in
            files.layout(width: 520, margin: 32)
            #expect(files.drawnFont == "Mona Sans VF 84 pt opsz 84 wdth 125 wght 300")
        }
    }

    @Test func theModelStatusAndTheLedgerFitTheNarrowestWindow() {
        Typography.load(fonts: TypographyTests.fonts)
        defer { Typography.load(fonts: nil) }
        let history = SearchHistory()
        history.record(
            SearchLog.Entry(
                query: "quarterly tax papers", name: .init(count: 1_204, milliseconds: 1_250),
                meaning: .ran(.init(count: 999, milliseconds: 9_999))))
        let life = ModelLife(phase: .ready, wake: .embedding, readyIn: .milliseconds(640))
        let stats = MeaningStats(
            embedded: 31_420, total: 48_210, bytes: 94_371_840, pace: .gentle, model: life)
        withFiles(FileSettings(folders: [Self.home]), history: history, meaningStats: stats) { files, _ in
            files.meaning.showForCheck(.ready)
            let width =
                PreferencesController.minWidth - SettingsSidebar.narrow
                - NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            files.layout(width: width, margin: 24)
            #expect(
                files.modelText.stringValue == "Model ready\nWoke to read file names, ready in 640\u{202F}ms")
            let needed =
                files.modelText.cell?.cellSize(
                    forBounds: NSRect(x: 0, y: 0, width: files.modelText.frame.width, height: 2000)
                ).height ?? .infinity
            #expect(files.modelText.frame.height >= needed)
            #expect(files.modelText.frame.maxX <= files.modelButton.frame.minX)
            #expect(Self.baselineGap(files.modelText, files.modelButton) <= 1)
            for label in [files.meaningCount, files.meaningCaption, files.meaningSize, files.powerNote] {
                #expect(label.frame.maxX <= files.column + 0.5, "\(label.stringValue)")
            }
            #expect(files.fileCaption.frame.maxY <= files.divider.frame.minY)
            let cells = Self.fields(in: files.logBox).filter {
                ["1204 files", "1250\u{202F}ms", "999 files", "9999\u{202F}ms"].contains($0.stringValue)
            }
            #expect(cells.count == 4, "\(Self.texts(in: files.logBox))")
            for cell in cells {
                let shown = ceil(cell.attributedStringValue.size().width)
                #expect(cell.frame.width >= shown, "\(cell.stringValue) \(cell.frame)")
                #expect(cell.frame.maxX <= files.column + 0.5)
            }
            for (count, time) in [("1204 files", "1250\u{202F}ms"), ("999 files", "9999\u{202F}ms")] {
                let below = cells.first { $0.stringValue == time }?.frame.minY ?? 0
                let above = cells.first { $0.stringValue == count }?.frame.maxY ?? .infinity
                #expect(below >= above, "the time goes under the count at 480 pt")
            }
            let foot = Self.fields(in: files.logBox).first { $0.stringValue.hasPrefix("Stays on this Mac") }
            guard let foot else {
                Issue.record("no privacy note under the ledger")
                return
            }
            #expect(foot.stringValue == "Stays on this Mac. Clears when Ciel quits.")
            #expect(foot.font?.pointSize == 12)
            #expect(foot.textColor == Theme.idle)
            let footNeeded =
                foot.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: foot.frame.width, height: 2000))
                .height
                ?? .infinity
            #expect(foot.frame.height >= footNeeded)
            #expect(foot.frame.maxX <= files.column + 0.5)
            #expect(files.logBox.frame.height >= foot.frame.maxY)
        }
    }

    @Test func theHoverHelpStaysOpenWhileThePointerMovesIntoItAndSaysItIsOpen() async throws {
        let suite = "FilesPaneTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appending(path: "ciel-files-" + UUID().uuidString)
        let files = FilesPane(
            store: FileIndexStore(file: nil), meaning: ModelStore(model: .embeddingGemma2, folder: folder),
            preferences: Preferences(defaults: defaults), home: Self.home, history: SearchHistory(),
            meaningStats: { MeaningStats() }, open: { _ in })
        let window = Self.window(files)
        defer { window.close() }
        files.infoButton.onHover?(true)
        try await waitUntil { !files.tip.isHidden }
        #expect(files.infoButton.isAccessibilityExpanded())
        files.infoButton.onHover?(false)
        files.tip.onHover?(true)
        try await Task.sleep(for: .milliseconds(450))
        #expect(!files.tip.isHidden)
        files.tip.onHover?(false)
        try await waitUntil { files.tip.isHidden }
        #expect(!files.infoButton.isAccessibilityExpanded())
    }

    @Test func aSkippedMeaningPassSaysWhyOnlyInItsTooltipAndLabel() {
        let history = SearchHistory()
        history.record(
            SearchLog.Entry(
                query: "ta", name: .init(count: 2, milliseconds: 1), meaning: .skipped(.shortQuery)))
        withFiles(FileSettings(folders: [Self.home]), history: history) { files, _ in
            let cell = Self.fields(in: files.logBox).first { $0.stringValue == "skipped" }
            #expect(cell?.toolTip == "skipped, the query is shorter than 3 characters")
            #expect(cell?.accessibilityLabel() == "By meaning, " + (cell?.toolTip ?? ""))
            let count = Self.fields(in: files.logBox).first { $0.stringValue == "2 files" }
            #expect(cell?.font == count?.font)
            #expect(cell?.font?.pointSize == 14)
            #expect(cell?.textColor == Theme.idle)
            #expect(cell?.alignment == count?.alignment)
        }
    }

    private static func fields(in view: NSView) -> [NSTextField] {
        view.subviews.compactMap { $0 as? NSTextField } + view.subviews.flatMap { fields(in: $0) }
    }

    @Test func theSidebarSwitchesSectionsFromAClickOrCommandAndANumber() throws {
        try withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            let window = try #require(settings.window)
            let sidebar = settings.sidebar
            let titles = ["General", "Shortcuts", "Files", "Dictation"]
            #expect(sidebar.accessibilityRole() == .tabGroup)
            #expect(sidebar.accessibilityLabel() == "Settings sections")
            #expect(sidebar.rows.map(\.title) == titles)
            #expect(sidebar.rows.allSatisfy { $0.accessibilityRole() == .radioButton })
            #expect(sidebar.rows.map { $0.accessibilityTitle() } == titles)
            #expect(sidebar.rows.allSatisfy { $0.cell?.isAccessibilityElement() == false })
            #expect(sidebar.rows.allSatisfy { $0.frame.width == sidebar.frame.width })
            #expect(zip(sidebar.rows, sidebar.rows.dropFirst()).allSatisfy { $0.frame.maxY == $1.frame.minY })
            #expect(Self.shown(settings) == [.general])
            #expect(settings.sectionTitle.stringValue == "General")
            click(sidebar.row(.dictation))
            #expect(sidebar.selected == .dictation)
            #expect(Self.shown(settings) == [.dictation])
            #expect(settings.sectionTitle.stringValue == "Dictation")
            #expect(sidebar.row(.dictation).accessibilityValue() as? Int == 1)
            #expect(sidebar.row(.general).accessibilityValue() as? Int == 0)
            let three = try Self.command(3, in: window)
            #expect(window.performKeyEquivalent(with: three))
            #expect(sidebar.selected == .files)
            #expect(Self.shown(settings) == [.files])
            #expect(
                settings.content.frame.height == SettingsController.sectionTop
                    + settings.files.view.frame.height)
        }
    }

    @Test func commandFourAndTheArrowsSelectSectionsWithoutMotion() throws {
        try withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            let window = try #require(settings.window)
            let sidebar = settings.sidebar
            let four = try Self.command(4, in: window)
            let five = try Self.command(5, in: window)
            let down = try Self.arrow(125, in: window)
            let up = try Self.arrow(126, in: window)
            #expect(window.performKeyEquivalent(with: four))
            #expect(sidebar.selected == .dictation)
            #expect(settings.sectionTitle.alphaValue == 1 && settings.dictation.alphaValue == 1)
            #expect(!window.performKeyEquivalent(with: five))
            #expect(sidebar.selected == .dictation)
            sidebar.row(.general).keyDown(with: down)
            #expect(sidebar.selected == .shortcuts)
            #expect(Self.shown(settings) == [.shortcuts])
            sidebar.row(.general).keyDown(with: up)
            #expect(sidebar.selected == .dictation)
            sidebar.row(.dictation).keyDown(with: up)
            #expect(sidebar.selected == .files)
            #expect(Self.shown(settings) == [.files])
            #expect(settings.sectionTitle.alphaValue == 1 && settings.files.view.alphaValue == 1)
            try #require(window.makeFirstResponder(sidebar.row(.general)))
            window.firstResponder?.keyDown(with: up)
            #expect(sidebar.selected == .dictation)
            #expect(window.firstResponder === sidebar.row(.dictation))
            window.firstResponder?.keyDown(with: down)
            #expect(sidebar.selected == .general)
            #expect(window.firstResponder === sidebar.row(.general))
            #expect(window.performKeyEquivalent(with: four))
            #expect(sidebar.selected == .dictation)
            #expect(window.firstResponder === sidebar.row(.dictation))
            window.makeFirstResponder(nil)
            #expect(window.firstResponder === window)
            #expect(window.performKeyEquivalent(with: try Self.command(3, in: window)))
            #expect(sidebar.selected == .files)
            #expect(window.firstResponder === sidebar.row(.files))
        }
    }

    @Test func commandANumberMovesFocusOffAControlItHides() throws {
        try withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            let window = try #require(settings.window)
            click(settings.sidebar.row(.shortcuts))
            let recorder = try #require(settings.recorders[.window(.leftHalf)])
            #expect(window.makeFirstResponder(recorder))
            #expect(window.performKeyEquivalent(with: try Self.command(1, in: window)))
            #expect(settings.sidebar.selected == .general)
            #expect(window.firstResponder !== recorder)
            #expect((window.firstResponder as? NSView)?.isHiddenOrHasHiddenAncestor != true)
            expectFocus(settings.sidebar.row(.general), in: window)
            #expect(window.performKeyEquivalent(with: try Self.command(2, in: window)))
            #expect(window.makeFirstResponder(recorder))
            #expect(window.performKeyEquivalent(with: try Self.command(2, in: window)))
            #expect(window.firstResponder === recorder)
        }
    }

    @Test func commandANumberInSettingsWinsOverASavedGlobalShortcut() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            var released: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) },
                onRelease: { released.append($0) }, onChange: {})
            let four = Shortcut(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(cmdKey))
            try hotKeys.update(.window(.leftHalf), to: four)
            let settings = Self.settings(
                defaults, preferences: Preferences(defaults: defaults), hotKeys: hotKeys)
            settings.isKey = { true }
            registrar.press(four)
            #expect(settings.sidebar.selected == .dictation)
            registrar.release(four)
            #expect(pressed.isEmpty && released.isEmpty)
            settings.sidebar.select(.general, animated: false)
            settings.isKey = { false }
            registrar.press(four)
            registrar.release(four)
            #expect(pressed == [.window(.leftHalf)] && released == [.window(.leftHalf)])
            #expect(settings.sidebar.selected == .general)
            #expect(!settings.claims(four, whileKey: false))
            #expect(settings.sidebar.selected == .general)
            #expect(settings.claims(four, whileKey: true))
            #expect(settings.sidebar.selected == .dictation)
            #expect(!settings.claims(Shortcut.launcher, whileKey: true))
            let five = Shortcut(keyCode: UInt32(kVK_ANSI_5), modifiers: UInt32(cmdKey))
            #expect(!settings.claims(five, whileKey: true))
            let shifted = Shortcut(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(cmdKey | shiftKey))
            #expect(!settings.claims(shifted, whileKey: true))
            #expect(settings.sidebar.selected == .dictation)
        }
    }

    @Test func aShortcutConflictShowsBelowItsRecorderAndIsAnnounced() throws {
        try withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            var announced: [String] = []
            settings.announce = { announced.append($0) }
            click(settings.sidebar.row(.shortcuts))
            let pane = settings.shortcuts
            let left = try #require(settings.recorders[.window(.leftHalf)])
            let right = try #require(settings.recorders[.window(.rightHalf)])
            let label = settings.errorLabel
            pane.layoutSubtreeIfNeeded()
            let before = right.convert(right.bounds, to: pane)
            let height = pane.frame.height
            left.accept(Shortcut.launcher)
            pane.layoutSubtreeIfNeeded()
            let message = HotKeyError.duplicate.localizedDescription
            #expect(label.stringValue == message && !label.isHidden)
            #expect(label.textColor == Theme.text)
            #expect(announced == [message])
            #expect(label.isDescendant(of: pane))
            #expect(label.font?.pointSize == 12)
            let control = try #require(Self.aligned(left, in: pane))
            let shown = label.convert(label.bounds, to: pane)
            #expect(shown.minY == control.maxY + 8)
            #expect(shown.maxX == control.maxX)
            let moved = right.convert(right.bounds, to: pane)
            #expect(moved.minY >= shown.maxY)
            #expect(pane.frame.height == height + moved.minY - before.minY)
            let visible = settings.scroll.documentVisibleRect
            #expect(visible.contains(left.convert(left.bounds, to: settings.content)))
            #expect(visible.contains(label.convert(label.bounds, to: settings.content)))
            left.accept(Shortcut.launcher)
            pane.layoutSubtreeIfNeeded()
            #expect(announced == [message, message])
            #expect(label.convert(label.bounds, to: pane) == shown)
            #expect(right.convert(right.bounds, to: pane) == moved)
            click(settings.sidebar.row(.general))
            #expect(label.isHidden)
            click(settings.sidebar.row(.shortcuts))
            pane.layoutSubtreeIfNeeded()
            #expect(!label.isHidden && label.isDescendant(of: pane))
            #expect(label.convert(label.bounds, to: pane) == shown)
            #expect(right.convert(right.bounds, to: pane) == moved)
            let free = Shortcut(keyCode: UInt32(kVK_F13), modifiers: UInt32(controlKey))
            left.accept(free)
            pane.layoutSubtreeIfNeeded()
            #expect(label.isHidden)
            #expect(right.convert(right.bounds, to: pane) == before)
            #expect(pane.frame.height == height)
            #expect(announced == [message, message])
        }
    }

    @Test func aConflictBelowTheFoldIsInViewAfterLeavingAndComingBack() throws {
        try withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            let window = try #require(settings.window)
            click(settings.sidebar.row(.shortcuts))
            let last = try #require(settings.recorders[.window(.minimize)])
            last.scrollToVisible(last.bounds)
            last.accept(Shortcut.launcher)
            let label = settings.errorLabel
            #expect(!label.isHidden)
            click(settings.sidebar.row(.general))
            #expect(settings.scroll.documentVisibleRect.minY == 0)
            click(settings.sidebar.row(.shortcuts))
            window.contentView?.layoutSubtreeIfNeeded()
            let visible = settings.scroll.documentVisibleRect
            #expect(visible.minY > 0)
            #expect(Self.aligned(last, in: settings.content).map { visible.contains($0) } == true)
            #expect(visible.contains(label.convert(label.bounds, to: settings.content)))
        }
    }

    @Test func theWindowKeepsItsSizeWhenTheSectionChanges() throws {
        try withEmptyDefaults { defaults in
            let history = SearchHistory()
            for query in ["tax", "invoice", "mentoria", "safari", "notes"] {
                history.record(
                    SearchLog.Entry(query: query, name: .init(count: 3, milliseconds: 4), meaning: .off))
            }
            let store = FileIndexStore(file: nil)
            store.showForCheck(
                FileIndexStatus(
                    phase: .ready, access: FolderAccess(denied: ["Desktop", "Documents"], state: .denied)))
            let settings = Self.settings(
                defaults, preferences: Preferences(defaults: defaults), store: store, history: history)
            let window = try #require(settings.window)
            #expect(settings.fixedHeight == SettingsController.height)
            let size = window.frame.size
            #expect(size == settings.fittedSize(in: (window.screen ?? NSScreen.main)?.visibleFrame))
            #expect(
                window.contentView?.frame.width == SettingsSidebar.wide + SettingsController.width)
            for section in SettingsSection.allCases + [.general] {
                settings.sidebar.select(section, animated: false)
                #expect(window.frame.size == size, "\(section)")
            }
            settings.sidebar.select(.files, animated: false)
            #expect(settings.files.showsBanner)
            settings.sidebar.select(.shortcuts, animated: false)
            let frame = window.frame
            window.contentView?.layoutSubtreeIfNeeded()
            let scroll = settings.scroll
            #expect(settings.content.frame.height > scroll.contentSize.height)
            let last = try #require(settings.recorders[.window(.minimize)])
            let shown = last.convert(last.bounds, to: settings.content)
            #expect(!scroll.documentVisibleRect.contains(shown))
            last.scrollToVisible(last.bounds)
            #expect(scroll.documentVisibleRect.contains(shown))
            #expect(window.frame == frame)
        }
    }

    @Test func theWindowShortcutsPathOpensSettingsOnShortcuts() throws {
        try withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            settings.sidebar.select(.files, animated: false)
            settings.open(.shortcuts, on: nil)
            defer { settings.close() }
            #expect(settings.window?.isVisible == true)
            #expect(settings.sidebar.selected == .shortcuts)
            #expect(Self.shown(settings) == [.shortcuts])
            #expect(settings.sectionTitle.stringValue == "Shortcuts")
            for command in [HotKeyCommand.launcher] + WindowAction.allCases.map(HotKeyCommand.window) {
                let recorder = try #require(settings.recorders[command])
                #expect(recorder.isDescendant(of: settings.shortcuts), "\(command)")
            }
            for action in WindowAction.allCases {
                #expect(
                    settings.recorders[.window(action)]?.accessibilityLabel() == action.title + " shortcut")
            }
            #expect(settings.recorders[.dictation]?.isDescendant(of: settings.dictation) == true)
            settings.open(nil, on: nil)
            #expect(settings.sidebar.selected == .shortcuts)
        }
    }

    private static func shown(_ settings: SettingsController) -> [SettingsSection] {
        SettingsSection.allCases.filter { !settings.pane($0).isHidden }
    }

    private static func command(_ digit: Int, in window: NSWindow) throws -> NSEvent {
        let codes: [Int: UInt16] = [1: 18, 2: 19, 3: 20, 4: 21, 5: 23]
        return try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\(digit)",
                charactersIgnoringModifiers: "\(digit)", isARepeat: false, keyCode: codes[digit] ?? 0))
    }

    private static func arrow(_ code: UInt16, in window: NSWindow) throws -> NSEvent {
        let key = code == 126 ? NSUpArrowFunctionKey : NSDownArrowFunctionKey
        let characters = String(Character(UnicodeScalar(UInt32(key))!))
        return try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    @Test func aRecorderThatIsRecordingGetsCommandAndANumber() throws {
        try withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            let window = try #require(settings.window)
            click(settings.sidebar.row(.shortcuts))
            let recorder = try #require(settings.recorders[.window(.leftHalf)])
            #expect(recorder.isEnabled)
            recorder.start()
            #expect(recorder.recording)
            let event = try Self.command(1, in: window)
            #expect(window.performKeyEquivalent(with: event))
            #expect(settings.sidebar.selected == .shortcuts)
            #expect(!recorder.recording)
            let one = Shortcut(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(cmdKey))
            #expect(recorder.shortcut == one)
            #expect(hotKeys(defaults).shortcut(for: .window(.leftHalf)) == one)
            #expect(window.performKeyEquivalent(with: event))
            #expect(settings.sidebar.selected == .general)
        }
    }

    @Test func theFilesRowIsMarkedWhileAFolderIsDenied() {
        withEmptyDefaults { defaults in
            let store = FileIndexStore(file: nil)
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults), store: store)
            let row = settings.sidebar.row(.files)
            #expect(row.accessibilityLabel() == "Files, needs access")
            store.showForCheck(FileIndexStatus(phase: .ready, fullDiskAllowed: true))
            settings.refresh()
            #expect(row.accessibilityLabel() == "Files")
            #expect(settings.sidebar.row(.general).accessibilityLabel() == "General")
            store.showForCheck(
                FileIndexStatus(
                    phase: .ready, fullDiskAllowed: true, access: FolderAccess(denied: ["Downloads"])))
            settings.refresh()
            #expect(row.accessibilityLabel() == "Files, needs access")
        }
    }

    @Test func aSwitchNameClicksTheSwitchButIsNotASecondControl() throws {
        do {
            let toggle = MonochromeSwitch(frame: .zero)
            let name = try #require(PreferencesController.switchLabel(toggle, "Search files") as? TextButton)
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
            #expect(groups.map(\.frame.height) == [2, 3, 2].map { CGFloat($0) * Theme.rowHeight })
            let sections: [[NSView]] = [
                [files.accessPopup, files.accessStatus],
                files.folderRemoves + [files.addFolderButton],
                files.exclusionRemoves + [files.addExclusionButton],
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
            #expect(files.fileMeter.fraction == nil)
        }
        let ready = FileIndexStatus(phase: .ready, count: 10)
        withFiles(FileSettings(folders: [Self.home]), status: ready) { files, _ in
            #expect(files.rebuildButton.isEnabled)
            #expect(Self.alpha(of: files.rebuildButton) == 1)
            #expect(files.fileMeter.fraction == 1)
        }
    }

    @Test func theSpeechStatusEndsAtItsButtonAndTheButtonStaysPut() {
        withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            settings.sidebar.select(.dictation, animated: false)
            let pane = settings.dictation
            var edges: Set<CGFloat> = []
            for state in [
                ModelState.notDownloaded, .downloading(fraction: 0.07), .downloading(fraction: 0.37),
                .downloading(fraction: 1), .verifying, .ready,
                .failed(ModelDownloadError.incomplete.localizedDescription),
                .failed(ModelDownloadError.mismatch.localizedDescription),
            ] {
                settings.speech.showForCheck(state)
                settings.refresh()
                pane.layoutSubtreeIfNeeded()
                let label = settings.modelStatus
                #expect(label.intrinsicContentSize.width <= label.frame.width + 0.5, "\(label.stringValue)")
                let button = Self.aligned(settings.modelButton, in: pane)?.minX ?? 0
                #expect(Self.aligned(label, in: pane)?.maxX == button - 10)
                #expect(label.alignment == .right)
                #expect(label.textColor != Theme.blocked, "\(label.stringValue)")
                edges.insert(button)
            }
            #expect(edges.count == 1, "\(edges)")
        }
    }

    @Test func settingsScrollsWhenTheScreenIsShorterThanIt() {
        withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            let scroll = settings.scroll
            #expect(settings.content.enclosingScrollView === scroll)
            let full = settings.fittedSize(in: nil)
            let shown = NSRect(
                x: 0, y: 0, width: SettingsSidebar.wide + SettingsController.width,
                height: settings.fixedHeight ?? 0)
            #expect(full == settings.window?.frameRect(forContentRect: shown).size)
            let short = NSRect(x: 0, y: 0, width: 1024, height: 300)
            #expect(settings.fittedSize(in: short) == NSSize(width: full.width, height: 300))
            #expect(settings.fittedSize(in: NSRect(x: 0, y: 0, width: 1024, height: 4000)) == full)
            guard let window = settings.window else {
                Issue.record("Settings has no window")
                return
            }
            window.setFrame(settings.fitted(window.frame, in: short), display: false)
            #expect(window.frame.height == 300 && window.frame.minY >= 0 && window.frame.maxY <= 300)
            window.contentView?.layoutSubtreeIfNeeded()
            #expect(settings.sidebar.frame.height == window.contentView?.bounds.height)
            let about = settings.aboutButton.convert(settings.aboutButton.bounds, to: settings.content)
            #expect(scroll.documentVisibleRect.minY == 0)
            #expect(!scroll.documentVisibleRect.contains(about))
            settings.aboutButton.scrollToVisible(settings.aboutButton.bounds)
            #expect(scroll.documentVisibleRect.contains(about))
            let narrow = NSRect(x: 0, y: 0, width: 500, height: 800)
            settings.follow(.legacy)
            #expect(settings.fittedSize(in: narrow).width == 500)
            window.setFrame(settings.fitted(window.frame, in: narrow), display: false)
            window.contentView?.layoutSubtreeIfNeeded()
            scroll.tile()
            #expect(window.frame.width == 500 && window.frame.minX >= 0 && window.frame.maxX <= 500)
            #expect(settings.sidebar.frame.width == SettingsSidebar.narrow)
            #expect(scroll.horizontalScroller?.isHidden != false)
            #expect(settings.content.frame.width <= scroll.contentView.bounds.width + 0.5)
            let narrowed = settings.aboutButton.convert(settings.aboutButton.bounds, to: settings.content)
            #expect(narrowed.maxX <= scroll.contentView.bounds.width + 0.5)
        }
    }

    @Test(arguments: [NSScroller.Style.overlay, .legacy])
    func settingsNeverScrollsSidewaysAtAnyAllowedSize(style: NSScroller.Style) throws {
        try withEmptyDefaults { defaults in
            let history = SearchHistory()
            for query in ["a very long query that a person typed into the launcher to find a file", "tax"] {
                history.record(
                    SearchLog.Entry(query: query, name: .init(count: 3, milliseconds: 4), meaning: .off))
            }
            let settings = Self.settings(
                defaults, preferences: Preferences(defaults: defaults), history: history)
            let window = try #require(settings.window)
            let scroll = settings.scroll
            settings.follow(style)
            #expect(window.styleMask.contains(.resizable))
            #expect(window.collectionBehavior.contains(.fullScreenNone))
            #expect(
                window.contentMinSize
                    == NSSize(width: PreferencesController.minWidth, height: PreferencesController.minHeight))
            #expect(window.contentMaxSize.width > 4000)
            let screen = try #require(window.screen ?? NSScreen.main).visibleFrame.size
            let title = window.frame.height - window.contentRect(forFrameRect: window.frame).height
            for (width, height) in [
                (PreferencesController.minWidth, PreferencesController.minHeight), (620, 460), (621, 460),
                (
                    SettingsSidebar.wide + SettingsController.width,
                    min(SettingsController.height, screen.height - title)
                ),
                (min(1400, screen.width), min(900, screen.height - title)),
            ] {
                window.setContentSize(NSSize(width: width, height: height))
                settings.windowDidEndLiveResize(
                    Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
                for section in SettingsSection.allCases {
                    settings.sidebar.select(section, animated: false)
                    window.contentView?.layoutSubtreeIfNeeded()
                    scroll.tile()
                    #expect(
                        window.contentRect(forFrameRect: window.frame).size
                            == NSSize(width: width, height: height))
                    #expect(scroll.scrollerStyle == style)
                    #expect(scroll.horizontalScroller?.isHidden != false, "\(section) \(width) \(height)")
                    let clip = scroll.contentView.bounds.width
                    #expect(settings.content.frame.width <= clip + 0.5, "\(section) \(width) \(height)")
                    for view in Self.descendants(of: settings.pane(section))
                    where !view.isHiddenOrHasHiddenAncestor && (view is NSTextField || view is NSButton) {
                        let shown = view.convert(view.bounds, to: settings.content)
                        #expect(shown.maxX <= clip + 0.5, "\(section) \(width) \(height) \(view)")
                    }
                }
            }
        }
    }

    @Test func aHeightThePersonDragsStaysWhenTheSectionChanges() throws {
        try withEmptyDefaults { defaults in
            let settings = Self.settings(defaults, preferences: Preferences(defaults: defaults))
            let window = try #require(settings.window)
            let width = window.contentLayoutRect.width
            for height: CGFloat in [420, 600] {
                window.setContentSize(NSSize(width: width, height: height))
                settings.windowDidEndLiveResize(
                    Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
                #expect(settings.fixedHeight == height)
                for section in SettingsSection.allCases {
                    settings.sidebar.select(section, animated: false)
                    #expect(window.contentRect(forFrameRect: window.frame).height == height, "\(section)")
                }
            }
            settings.refit(in: NSRect(x: 0, y: 0, width: 1024, height: 400))
            #expect(window.frame.height == 400)
            #expect(settings.fixedHeight == 600)
            settings.refit(in: NSRect(x: 0, y: 0, width: 1024, height: 1000))
            #expect(window.contentRect(forFrameRect: window.frame).height == 600)
            let zoomed = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: 900))
            #expect(settings.windowShouldZoom(window, toFrame: zoomed))
            #expect(settings.fixedHeight == 900)
        }
    }

    private static func settings(
        _ defaults: UserDefaults, preferences: Preferences, store: FileIndexStore = FileIndexStore(file: nil),
        history: SearchHistory = SearchHistory(), hotKeys: HotKeys? = nil
    ) -> SettingsController {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "ciel-settings-" + UUID().uuidString)
        return SettingsController(
            hotKeys: hotKeys
                ?? HotKeys(
                    defaults: defaults, registrar: FakeHotKeyRegistrar(), onPress: { _ in }, onChange: {}),
            speech: ModelStore(folder: folder), meaning: ModelStore(model: .embeddingGemma2, folder: folder),
            updater: Updater(), fileStore: store, preferences: preferences, history: history,
            open: { _ in })
    }

    private static func window(_ files: FilesPane) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: SettingsController.width, height: 800),
            styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = files.view
        return window
    }

    private static func firstLineTop(of field: NSTextField) throws -> CGFloat {
        let bitmap = try #require(field.bitmapImageRepForCachingDisplay(in: field.bounds))
        field.cacheDisplay(in: field.bounds, to: bitmap)
        let ink = (0..<bitmap.pixelsHigh).first { y in
            (0..<bitmap.pixelsWide).contains { x in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 }
        }
        let row = try #require(ink)
        let scale = CGFloat(bitmap.pixelsHigh) / field.bounds.height
        return field.convert(field.bounds, to: nil).maxY - CGFloat(row) / scale
    }

    private static func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private static func texts(in view: NSView) -> [String] {
        view.subviews.flatMap { child in
            ((child as? NSTextField).map { [$0.stringValue] } ?? []) + texts(in: child)
        }
    }

    private static func baselineGap(_ text: NSTextField, _ button: NSButton) -> CGFloat {
        abs(
            (text.frame.minY + text.firstBaselineOffsetFromTop)
                - (button.frame.minY + button.firstBaselineOffsetFromTop))
    }

    private static func aligned(_ view: NSView, in content: NSView) -> NSRect? {
        let rect = view.alignmentRect(forFrame: view.frame)
        return view.superview.map { $0.convert(rect, to: content) }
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
        _ settings: FileSettings, status: FileIndexStatus? = nil, history: SearchHistory = SearchHistory(),
        meaningStats: MeaningStats = MeaningStats(), open: @escaping @MainActor (URL) -> Void = { _ in },
        store: FileIndexStore? = nil, _ body: (FilesPane, Preferences) throws -> Void
    ) rethrows {
        try withEmptyDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            preferences.fileSettings = settings
            let store = store ?? FileIndexStore(file: nil)
            if let status { store.showForCheck(status) }
            let folder = FileManager.default.temporaryDirectory.appending(
                path: "ciel-files-" + UUID().uuidString)
            let files = FilesPane(
                store: store, meaning: ModelStore(model: .embeddingGemma2, folder: folder),
                preferences: preferences, home: Self.home, history: history, meaningStats: { meaningStats },
                open: open)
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

@MainActor
private final class Heard {
    var posts = 0
}
