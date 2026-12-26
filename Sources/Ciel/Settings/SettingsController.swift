import AppKit
import Carbon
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

final class ReflowView: SurfaceView {
    var onResize: (() -> Void)?
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        onResize?()
    }
}

class PreferencesController: NSWindowController, NSWindowDelegate {
    let hotKeys: HotKeys
    let content: SurfaceView
    let errorLabel = Theme.label("", size: 12, color: Theme.text)
    let scroll: NSScrollView
    var fixedHeight: CGFloat?
    var announce: @MainActor (String) -> Void = { NSAccessibility.announce($0) }
    private(set) var messageAnchor: NSView?
    private(set) var sidebarWidth: CGFloat
    private let rail: SettingsSidebar?
    private var reflowing = false
    private(set) var baseSize: NSSize
    private(set) var recorders: [HotKeyCommand: ShortcutRecorder] = [:]
    private var screenObserver: Cleanup?
    private var scrollerObserver: Cleanup?
    let resizable: Bool
    static let minWidth: CGFloat = 480
    static let minHeight: CGFloat = 400

    init(title: String, size: NSSize, hotKeys: HotKeys, sidebar: SettingsSidebar? = nil) {
        self.hotKeys = hotKeys
        baseSize = size
        rail = sidebar
        sidebarWidth = sidebar?.frame.width ?? 0
        resizable = sidebar != nil
        content = SurfaceView(frame: NSRect(origin: .zero, size: size))
        scroll = NSScrollView(frame: NSRect(x: sidebarWidth, y: 0, width: size.width, height: size.height))
        let window = PreferencesWindow(
            contentRect: NSRect(x: 0, y: 0, width: sidebarWidth + size.width, height: size.height),
            styleMask: sidebar == nil ? [.titled, .closable] : [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenNone)
        super.init(window: window)
        window.appearance = NSAppearance(named: .darkAqua)
        window.delegate = self
        content.wantsLayer = true
        content.refreshSurface()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = sidebar == nil
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = content
        if let sidebar {
            let frame = ReflowView(
                frame: NSRect(x: 0, y: 0, width: sidebarWidth + size.width, height: size.height))
            sidebar.frame = NSRect(x: 0, y: 0, width: sidebarWidth, height: size.height)
            frame.addSubview(sidebar)
            frame.addSubview(scroll)
            window.contentView = frame
        } else {
            window.contentView = scroll
        }
        (window.contentView as? ReflowView)?.onResize = { [weak self] in self?.layoutFrame() }
        errorLabel.lineBreakMode = .byWordWrapping
        errorLabel.maximumNumberOfLines = 2
        errorLabel.isHidden = true
        content.addSubview(errorLabel)
        window.center()
        screenObserver = NotificationCenter.default.observe(
            NSApplication.didChangeScreenParametersNotification
        ) {
            [weak self] in self?.refit()
        }
        scrollerObserver = NotificationCenter.default.observe(
            NSScroller.preferredScrollerStyleDidChangeNotification
        ) {
            [weak self] in self?.follow(NSScroller.preferredScrollerStyle)
        }
        limit()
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
        label.font = Theme.mono(12)
        label.alignment = .right
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
    static func rows(_ rows: [(String, [NSView])], at y: CGFloat, in parent: NSView) -> RowGroup {
        self.rows(rows.map { (Theme.label($0, size: 14) as NSView, $1) }, at: y, in: parent)
    }
    static func rows(
        _ rows: [(NSView, [NSView])], at y: CGFloat, width: CGFloat = 440, in parent: NSView
    ) -> RowGroup {
        let box = RowGroup(rows, width: width)
        box.frame.origin = NSPoint(x: 20, y: y)
        parent.addSubview(box)
        return box
    }
    @discardableResult
    func footer(_ title: String, _ action: Selector, top: CGFloat, in parent: NSView) -> NSButton {
        let button = TextButton.link(title, target: self, action: action)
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
            } catch { self.showMessage(error.localizedDescription, below: recorder) }
        }
        recorder.setAccessibilityLabel(label)
        if command == .launcher {
            recorder.toolTip = "Click to change the launcher shortcut. Press Escape to cancel."
        }
        recorders[command] = recorder
    }
    func showMessage(_ message: String, below anchor: NSView? = nil) {
        messageAnchor = message.isEmpty ? nil : anchor
        errorLabel.stringValue = message
        errorLabel.isHidden = message.isEmpty
        layoutMessage()
        if !message.isEmpty { announce(message) }
    }
    func layoutMessage() {
        if errorLabel.superview !== content { content.addSubview(errorLabel) }
        errorLabel.alignment = .natural
        errorLabel.frame = NSRect(x: 24, y: baseSize.height - 6, width: baseSize.width - 48, height: 40)
        let message = errorLabel.stringValue
        content.setFrameSize(
            NSSize(width: baseSize.width, height: baseSize.height + (message.isEmpty ? 0 : 48)))
        fitWindow()
        if !message.isEmpty { errorLabel.scrollToVisible(errorLabel.bounds) }
    }
    var gutter: CGFloat {
        scroll.scrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }
    func follow(_ style: NSScroller.Style) {
        scroll.scrollerStyle = style
        limit()
        layoutFrame()
        fitWindow()
    }
    func limit() {
        guard resizable, let window else { return }
        window.contentMinSize = NSSize(width: Self.minWidth, height: Self.minHeight)
        window.contentMaxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    }
    func layoutFrame(force: Bool = false) {
        guard let rail, let frame = window?.contentView else { return }
        let bounds = frame.bounds
        sidebarWidth = SettingsSidebar.width(for: bounds.width)
        rail.frame = NSRect(x: 0, y: 0, width: sidebarWidth, height: bounds.height)
        scroll.frame = NSRect(
            x: sidebarWidth, y: 0, width: max(bounds.width - sidebarWidth, 0), height: bounds.height)
        let width = max(scroll.frame.width - gutter, 0)
        guard force || width != baseSize.width, !reflowing else { return }
        baseSize.width = width
        reflowing = true
        reflow(width: width)
        layoutMessage()
        reflowing = false
    }
    func reflow(width: CGFloat) {}
    func fitWindow() {
        guard let window, !window.inLiveResize, !reflowing else { return }
        var frame = window.frame
        let size = fittedSize(in: nil)
        frame.origin.y = frame.maxY - size.height
        frame.size = size
        window.setFrame(fitted(frame, in: (window.screen ?? NSScreen.main)?.visibleFrame), display: true)
    }
    func refit(in area: NSRect? = nil) {
        guard let window, let area = area ?? (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let frame = fitted(window.frame, in: area)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }
    func resize(toHeight height: CGFloat) {
        baseSize.height = height
        layoutMessage()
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
        let width =
            resizable
            ? window.map { $0.contentRect(forFrameRect: $0.frame).width } ?? sidebarWidth + baseSize.width
            : sidebarWidth + content.bounds.width + gutter
        let shown = NSRect(x: 0, y: 0, width: width, height: fixedHeight ?? content.bounds.height)
        let full = window?.frameRect(forContentRect: shown).size ?? shown.size
        return NSSize(
            width: min(full.width, area?.width ?? full.width),
            height: min(full.height, area?.height ?? full.height))
    }
    func fitted(_ frame: NSRect, in area: NSRect?) -> NSRect {
        guard let area else { return frame }
        var fitted = frame
        fitted.size = fittedSize(in: area)
        fitted.origin.x = min(max(frame.minX, area.minX), area.maxX - fitted.width)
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
    func windowDidChangeScreen(_ notification: Notification) { refit() }
    func windowDidEndLiveResize(_ notification: Notification) {
        if let window { keepHeight(of: window.frame) }
    }
    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        keepHeight(of: newFrame)
        return true
    }
    private func keepHeight(of frame: NSRect) {
        guard resizable, let window else { return }
        fixedHeight = window.contentRect(forFrameRect: frame).height
    }
    func windowDidResignKey(_ notification: Notification) { window?.makeFirstResponder(nil) }
    func windowWillClose(_ notification: Notification) { window?.makeFirstResponder(nil) }
}

final class SettingsController: PreferencesController {
    static let controlWidth: CGFloat = 120
    static let width: CGFloat = 584
    static let sectionTop: CGFloat = 88
    static let height: CGFloat = 660
    static let groupWidth: CGFloat = 560
    let sidebar: SettingsSidebar
    let sectionTitle = Theme.title("", size: 36)
    let general = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: 400))
    let shortcuts = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: 400))
    let dictation = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: 200))
    let files: FilesPane
    let permissionLabel = SettingsController.status()
    let permissionButton = TextButton.link("Allow Access…")
    let login = MonochromeSwitch(frame: .zero)
    let animations = MonochromeSwitch(frame: .zero)
    let menuBarIcon = MonochromeSwitch(frame: .zero)
    let updateChecks = MonochromeSwitch(frame: .zero)
    let speechSwitch = MonochromeSwitch(frame: .zero)
    let modelStatus = SettingsController.status()
    let modelButton = TextButton.link("")
    let guideButton = TextButton.link("Keyboard Guide…")
    let aboutButton = TextButton.link("About Ciel…")
    let updateButton: NSButton
    private(set) var margin: CGFloat = 32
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
    private var heights: [SettingsSection: CGFloat] = [:]
    private var shownSection: SettingsSection?
    private var blocks: [SettingsSection: [NSView]] = [:]
    var isKey: (@MainActor () -> Bool)?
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
        let sidebar = SettingsSidebar(height: Self.height)
        self.sidebar = sidebar
        super.init(
            title: "Ciel Settings", size: NSSize(width: Self.width, height: Self.height), hotKeys: hotKeys,
            sidebar: sidebar)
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
        for control in [launcher, dictationRecorder, modelButton] {
            control.widthAnchor.constraint(equalToConstant: Self.controlWidth).isActive = true
        }
        modelButton.alignment = .right
        modelStatus.lineBreakMode = .byTruncatingTail
        spotlightGuide.caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        canCheckObservation = updater.observeCanCheck { [weak self] can in
            self?.updateButton.isEnabled = can
        }
        content.addSubview(sectionTitle)
        for section in SettingsSection.allCases {
            pane(section).frame.origin.y = Self.sectionTop
            content.addSubview(pane(section))
        }
        layoutShortcuts(launcher)
        layoutGeneral()
        layoutDictation()
        for section in blocks.keys { heights[section] = arrange(section) }
        fixedHeight = Self.height
        buildSpotlightSheet()
        sidebar.onSelect = { [weak self] section, fades in self?.show(section, fades: fades) }
        if let window = window as? PreferencesWindow {
            window.onKey = { [weak self] event in self?.key(event) == true }
            window.onCancel = { [weak self] in self?.files.hideTip() == true }
        }
        hotKeys.claim = { [weak self] shortcut in
            guard let self else { return false }
            return claims(shortcut, whileKey: isKey?() ?? (window?.isKeyWindow == true))
        }
        layoutFrame(force: true)
        show(.general, fades: false)
        refresh()
        window?.center()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func openGuide() { onGuide?() }
    @objc private func openAbout() { onAbout?() }

    private func layoutShortcuts(_ launcher: ShortcutRecorder) {
        let actions = WindowAction.allCases.map { action in
            let recorder = self.recorder(.window(action), label: action.title + " shortcut")
            recorder.widthAnchor.constraint(equalToConstant: Self.controlWidth).isActive = true
            return (Theme.label(action.title, size: 14) as NSView, [recorder as NSView])
        }
        let launcherRow: (NSView, [NSView]) = (
            Theme.label("Launcher shortcut", size: 14), [spotlightGuide.caption, launcher]
        )
        blocks[.shortcuts] = [
            Self.rows([launcherRow], at: 0, width: Self.groupWidth, in: shortcuts),
            Self.rows(actions, at: 0, width: Self.groupWidth, in: shortcuts),
        ]
    }

    private func layoutGeneral() {
        let switches = [
            (login, "Launch at login"), (animations, "Animations"), (menuBarIcon, "Show menu bar icon"),
            (updateChecks, "Automatically check for updates"),
        ].map { toggle, name in (Self.switchLabel(toggle, name) as NSView, [toggle as NSView]) }
        let version = Self.status()
        version.stringValue = AppIdentity.number()
        version.toolTip = AppIdentity.version()
        let lines: [(String, [NSView])] = [
            ("Updates", [updateButton]), ("Accessibility", [permissionLabel, permissionButton]),
            ("Keyboard", [guideButton]), ("Version", [version]), ("Ciel", [aboutButton]),
        ]
        let named = lines.map { name, controls in (Theme.label(name, size: 14) as NSView, controls) }
        blocks[.general] = [Self.rows(switches + named, at: 0, width: Self.groupWidth, in: general)]
    }

    private func layoutDictation() {
        let lines: [(NSView, [NSView])] = [
            (Self.switchLabel(speechSwitch, "Speech to text"), [speechSwitch]),
            (Theme.label("Shortcut", size: 14), [dictationRecorder]),
            (Theme.label("Speech model", size: 14), [modelStatus, modelButton]),
        ]
        blocks[.dictation] = [Self.rows(lines, at: 0, width: Self.groupWidth, in: dictation)]
    }

    @discardableResult
    private func arrange(_ section: SettingsSection, growing row: NSView? = nil, by extra: CGFloat = 0)
        -> CGFloat
    {
        var y: CGFloat = 0
        for block in blocks[section, default: []] {
            (block as? RowGroup)?.stack(growing: row, by: extra)
            block.frame.origin = NSPoint(x: margin, y: y)
            y = block.frame.maxY + 32
        }
        pane(section).setFrameSize(NSSize(width: baseSize.width, height: y))
        return y
    }

    override func reflow(width: CGFloat) {
        let compact = sidebarWidth < SettingsSidebar.wide
        margin = compact ? 24 : 32
        let column = min(Self.groupWidth, max(width - margin * 2, 0))
        sectionTitle.font = Theme.voice(compact ? 30 : 36)
        sectionTitle.frame = NSRect(x: margin, y: 24, width: max(width - margin * 2, 0), height: 48)
        for case let group as RowGroup in blocks.values.joined() { group.reflow(width: column) }
        files.layout(width: width, margin: margin)
        for section in blocks.keys { heights[section] = arrange(section) }
        fit()
    }

    static func section(for shortcut: Shortcut) -> SettingsSection? {
        guard shortcut.modifiers == UInt32(cmdKey) else { return nil }
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4].map { UInt32($0) }
        return digits.firstIndex(of: shortcut.keyCode).flatMap { SettingsSection(rawValue: $0) }
    }

    private func key(_ event: NSEvent) -> Bool {
        guard let shortcut = Shortcut.from(event), let section = Self.section(for: shortcut) else {
            return false
        }
        navigate(to: section)
        return true
    }

    func claims(_ shortcut: Shortcut, whileKey isKey: Bool) -> Bool {
        guard isKey, let section = Self.section(for: shortcut) else { return false }
        navigate(to: section)
        return true
    }

    private func navigate(to section: SettingsSection) {
        sidebar.select(section, animated: false)
        guard let window else { return }
        if let focused = window.firstResponder as? NSView, focused.isDescendant(of: pane(section)),
            !focused.isHiddenOrHasHiddenAncestor
        {
            return
        }
        if !window.makeFirstResponder(sidebar.row(section)) { window.makeFirstResponder(nil) }
    }

    func open(_ section: SettingsSection?, on screen: NSScreen?) {
        if let section { navigate(to: section) }
        if let screen { present(on: screen) } else { present() }
    }

    func pane(_ section: SettingsSection) -> NSView {
        switch section {
        case .general: general
        case .shortcuts: shortcuts
        case .files: files.view
        case .dictation: dictation
        }
    }

    private func show(_ section: SettingsSection, fades: Bool) {
        if section != shownSection {
            shownSection = section
            sectionTitle.stringValue = section.title
            for each in SettingsSection.allCases { pane(each).isHidden = each != section }
            files.hideTip()
            stopTicking()
            if section == .files {
                files.refresh()
                tick()
            }
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            fit()
        } else if fades {
            return
        }
        let shown = [sectionTitle, pane(section)]
        for view in shown {
            view.layer?.removeAllAnimations()
            view.alphaValue = fades ? 0 : 1
        }
        guard fades else { return }
        OffMainCallbacks.animate { context in
            context.duration = 0.15
            context.timingFunction = Theme.easeOut
            for view in shown { view.animator().alphaValue = 1 }
        }
    }

    private func fit() {
        let section = sidebar.selected
        let height = section == .files ? files.view.frame.height : heights[section, default: 0]
        resize(toHeight: Self.sectionTop + height)
    }

    override func layoutMessage() {
        for section in blocks.keys { arrange(section) }
        guard let anchor = messageAnchor else { return super.layoutMessage() }
        let section = sidebar.selected
        guard
            let group = blocks[section]?.compactMap({ $0 as? RowGroup }).first(where: {
                anchor.isDescendant(of: $0)
            }),
            let row = group.row(containing: anchor)
        else {
            errorLabel.isHidden = true
            content.setFrameSize(baseSize)
            return fitWindow()
        }
        errorLabel.isHidden = false
        errorLabel.alignment = .right
        row.addSubview(errorLabel)
        row.layoutSubtreeIfNeeded()
        let control = row.convert(anchor.alignmentRect(forFrame: anchor.frame), from: anchor.superview)
        let width = row.bounds.width
        let fits = errorLabel.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 200)).height
        errorLabel.frame = NSRect(x: 0, y: control.maxY + 8, width: width, height: ceil(fits ?? 15))
        let height = arrange(section, growing: row, by: errorLabel.frame.maxY + 12 - Theme.rowHeight)
        content.setFrameSize(NSSize(width: baseSize.width, height: Self.sectionTop + height))
        fitWindow()
        content.scrollToVisible(row.convert(control.union(errorLabel.frame), to: content))
    }

    private func tick() {
        guard ticker == nil, sidebar.selected == .files, window?.isVisible == true else { return }
        files.observeModel(true)
        ticker = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                files.refresh()
                markFiles()
            }
        }
    }

    private func stopTicking() {
        ticker?.cancel()
        ticker = nil
        files.observeModel(false)
    }

    private func markFiles() {
        let access = files.preferences.fileSettings.access
        sidebar.mark(.files, needsAccess: FilesPane.banner(access, status: fileStore.status) != nil)
    }

    private func buildSpotlightSheet() {
        let sheet = SurfaceView(frame: .zero)
        spotlightSheet.appearance = NSAppearance(named: .darkAqua)
        spotlightSheet.contentView = sheet
        spotlightGuide.heading.frame = NSRect(x: 20, y: 20, width: 440, height: 30)
        sheet.addSubview(spotlightGuide.heading)
        let guideRows = Self.rows([("Replace Spotlight", spotlightGuide.row())], at: 66, in: sheet)
        spotlightGuide.note.frame = NSRect(x: 20, y: guideRows.frame.maxY + 12, width: 440, height: 32)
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
        showMessage(
            "Kept \(kept.display). \(held.display) is still used by Spotlight.", below: recorders[.launcher])
        refresh()
    }

    override func windowWillClose(_ notification: Notification) {
        super.windowWillClose(notification)
        files.hideTip()
        spotlightGuide.dismiss()
        refresh()
        stopTicking()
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
        permissionLabel.textColor = trusted ? Theme.secondary : Theme.blocked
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
            case .quiet, .ready: Theme.secondary
            case .error: Theme.text
            }
        modelButton.text = status.action.rawValue
        modelButton.isEnabled = status.actionEnabled
        modelButton.setAccessibilityLabel("\(modelButton.title) speech model")
        files.refresh()
        markFiles()
        tick()
    }
    func refreshIfVisible() {
        if window?.isVisible == true { refresh() }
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
