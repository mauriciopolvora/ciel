import AppKit
import QuartzCore

@MainActor enum Theme {
    static let accent = NSColor(white: 0.92, alpha: 1)
    static let text = NSColor(white: 0.94, alpha: 1)
    static let secondary = NSColor(white: 0.62, alpha: 1)
    static let idle = NSColor(white: 0.49, alpha: 1)
    static let faint = NSColor(white: 0.34, alpha: 1)
    static let track = NSColor(white: 0.15, alpha: 1)
    static let note = NSColor(white: 0.8, alpha: 1)
    static let blocked = NSColor.systemRed
    static let surface = NSColor(white: 0.035, alpha: 1)
    static let group = NSColor(white: 0.075, alpha: 1)
    static let selection = NSColor(white: 0.14, alpha: 1)
    static let selectedText = NSColor(white: 0.07, alpha: 1)
    static let border = NSColor(white: 0.30, alpha: 1)
    static let guide = NSColor.white
    static let rowHeight: CGFloat = 44
    static let rule: CGFloat = 2
    static let panelRadius: CGFloat = 16
    static let groupRadius: CGFloat = 10
    static let statusRadius: CGFloat = 12
    static let hoverDuration: CFTimeInterval = 0.12
    static let easeOut = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
    static let spring = CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1)
    static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || !Preferences().animations
    }
    static func motion(pointer: Bool = true) -> MotionStyle {
        motion(
            pointer: pointer, reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            animations: Preferences().animations)
    }
    nonisolated static func motion(pointer: Bool, reduce: Bool, animations: Bool) -> MotionStyle {
        guard pointer, animations else { return .still }
        return reduce ? .fade : .full
    }
    static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    static var hairline: NSColor { border.withAlphaComponent(increaseContrast ? 1 : 0.35) }

    static func cg(_ color: NSColor, in view: NSView) -> CGColor {
        var result: CGColor!
        view.effectiveAppearance.performAsCurrentDrawingAppearance { result = color.cgColor }
        return result
    }
    static func voice(_ size: CGFloat) -> NSFont { Typography.font(.voice, size: size) }
    static func mono(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        Typography.font(.mono, size: size, weight: weight)
    }
    static func body(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        Typography.font(.body, size: size, weight: weight)
    }
    static func label(
        _ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = Theme.text
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = body(size, weight: weight)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        return label
    }
    static func title(_ text: String, size: CGFloat, color: NSColor = Theme.text) -> NSTextField {
        let label = Self.label(text, size: size, color: color)
        label.font = voice(size)
        return label
    }
    static func heading(_ text: String) -> NSTextField {
        let label = Self.label("", size: 11, color: idle)
        label.attributedStringValue = NSAttributedString(
            string: text.uppercased(), attributes: Typography.attributes(.heading, size: 11, color: idle))
        label.setAccessibilityLabel(text)
        return label
    }
    static func wrapping(_ text: String, size: CGFloat, color: NSColor = Theme.text) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = body(size)
        label.textColor = color
        return label
    }
}

final class MonochromeSwitch: NSButton {
    override init(frame: NSRect) {
        super.init(frame: frame)
        setButtonType(.switch)
        title = ""
        isBordered = false
        focusRingType = .none
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: 38, height: 28) }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets(top: 4, left: 1, bottom: 4, right: 1) }
    private var hidesThumb = false
    private var track: NSRect { bounds.insetBy(dx: 1, dy: 4) }
    private func thumb(on: Bool) -> NSRect {
        NSRect(x: on ? track.maxX - 18 : track.minX + 2, y: track.midY - 8, width: 16, height: 16)
    }

    func springBack() {
        state = .off
        needsDisplay = true
        guard !Theme.reduceMotion else { return }
        wantsLayer = true
        let ball = CALayer()
        ball.frame = thumb(on: false)
        ball.cornerRadius = 8
        ball.backgroundColor = Theme.cg(Theme.secondary, in: self)
        layer?.addSublayer(ball)
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = thumb(on: true).midX
        slide.toValue = thumb(on: false).midX
        slide.duration = 0.42
        slide.timingFunction = Theme.spring
        ball.add(slide, forKey: "spring")
        hidesThumb = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(420))
            ball.removeFromSuperlayer()
            self?.hidesThumb = false
            self?.needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let on = state == .on
        let fade: CGFloat = isEnabled ? 1 : 0.4
        let outline = NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2)
        (on ? Theme.text : isHighlighted ? Theme.selection : Theme.track).withAlphaComponent(fade).setFill()
        outline.fill()
        if Theme.increaseContrast {
            Theme.border.setStroke()
            outline.lineWidth = 1
            outline.stroke()
        }
        (on ? Theme.surface : Theme.secondary).withAlphaComponent(fade).setFill()
        if !hidesThumb { NSBezierPath(ovalIn: thumb(on: on)).fill() }
        if window?.firstResponder === self, window?.isKeyWindow == true {
            let ring = track.insetBy(dx: -0.75, dy: -2.5)
            let focus = NSBezierPath(roundedRect: ring, xRadius: ring.height / 2, yRadius: ring.height / 2)
            Theme.text.setStroke()
            focus.lineWidth = 1.5
            focus.stroke()
        }
    }
}

final class TextButton: NSButton {
    private let role: TypeRole
    private let size: CGFloat
    private let color: NSColor
    private let underline: Bool
    private var tracking: NSTrackingArea?
    private(set) var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            Motion.hover(self)
            text = title
        }
    }

    init(
        size: CGFloat = 12, color: NSColor = Theme.text, underline: Bool = false, role: TypeRole = .body,
        target: AnyObject?, action: Selector?
    ) {
        self.role = role
        self.size = size
        self.color = color
        self.underline = underline
        super.init(frame: .zero)
        isBordered = false
        self.target = target
        self.action = action
    }
    required init?(coder: NSCoder) { fatalError() }

    var text: String {
        get { title }
        set {
            let shown = isEnabled ? color : color.withAlphaComponent(0.5)
            var attributes = Typography.attributes(role, size: size, color: shown)
            if underline {
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attributes[.underlineColor] = isHovered ? shown : shown.withAlphaComponent(0.45)
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = alignment
            paragraph.lineBreakMode = .byTruncatingTail
            attributes[.paragraphStyle] = paragraph
            attributedTitle = NSAttributedString(string: newValue, attributes: attributes)
        }
    }

    var titleBaseline: CGFloat {
        guard let cell, attributedTitle.length > 0,
            let font = attributedTitle.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        else { return firstBaselineOffsetFromTop }
        let rect = cell.titleRect(forBounds: bounds)
        return rect.minY + ((rect.height - attributedTitle.size().height) / 2).rounded() + font.ascender
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { isHovered = isEnabled }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { isHovered = false }
            text = title
            window?.invalidateCursorRects(for: self)
        }
    }
    override var alignment: NSTextAlignment { didSet { text = title } }
    static func link(_ text: String, target: AnyObject? = nil, action: Selector? = nil) -> TextButton {
        let button = TextButton(size: 13.5, underline: true, target: target, action: action)
        button.text = text
        return button
    }
    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsets(top: 0, left: 2, bottom: 0, right: alignment == .right ? 0 : 2)
    }
    var titleFrame: NSRect {
        let area = cell?.titleRect(forBounds: bounds) ?? bounds
        let width = min(area.width, attributedTitle.size().width.rounded(.up))
        let x =
            switch alignment {
            case .right: area.maxX - width
            case .center: area.midX - width / 2
            default: area.minX
            }
        let line = alignmentRect(forFrame: frame)
        return NSRect(x: frame.minX + x, y: line.minY, width: width, height: line.height)
    }
    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }
}

final class MenuRecorder: ShortcutRecorder {
    required init(shortcut: Shortcut?, onRecord: @escaping (Shortcut?) -> Void) {
        super.init(shortcut: shortcut, onRecord: onRecord)
        image = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)
        contentTintColor = Theme.idle
        imagePosition = .imageTrailing
        imageHugsTitle = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func start() {
        let menu = NSMenu()
        var choices = [SpotlightShortcuts.commandSpace, Shortcut.launcher]
        if let shortcut, !choices.contains(shortcut) { choices.insert(shortcut, at: 0) }
        for choice in choices {
            let item = NSMenuItem(title: choice.display, action: #selector(pick), keyEquivalent: "")
            if choice == SpotlightShortcuts.commandSpace {
                let title = NSMutableAttributedString(
                    string: choice.display, attributes: [.font: NSFont.menuFont(ofSize: 0)])
                title.append(
                    NSAttributedString(
                        string: "  Replaces Spotlight",
                        attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: Theme.secondary]))
                item.attributedTitle = title
            }
            item.target = self
            item.representedObject = choice
            item.state = choice == shortcut ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Record Shortcut…", action: #selector(record), keyEquivalent: ""))
        menu.items.last?.target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.height + 4 : -4), in: self)
    }
    @objc private func pick(_ item: NSMenuItem) { onRecord?(item.representedObject as? Shortcut) }
    @objc private func record() { super.start() }
}

class SurfaceView: FlippedView {
    var isGroup = false
    var isFloating = false
    var isCapsule = false
    private var observer: Cleanup?
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        observer = NSWorkspace.shared.notificationCenter.observe(
            NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
        ) { [weak self] in self?.refreshSurface() }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSurface()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshSurface()
    }
    func refreshSurface() {
        layer?.backgroundColor = isGroup ? nil : Theme.cg(Theme.surface, in: self)
        layer?.cornerRadius = isCapsule ? bounds.height / 2 : isFloating ? Theme.statusRadius : 0
        layer?.borderWidth = isFloating ? 1 : 0
        layer?.borderColor = Theme.cg(Theme.hairline, in: self)
    }
}

final class Divider: SurfaceView {
    override func refreshSurface() { layer?.backgroundColor = Theme.cg(Theme.hairline, in: self) }
}

final class FillView: SurfaceView {
    var fill = Theme.selection { didSet { refreshSurface() } }
    var ring: NSColor? { didSet { refreshSurface() } }
    var ringWidth: CGFloat = 1 { didSet { refreshSurface() } }
    var radius: CGFloat = 0 { didSet { refreshSurface() } }
    var takesClicks = true
    override func hitTest(_ point: NSPoint) -> NSView? { takesClicks ? super.hitTest(point) : nil }
    override func refreshSurface() {
        layer?.backgroundColor = Theme.cg(fill, in: self)
        layer?.cornerRadius = radius
        layer?.borderWidth = ring == nil ? 0 : ringWidth
        layer?.borderColor = ring.map { Theme.cg($0, in: self) }
    }
}

final class Meter: FlippedView {
    private let track = FillView()
    private let bar = FillView()
    private var reduceMotionObserver: Cleanup?
    private var animationsObserver: Cleanup?
    var still: @MainActor () -> Bool = { Theme.reduceMotion }
    var isSliding: Bool { bar.layer?.animation(forKey: "slide") != nil }
    var fraction: Double? = 0 {
        didSet {
            guard fraction != oldValue else { return }
            needsLayout = true
            if (fraction == nil) != (oldValue == nil) { slide() }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        track.fill = Theme.hairline
        bar.fill = Theme.text
        addSubview(track)
        addSubview(bar)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        let changed: @MainActor @Sendable () -> Void = { [weak self] in self?.slide() }
        reduceMotionObserver = NSWorkspace.shared.notificationCenter.observe(
            NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, handler: changed)
        animationsObserver = NotificationCenter.default.observe(
            UserDefaults.didChangeNotification, handler: changed)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        track.frame = bounds
        let share = fraction.map { min(max($0, 0), 1) } ?? 0.3
        bar.frame = NSRect(x: 0, y: 0, width: (bounds.width * share).rounded(), height: bounds.height)
        bar.isHidden = bar.frame.width < 1
        setAccessibilityValue(fraction.map { Int($0 * 100) })
    }

    private func slide() {
        let wanted = fraction == nil && !still()
        guard wanted != isSliding else { return }
        bar.layer?.removeAnimation(forKey: "slide")
        guard wanted else { return }
        let move = CABasicAnimation(keyPath: "transform.translation.x")
        move.fromValue = -bounds.width * 0.3
        move.toValue = bounds.width
        move.duration = 1.2
        move.repeatCount = .infinity
        bar.layer?.add(move, forKey: "slide")
    }
}

enum MotionStyle: Sendable {
    case full, fade, still
}

@MainActor enum Motion {
    static func hover(_ view: NSView, style: MotionStyle = Theme.motion()) {
        guard style != .still else { return }
        view.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = Theme.hoverDuration
        fade.timingFunction = Theme.easeOut
        view.layer?.add(fade, forKey: kCATransition)
    }

    static func nudge(_ view: NSView) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let area = drawn(view)
        let middle = NSPoint(x: area.midX - view.frame.minX, y: view.bounds.midY)
        func step(_ scale: CGFloat, _ shift: CGFloat) -> NSValue {
            var transform = CATransform3DMakeTranslation(-middle.x, -middle.y, 0)
            transform = CATransform3DConcat(transform, CATransform3DMakeScale(scale, scale, 1))
            transform = CATransform3DConcat(
                transform, CATransform3DMakeTranslation(middle.x + shift, middle.y, 0))
            return NSValue(caTransform3D: transform)
        }
        let nudge = CAKeyframeAnimation(keyPath: "transform")
        nudge.values = [step(1, 0), step(1.06, -2), step(1, 0)]
        nudge.keyTimes = [0, 0.35, 1]
        nudge.timingFunctions = [Theme.easeOut, Theme.easeOut]
        nudge.duration = 0.36
        layer.add(nudge, forKey: "nudge")
    }

    static func ring(around view: NSView, style: MotionStyle = Theme.motion()) {
        guard let parent = view.superview else { return }
        let ring = FillView(frame: drawn(view).insetBy(dx: -3, dy: -3))
        ring.takesClicks = false
        ring.fill = NSColor.clear
        ring.ring = Theme.text
        ring.ringWidth = 1.5
        ring.radius = 8
        parent.addSubview(ring)
        if style != .still {
            ring.layer?.opacity = 0
            let flash = CAKeyframeAnimation(keyPath: "opacity")
            flash.values = [0, 1, 0]
            flash.keyTimes = [0, 0.15, 1]
            flash.duration = 0.9
            ring.layer?.add(flash, forKey: "ring")
        }
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            ring.removeFromSuperview()
        }
    }

    private static func drawn(_ view: NSView) -> NSRect {
        (view as? TextButton)?.titleFrame ?? view.alignmentRect(forFrame: view.frame)
    }

    static func appear(_ view: NSView, style: MotionStyle = Theme.motion()) {
        view.isHidden = false
        guard style != .still else {
            view.alphaValue = 1
            return
        }
        view.alphaValue = 0
        OffMainCallbacks.animate { context in
            context.duration = 0.15
            context.timingFunction = Theme.easeOut
            view.animator().alphaValue = 1
        }
        guard style == .full, let layer = view.layer else { return }
        let grow = CABasicAnimation(keyPath: "transform")
        let middle = NSPoint(x: view.bounds.midX, y: 0)
        var from = CATransform3DMakeTranslation(-middle.x, -middle.y, 0)
        from = CATransform3DConcat(from, CATransform3DMakeScale(0.97, 0.97, 1))
        from = CATransform3DConcat(from, CATransform3DMakeTranslation(middle.x, middle.y, 0))
        grow.fromValue = NSValue(caTransform3D: from)
        grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        grow.duration = 0.15
        grow.timingFunction = Theme.easeOut
        layer.add(grow, forKey: "appear")
    }
}
