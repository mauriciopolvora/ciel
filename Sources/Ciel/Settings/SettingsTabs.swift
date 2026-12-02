import AppKit

final class SettingsTab: NSButton {
    var onArrow: ((Int) -> Void)?
    var isChosen = false {
        didSet {
            setAccessibilityValue(isChosen ? 1 : 0)
            show()
        }
    }

    init(_ name: String) {
        super.init(frame: .zero)
        title = name
        isBordered = false
        focusRingType = .exterior
        setButtonType(.momentaryChange)
        setAccessibilityRole(.radioButton)
        setAccessibilityTitle(name)
        setAccessibilityValue(0)
        cell?.setAccessibilityElement(false)
        show()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show() {
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: isChosen ? Theme.text : Theme.secondary,
            ])
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: onArrow?(-1)
        case 124: onArrow?(1)
        default: super.keyDown(with: event)
        }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class SettingsTabs: FlippedView {
    static let height: CGFloat = 52
    let tabs: [SettingsTab]
    private let pill = FillView()
    private let dot = FillView()
    private(set) var selected = 0
    var onSelect: ((Int) -> Void)?

    init(_ names: [String], width: CGFloat) {
        tabs = names.map(SettingsTab.init)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        pill.radius = Theme.rowRadius
        dot.fill = Theme.error
        dot.radius = 3
        dot.isHidden = true
        addSubview(pill)
        let widths = tabs.map { ceil($0.attributedTitle.size().width) + 32 }
        var x = ((width - widths.reduce(0, +)) / 2).rounded()
        for (index, (tab, tabWidth)) in zip(tabs, widths).enumerated() {
            tab.frame = NSRect(x: x, y: 0, width: tabWidth, height: Theme.rowHeight)
            tab.tag = index
            tab.target = self
            tab.action = #selector(choose)
            tab.onArrow = { [weak self] step in self?.step(step) }
            addSubview(tab)
            x += tabWidth
        }
        addSubview(dot)
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel("Settings sections")
        setAccessibilityTabs(tabs)
        setAccessibilityChildren(tabs)
        select(0, animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func choose(_ sender: NSButton) {
        select(sender.tag, animated: NSApp.currentEvent?.type == .leftMouseUp)
    }

    private func step(_ step: Int) {
        let next = (selected + step + tabs.count) % tabs.count
        select(next, animated: false)
        window?.makeFirstResponder(tabs[next])
    }

    func select(_ index: Int, animated: Bool) {
        guard tabs.indices.contains(index) else { return }
        let changed = index != selected
        selected = index
        for (offset, tab) in tabs.enumerated() { tab.isChosen = offset == index }
        let target = tabs[index].frame.insetBy(dx: 0, dy: (Theme.rowHeight - 28) / 2)
        if animated && !Theme.reduceMotion {
            OffMainCallbacks.animate { context in
                context.duration = 0.24
                context.timingFunction = Theme.easeOut
                pill.animator().frame = target
            }
        } else {
            pill.frame = target
        }
        if changed { onSelect?(index) }
    }

    func mark(_ index: Int, _ needsAccess: Bool, name: String) {
        let tab = tabs[index]
        dot.isHidden = !needsAccess
        let width = ceil(tab.attributedTitle.size().width)
        dot.frame = NSRect(x: tab.frame.midX + width / 2 + 4, y: tab.frame.midY - 3, width: 6, height: 6)
        tab.setAccessibilityLabel(needsAccess ? name + ", needs access" : name)
    }
}
