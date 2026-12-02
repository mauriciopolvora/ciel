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
    static let inset: CGFloat = 10
    let section: SettingsSection
    var onArrow: ((SettingsSection, Int) -> Void)?
    var isChosen = false {
        didSet {
            setAccessibilityValue(isChosen ? 1 : 0)
            needsDisplay = true
        }
    }
    var alwaysFocusable = false
    var fillRect: NSRect { bounds.insetBy(dx: Self.inset, dy: 0) }
    override var acceptsFirstResponder: Bool { alwaysFocusable || super.acceptsFirstResponder }

    init(_ section: SettingsSection) {
        self.section = section
        super.init(frame: .zero)
        title = section.title
        isBordered = false
        focusRingType = .exterior
        setButtonType(.momentaryChange)
        setAccessibilityRole(.radioButton)
        setAccessibilityTitle(section.title)
        setAccessibilityLabel(section.title)
        setAccessibilityValue(0)
        cell?.setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted {
            (isChosen ? Theme.border : Theme.selection).setFill()
            NSBezierPath(
                roundedRect: fillRect, xRadius: SettingsSidebar.radius, yRadius: SettingsSidebar.radius
            )
            .fill()
        }
        let text = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: isChosen ? Theme.text : Theme.secondary,
            ])
        let height = ceil(text.size().height)
        text.draw(at: NSPoint(x: fillRect.minX + 10, y: ((bounds.height - height) / 2).rounded()))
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
    static let width: CGFloat = 180
    static let rowHeight: CGFloat = 30
    static let top: CGFloat = 17
    static let radius: CGFloat = 7
    let rows: [SettingsRow]
    private let fill = FillView()
    private let dot = FillView()
    private(set) var selected = SettingsSection.general
    var onSelect: ((SettingsSection, Bool) -> Void)?

    init(height: CGFloat) {
        rows = SettingsSection.allCases.map { SettingsRow($0) }
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: height))
        autoresizingMask = [.height]
        fill.radius = Self.radius
        fill.takesClicks = false
        dot.fill = Theme.error
        dot.radius = 4
        dot.takesClicks = false
        dot.isHidden = true
        addSubview(fill)
        for row in rows {
            row.frame = NSRect(
                x: 0, y: Self.top + CGFloat(row.section.rawValue) * Self.rowHeight, width: Self.width,
                height: Self.rowHeight)
            row.target = self
            row.action = #selector(choose)
            row.onArrow = { [weak self] from, step in self?.step(from, by: step) }
            addSubview(row)
        }
        addSubview(dot)
        let edge = Divider(frame: NSRect(x: Self.width - 1, y: 0, width: 1, height: height))
        edge.autoresizingMask = [.height]
        addSubview(edge)
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel("Settings sections")
        setAccessibilityTabs(rows)
        setAccessibilityChildren(rows)
        select(.general, animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func refreshSurface() { layer?.backgroundColor = Theme.cg(Theme.group, in: self) }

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

    func select(_ section: SettingsSection, animated: Bool) {
        selected = section
        for row in rows { row.isChosen = row.section == section }
        let target = row(section).frame.insetBy(dx: SettingsRow.inset, dy: 0).integral
        let moves = animated && !Theme.reduceMotion
        if moves {
            OffMainCallbacks.animate { context in
                context.duration = 0.2
                context.timingFunction = Theme.easeOut
                fill.animator().frame = target
            }
        } else {
            fill.layer?.removeAllAnimations()
            fill.frame = target
        }
        onSelect?(section, moves)
    }

    func mark(_ section: SettingsSection, needsAccess: Bool) {
        let shown = row(section)
        dot.isHidden = !needsAccess
        dot.frame = NSRect(
            x: shown.frame.maxX - SettingsRow.inset - 10 - 8, y: (shown.frame.midY - 4).rounded(), width: 8,
            height: 8)
        shown.setAccessibilityLabel(needsAccess ? section.title + ", needs access" : section.title)
    }
}
