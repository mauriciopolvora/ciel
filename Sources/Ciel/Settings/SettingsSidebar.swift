import AppKit

enum SettingsSection: Int, CaseIterable {
    case general, shortcuts, files, dictation

    var title: String {
        switch self {
        case .general: "General"
        case .shortcuts: "Shortcuts"
        case .files: "Files"
        case .dictation: "Dictation"
        }
    }
}

final class SettingsRow: NSButton {
    static let textX: CGFloat = 30
    let section: SettingsSection
    var onArrow: ((SettingsSection, Int) -> Void)?
    var isChosen = false {
        didSet {
            setAccessibilityValue(isChosen ? 1 : 0)
            needsDisplay = true
        }
    }
    private(set) var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            if Theme.motion() != .still {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = Theme.hoverDuration
                fade.timingFunction = Theme.easeOut
                layer?.add(fade, forKey: "hover")
            }
            needsDisplay = true
        }
    }
    private var tracking: NSTrackingArea?
    var fillRect: NSRect {
        NSRect(x: Self.textX - 6, y: 3, width: max(bounds.width - Self.textX, 0), height: bounds.height - 6)
    }
    override var acceptsFirstResponder: Bool { true }

    init(_ section: SettingsSection) {
        self.section = section
        super.init(frame: .zero)
        title = section.title
        isBordered = false
        focusRingType = .exterior
        autoresizingMask = [.width]
        setButtonType(.momentaryChange)
        wantsLayer = true
        setAccessibilityRole(.radioButton)
        setAccessibilityTitle(section.title)
        setAccessibilityLabel(section.title)
        setAccessibilityValue(0)
        cell?.setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    var text: NSAttributedString {
        let color = isChosen ? Theme.text : isHighlighted || isHovered ? Theme.secondary : Theme.idle
        return NSAttributedString(
            string: title, attributes: Typography.attributes(.body, size: 13.5, color: color))
    }

    override func draw(_ dirtyRect: NSRect) {
        let text = text
        let height = ceil(text.size().height)
        text.draw(at: NSPoint(x: Self.textX, y: ((bounds.height - height) / 2).rounded()))
    }

    override var focusRingMaskBounds: NSRect { fillRect }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: fillRect, xRadius: SettingsSidebar.radius, yRadius: SettingsSidebar.radius)
            .fill()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 126: onArrow?(section, -1)
        case 125: onArrow?(section, 1)
        default: super.keyDown(with: event)
        }
    }
}

final class SettingsSidebar: SurfaceView {
    static let wide: CGFloat = 176
    static let narrow: CGFloat = 118
    static let rowHeight: CGFloat = 30
    static let top: CGFloat = 30
    static let radius: CGFloat = 5
    static let ruleX: CGFloat = 16
    let rows: [SettingsRow]
    let rule = FillView()
    private let dot = FillView()
    private(set) var selected = SettingsSection.general
    var onSelect: ((SettingsSection, Bool) -> Void)?

    static func width(for window: CGFloat) -> CGFloat { window <= 620 ? narrow : wide }

    init(height: CGFloat) {
        rows = SettingsSection.allCases.map { SettingsRow($0) }
        super.init(frame: NSRect(x: 0, y: 0, width: Self.wide, height: height))
        rule.fill = Theme.text
        rule.takesClicks = false
        dot.fill = Theme.blocked
        dot.radius = 2.5
        dot.takesClicks = false
        dot.isHidden = true
        for row in rows {
            row.frame = NSRect(
                x: 0, y: Self.top + CGFloat(row.section.rawValue) * Self.rowHeight, width: Self.wide,
                height: Self.rowHeight)
            row.target = self
            row.action = #selector(choose)
            row.onArrow = { [weak self] from, step in self?.step(from, by: step) }
            addSubview(row)
        }
        addSubview(rule)
        addSubview(dot)
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel("Settings sections")
        setAccessibilityTabs(rows)
        setAccessibilityChildren(rows)
        select(.general, animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    func row(_ section: SettingsSection) -> SettingsRow { rows[section.rawValue] }

    @objc private func choose(_ sender: SettingsRow) {
        select(sender.section, animated: NSApp.currentEvent?.type == .leftMouseUp)
    }

    private func step(_ from: SettingsSection, by step: Int) {
        let count = SettingsSection.allCases.count
        guard let next = SettingsSection(rawValue: (from.rawValue + step + count) % count) else { return }
        select(next, animated: false)
        window?.makeFirstResponder(row(next))
    }

    static func ruleFrame(for row: NSRect) -> NSRect {
        NSRect(x: ruleX, y: row.minY + 7, width: Theme.rule, height: row.height - 14)
    }

    func select(_ section: SettingsSection, animated: Bool) {
        selected = section
        for row in rows { row.isChosen = row.section == section }
        let target = Self.ruleFrame(for: row(section).frame)
        let motion = Theme.motion(pointer: animated)
        if motion == .full {
            OffMainCallbacks.animate { context in
                context.duration = 0.2
                context.timingFunction = Theme.easeOut
                rule.animator().frame = target
            }
        } else {
            rule.layer?.removeAllAnimations()
            rule.frame = target
        }
        onSelect?(section, motion != .still)
    }

    func mark(_ section: SettingsSection, needsAccess: Bool) {
        let shown = row(section)
        dot.isHidden = !needsAccess
        let x = SettingsRow.textX + ceil(shown.text.size().width) + 7
        dot.frame = NSRect(x: x, y: (shown.frame.midY - 2.5).rounded(), width: 5, height: 5)
        shown.setAccessibilityLabel(needsAccess ? section.title + ", needs access" : section.title)
    }
}
