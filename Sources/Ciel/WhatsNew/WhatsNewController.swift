import AppKit
import CielCore

final class WhatsNewController: NSWindowController, NSWindowDelegate {
    static var folder: URL? { Bundle.main.resourceURL?.appendingPathComponent("WhatsNew") }
    private static let width: CGFloat = 480
    private static let inset: CGFloat = 24

    let content: SurfaceView
    let continueButton: TextButton
    let footerRule: Divider?
    let videos: [FeatureVideoView]
    var onClose: (() -> Void)?
    private var reduceMotionObserver: Cleanup?
    private var animationsObserver: Cleanup?
    private var scrollObserver: Cleanup?

    static func make(
        _ entry: WhatsNew, videos folder: URL, still: Bool? = nil, visibleHeight: CGFloat? = nil
    ) async -> WhatsNewController {
        var clips: [FeatureClip?] = []
        for feature in entry.features {
            guard let video = feature.video else {
                clips.append(nil)
                continue
            }
            clips.append(await FeatureClip.load(folder.appendingPathComponent(video.file)))
        }
        return WhatsNewController(
            entry, clips: clips, still: still ?? Theme.reduceMotion,
            visibleHeight: visibleHeight ?? NSScreen.main?.visibleFrame.height ?? .greatestFiniteMagnitude)
    }

    private init(_ entry: WhatsNew, clips: [FeatureClip?], still: Bool, visibleHeight: CGFloat) {
        let inset = Self.inset
        let column = Self.width - inset * 2
        content = SurfaceView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 0))
        let heading = Theme.title("What's New in Ciel", size: 28)
        heading.frame = NSRect(x: inset, y: 18, width: column, height: 36)
        let version = Theme.label("Version \(entry.version)", size: 12, color: Theme.secondary)
        version.font = Theme.mono(12)
        version.frame = NSRect(x: inset, y: 58, width: column, height: 16)
        var views: [NSView] = [heading, version]
        var videos: [FeatureVideoView] = []
        var y: CGFloat = 92
        for (feature, clip) in zip(entry.features, clips) {
            let title = Theme.label(feature.title, size: 14, weight: .medium)
            title.frame = NSRect(x: inset, y: y, width: column, height: 18)
            let detail = Theme.label(feature.detail, size: 12, color: Theme.secondary)
            detail.maximumNumberOfLines = 0
            detail.lineBreakMode = .byWordWrapping
            detail.cell?.wraps = true
            let fit = detail.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: column, height: 400))
            let detailHeight = (fit?.height ?? 16).rounded(.up)
            detail.frame = NSRect(x: inset, y: y + 22, width: column, height: detailHeight)
            views += [title, detail]
            y += 22 + detailHeight
            if let clip, let label = feature.video?.label {
                let height = (column * clip.size.height / clip.size.width).rounded()
                let video = FeatureVideoView(
                    clip, frame: NSRect(x: inset, y: y + 12, width: column, height: height), plays: !still)
                video.setAccessibilityLabel(label)
                videos.append(video)
                views.append(video)
                y += 12 + height
            }
            y += 24
        }
        content.frame.size.height = y - 16
        self.videos = videos
        let button = TextButton.link("Continue")
        button.keyEquivalent = "\r"
        button.sizeToFit()
        let footerHeight = (button.frame.height + 28).rounded(.up)
        let style: NSWindow.StyleMask = [.titled, .closable]
        let chrome = NSWindow.frameRect(forContentRect: .zero, styleMask: style).height
        let room = (visibleHeight - chrome - inset * 2 - footerHeight).rounded(.down)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = content
        let gutter =
            content.frame.height > room && scroll.scrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let width = Self.width + gutter
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: min(content.frame.height, room))
        let bar = SurfaceView(frame: NSRect(x: 0, y: scroll.frame.maxY, width: width, height: footerHeight))
        button.frame.origin = NSPoint(x: Self.width - inset - button.frame.width, y: 8)
        bar.addSubview(button)
        footerRule =
            content.frame.height > room ? Divider(frame: NSRect(x: 0, y: 0, width: width, height: 1)) : nil
        if let footerRule { bar.addSubview(footerRule) }
        let root = SurfaceView(frame: NSRect(x: 0, y: 0, width: width, height: bar.frame.maxY))
        root.addSubview(scroll)
        root.addSubview(bar)
        continueButton = button
        let window = NSWindow(contentRect: root.frame, styleMask: style, backing: .buffered, defer: false)
        window.title = "What's New in Ciel"
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.surface
        window.contentView = root
        super.init(window: window)
        window.delegate = self
        content.refreshSurface()
        for view in views { content.addSubview(view) }
        button.target = self
        button.action = #selector(NSWindowController.close)
        window.center()
        let stopWhenStill: @MainActor @Sendable () -> Void = { [weak self] in
            guard Theme.reduceMotion else { return }
            for video in self?.videos ?? [] { video.stop() }
        }
        reduceMotionObserver = NSWorkspace.shared.notificationCenter.observe(
            NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, handler: stopWhenStill)
        animationsObserver = NotificationCenter.default.observe(
            UserDefaults.didChangeNotification, handler: stopWhenStill)
        scroll.contentView.postsBoundsChangedNotifications = true
        let clipView = ObjectIdentifier(scroll.contentView)
        scrollObserver = NotificationCenter.default.observe(NSView.boundsDidChangeNotification) {
            [weak self] sender in
            guard sender == clipView else { return }
            self?.playShownClips()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.layoutIfNeeded()
        playShownClips()
    }

    private func playShownClips() {
        guard window?.isVisible == true, let scroll = content.enclosingScrollView else { return }
        let shown = scroll.documentVisibleRect
        for video in videos where shown.intersection(video.frame).height * 2 >= video.frame.height {
            video.play()
        }
    }

    func present() {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    override func keyDown(with event: NSEvent) {
        guard let scroll = content.enclosingScrollView else { return super.keyDown(with: event) }
        let bottom = content.frame.height - scroll.contentSize.height
        let shown = scroll.documentVisibleRect.minY
        let page = scroll.contentSize.height - scroll.verticalPageScroll
        let line = scroll.verticalLineScroll
        let offsets: [NSEvent.SpecialKey: CGFloat] = [
            .pageDown: shown + page, .pageUp: shown - page, .home: 0, .end: bottom,
            .downArrow: shown + line, .upArrow: shown - line,
        ]
        guard bottom > 0, let key = event.specialKey, let offset = offsets[key] else {
            return super.keyDown(with: event)
        }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(offset, 0), bottom)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func windowWillClose(_ notification: Notification) {
        for video in videos { video.stop() }
        reduceMotionObserver = nil
        animationsObserver = nil
        scrollObserver = nil
        onClose?()
    }
}
