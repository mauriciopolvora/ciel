import AppKit

final class OnboardingController: PreferencesController {
    enum Step: Int { case shortcut, access }
    private var heights: [Step: CGFloat] = [.shortcut: 240, .access: 204]

    var onFinish: (() -> Void)?
    private(set) var step = Step.shortcut
    let spotlightGuide: SpotlightGuide
    let helper = AccessibilityHelper()
    private let isTrusted: @MainActor () -> Bool
    private let open: @MainActor (URL) -> Void
    private var pages: [FlippedView] = []
    private let accessStatus = OnboardingController.status()
    private let accessButton = TextButton.link("Open Settings…")
    private var poll: Task<Void, Never>?
    private var continueTop: NSLayoutConstraint?

    init(
        hotKeys: HotKeys, spotlight: SpotlightShortcuts = .system,
        isTrusted: @escaping @MainActor () -> Bool = { WindowController.isTrusted },
        open: @escaping @MainActor (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
    ) {
        spotlightGuide = SpotlightGuide(hotKeys: hotKeys, spotlight: spotlight, open: open)
        self.isTrusted = isTrusted
        self.open = open
        super.init(
            title: "Set Up Ciel", size: NSSize(width: 480, height: 240), hotKeys: hotKeys
        )
        spotlightGuide.owner = self
        if let current = hotKeys.shortcut(for: .launcher), spotlight.owns(current) {
            spotlightGuide.held = current
        }
        let launcher = recorder(.launcher, label: "Launcher shortcut", style: MenuRecorder.self)
        launcher.onRecord = { [weak self] shortcut in self?.spotlightGuide.choose(shortcut) }
        accessButton.alignment = .right
        accessButton.target = self
        accessButton.action = #selector(allowAccess)
        for control in [launcher, accessButton] {
            control.widthAnchor.constraint(equalToConstant: SettingsController.controlWidth).isActive = true
        }

        let (shortcut, top) = page("Choose a shortcut", "Press it in any app to open Ciel.")
        var y = top
        column("Launcher shortcut", [launcher, spotlightGuide.caption], at: &y, in: shortcut)
        spotlightGuide.note.frame = NSRect(x: 36, y: y + 16, width: 408, height: 32)
        shortcut.addSubview(spotlightGuide.note)
        let next = footer("Continue", #selector(advance), top: y + 60, in: shortcut)
        continueTop = shortcut.constraints.first { $0.firstItem === next && $0.firstAttribute == .top }
        heights[.shortcut] = y + 112

        let (access, below) = page(
            "Allow window control", "Ciel needs Accessibility access to move windows and paste dictation.")
        y = below
        column("Accessibility", [accessStatus, accessButton], at: &y, in: access)
        footer("Not Now", #selector(NSWindowController.close), top: y + 24, in: access)
        heights[.access] = y + 76
        resize(toHeight: heights[.shortcut]!)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func page(_ title: String, _ subtitle: String) -> (FlippedView, CGFloat) {
        let page = FlippedView(frame: content.bounds)
        page.autoresizingMask = [.width, .height]
        let heading = Theme.title(title, size: 28)
        heading.frame = NSRect(x: 36, y: 18, width: 408, height: 36)
        let detail = Theme.wrapping(subtitle, size: 13, color: Theme.secondary)
        let fits = detail.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 408, height: 400)).height ?? 18
        detail.frame = NSRect(x: 36, y: 58, width: 408, height: max(ceil(fits), 18))
        for label in [heading, detail] { page.addSubview(label) }
        content.addSubview(page)
        pages.append(page)
        return (page, detail.frame.maxY + 16)
    }

    override func refresh() {
        super.refresh()
        for (index, page) in pages.enumerated() { page.isHidden = index != step.rawValue }
        spotlightGuide.refresh()
        placeContinue()
        let trusted = isTrusted()
        accessStatus.stringValue = trusted ? "Allowed" : "Not allowed"
        accessStatus.textColor = trusted ? Theme.secondary : Theme.blocked
        accessButton.isHidden = trusted
    }

    private func placeContinue() {
        guard let continueTop else { return }
        let noteBottom = spotlightGuide.note.frame.maxY
        continueTop.constant = noteBottom + 12
        guard heights[.shortcut] != noteBottom + 64 else { return }
        heights[.shortcut] = noteBottom + 64
        if step == .shortcut { resize(toHeight: noteBottom + 64) }
    }

    override func present() {
        super.present()
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.tick()
            }
        }
    }

    func tick() {
        spotlightGuide.tick()
        guard step == .access, isTrusted() else { return }
        hotKeys.retryUnregistered()
        close()
    }

    func show(_ step: Step) {
        self.step = step
        resize(toHeight: heights[step]!)
        refresh()
    }

    @objc private func advance() {
        if isTrusted() { close() } else { show(.access) }
    }

    @objc func allowAccess() {
        spotlightGuide.closeCard()
        open(AccessibilityHelper.settingsURL)
        helper.show()
    }

    override func windowWillClose(_ notification: Notification) {
        super.windowWillClose(notification)
        poll?.cancel()
        poll = nil
        helper.close()
        spotlightGuide.dismiss()
        onFinish?()
    }
}
