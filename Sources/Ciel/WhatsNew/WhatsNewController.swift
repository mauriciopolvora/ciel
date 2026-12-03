import AppKit
import CielCore

final class WhatsNewController: NSWindowController, NSWindowDelegate {
    static var folder: URL? { Bundle.main.resourceURL?.appendingPathComponent("WhatsNew") }
    private static let width: CGFloat = 480
    private static let inset: CGFloat = 24

    let content: SurfaceView
    let videos: [FeatureVideoView]
    var onClose: (() -> Void)?
    private var reduceMotionObserver: Cleanup?
    private var animationsObserver: Cleanup?

    static func make(_ entry: WhatsNew, videos folder: URL, still: Bool? = nil) async
        -> WhatsNewController
    {
        var clips: [FeatureClip?] = []
        for feature in entry.features {
            guard let video = feature.video else {
                clips.append(nil)
                continue
            }
            clips.append(await FeatureClip.load(folder.appendingPathComponent(video)))
        }
        return WhatsNewController(entry, clips: clips, still: still ?? Theme.reduceMotion)
    }

    private init(_ entry: WhatsNew, clips: [FeatureClip?], still: Bool) {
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
            if let clip {
                let height = (column * clip.size.height / clip.size.width).rounded()
                let video = FeatureVideoView(
                    clip, frame: NSRect(x: inset, y: y, width: column, height: height), plays: !still)
                video.setAccessibilityLabel(feature.title)
                videos.append(video)
                views.append(video)
                y += height + 14
            }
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
            y += 22 + detailHeight + 24
        }
        let button = TextButton.link("Continue")
        button.keyEquivalent = "\r"
        button.sizeToFit()
        button.frame.origin = NSPoint(x: Self.width - inset - button.frame.width, y: y - 8)
        views.append(button)
        content.frame.size.height = button.frame.maxY + 20
        self.videos = videos
        let style: NSWindow.StyleMask = [.titled, .closable]
        let chrome = NSWindow.frameRect(forContentRect: .zero, styleMask: style).height
        let room = ((NSScreen.main?.visibleFrame.height ?? .greatestFiniteMagnitude) - chrome - inset * 2)
            .rounded(.down)
        var root: NSView = content
        if content.frame.height > room {
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.verticalScrollElasticity = .none
            scroll.horizontalScrollElasticity = .none
            scroll.documentView = content
            let gutter =
                scroll.scrollerStyle == .legacy
                ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
            scroll.frame = NSRect(x: 0, y: 0, width: Self.width + gutter, height: room)
            root = scroll
        }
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
    }
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    func windowWillClose(_ notification: Notification) {
        for video in videos { video.stop() }
        reduceMotionObserver = nil
        animationsObserver = nil
        onClose?()
    }
}
