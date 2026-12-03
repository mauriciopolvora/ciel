import AppKit
import CielCore
import ImageIO
import Sparkle
import UniformTypeIdentifiers

@MainActor enum SmokeCheck {
    static func run(
        launcher: LauncherView, fieldEditor: MonochromeFieldEditor, catalog: AppCatalog, hotKeys: HotKeys,
        speech: ModelStore, menu: NSMenu?, showSettings: @escaping () -> SettingsController?,
        showGuide: @escaping () -> KeyboardGuideController?
    ) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            let output =
                ProcessInfo.processInfo.environment["CIEL_SMOKE_OUTPUT"] ?? NSTemporaryDirectory()
                + "ciel-smoke"
            try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
            launcher.fileSource = CheckFileSource(held: false)
            capture(launcher, "launcher-empty", output: output)
            launcher.searchField.stringValue = "calclator"
            launcher.updateResults()
            fieldEditor.setSelectedRange(NSRange(location: launcher.searchField.stringValue.count, length: 0))
            await settleIcons(in: launcher)
            capture(launcher, "launcher-search", output: output)
            await captureFileSearch(launcher, output: output)
            await WhatsNewCheck.run(launcher, output: output)
            launcher.searchField.stringValue = "half"
            launcher.selectFilter(2)
            capture(launcher, "launcher", output: output)
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                NSApp.appearance = NSAppearance(named: appearance)
                capture(launcher, "launcher-" + name, output: output)
            }
            NSApp.appearance = NSAppearance(named: .darkAqua)
            guard let preferences = showSettings(), preferences.sidebar.selected == .general else {
                print("FAIL Settings opens on General")
                exit(1)
            }
            guard let menu, let index = menu.items.firstIndex(where: { $0.title == "Window Shortcuts…" })
            else {
                print("FAIL Window Shortcuts menu item")
                exit(1)
            }
            preferences.close()
            guard preferences.window?.isVisible == false else {
                print("FAIL Settings closes before the Window Shortcuts menu action")
                exit(1)
            }
            menu.performActionForItem(at: index)
            guard preferences.window?.isVisible == true, preferences.sidebar.selected == .shortcuts,
                !preferences.shortcuts.isHidden, preferences.recorders[.window(.leftHalf)] != nil
            else {
                print("FAIL Window Shortcuts menu action did not show Settings with Shortcuts selected")
                exit(1)
            }
            print("PASS Window Shortcuts menu action opens the closed Settings with Shortcuts selected")
            shot(preferences, "settings-shortcuts", output: output)
            menu.update()
            let titles = menu.items.map(\.title)
            guard let about = titles.firstIndex(of: "About Ciel…"), titles[about + 1] == "Check for Updates…",
                !menu.items[about + 1].isEnabled
            else {
                print("FAIL Check for Updates menu item")
                exit(1)
            }
            print("PASS Check for Updates menu item, off while the updater is stopped")
            guard let guide = showGuide(), guide.window?.isVisible == true else {
                print("FAIL keyboard guide")
                exit(1)
            }
            print("PASS keyboard guide")
            preferences.sidebar.select(.general, animated: false)
            for (name, controller) in [
                ("settings", preferences as PreferencesController),
                ("keyboard-guide", guide as PreferencesController),
            ] {
                let view =
                    controller === preferences
                    ? preferences.window?.contentView ?? preferences.content
                    : controller.content
                capture(view, name, output: output)
                for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    NSApp.appearance = NSAppearance(named: appearance)
                    capture(view, name + "-" + mode, output: output)
                }
                NSApp.appearance = NSAppearance(named: .darkAqua)
            }
            shot(preferences, "settings-general", output: output)
            await checkFilesSection(preferences, output: output)
            checkSettings(preferences, speech: speech, output: output)
            captureSpeechStates(preferences, speech: speech, output: output)
            capturePillStates(output: output)
            captureOnboarding(output: output)
            captureSpotlightSheet(speech: speech, output: output)
            captureDragHint(output: output)
            captureSpotlightCard(output: output)
            let report: [String: Any] = [
                "applicationCount": catalog.entries.count, "commandCount": SearchEntry.commands.count,
                "visibleResults": launcher.results.count, "accessibilityGranted": WindowController.isTrusted,
                "hotkeyErrors": hotKeys.registrationErrors,
                "bundleIdentifier": Bundle.main.bundleIdentifier ?? "unknown",
            ]
            if let data = try? JSONSerialization.data(
                withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            {
                try? data.write(to: URL(fileURLWithPath: output + "/report.json"))
                print(String(data: data, encoding: .utf8)!)
            }
            NSApp.terminate(nil)
        }
    }

    private static func shot(_ settings: SettingsController, _ name: String, output: String) {
        guard let view = settings.window?.contentView else { return }
        capture(view, name, output: output)
    }

    private static func checkFilesSection(_ settings: SettingsController, output: String) async {
        let preferences = Preferences()
        let saved = (
            preferences.fileSearchEnabled, preferences.meaningSearchEnabled, preferences.fileSettings
        )
        let store = FileIndexStore.shared
        let original = store.status
        let model = settings.meaning
        let originalModel = model.state
        let history = SearchHistory.shared
        let originalLog = history.log
        let failure = await filesFailure(settings, preferences: preferences, output: output)
        preferences.fileSearchEnabled = saved.0
        preferences.meaningSearchEnabled = saved.1
        preferences.fileSettings = saved.2
        store.showForCheck(original)
        model.showForCheck(originalModel)
        MeaningStore.shared.showForCheck(nil)
        history.showForCheck(originalLog)
        settings.sidebar.select(.general, animated: false)
        settings.refresh()
        if let failure {
            print("FAIL Files section: \(failure)")
            exit(1)
        }
        print(
            "PASS Files section: the banner, the search card, the meaning gate, the tip, the log and each access line"
        )
    }

    private static func filesFailure(
        _ settings: SettingsController, preferences: Preferences, output: String
    ) async -> String? {
        let files = settings.files
        let store = FileIndexStore.shared
        let model = settings.meaning
        let updated = Date(timeIntervalSince1970: 1_796_000_000)
        let home = NSHomeDirectory()
        preferences.fileSearchEnabled = true
        preferences.meaningSearchEnabled = false
        preferences.fileSettings = FileSettings(folders: [home], exclusions: [], access: .fullDisk)
        SearchHistory.shared.showForCheck(
            SearchLog(entries: [
                .init(
                    query: "tax papers", name: .init(count: 0, milliseconds: 4),
                    meaning: .ran(.init(count: 3, milliseconds: 38))),
                .init(
                    query: "invoice", name: .init(count: 12, milliseconds: 3), meaning: .skipped(.namesFilled)
                ),
                .init(
                    query: "mentoria", name: .init(count: 2, milliseconds: 5),
                    meaning: .ran(.init(count: 4, milliseconds: 41))),
                .init(query: "safari", name: .init(count: 1, milliseconds: 2), meaning: .off),
            ]))
        MeaningStore.shared.showForCheck(MeaningStats(total: 48_210))
        let blocked = FolderAccess(
            denied: ["Desktop", "Documents", "Downloads", "iCloud Drive"], state: .denied)
        model.showForCheck(.notDownloaded)
        store.showForCheck(FileIndexStatus(phase: .ready, count: 48_210, updated: updated, access: blocked))
        settings.sidebar.select(.files, animated: false)
        settings.refresh()
        guard files.showsBanner, !files.banner.isHidden, !files.view.isHidden,
            files.bannerText.stringValue
                == "Ciel can't search Desktop, Documents, Downloads and iCloud Drive.",
            files.bannerHint.stringValue == FileAccessMode.fullDisk.allowHint,
            files.fileCount.stringValue == "48,210",
            files.fileCaption.stringValue
                == "files in ~ (4 folders blocked), updated \(FilesPane.updatedText(updated)), last search 4\u{202F}ms",
            settings.sidebar.row(.files).accessibilityLabel() == "Files, needs access",
            files.modelText.stringValue == "Needs a \(model.model.size) model, on this Mac only.",
            files.modelButton.title == "Download", files.accessStatus.stringValue == "Not allowed"
        else {
            return "missing access shows \(files.bannerText.stringValue), \(files.fileCaption.stringValue)"
        }
        shot(settings, "settings-files-missing", output: output)
        files.meaningSwitch.performClick(nil)
        guard !preferences.meaningSearchEnabled else {
            return "a click on the meaning switch without the model turned meaning search on"
        }
        await waitFor("the meaning switch to spring back") { files.meaningSwitch.state == .off }
        guard !preferences.meaningSearchEnabled,
            let ring = files.modelButton.superview?.subviews.last as? FillView, ring.ring != nil
        else { return "the meaning switch sprang back without a ring around Download" }
        ring.layer?.opacity = 1
        shot(settings, "settings-files-nudge", output: output)
        ring.removeFromSuperview()
        files.infoButton.performClick(nil)
        guard !files.tip.isHidden else { return "a click on the info button shows no tip" }
        settings.window?.cancelOperation(nil)
        guard files.tip.isHidden, settings.window?.isVisible == true else {
            return "Escape did not hide the tip, or it closed Settings"
        }
        model.showForCheck(.ready)
        let woke = ModelLife(phase: .ready, wake: .launcher, readyIn: .milliseconds(812))
        MeaningStore.shared.showForCheck(
            MeaningStats(embedded: 31_420, total: 48_210, bytes: 94_371_840, pace: .gentle, model: woke))
        store.showForCheck(
            FileIndexStatus(
                phase: .ready, count: 48_210, updated: updated, fullDiskAllowed: true,
                access: FolderAccess(state: .allowed)))
        files.meaningSwitch.performClick(nil)
        guard preferences.meaningSearchEnabled else { return "with the model ready, the switch stays off" }
        await waitFor("the banner to collapse") { !files.showsBanner && files.banner.isHidden }
        guard files.meaningCount.stringValue == "31,420",
            files.meaningCaption.stringValue == "of 48,210 file names ready",
            files.meaningSize.stringValue == "90.0\u{202F}MB on disk",
            files.powerNote.stringValue == "Slower on battery",
            files.modelText.stringValue == "Model ready\nWoke for the launcher, ready in 812\u{202F}ms",
            files.modelButton.title == "Remove", settings.sidebar.row(.files).accessibilityLabel() == "Files",
            files.accessStatus.stringValue == "Allowed",
            files.fileCaption.stringValue.hasPrefix("files in ~, updated ")
        else { return "ready shows \(files.meaningCount.stringValue) \(files.modelText.stringValue)" }
        shot(settings, "settings-files-ready", output: output)
        if let failure = sizeFailure(settings, output: output) { return failure }
        let saved = preferences.fileSettings
        let chosen = { (access: FolderAccess) in
            FileIndexStatus(phase: .ready, count: 31_002, updated: updated, access: access)
        }
        for (mode, status, access) in [
            (FileAccessMode.folders, chosen(FolderAccess(state: .allowed)), "Allowed"),
            (.folders, chosen(FolderAccess(denied: ["Downloads"])), "Partly allowed"),
            (
                .folders, chosen(FolderAccess(denied: ["Documents", "Downloads"], state: .denied)),
                "Not allowed"
            ),
        ] {
            preferences.fileSettings = FileSettings(
                folders: saved.folders, exclusions: saved.exclusions, access: mode)
            store.showForCheck(status)
            settings.refresh()
            let note = access == "Allowed" ? nil : status.access.note
            let label = [access, note].compactMap { $0 }.joined(separator: ". ")
            guard files.accessStatus.stringValue == access, files.accessStatus.toolTip == note,
                files.accessStatus.accessibilityLabel() == label,
                files.showsBanner == (access != "Allowed"),
                access == "Allowed" || files.bannerHint.stringValue == FileAccessMode.folders.allowHint
            else { return "\(access) shows \(files.accessStatus.stringValue)" }
        }
        preferences.fileSearchEnabled = false
        settings.refresh()
        guard !files.meaningSwitch.isEnabled, files.meaningSwitch.state == .off,
            files.fileSwitch.state == .off,
            preferences.meaningSearchEnabled
        else { return "with Search files off, the meaning switch shows on or lost the saved choice" }
        shot(settings, "settings-files-off", output: output)
        preferences.fileSearchEnabled = true
        settings.refresh()
        guard files.meaningSwitch.isEnabled, files.meaningSwitch.state == .on else {
            return "with Search files on again, meaning search did not come back"
        }
        return nil
    }

    private static func sizeFailure(_ settings: SettingsController, output: String) -> String? {
        guard let window = settings.window else { return "Settings has no window" }
        let saved = (window.frame, settings.fixedHeight, settings.scroll.scrollerStyle)
        defer {
            settings.fixedHeight = saved.1
            settings.follow(saved.2)
            window.setFrame(saved.0, display: true)
        }
        settings.follow(.legacy)
        let area = (window.screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 1280, height: 760)
        let title = window.frame.height - window.contentLayoutRect.height
        for (name, size) in [
            ("min", window.contentMinSize),
            ("large", NSSize(width: min(1200, area.width), height: min(900, area.height - title))),
        ] {
            window.setContentSize(size)
            settings.windowDidEndLiveResize(
                Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
            window.contentView?.layoutSubtreeIfNeeded()
            settings.scroll.tile()
            guard window.contentLayoutRect.size == size else {
                return "Settings is \(window.contentLayoutRect.size), not \(size)"
            }
            guard settings.content.frame.width <= settings.scroll.contentView.bounds.width + 0.5,
                settings.scroll.horizontalScroller?.isHidden != false
            else { return "Settings scrolls sideways at the \(name) size" }
            shot(settings, "settings-files-\(name)", output: output)
            guard name == "min" else { continue }
            let files = settings.files
            files.logBox.scrollToVisible(files.logBox.bounds)
            shot(settings, "settings-files-ledger-min", output: output)
            files.view.scrollToVisible(NSRect(x: 0, y: 0, width: 1, height: 1))
        }
        return nil
    }

    private static func captureSpeechStates(
        _ settings: SettingsController, speech: ModelStore, output: String
    ) {
        let preferences = Preferences()
        let wasEnabled = preferences.speechEnabled
        let original = speech.state
        preferences.speechEnabled = true
        settings.sidebar.select(.dictation, animated: false)
        for (name, state) in [
            ("not-downloaded", ModelState.notDownloaded), ("downloading", .downloading(fraction: 0.37)),
            ("verifying", .verifying), ("ready", .ready),
            ("failed", .failed(ModelDownloadError.mismatch.localizedDescription)),
        ] {
            speech.showForCheck(state)
            settings.refresh()
            capture(settings.content, "settings-speech-" + name, output: output)
        }
        speech.showForCheck(original)
        preferences.speechEnabled = wasEnabled
        settings.refresh()
        shot(settings, "settings-dictation", output: output)
        settings.sidebar.select(.general, animated: false)
        print("PASS speech settings states")
    }

    private static func checkSettings(
        _ settings: SettingsController, speech: ModelStore, output: String
    ) {
        guard !settings.updateButton.isEnabled, settings.updateButton.window === settings.window,
            settings.updateButton.action == #selector(SPUStandardUpdaterController.checkForUpdates(_:))
        else {
            print(
                "FAIL Check for Updates is enabled while the updater is stopped, or is not Sparkle's action")
            exit(1)
        }
        let suite = "ciel.checks.settings-spotlight"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = CheckSystemState()
        state.symbolicHotKeys = ["64": ["enabled": false]]
        let hotKeys = HotKeys(
            defaults: defaults, registrar: AcceptingRegistrar(), onPress: { _ in }, onChange: {})
        let replaced = SettingsController(
            hotKeys: hotKeys, speech: speech, updater: Updater(),
            spotlight: SpotlightShortcuts { state.symbolicHotKeys }, open: { state.opened.append($0) })
        replaced.sidebar.select(.shortcuts, animated: false)
        replaced.present()
        replaced.recorders[.launcher]?.accept(SpotlightShortcuts.commandSpace)
        guard replaced.spotlightGuide.replacement == .replaced,
            replaced.spotlightGuide.caption.stringValue == "Replaces Spotlight",
            hotKeys.shortcut(for: .launcher) == SpotlightShortcuts.commandSpace
        else {
            print("FAIL Settings did not take ⌘Space from a free Spotlight")
            exit(1)
        }
        capture(replaced.content, "settings-spotlight", output: output)
        replaced.close()
        print("PASS settings update button and Spotlight replacement")
    }

    private static func capturePillStates(output: String) {
        let pill = PillView()
        let words =
            ("Send the quarterly report to Maria and ask her to check the numbers before Friday, then book a room"
            + " for the review with the whole team and share the notes afterwards so everyone knows what"
            + " changed since last quarter and who owns each follow up").split(separator: " ")
        let passes = [
            (120, 0, 2), (170, 2, 5), (220, 5, 10), (270, 10, 17), (320, 17, 25), (370, 25, 33),
            (420, 33, words.count),
        ]
        let stills = [100: "pill-listening", 215: "pill-short", 465: "pill-long"]
        let block = 512.0 / 48_000
        var heard = 0.0
        var frames: [CGImage] = []
        for step in 0...570 {
            let time = Double(step) / 100
            if step == 0 { pill.listen(reduceMotion: false) }
            if let pass = passes.first(where: { $0.0 == step }) {
                pill.text(
                    committed: words[..<pass.1].joined(separator: " "),
                    tentative: words[pass.1..<pass.2].joined(separator: " "))
            }
            if step == 470 { pill.transcribe() }
            if step == 520 { pill.text(committed: words.joined(separator: " "), tentative: "") }
            if step == 530 { pill.hide() }
            while heard + 8 * block <= time {
                pill.hear((0..<8).map { speechLevel(at: heard + Double($0) * block) }, every: block)
                heard += 8 * block
            }
            pill.advance(by: 0.01)
            if step % 4 == 0, let frame = renderPill(pill)?.cgImage { frames.append(frame) }
            guard let name = stills[step] else { continue }
            for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                NSApp.appearance = NSAppearance(named: appearance)
                guard let image = renderPill(pill), checkPill(pill, name, image) else {
                    print("FAIL dictation pill \(name) in \(mode) appearance")
                    exit(1)
                }
                try? image.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: output + "/" + name + "-" + mode + ".png"))
            }
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        guard pill.visibility == 0, writeGIF(frames, delay: 0.04, to: output + "/pill-dictation.gif") else {
            print("FAIL dictation pill animation")
            exit(1)
        }
        print("PASS dictation pill states")
    }

    private static func speechLevel(at time: Double) -> Float {
        guard time < 4.7 else { return 0.003 }
        return Float(
            0.003 + 0.09 * abs(sin(2 * .pi * 2.3 * time)) * (0.55 + 0.45 * sin(2 * .pi * 0.4 * time)))
    }

    private static func checkPill(_ pill: PillView, _ name: String, _ image: NSBitmapImageRep) -> Bool {
        let canvas = PillLayout.canvas
        let waveform = CGRect(
            x: (canvas.width - PillLayout.waveform.width) / 2, y: PillLayout.margin,
            width: PillLayout.waveform.width, height: PillLayout.waveform.height)
        let bars = litFraction(image, in: waveform.insetBy(dx: 4, dy: 2))
        let words = litFraction(image, in: pill.transcriptFrame.insetBy(dx: 4, dy: 2))
        let height = pill.transcriptFrame.height
        switch name {
        case "pill-listening": return bars > 0.02 && !pill.showsTranscript
        case "pill-short":
            return bars > 0.02 && pill.lineCount == 1 && abs(height - 32) < 0.5 && words > 0 && words < 0.25
        default:
            return pill.lineCount > PillLayout.maxLines && abs(height - 64) < 0.5
                && pill.olderLinesFade > 0.95
                && words > 0 && words < 0.25
        }
    }

    private static func litFraction(_ image: NSBitmapImageRep, in rect: CGRect) -> Double {
        let height = PillLayout.canvas.height
        var lit = 0
        var total = 0
        for x in stride(from: Int(rect.minX * 2), to: Int(rect.maxX * 2), by: 2) {
            for y in stride(from: Int((height - rect.maxY) * 2), to: Int((height - rect.minY) * 2), by: 2) {
                total += 1
                if (image.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.5 { lit += 1 }
            }
        }
        return Double(lit) / Double(max(total, 1))
    }

    private static func renderPill(_ pill: PillView) -> NSBitmapImageRep? {
        let size = pill.bounds.size
        guard let layer = pill.layer,
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { return nil }
        let cg = context.cgContext
        cg.scaleBy(x: 2, y: 2)
        cg.setFillColor(Theme.cg(Theme.selection, in: pill))
        cg.fill(CGRect(origin: .zero, size: size))
        layer.render(in: cg)
        return bitmap
    }

    private static func writeGIF(_ images: [CGImage], delay: Double, to path: String) -> Bool {
        guard !images.isEmpty,
            let gif = CGImageDestinationCreateWithURL(
                URL(fileURLWithPath: path) as CFURL, UTType.gif.identifier as CFString, images.count, nil)
        else { return false }
        CGImageDestinationSetProperties(
            gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for image in images {
            CGImageDestinationAddImage(
                gif, image,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
        }
        return CGImageDestinationFinalize(gif)
    }

    private static func captureOnboarding(output: String) {
        let suite = "ciel.checks.onboarding"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = CheckSystemState()
        let hotKeys = HotKeys(
            defaults: defaults, registrar: AcceptingRegistrar(), onPress: { _ in }, onChange: {})
        let onboarding = OnboardingController(
            hotKeys: hotKeys, spotlight: SpotlightShortcuts { state.symbolicHotKeys },
            isTrusted: { state.trusted }, open: { state.opened.append($0) })
        var finished = false
        onboarding.onFinish = { finished = true }
        onboarding.present()
        let frames: [(String, () -> Void)] = [
            ("onboarding-shortcut", {}),
            (
                "onboarding-shortcut-spotlight",
                { onboarding.spotlightGuide.choose(SpotlightShortcuts.commandSpace) }
            ),
            (
                "onboarding-shortcut-ready",
                {
                    state.symbolicHotKeys = ["64": ["enabled": false]]
                    onboarding.tick()
                }
            ),
            ("onboarding-access", { onboarding.show(.access) }),
        ]
        for (name, change) in frames {
            change()
            for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                NSApp.appearance = NSAppearance(named: appearance)
                capture(onboarding.content, name + "-" + mode, output: output)
            }
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        guard hotKeys.shortcut(for: .launcher) == SpotlightShortcuts.commandSpace,
            state.opened == [SpotlightShortcuts.settingsURL]
        else {
            print("FAIL onboarding did not take ⌘Space after Spotlight let go")
            exit(1)
        }
        state.trusted = true
        onboarding.tick()
        guard finished, onboarding.window?.isVisible == false else {
            print("FAIL onboarding did not finish after access was granted")
            exit(1)
        }
        print("PASS onboarding states")
    }

    private static func captureSpotlightSheet(speech: ModelStore, output: String) {
        let suite = "ciel.checks.settings-spotlight"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = CheckSystemState()
        let hotKeys = HotKeys(
            defaults: defaults, registrar: AcceptingRegistrar(), onPress: { _ in }, onChange: {})
        let settings = SettingsController(
            hotKeys: hotKeys, speech: speech, updater: Updater(),
            spotlight: SpotlightShortcuts { state.symbolicHotKeys }, open: { state.opened.append($0) })
        settings.present()
        settings.recorders[.launcher]?.accept(SpotlightShortcuts.commandSpace)
        guard let sheet = settings.window?.attachedSheet?.contentView else {
            print("FAIL Settings did not open the Spotlight guide for ⌘Space")
            exit(1)
        }
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            capture(sheet, "settings-spotlight-guide-" + mode, output: output)
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        state.symbolicHotKeys = ["64": ["enabled": false]]
        settings.spotlightGuide.tick()
        guard hotKeys.shortcut(for: .launcher) == SpotlightShortcuts.commandSpace,
            state.opened == [SpotlightShortcuts.settingsURL], settings.spotlightGuide.held == nil
        else {
            print("FAIL Settings did not take ⌘Space after Spotlight let go")
            exit(1)
        }
        settings.close()
        print("PASS settings Spotlight guide")
    }

    private static func captureDragHint(output: String) {
        let card = DragCard(frame: NSRect(origin: .zero, size: DragCard.size))
        let trail = DragTrail(
            frame: NSRect(x: 0, y: 0, width: DragCard.iconFrame.width, height: DragTrail.height))
        for view in [card, trail] { view.appearance = NSAppearance(named: .darkAqua) }
        guard let cardImage = captureLayer(of: card, "onboarding-drag-card", output: output),
            let trailLayer = trail.layer
        else {
            print("FAIL drag hint card")
            exit(1)
        }
        let icon = DragCard.iconFrame
        let base = DragCard.size.height - icon.maxY
        let size = NSSize(width: DragCard.size.width, height: base + DragTrail.height)
        let count = 36
        let images = (0..<count).compactMap { index -> CGImage? in
            trail.show(at: Double(index) / Double(count))
            guard
                let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                let context = NSGraphicsContext(bitmapImageRep: bitmap)
            else { return nil }
            let cg = context.cgContext
            cg.scaleBy(x: 2, y: 2)
            cg.setFillColor(Theme.cg(Theme.selection, in: card))
            cg.fill(CGRect(origin: .zero, size: size))
            NSGraphicsContext.current = context
            cardImage.draw(in: NSRect(origin: .zero, size: DragCard.size))
            NSGraphicsContext.current = nil
            cg.translateBy(x: icon.minX, y: base)
            trailLayer.render(in: cg)
            return bitmap.cgImage
        }
        guard images.count == count,
            writeGIF(images, delay: DragTrail.cycle / Double(count), to: output + "/onboarding-drag.gif")
        else {
            print("FAIL drag hint GIF")
            exit(1)
        }
        print("PASS drag hint animation")
    }

    private static func captureSpotlightCard(output: String) {
        let card = SpotlightCard(frame: NSRect(origin: .zero, size: SpotlightCard.size))
        card.appearance = NSAppearance(named: .darkAqua)
        card.state = .turnOff(
            action: "Show Spotlight search", shortcut: SpotlightShortcuts.commandSpace.display)
        card.show(at: 0)
        guard captureLayer(of: card, "spotlight-card", output: output) != nil else {
            print("FAIL Spotlight card")
            exit(1)
        }
        let count = 48
        let images = (0..<count).compactMap { index -> CGImage? in
            card.show(at: Double(index) / Double(count))
            guard let frame = renderLayer(of: card),
                let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: frame.pixelsWide, pixelsHigh: frame.pixelsHigh,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                let context = NSGraphicsContext(bitmapImageRep: bitmap)
            else { return nil }
            let cg = context.cgContext
            cg.scaleBy(x: 2, y: 2)
            cg.setFillColor(Theme.cg(Theme.selection, in: card))
            cg.fill(CGRect(origin: .zero, size: SpotlightCard.size))
            NSGraphicsContext.current = context
            frame.draw(in: NSRect(origin: .zero, size: SpotlightCard.size))
            NSGraphicsContext.current = nil
            return bitmap.cgImage
        }
        guard images.count == count,
            writeGIF(images, delay: SpotlightCard.cycle / Double(count), to: output + "/spotlight-card.gif")
        else {
            print("FAIL Spotlight card GIF")
            exit(1)
        }
        card.state = .freed(shortcut: SpotlightShortcuts.commandSpace.display)
        guard captureLayer(of: card, "spotlight-card-freed", output: output) != nil else {
            print("FAIL Spotlight card freed")
            exit(1)
        }
        print("PASS Spotlight card states and untick animation")
    }

    private static func captureFileSearch(_ launcher: LauncherView, output: String) async {
        let home = output + "/file-search"
        let folder = home + "/Documents/Finance"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let names = ["Calc budget 2026.csv", "Calculus notes.pdf"]
        for name in names { FileManager.default.createFile(atPath: folder + "/" + name, contents: Data()) }
        let files = names.map { FileMatch.entry(path: folder + "/" + $0, home: home) }
        let source = CheckFileSource(["calc": files])
        launcher.fileSource = source
        launcher.searchField.stringValue = "calc"
        launcher.updateResults()
        try? await Task.sleep(for: .milliseconds(200))
        guard await source.queries.isEmpty, launcher.results.allSatisfy({ $0.kind != .file }) else {
            print("FAIL file search: the launcher searched files while Search files is off")
            exit(1)
        }
        launcher.setFileSearch(enabled: true)
        let apps = launcher.results
        guard !apps.isEmpty, apps.allSatisfy({ $0.kind != .file }), launcher.fileLine.isHidden else {
            print("FAIL file search: app rows wait on the file search")
            exit(1)
        }
        capture(launcher, "file-search-apps", output: output)
        await waitFor("the file search indicator") { !launcher.fileLine.isHidden }
        capture(launcher, "file-search-searching", output: output)
        let selected = launcher.table.selectedRow
        await source.release()
        await waitFor("the file rows") { launcher.results.count == apps.count + files.count }
        await waitFor("the indicator to go") { launcher.fileLine.isHidden }
        guard Array(launcher.results.prefix(apps.count)) == apps, launcher.table.selectedRow == selected
        else {
            print("FAIL file search: files moved the app rows or the selection")
            exit(1)
        }
        await settleIcons(in: launcher)
        for row in apps.count..<launcher.results.count {
            let cell = launcher.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultCell
            let title = cell?.titleLabel
            let natural = title?.cell?.cellSize.width ?? .infinity
            guard let title, title.frame.width >= natural.rounded(.down) else {
                print("FAIL file search: the name of file row \(row) is cut although the row has room")
                exit(1)
            }
        }
        capture(launcher, "file-search-files", output: output)
        let spending = folder + "/Quarterly spending.xlsx"
        FileManager.default.createFile(atPath: spending, contents: Data())
        let meant = FileMatch.entry(path: spending, home: home)
        launcher.fileSource = CheckFileSource(["calc": files], meanings: ["calc": [meant]], held: false)
        let meaningWas = launcher.meaningEnabled
        launcher.setMeaning(enabled: true)
        launcher.searchFilesAgain()
        await waitFor("the meaning row below its hairline") {
            launcher.results.last == meant
                && (launcher.table.rowView(atRow: launcher.results.count - 1, makeIfNecessary: false)
                    as? ResultRow)?.meaningRule.isHidden == false
        }
        await settleIcons(in: launcher)
        capture(launcher, "file-search-meaning", output: output)
        launcher.setMeaning(enabled: meaningWas)
        launcher.fileSource = CheckFileSource(held: false)
        launcher.folderAccess = { FolderAccess(denied: ["Downloads"]) }
        var allowed = false
        launcher.onAllowAccess = { allowed = true }
        launcher.searchField.stringValue = "calcu"
        launcher.updateResults()
        await waitFor("the folder access note") { launcher.fileLine.stringValue == "No access to Downloads" }
        await waitFor("Allow Access beside the note") {
            !launcher.allowAccessButton.isHidden
                && launcher.allowAccessButton.frame.minX >= launcher.fileLine.frame.maxX
        }
        capture(launcher, "file-search-no-access", output: output)
        _ = launcher.control(
            launcher.searchField, textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        guard allowed else {
            print("FAIL file search: Option-Return beside a result did not allow access")
            exit(1)
        }
        allowed = false
        launcher.searchField.stringValue = "window"
        launcher.updateResults()
        await waitFor("Allow Access below seven or more results") {
            launcher.results.count >= 7 && launcher.fileLine.stringValue == "No access to Downloads"
                && !launcher.allowAccessButton.isHidden
                && launcher.bounds.contains(launcher.allowAccessButton.frame)
        }
        capture(launcher, "file-search-no-access-many", output: output)
        _ = launcher.control(
            launcher.searchField, textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        guard allowed else {
            print("FAIL file search: Option-Return below seven results did not allow access")
            exit(1)
        }
        allowed = false
        launcher.searchField.stringValue = "qzxv"
        launcher.updateResults()
        await waitFor("the Allow Access button") { !launcher.allowAccessButton.isHidden }
        capture(launcher, "file-search-no-matches-access", output: output)
        launcher.allowAccessButton.performClick(nil)
        guard allowed else {
            print("FAIL file search: Allow Access… in the launcher did nothing")
            exit(1)
        }
        launcher.onAllowAccess = nil
        launcher.folderAccess = { FileIndexStore.shared.status.access }
        launcher.setFileSearch(enabled: false)
        print("PASS file search: off makes no query, apps at once, indicator, files below, access note")
    }

    private static func waitFor(_ what: String, _ condition: () -> Bool) async {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while !condition() {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                print("FAIL smoke wait for " + what + " timed out")
                exit(1)
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func settleIcons(in launcher: LauncherView) async {
        launcher.layoutSubtreeIfNeeded()
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while launcher.pendingIconCount > 0 {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                print("FAIL smoke icon loads timed out")
                exit(1)
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @discardableResult
    private static func captureLayer(of view: NSView, _ name: String, output: String) -> NSBitmapImageRep? {
        let bitmap = renderLayer(of: view)
        if let png = bitmap?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: output + "/" + name + ".png"))
        }
        return bitmap
    }

    /// Renders the layer tree, since sublayers drawn outside `draw(_:)` are skipped by `cacheDisplay`, then draws
    /// the subviews over it. `render(in:)` ignores the root layer's geometry flip, which a flipped view's layer
    /// has, so the context carries the flip instead.
    private static func renderLayer(of view: NSView) -> NSBitmapImageRep? {
        guard let layer = view.layer,
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2),
                pixelsHigh: Int(view.bounds.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { return nil }
        let cg = context.cgContext
        cg.scaleBy(x: 2, y: 2)
        cg.saveGState()
        if layer.isGeometryFlipped {
            cg.translateBy(x: 0, y: view.bounds.height)
            cg.scaleBy(x: 1, y: -1)
        }
        layer.render(in: cg)
        cg.restoreGState()
        NSGraphicsContext.current = context
        for subview in view.subviews where !subview.isHidden {
            guard
                let image = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(subview.bounds.width * 2),
                    pixelsHigh: Int(subview.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                    bitsPerPixel: 0)
            else { continue }
            image.size = subview.bounds.size
            subview.cacheDisplay(in: subview.bounds, to: image)
            let frame = subview.frame
            image.draw(
                in: NSRect(
                    x: frame.minX, y: view.isFlipped ? view.bounds.height - frame.maxY : frame.minY,
                    width: frame.width, height: frame.height), from: .zero, operation: .sourceOver,
                fraction: 1,
                respectFlipped: false, hints: nil)
        }
        NSGraphicsContext.current = nil
        return bitmap
    }

    @discardableResult
    private static func capture(_ view: NSView, _ name: String, output: String) -> NSBitmapImageRep? {
        view.layoutSubtreeIfNeeded()
        // WARNING: CI displays run at 1x. Render at 2x, since the docs screenshots come from these captures.
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2),
                pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let png = bitmap.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: output + "/" + name + ".png"))
        }
        return bitmap
    }
}

@MainActor private final class CheckSystemState {
    var symbolicHotKeys: [String: Any]?
    var trusted = false
    var opened: [URL] = []
}

@MainActor struct AcceptingRegistrar: HotKeyRegistrar {
    func register(_ shortcut: Shortcut, handler: @escaping @MainActor (HotKeyEvent) -> Void) throws -> Cleanup
    {
        Cleanup {}
    }
}
