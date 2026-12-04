import AppKit
import CielCore
import CoreImage
import QuartzCore

final class ActionIcon: NSView {
    var action: WindowAction? { didSet { needsDisplay = true } }
    var line = Theme.secondary { didSet { needsDisplay = true } }
    var ink = Theme.text { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let screen = bounds.insetBy(dx: 2, dy: 5)
        let border = NSBezierPath(roundedRect: screen, xRadius: 3, yRadius: 3)
        line.setStroke()
        border.lineWidth = 1.2
        border.stroke()
        if let unit = action?.unitRect {
            let area = screen.insetBy(dx: 2.5, dy: 2.5)
            let part = CGRect(
                x: area.minX + unit.minX * area.width, y: area.minY + unit.minY * area.height,
                width: unit.width * area.width, height: unit.height * area.height)
            ink.withAlphaComponent(0.8).setFill()
            NSBezierPath(roundedRect: part, xRadius: 0.8, yRadius: 0.8).fill()
        } else {
            let symbol =
                action == .nextDisplay
                ? "arrow.right"
                : action == .previousDisplay
                    ? "arrow.left"
                    : action == .restore
                        ? "arrow.uturn.backward"
                        : action == .minimize ? "chevron.down" : "rectangle.center.inset.filled"
            NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [ink]))?.draw(
                    in: screen.insetBy(dx: 4, dy: 1))
        }
    }
}

final class ResultRow: NSTableRowView {
    private let hoverLayer = CALayer()
    private var tracking: NSTrackingArea?
    let meaningRule = Divider()
    var opensMeaning = false { didSet { meaningRule.isHidden = !opensMeaning } }
    static func rule(in bounds: NSRect) -> NSRect {
        NSRect(x: 0, y: 9, width: Theme.rule, height: max(0, bounds.height - 18))
    }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        hoverLayer.backgroundColor = Theme.cg(Theme.faint, in: self)
        hoverLayer.opacity = 0
        layer?.addSublayer(hoverLayer)
        meaningRule.isHidden = true
        addSubview(meaningRule)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        hoverLayer.backgroundColor = Theme.cg(Theme.faint, in: self)
        hoverLayer.frame = Self.rule(in: bounds)
        meaningRule.frame = NSRect(
            x: ResultCell.margin, y: isFlipped ? 0 : bounds.height - 1,
            width: max(0, bounds.width - ResultCell.margin * 2), height: 1)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
        needsDisplay = true
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }
    private func hover(_ visible: Bool, animated: Bool) {
        let animate = animated && Theme.motion() != .still
        CATransaction.begin()
        CATransaction.setDisableActions(!animate)
        CATransaction.setAnimationDuration(Theme.hoverDuration)
        CATransaction.setAnimationTimingFunction(Theme.easeOut)
        if !animate { hoverLayer.removeAllAnimations() }
        hoverLayer.opacity = visible && !isSelected ? 1 : 0
        CATransaction.commit()
    }
    override var isSelected: Bool {
        didSet { if isSelected { hover(false, animated: false) } }
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        hover(false, animated: false)
    }
    override func mouseEntered(with event: NSEvent) { hover(true, animated: true) }
    override func mouseExited(with event: NSEvent) { hover(false, animated: true) }
    override func drawSelection(in dirtyRect: NSRect) {
        Theme.accent.setFill()
        Self.rule(in: bounds).fill()
    }
    override var isEmphasized: Bool {
        get { true }
        set {}
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

final class ResultCell: NSTableCellView {
    let appIcon = NSImageView()
    let commandIcon = ActionIcon()
    let titleLabel = Theme.label("", size: 16)
    let hintLabel = Theme.label("", size: 14, color: Theme.secondary)
    let folderLabel = Theme.label("", size: 11.5, color: Theme.idle)
    private var representedID: String?
    private var currentIconPath: String?
    private var isFile = false
    private var isNotice = false
    private static var loggedFirstApp: (label: String, font: NSFont)?
    private let grayscale: [CIFilter] = {
        guard let filter = CIFilter(name: "CIColorControls") else { return [] }
        filter.setValue(0, forKey: kCIInputSaturationKey)
        return [filter]
    }()
    static let folderWidth: CGFloat = 140
    static let margin: CGFloat = 26
    static let textEdge: CGFloat = 62
    static let hintWidth: CGFloat = 32
    static let drawingSlack: CGFloat = 8
    static func room(in width: CGFloat) -> CGFloat { max(0, width - textEdge - margin - hintWidth - 8) }
    override var isFlipped: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        for view in [appIcon, commandIcon, titleLabel, folderLabel, hintLabel] {
            addSubview(view)
            view.setAccessibilityElement(false)
            (view as? NSControl)?.cell?.setAccessibilityElement(false)
        }
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        appIcon.wantsLayer = true
        hintLabel.alignment = .right
        folderLabel.font = Theme.mono(11.5)
        folderLabel.lineBreakMode = .byTruncatingHead
        folderLabel.alignment = .right
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        appIcon.frame = NSRect(x: Self.margin, y: 11, width: 22, height: 22)
        commandIcon.frame = NSRect(x: Self.margin - 1, y: 10, width: 24, height: 24)
        let room = Self.room(in: bounds.width)
        let spare = room - ceil(titleLabel.intrinsicContentSize.width) - Self.drawingSlack - 8
        let natural = ceil(folderLabel.intrinsicContentSize.width) + Self.drawingSlack
        let folder = folderLabel.isHidden ? 0 : min(room, natural, max(Self.folderWidth, spare))
        let title = folderLabel.isHidden ? room : max(0, room - folder - 8)
        titleLabel.frame = NSRect(x: Self.textEdge, y: 11, width: title, height: 22)
        folderLabel.frame = NSRect(x: Self.textEdge + room - folder, y: 14, width: folder, height: 16)
        hintLabel.frame = NSRect(
            x: bounds.width - Self.margin - Self.hintWidth, y: 12, width: Self.hintWidth, height: 20)
    }
    func mark(index: Int, selected: Bool, showKeys: Bool) {
        hintLabel.stringValue = isNotice ? "" : showKeys && index < 9 ? "⌘\(index + 1)" : selected ? "↵" : ""
        titleLabel.textColor = selected ? Theme.text : Theme.idle
        hintLabel.textColor = Theme.secondary
        folderLabel.textColor = selected ? Theme.secondary : Theme.idle
        appIcon.contentTintColor = selected ? Theme.text : Theme.idle
        let quiet = !selected && isFile
        appIcon.alphaValue = quiet ? 0.55 : 1
        appIcon.contentFilters = quiet ? grayscale : []
        commandIcon.line = selected ? Theme.secondary : Theme.faint
        commandIcon.ink = selected ? Theme.text : Theme.idle
    }
    func configure(_ entry: SearchEntry, index: Int, icons: IconCache, selected: Bool, showKeys: Bool) {
        representedID = entry.id
        currentIconPath = entry.path
        isFile = entry.kind == .file
        isNotice = entry.notice != nil
        titleLabel.stringValue = entry.title
        titleLabel.lineBreakMode = entry.kind == .file ? .byTruncatingMiddle : .byTruncatingTail
        folderLabel.stringValue = entry.kind == .file ? entry.subtitle : ""
        folderLabel.isHidden = entry.kind != .file
        needsLayout = true
        toolTip = entry.kind == .file ? entry.path : entry.title
        mark(index: index, selected: selected, showKeys: showKeys)
        appIcon.isHidden = entry.kind == .window
        commandIcon.isHidden = entry.kind != .window
        if let path = entry.path {
            appIcon.image = icons.icon(for: path) { [weak self] loadedPath, image in
                guard let self, self.representedID == entry.id, self.currentIconPath == loadedPath else {
                    return
                }
                self.appIcon.image = image
            }
        } else {
            appIcon.image = (entry.utility?.symbolName ?? entry.notice?.symbolName).flatMap {
                NSImage(systemSymbolName: $0, accessibilityDescription: nil)
            }
        }
        commandIcon.action = entry.action
        let label = entry.subtitle.isEmpty ? entry.title : entry.title + ", " + entry.subtitle
        setAccessibilityLabel(label)
        guard index == 0, entry.kind == .application, let font = titleLabel.font,
            Self.loggedFirstApp?.label != label || Self.loggedFirstApp?.font != font
        else { return }
        Self.loggedFirstApp = (label, font)
        NSLog("Ciel: type drawn: first app row %@: %@", label, drawnFont)
    }

    var drawnFont: String { titleLabel.font.map(Typography.describe) ?? "none" }
}

extension UtilityCommand {
    var symbolName: String {
        switch self {
        case .settings: "slider.horizontal.3"
        case .rescan: "arrow.clockwise"
        }
    }
}

extension LauncherNotice {
    var symbolName: String {
        switch self {
        case .whatsNew: "sparkles"
        case .update: "arrow.down.circle"
        }
    }
}
