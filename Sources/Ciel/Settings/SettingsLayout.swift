import AppKit

extension PreferencesController {
    static let nameEdge: CGFloat = 172
    static let controlEdge: CGFloat = 188
    static let lineEdge: CGFloat = 444

    func column(
        _ name: String, _ controls: [NSView], at y: inout CGFloat, height: CGFloat = 36,
        in parent: NSView? = nil, label: NSView? = nil
    ) {
        let parent = parent ?? content
        let row = FlippedView(frame: NSRect(x: 0, y: y, width: parent.bounds.width, height: height))
        row.autoresizingMask = [.width]
        parent.addSubview(row)
        let center = height / 2
        if let label {
            place(label, right: Self.nameEdge, centerY: center, in: row)
        } else if !name.isEmpty {
            let label = Theme.label(name, size: 13, color: Theme.secondary)
            label.alignment = .right
            place(label, right: Self.nameEdge, centerY: center, in: row)
        }
        let line = stack(controls)
        line.alignment = .firstBaseline
        place(line, x: Self.controlEdge, centerY: center, in: row)
        line.trailingAnchor.constraint(lessThanOrEqualTo: row.leadingAnchor, constant: Self.lineEdge)
            .isActive = true
        y += height
    }

    static func switchLabel(
        _ toggle: MonochromeSwitch, _ name: String, color: NSColor = Theme.text
    ) -> NSButton {
        let label = TextButton(
            size: 14, color: color, target: toggle, action: #selector(NSButton.performClick(_:)))
        label.text = name
        label.refusesFirstResponder = true
        label.setAccessibilityElement(false)
        label.cell?.setAccessibilityElement(false)
        return label
    }

    func stack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.spacing = 8
        return stack
    }

    func place(
        _ view: NSView, x: CGFloat? = nil, right: CGFloat? = nil, top: CGFloat? = nil,
        centerY: CGFloat? = nil,
        in parent: NSView? = nil
    ) {
        let parent = parent ?? content
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(view)
        var constraints: [NSLayoutConstraint] = []
        if let x {
            constraints.append(view.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: x))
        }
        if let right {
            constraints.append(view.trailingAnchor.constraint(equalTo: parent.leadingAnchor, constant: right))
        }
        if let top {
            constraints.append(view.topAnchor.constraint(equalTo: parent.topAnchor, constant: top))
        }
        if let centerY {
            constraints.append(view.centerYAnchor.constraint(equalTo: parent.topAnchor, constant: centerY))
        }
        NSLayoutConstraint.activate(constraints)
    }
}

final class RowGroup: SurfaceView {
    private(set) var rows: [FlippedView] = []
    private let end = Divider(frame: .zero)

    init(_ lines: [(NSView, [NSView])], width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        isGroup = true
        for (index, (label, controls)) in lines.enumerated() {
            let row = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: Theme.rowHeight))
            let rule = Divider(frame: NSRect(x: 0, y: 0, width: width, height: 1))
            rule.autoresizingMask = [.width]
            row.addSubview(rule)
            let stack = NSStackView(views: controls)
            stack.spacing = 10
            stack.alignment = .firstBaseline
            stack.setHuggingPriority(.defaultHigh, for: .horizontal)
            label.setContentCompressionResistancePriority(.init(260), for: .horizontal)
            for view in [label, stack] {
                view.translatesAutoresizingMaskIntoConstraints = false
                row.addSubview(view)
                view.centerYAnchor.constraint(equalTo: row.topAnchor, constant: Theme.rowHeight / 2)
                    .isActive = true
            }
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                stack.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 16),
            ])
            addSubview(row)
            rows.append(row)
        }
        addSubview(end)
        stack()
        refreshSurface()
    }
    required init?(coder: NSCoder) { fatalError() }

    func row(containing view: NSView) -> FlippedView? { rows.first { view.isDescendant(of: $0) } }

    func stack(growing grown: NSView? = nil, by extra: CGFloat = 0) {
        var y: CGFloat = 0
        for row in rows {
            let height = Theme.rowHeight + (row === grown ? extra : 0)
            row.frame = NSRect(x: 0, y: y, width: frame.width, height: height)
            y += height
        }
        end.frame = NSRect(x: 0, y: y - 1, width: frame.width, height: 1)
        setFrameSize(NSSize(width: frame.width, height: y))
    }

    func reflow(width: CGFloat) {
        setFrameSize(NSSize(width: width, height: frame.height))
        stack()
    }
}

extension NSAccessibility {
    @MainActor static func announce(_ text: String) {
        post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
