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

    func rule(at y: inout CGFloat, in parent: NSView? = nil) {
        (parent ?? content).addSubview(Divider(frame: NSRect(x: 36, y: y + 12, width: 408, height: 1)))
        y += 25
    }

    func switchLine(_ toggle: MonochromeSwitch, _ name: String) -> NSView {
        stack([toggle, Self.switchLabel(toggle, name)])
    }

    static func switchLabel(
        _ toggle: MonochromeSwitch, _ name: String, color: NSColor = Theme.text
    ) -> NSButton {
        let label = TextButton(
            size: 13, color: color, target: toggle, action: #selector(NSButton.performClick(_:)))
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

extension NSAccessibility {
    @MainActor static func announce(_ text: String) {
        post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
