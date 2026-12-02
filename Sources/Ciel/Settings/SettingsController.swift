import AppKit
import CielCore
import ServiceManagement

final class PreferencesWindow: NSWindow {
    var onCancel: (() -> Bool)?
    var onKey: ((NSEvent) -> Bool)?

    override func cancelOperation(_ sender: Any?) {
        guard onCancel?() == true else {
            _ = nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: sender)
            return
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let recorder = firstResponder as? ShortcutRecorder, recorder.recording {
            return recorder.performKeyEquivalent(with: event)
        }
        return onKey?(event) == true || super.performKeyEquivalent(with: event)
    }
}

class PreferencesController: NSWindowController, NSWindowDelegate {
    let hotKeys: HotKeys
    let content: SurfaceView
    let errorLabel = Theme.label("", size: 12, color: Theme.error)
    let scroll: NSScrollView
    private let headerHeight: CGFloat
    private var baseSize: NSSize
    private(set) var recorders: [HotKeyCommand: ShortcutRecorder] = [:]

    init(title: String, size: NSSize, hotKeys: HotKeys, header: NSView? = nil) {
        self.hotKeys = hotKeys
        baseSize = size
        headerHeight = header?.frame.height ?? 0
        content = SurfaceView(frame: NSRect(origin: .zero, size: size))
        scroll = NSScrollView(frame: NSRect(x: 0, y: headerHeight, width: size.width, height: size.height))
        let window = PreferencesWindow(
            contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height + headerHeight),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.appearance = NSAppearance(named: .darkAqua)
        window.delegate = self
        content.wantsLayer = true
        content.refreshSurface()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = content
        if let header {
            let frame = SurfaceView(
                frame: NSRect(x: 0, y: 0, width: size.width, height: size.height + headerHeight))
            header.frame = NSRect(x: 0, y: 0, width: size.width, height: headerHeight)
            header.autoresizingMask = [.width, .maxYMargin]
            scroll.autoresizingMask = [.width, .height]
            frame.addSubview(header)
            frame.addSubview(scroll)
            window.contentView = frame
        } else {
            window.contentView = scroll
        }
        errorLabel.frame = NSRect(x: 24, y: size.height - 6, width: size.width - 48, height: 40)
        errorLabel.maximumNumberOfLines = 2
        errorLabel.isHidden = true
        content.addSubview(errorLabel)
        window.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    static func group(_ frame: NSRect, in parent: NSView) -> FlippedView {
        let view = SurfaceView(frame: frame)
        view.isGroup = true
        view.refreshSurface()
        parent.addSubview(view)
        return view
    }
    static func status() -> NSTextField {
        let label = Theme.label("", size: 12, color: Theme.secondary)
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.alignment = .right
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
    static func rows(_ rows: [(String, [NSView])], at y: CGFloat, in parent: NSView) -> NSView {
        self.rows(rows.map { (Theme.label($0, size: 14) as NSView, $1) }, at: y, in: parent)
    }
    static func rows(
        _ rows: [(NSView, [NSView])], at y: CGFloat, width: CGFloat = 440, in parent: NSView
    ) -> NSView {
        let box = group(
            NSRect(x: 20, y: y, width: width, height: CGFloat(rows.count) * Theme.rowHeight), in: parent)
        for (index, (label, controls)) in rows.enumerated() {
            let top = CGFloat(index) * Theme.rowHeight
            if index > 0 {
                box.addSubview(Divider(frame: NSRect(x: 16, y: top, width: width - 32, height: 1)))
            }
            let stack = NSStackView(views: controls)
            stack.spacing = 8
            stack.setHuggingPriority(.defaultHigh, for: .horizontal)
            for view in [label, stack] {
                view.translatesAutoresizingMaskIntoConstraints = false
                box.addSubview(view)
                view.centerYAnchor.constraint(equalTo: box.topAnchor, constant: top + Theme.rowHeight / 2)
                    .isActive = true
            }
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16),
                stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -16),
                stack.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 12),
            ])
        }
        return box
    }
    @discardableResult
    func footer(_ title: String, _ action: Selector, top: CGFloat, in parent: NSView) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.font = .systemFont(ofSize: 12)
        button.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: parent.topAnchor, constant: top),
            button.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -20),
        ])
        return button
    }
    func label(
        _ title: String, x: CGFloat = 16, y: CGFloat, width: CGFloat = 246,
        size: CGFloat = 14, color: NSColor = Theme.text, in parent: NSView
    ) {
        let view = Theme.label(title, size: size, color: color)
        view.frame = NSRect(x: x, y: y, width: width, height: 21)
        parent.addSubview(view)
    }
    func recorder(
        _ command: HotKeyCommand, label: String, style: ShortcutRecorder.Type = ShortcutRecorder.self
    ) -> ShortcutRecorder {
        let recorder = style.init(shortcut: hotKeys.shortcut(for: command), onRecord: { _ in })
        wire(recorder, command, label: label)
        return recorder
    }
    func wire(_ recorder: ShortcutRecorder, _ command: HotKeyCommand, label: String) {
        recorder.onBegin = { [weak self, weak recorder] in
            self?.hotKeys.recordingHandler = { [weak recorder] shortcut in recorder?.accept(shortcut) }
        }
        recorder.onEnd = { [weak self] in self?.hotKeys.recordingHandler = nil }
        recorder.onRecord = { [weak self, weak recorder] shortcut in
            guard let self else { return }
            do {
                try self.hotKeys.update(command, to: shortcut)
                recorder?.shortcut = shortcut
                self.showMessage("")
            } catch { self.showMessage(error.localizedDescription) }
        }
        recorder.setAccessibilityLabel(label)
        if command == .launcher {
            recorder.toolTip = "Click to change the launcher shortcut. Press Escape to cancel."
        }
        recorders[command] = recorder
    }
    func showMessage(_ message: String) {
        errorLabel.stringValue = message
        errorLabel.isHidden = message.isEmpty
        guard let window else { return }
        let height = baseSize.height + (message.isEmpty ? 0 : 48)
        content.setFrameSize(NSSize(width: baseSize.width, height: height))
        var frame = window.frame
        let size = fittedSize(in: nil)
        frame.origin.y = frame.maxY - size.height
        frame.size = size
        window.setFrame(fitted(frame, in: (window.screen ?? NSScreen.main)?.visibleFrame), display: true)
        if !message.isEmpty { errorLabel.scrollToVisible(errorLabel.bounds) }
    }
    func resize(toHeight height: CGFloat) {
        baseSize.height = height
        errorLabel.frame.origin.y = height - 6
        showMessage(errorLabel.stringValue)
    }
    func refresh() {
        for (command, recorder) in recorders where !recorder.recording {
            recorder.shortcut = hotKeys.shortcut(for: command)
        }
    }
    func present(on screen: NSScreen) {
        if let window, !(window.isVisible && window.screen?.frame == screen.frame) {
            let area = screen.visibleFrame
            window.setFrame(Self.centered(fittedSize(in: area), in: area), display: false)
        }
        present()
    }
    func fittedSize(in area: NSRect?) -> NSSize {
        let shown = NSRect(
            x: 0, y: 0, width: content.bounds.width, height: content.bounds.height + headerHeight)
        let full = window?.frameRect(forContentRect: shown).size ?? shown.size
        return NSSize(width: full.width, height: min(full.height, area?.height ?? full.height))
    }
    func fitted(_ frame: NSRect, in area: NSRect?) -> NSRect {
        guard let area else { return frame }
        var fitted = frame
        fitted.size = fittedSize(in: area)
        fitted.origin.y = min(max(frame.maxY - fitted.height, area.minY), area.maxY - fitted.height)
        return fitted
    }
    static func centered(_ size: NSSize, in area: NSRect) -> NSRect {
        NSRect(
            x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(),
            width: size.width, height: size.height)
    }
    func present() {
        refresh()
        if let window {
            let area = (window.screen ?? NSScreen.main)?.visibleFrame
            window.setFrame(fitted(window.frame, in: area), display: false)
        }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    func windowDidBecomeKey(_ notification: Notification) { refresh() }
    func windowDidResignKey(_ notification: Notification) { window?.makeFirstResponder(nil) }
    func windowWillClose(_ notification: Notification) { window?.makeFirstResponder(nil) }
}

final class SettingsController: PreferencesController {
    static let controlWidth: CGFloat = 120
    static let width: CGFloat = 600
    let tabs: SettingsTabs
    let general = FlippedView(frame: NSRect(x: 60, y: 0, width: 480, height: 400))
    let dictation = FlippedView(frame: NSRect(x: 60, y: 0, width: 480, height: 200))
    let files: FilesPane
    let permissionLabel = SettingsController.status()
    let permissionButton = NSButton(title: "Allow Access…", target: nil, action: nil)
    let login = MonochromeSwitch(frame: .zero)
    let animations = MonochromeSwitch(frame: .zero)
    let menuBarIcon = MonochromeSwitch(frame: .zero)
    let updateChecks = MonochromeSwitch(frame: .zero)
    let speechSwitch = MonochromeSwitch(frame: .zero)
    let modelStatus = SettingsController.status()
    let modelButton = NSButton(title: "", target: nil, action: nil)
    let guideButton = NSButton(title: "Keyboard Guide…", target: nil, action: nil)
    let aboutButton = NSButton(title: "About Ciel…", target: nil, action: nil)
    let updateButton: NSButton
    let dictationRecorder: ShortcutRecorder
    private var canCheckObservation: NSKeyValueObservation?
    let speech: ModelStore
    let meaning: ModelStore
    private let updater: Updater
    let spotlightGuide: SpotlightGuide
    private let spotlightSheet = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 480, height: 222), styleMask: [.titled], backing: .buffered,
        defer: true)
    private var poll: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var showsAccessMessage = false
    private var heights: [CGFloat] = [0, 0, 0]
    var onGuide: (() -> Void)?
    var onAbout: (() -> Void)?
    var onMenuBarIconChange: (() -> Void)?
    var onSpeechChange: (() -> Void)?
    var onFileSearchChange: (() -> Void)?
    var onMeaningChange: (() -> Void)?
    private let fileStore: FileIndexStore

    init(
        hotKeys: HotKeys, speech: ModelStore, meaning: ModelStore = ModelStore(model: .embeddingGemma2),
        updater: Updater, spotlight: SpotlightShortcuts = .system, fileStore: FileIndexStore = .shared,
        preferences: Preferences = Preferences(), history: SearchHistory = .shared,
        open: @escaping @MainActor (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
    ) {
        self.speech = speech
        self.meaning = meaning
        self.fileStore = fileStore
        self.updater = updater
        files = FilesPane(
            store: fileStore, meaning: meaning, preferences: preferences, history: history, open: open)
        spotlightGuide = SpotlightGuide(hotKeys: hotKeys, spotlight: spotlight, open: open)
        dictationRecorder = ShortcutRecorder(shortcut: hotKeys.shortcut(for: .dictation), onRecord: { _ in })
        updateButton = updater.checkButton()
        let tabs = SettingsTabs(["General", "Files", "Dictation"], width: Self.width)
        self.tabs = tabs
        super.init(
            title: "Ciel Settings", size: NSSize(width: Self.width, height: 400), hotKeys: hotKeys,
            header: tabs)
        spotlightGuide.owner = self
        for (toggle, name, action) in [
            (login, "Launch at login", #selector(toggleLogin)),
            (animations, "Animations", #selector(toggleAnimations)),
            (menuBarIcon, "Show menu bar icon", #selector(toggleMenuBarIcon)),
            (updateChecks, "Automatically check for updates", #selector(toggleUpdateChecks)),
            (speechSwitch, "Speech to text", #selector(toggleSpeech)),
        ] {
            toggle.target = self
            toggle.action = action
            toggle.setAccessibilityLabel(name)
        }
        menuBarIcon.toolTip = "You can still open Settings from the launcher with Command–Comma."
        for (button, action) in [
            (permissionButton, #selector(requestPermission)), (modelButton, #selector(modelAction)),
            (guideButton, #selector(openGuide)), (aboutButton, #selector(openAbout)),
        ] {
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 12)
            button.target = self
            button.action = action
        }
        files.modelButton.target = self
        files.modelButton.action = #selector(meaningAction)
        files.onChange = { [weak self] in
            self?.onFileSearchChange?()
            self?.markFiles()
        }
        files.onMeaningChange = { [weak self] in self?.onMeaningChange?() }
        files.onHeightChange = { [weak self] in self?.fit() }
        wire(dictationRecorder, .dictation, label: "Dictation shortcut")
        dictationRecorder.acceptsModifierKey = true
        let launcher = recorder(.launcher, label: "Launcher shortcut", style: MenuRecorder.self)
        launcher.onRecord = { [weak self] shortcut in self?.spotlightGuide.choose(shortcut) }
        for control in [launcher, dictationRecorder, permissionButton, modelButton] {
            control.widthAnchor.constraint(equalToConstant: Self.controlWidth).isActive = true
        }
        let room = Self.lineEdge - Self.controlEdge - Self.controlWidth - 8
        modelStatus.alignment = .left
        modelStatus.lineBreakMode = .byTruncatingTail
        let slot = modelStatus.widthAnchor.constraint(equalToConstant: room)
        slot.priority = .init(999)
        slot.isActive = true
        canCheckObservation = updater.observeCanCheck { [weak self] can in
            self?.updateButton.isEnabled = can
        }
        for pane in [general, files.view, dictation] { content.addSubview(pane) }
        heights = [layoutGeneral(launcher), 0, layoutDictation()]
        general.setFrameSize(NSSize(width: 480, height: heights[0]))
        dictation.setFrameSize(NSSize(width: 480, height: heights[2]))
        buildSpotlightSheet()
        tabs.onSelect = { [weak self] index in self?.show(index) }
        if let window = window as? PreferencesWindow {
            window.onKey = { [weak self] event in self?.key(event) == true }
            window.onCancel = { [weak self] in self?.files.hideTip() == true }
        }
        show(0)
        refresh()
        window?.center()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func openGuide() { onGuide?() }
    @objc private func openAbout() { onAbout?() }

    private func layoutGeneral(_ launcher: ShortcutRecorder) -> CGFloat {
        var y: CGFloat = 20
        column("Launcher shortcut", [launcher, spotlightGuide.caption], at: &y, in: general)
        rule(at: &y, in: general)
        column("General", [switchLine(login, "Launch at login")], at: &y, in: general)
        column("", [switchLine(animations, "Animations")], at: &y, in: general)
        column("", [switchLine(menuBarIcon, "Show menu bar icon")], at: &y, in: general)
        column("", [switchLine(updateChecks, "Automatically check for updates")], at: &y, in: general)
        column("", [updateButton], at: &y, in: general)
        rule(at: &y, in: general)
        column("Accessibility", [permissionLabel, permissionButton], at: &y, in: general)
        place(guideButton, x: 20, top: y + 20, in: general)
        place(aboutButton, right: 460, top: y + 20, in: general)
        let version = Theme.label(AppIdentity.version(), size: 11, color: Theme.secondary)
        version.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        version.alignment = .center
        place(version, in: general)
        version.setContentCompressionResistancePriority(.init(700), for: .horizontal)
        let centered = version.centerXAnchor.constraint(equalTo: general.centerXAnchor)
        centered.priority = .defaultLow
        NSLayoutConstraint.activate([
            centered,
            version.centerYAnchor.constraint(equalTo: aboutButton.centerYAnchor),
            version.leadingAnchor.constraint(greaterThanOrEqualTo: guideButton.trailingAnchor, constant: 8),
            version.trailingAnchor.constraint(lessThanOrEqualTo: aboutButton.leadingAnchor, constant: -8),
        ])
        return y + 61
    }

    private func layoutDictation() -> CGFloat {
        var y: CGFloat = 20
        column("Dictation", [switchLine(speechSwitch, "Speech to text")], at: &y, in: dictation)
        column("Shortcut", [dictationRecorder], at: &y, in: dictation)
        column("Speech model", [modelStatus, modelButton], at: &y, in: dictation)
        return y + 20
    }

    private func key(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
            let digit = event.charactersIgnoringModifiers.flatMap(Int.init),
            (1...tabs.tabs.count).contains(digit)
        else { return false }
        tabs.select(digit - 1, animated: false)
        return true
    }

    private func show(_ index: Int) {
        for (offset, pane) in [general, files.view, dictation].enumerated() {
            pane.isHidden = offset != index
        }
        files.hideTip()
        ticker?.cancel()
        ticker = nil
        if index == 1 {
            files.refresh()
            tick()
        }
        fit()
    }

    private func fit() {
        let index = tabs.selected
        resize(toHeight: index == 1 ? files.view.frame.height : heights[index])
    }

    private func tick() {
        guard ticker == nil, tabs.selected == 1, window?.isVisible == true else { return }
        ticker = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                files.refresh()
                markFiles()
            }
        }
    }

    private func markFiles() {
        let access = files.preferences.fileSettings.access
        tabs.mark(1, FilesPane.banner(access, status: fileStore.status) != nil, name: "Files")
    }

    private func buildSpotlightSheet() {
        let sheet = SurfaceView(frame: .zero)
        spotlightSheet.appearance = NSAppearance(named: .darkAqua)
        spotlightSheet.contentView = sheet
        spotlightGuide.heading.frame = NSRect(x: 36, y: 24, width: 408, height: 26)
        sheet.addSubview(spotlightGuide.heading)
        let guideRows = Self.rows([("Replace Spotlight", spotlightGuide.row())], at: 66, in: sheet)
        spotlightGuide.note.frame = NSRect(x: 36, y: guideRows.frame.maxY + 12, width: 408, height: 32)
        sheet.addSubview(spotlightGuide.note)
        footer("Cancel", #selector(cancelSpotlight), top: 170, in: sheet).keyEquivalent = "\u{1b}"
    }

    private func showSpotlightSheet() {
        if spotlightGuide.held != nil, poll == nil, let window, window.isVisible {
            window.beginSheet(spotlightSheet)
            poll = Task { [weak self] in
                while true {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self, !Task.isCancelled else { return }
                    spotlightGuide.tick()
                }
            }
        } else if spotlightGuide.held == nil, let poll {
            poll.cancel()
            self.poll = nil
            window?.endSheet(spotlightSheet)
        }
    }

    @objc func cancelSpotlight() {
        guard let held = spotlightGuide.held, let kept = hotKeys.shortcut(for: .launcher) else { return }
        spotlightGuide.dismiss()
        showMessage("Kept \(kept.display). \(held.display) is still used by Spotlight.")
        refresh()
    }

    override func windowWillClose(_ notification: Notification) {
        super.windowWillClose(notification)
        ticker?.cancel()
        ticker = nil
        files.hideTip()
        spotlightGuide.dismiss()
        refresh()
    }

    override func refresh() {
        hotKeys.retryUnregistered()
        super.refresh()
        spotlightGuide.refresh()
        showSpotlightSheet()
        let waiting = hotKeys.shortcut(for: .dictation) != nil && !hotKeys.isLive(.dictation)
        if waiting != showsAccessMessage {
            showsAccessMessage = waiting
            showMessage(waiting ? HotKeyError.needsAccess.localizedDescription : "")
        }
        let trusted = WindowController.isTrusted
        permissionLabel.stringValue = trusted ? "Allowed" : "Not allowed"
        permissionLabel.textColor = trusted ? Theme.success : Theme.secondary
        permissionButton.isHidden = trusted
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        animations.state = Preferences().animations ? .on : .off
        menuBarIcon.state = Preferences().showMenuBarIcon ? .on : .off
        updateChecks.state = updater.automaticallyChecks ? .on : .off
        let speechEnabled = Preferences().speechEnabled
        speechSwitch.state = speechEnabled ? .on : .off
        dictationRecorder.isEnabled = speechEnabled
        let status = speech.state.status
        modelStatus.stringValue = status.text
        modelStatus.toolTip = status.text
        modelStatus.textColor =
            switch status.tone {
            case .quiet: Theme.secondary
            case .ready: Theme.success
            case .error: Theme.error
            }
        modelButton.title = status.action.rawValue
        modelButton.isEnabled = status.actionEnabled
        modelButton.setAccessibilityLabel("\(modelButton.title) speech model")
        files.refresh()
        markFiles()
        tick()
    }
    @objc private func meaningAction() {
        switch meaning.state.status.action {
        case .download: meaning.download()
        case .cancel: meaning.cancel()
        case .remove:
            meaning.remove()
            files.preferences.meaningSearchEnabled = false
            onMeaningChange?()
        }
        files.refresh()
    }
    @objc private func toggleSpeech() {
        Preferences().speechEnabled = speechSwitch.state == .on
        if speechSwitch.state == .on {
            do {
                try hotKeys.assignIfUnset(.dictation, to: .modifier(.rightCommand))
            } catch { showMessage(error.localizedDescription) }
        }
        onSpeechChange?()
        refresh()
    }
    @objc private func modelAction() {
        switch speech.state.status.action {
        case .download: speech.download()
        case .cancel: speech.cancel()
        case .remove: speech.remove()
        }
    }
    @objc private func requestPermission() { WindowController.requestPermission() }
    @objc private func toggleAnimations() { Preferences().animations = animations.state == .on }
    @objc private func toggleMenuBarIcon() {
        Preferences().showMenuBarIcon = menuBarIcon.state == .on
        onMenuBarIconChange?()
    }
    @objc private func toggleUpdateChecks() { updater.automaticallyChecks = updateChecks.state == .on }
    @objc private func toggleLogin() {
        do {
            if login.state == .on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            if SMAppService.mainApp.status == .requiresApproval {
                showMessage("Approve Ciel in System Settings → General → Login Items.")
                SMAppService.openSystemSettingsLoginItems()
            } else {
                showMessage("")
            }
        } catch { showMessage(error.localizedDescription) }
        refresh()
    }
}

final class WindowShortcutsController: PreferencesController {
    init(hotKeys: HotKeys) {
        super.init(title: "Window Shortcuts", size: NSSize(width: 480, height: 452), hotKeys: hotKeys)
        let scroll = NSScrollView(frame: NSRect(x: 20, y: 20, width: 440, height: 412))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        let list = FlippedView(
            frame: NSRect(x: 0, y: 0, width: 426, height: CGFloat(WindowAction.allCases.count) * 44))
        for (index, action) in WindowAction.allCases.enumerated() {
            let y = CGFloat(index) * 44
            label(action.title, x: 8, y: y + 12, width: 250, size: 13, in: list)
            let recorder = self.recorder(.window(action), label: action.title + " shortcut")
            recorder.frame = NSRect(x: 270, y: y + 6, width: 148, height: 32)
            list.addSubview(recorder)
        }
        scroll.documentView = list
        content.addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError() }
}
