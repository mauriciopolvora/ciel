import AppKit
import CielCore

final class InfoButton: NSButton {
    var onHover: ((Bool) -> Void)?
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(next)
        area = next
    }
    override func mouseEntered(with event: NSEvent) {
        contentTintColor = Theme.text
        onHover?(true)
    }
    override func mouseExited(with event: NSEvent) {
        contentTintColor = Theme.idle
        onHover?(false)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class TipView: SurfaceView {
    var onHover: ((Bool) -> Void)?
    private var focused = false
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(next)
        area = next
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override var acceptsFirstResponder: Bool { !isHidden }
    override func becomeFirstResponder() -> Bool {
        focused = true
        refreshSurface()
        return true
    }
    override func resignFirstResponder() -> Bool {
        focused = false
        refreshSurface()
        return true
    }
    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 53 else { return super.keyDown(with: event) }
        window?.cancelOperation(self)
    }
    override func refreshSurface() {
        super.refreshSurface()
        guard focused else { return }
        layer?.borderWidth = 2
        layer?.borderColor = Theme.cg(Theme.text, in: self)
    }
}

@MainActor final class FilesPane: NSObject {
    enum Focus: Equatable {
        case access, addFolder, addExclusion
        case folder(Int)
        case exclusion(Int)
    }
    static let logRowHeight: CGFloat = 36
    static let rowHeight: CGFloat = 44
    static let cellLimit: CGFloat = 150
    static let headingHeight: CGFloat = 30
    static let bannerTextCap: CGFloat = 44
    static let ledger: [CGFloat] = [1.15, 1, 1]
    static let gap: CGFloat = 32
    let view = FlippedView(frame: NSRect(x: 0, y: 0, width: SettingsController.width, height: 400))
    let banner = FlippedView()
    let bannerRule = FillView()
    let bannerText = Theme.wrapping("", size: 16, color: Theme.text)
    let bannerHint = Theme.label("", size: 12, color: Theme.secondary)
    let allowButton = TextButton.link("Allow Access…")
    let body = FlippedView()
    let card = FlippedView()
    let fileHeading = Theme.label("Search files", size: 14)
    let meaningHeading = Theme.label("By meaning", size: 14)
    let fileRule = Divider(frame: .zero)
    let heroRule = Divider(frame: .zero)
    let divider = Divider(frame: .zero)
    let meaningRule = Divider(frame: .zero)
    let fileSwitch = MonochromeSwitch(frame: .zero)
    let fileCount = Theme.title("0", size: 84)
    let fileMeter = Meter(frame: .zero)
    let fileCaption = Theme.wrapping("", size: 12, color: Theme.secondary)
    let rebuildButton = TextButton(
        size: 12, color: Theme.secondary, underline: true, target: nil, action: nil)
    let meaningSwitch = MonochromeSwitch(frame: .zero)
    let infoButton = InfoButton(frame: .zero)
    let tip = TipView(frame: .zero)
    let meaningCount = FilesPane.mono(12)
    let meaningCaption = Theme.label("", size: 12, color: Theme.secondary)
    let meaningMeter = Meter(frame: .zero)
    let meaningSize = Theme.label("", size: 12, color: Theme.secondary)
    let powerNote = Theme.label("", size: 12, color: Theme.secondary)
    let modelText = Theme.wrapping("", size: 12, color: Theme.secondary)
    let modelButton = TextButton.link("Download")
    let logBox = FlippedView()
    let form = FlippedView()
    let accessPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let accessStatus = SettingsController.status()
    let addFolderButton = TextButton.link("Add Folder…")
    let addExclusionButton = TextButton.link("Add Exclusion…")
    private(set) var folderRemoves: [NSButton] = []
    private(set) var exclusionRemoves: [NSButton] = []
    private(set) var showsBanner = false
    private(set) var width = SettingsController.width
    private(set) var margin: CGFloat = 32
    private var formParts: [(NSTextField, RowGroup)] = []
    var column: CGFloat { min(SettingsController.groupWidth, max(width - margin * 2, 0)) }
    var onChange: (() -> Void)?
    var onMeaningChange: (() -> Void)?
    var onHeightChange: (() -> Void)?
    var choose: @MainActor (_ title: String) -> String? = FilesPane.chooseFolder
    var announce: @MainActor (String) -> Void = { NSAccessibility.announce($0) }
    let preferences: Preferences
    private let store: FileIndexStore
    private let home: String
    private let open: @MainActor (URL) -> Void
    let meaning: ModelStore
    private let meaningStats: @MainActor () -> MeaningStats
    private let meaningModel: @MainActor () -> MeaningModel?
    private let history: SearchHistory
    private var shownLog: SearchLog?
    private var loggedFont: String?
    private var bannerHeight: CGFloat = 64
    private var tipPinned = false
    private var outsideClicks: Any?
    private var resignKey: Cleanup?
    private var hover: Task<Void, Never>?
    private var bounce: Task<Void, Never>?
    private var collapsing = false
    private var intent: Intent?
    var pointerInput: @MainActor () -> Bool = { ![.keyDown, .keyUp].contains(NSApp.currentEvent?.type) }
    private var modelChanges: Cleanup?

    init(
        store: FileIndexStore, meaning: ModelStore, preferences: Preferences = Preferences(),
        home: String = NSHomeDirectory(), history: SearchHistory = .shared,
        meaningStats: @escaping @MainActor () -> MeaningStats = { MeaningStore.shared.stats },
        meaningModel: @escaping @MainActor () -> MeaningModel? = { MeaningStore.shared.liveModel },
        open: @escaping @MainActor (URL) -> Void
    ) {
        self.store = store
        self.meaning = meaning
        self.preferences = preferences
        self.home = home
        self.history = history
        self.meaningStats = meaningStats
        self.meaningModel = meaningModel
        self.open = open
        super.init()
        for (button, name, action) in [
            (addFolderButton, "Add Folder…", #selector(addFolder)),
            (addExclusionButton, "Add Exclusion…", #selector(addExclusion)),
            (rebuildButton, "Rebuild Index", #selector(rebuild)),
        ] {
            button.text = name
            button.target = self
            button.action = action
        }
        rebuildButton.setAccessibilityLabel("Rebuild index")
        buildBanner()
        view.addSubview(body)
        buildCard()
        for view in [card, logBox, form] { body.addSubview(view) }
        accessPopup.addItems(withTitles: FileAccessMode.allCases.map(\.title))
        accessPopup.target = self
        accessPopup.action = #selector(chooseAccess)
        accessPopup.isBordered = false
        accessPopup.font = Theme.body(13.5)
        accessPopup.setAccessibilityLabel("Access")
        buildTip()
        buildForm()
        layoutCard()
        refresh()
    }

    func layout(width: CGFloat, margin: CGFloat) {
        self.width = width
        self.margin = margin
        layoutCard()
        layoutBanner()
        layoutForm()
        buildLog()
        refresh()
        let font = drawnFont
        guard font != loggedFont else { return }
        loggedFont = font
        NSLog("Ciel: type drawn: files count %@", font)
    }

    var drawnFont: String { fileCount.font.map(Typography.describe) ?? "none" }

    var observesModel: Bool { modelChanges != nil }

    func observeModel(_ on: Bool) {
        guard on else {
            modelChanges = nil
            return
        }
        guard modelChanges == nil else { return }
        modelChanges = NotificationCenter.default.observe(MeaningModel.changed) { [weak self] sender in
            guard let self, let model = meaningModel(), sender == ObjectIdentifier(model) else { return }
            refresh()
        }
    }

    private static func mono(_ size: CGFloat) -> NSTextField {
        let label = Theme.label("", size: size, color: Theme.secondary)
        label.font = Theme.mono(size)
        return label
    }

    private func buildBanner() {
        banner.wantsLayer = true
        banner.layer?.masksToBounds = true
        banner.isHidden = true
        bannerRule.fill = Theme.blocked
        bannerText.font = Theme.voice(16)
        bannerText.maximumNumberOfLines = 2
        allowButton.target = self
        allowButton.action = #selector(allowAccess)
        allowButton.setAccessibilityLabel("Allow access to the blocked folders")
        for view in [bannerRule, bannerText, bannerHint, allowButton] { banner.addSubview(view) }
        view.addSubview(banner)
    }

    private func layoutBanner() {
        let inner = max(column - 16, 0)
        let fits =
            bannerText.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: inner, height: 200)).height ?? 20
        bannerText.frame = NSRect(x: 16, y: 0, width: inner, height: min(ceil(fits), Self.bannerTextCap))
        bannerHint.frame = NSRect(x: 16, y: bannerText.frame.maxY + 4, width: inner, height: 16)
        allowButton.sizeToFit()
        allowButton.frame.origin = NSPoint(x: 14, y: bannerHint.frame.maxY + 8)
        bannerHeight = allowButton.frame.maxY
        bannerRule.frame = NSRect(x: 0, y: 0, width: Theme.rule, height: bannerHeight)
    }

    private func buildCard() {
        for (toggle, label, action) in [
            (fileSwitch, "Search files", #selector(toggleFiles)),
            (meaningSwitch, "Meaning search", #selector(toggleMeaning)),
        ] {
            toggle.target = self
            toggle.action = action
            toggle.setAccessibilityLabel(label)
        }
        fileMeter.setAccessibilityLabel("File index")
        meaningMeter.setAccessibilityLabel("File names ready for meaning search")
        modelButton.alignment = .right
        for wrapped in [fileCaption, modelText] { wrapped.maximumNumberOfLines = 0 }
        infoButton.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        infoButton.isBordered = false
        infoButton.imagePosition = .imageOnly
        infoButton.contentTintColor = Theme.idle
        infoButton.target = self
        infoButton.action = #selector(toggleTip)
        infoButton.setAccessibilityLabel("About meaning search")
        infoButton.onHover = { [weak self] inside in self?.hovered(inside) }
        for view in [
            fileRule, fileHeading, fileSwitch, heroRule, fileCount, fileMeter, fileCaption, rebuildButton,
            divider, meaningHeading, meaningSwitch, infoButton, meaningMeter, meaningCount, meaningCaption,
            meaningSize, powerNote, modelText, modelButton, meaningRule,
        ] {
            card.addSubview(view)
        }
    }

    private func fitCount(size: CGFloat, width: CGFloat) {
        func needed(_ size: CGFloat) -> CGFloat {
            fileCount.font = Typography.font(.number, size: size)
            return ceil(fileCount.cell?.cellSize.width ?? 0)
        }
        let full = needed(size)
        guard full > width, full > 0 else { return }
        var fitted = floor(size * width / full)
        while fitted > 12, needed(fitted) > width { fitted -= 1 }
        fileCount.font = Typography.font(.number, size: fitted)
    }

    private func layoutCard() {
        let inner = column
        let narrow = margin < 32
        var y: CGFloat = 0
        func row(_ rule: Divider, _ title: NSTextField, _ toggle: MonochromeSwitch) {
            rule.frame = NSRect(x: 0, y: y, width: inner, height: 1)
            title.sizeToFit()
            title.frame.origin = NSPoint(x: 0, y: y + ((Self.rowHeight - title.frame.height) / 2).rounded())
            toggle.frame = NSRect(x: inner - 38, y: y + 8, width: 38, height: 28)
            y += Self.rowHeight
        }
        row(fileRule, fileHeading, fileSwitch)
        heroRule.frame = NSRect(x: 0, y: y, width: inner, height: 1)
        fitCount(size: narrow ? 60 : 84, width: inner)
        let count = ceil(fileCount.cell?.cellSize.height ?? 100)
        fileCount.frame = NSRect(x: 0, y: y + 18, width: inner, height: count)
        fileMeter.frame = NSRect(x: 0, y: fileCount.frame.maxY + 8, width: inner, height: 2)
        rebuildButton.sizeToFit()
        let link = rebuildButton.frame.width
        let captionWidth = narrow ? inner : max(inner - link - 16, 0)
        fileCaption.frame = NSRect(
            x: 0, y: fileMeter.frame.maxY + 12, width: captionWidth,
            height: Self.height(of: fileCaption, width: captionWidth))
        rebuildButton.frame.origin =
            narrow
            ? NSPoint(x: 0, y: fileCaption.frame.maxY + 8)
            : NSPoint(x: inner - link, y: Self.baseline(of: rebuildButton, on: fileCaption))
        y = max(fileCaption.frame.maxY, rebuildButton.frame.maxY) + 22
        let top = y
        row(divider, meaningHeading, meaningSwitch)
        infoButton.frame = NSRect(x: meaningHeading.frame.maxX + 4, y: top + 10, width: 24, height: 24)
        meaningMeter.frame = NSRect(x: 0, y: y, width: inner, height: 2)
        y = meaningMeter.frame.maxY + 12
        let counted = ceil(meaningCount.attributedStringValue.size().width) + 4
        let captioned = ceil(meaningCaption.attributedStringValue.size().width) + 4
        let sized =
            meaningSize.stringValue.isEmpty ? 0 : ceil(meaningSize.attributedStringValue.size().width) + 4
        let together = sized == 0 || counted + captioned + 16 + sized <= inner
        meaningCount.frame = NSRect(x: 0, y: y, width: counted, height: 16)
        meaningCaption.frame = NSRect(
            x: counted, y: y, width: max(inner - counted - (together && sized > 0 ? sized + 16 : 0), 0),
            height: 16)
        if !together { y += 22 }
        meaningSize.alignment = together ? .right : .left
        meaningSize.frame = NSRect(
            x: together ? inner - sized : 0, y: y, width: together ? sized : inner, height: 16)
        y += 16
        powerNote.isHidden = powerNote.stringValue.isEmpty
        if !powerNote.isHidden {
            powerNote.frame = NSRect(x: 0, y: y + 6, width: inner, height: 16)
            y = powerNote.frame.maxY
        }
        let text = max(inner - 98, 0)
        modelText.frame = NSRect(
            x: 0, y: y + 10, width: text,
            height: max(Self.height(of: modelText, width: text), Self.twoLines(of: modelText, width: text)))
        modelButton.sizeToFit()
        modelButton.frame = NSRect(
            x: inner - 90, y: Self.baseline(of: modelButton, on: modelText), width: 90,
            height: modelButton.frame.height)
        meaningRule.frame = NSRect(x: 0, y: modelText.frame.maxY + 14, width: inner, height: 1)
        card.frame = NSRect(x: margin, y: 0, width: inner, height: meaningRule.frame.maxY)
    }

    private static func height(of label: NSTextField, width: CGFloat) -> CGFloat {
        ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 2000)).height ?? 16)
    }

    private static func twoLines(of label: NSTextField, width: CGFloat) -> CGFloat {
        let probe = Theme.wrapping("Ag\nAg", size: 12)
        probe.font = label.font
        return height(of: probe, width: width)
    }

    private static func baseline(of button: NSButton, on label: NSTextField) -> CGFloat {
        (label.frame.minY + label.firstBaselineOffsetFromTop - button.firstBaselineOffsetFromTop).rounded()
    }

    private func buildTip() {
        tip.isFloating = true
        tip.refreshSurface()
        tip.isHidden = true
        tip.setAccessibilityElement(true)
        tip.setAccessibilityRole(.group)
        tip.setAccessibilityLabel("About meaning search")
        tip.onHover = { [weak self] inside in self?.hoveredTip(inside) }
        let width: CGFloat = 268 - 32
        let lead = Theme.wrapping("", size: 12)
        let about = NSMutableAttributedString(
            string: "Meaning search",
            attributes: [
                .font: Theme.body(12, weight: .semibold), .foregroundColor: Theme.text,
            ])
        about.append(
            NSAttributedString(
                string: " finds a file by what its name means, not only by its letters."
                    + " It reads names and folders, not what is inside files.",
                attributes: [.font: Theme.body(12), .foregroundColor: Theme.text]))
        lead.attributedStringValue = about
        let example = FlippedView()
        let lines = [("You type ", "tax papers"), ("It can find ", "IRS 1040 2024.pdf")].map { said, shown in
            let line = Theme.label("", size: 12)
            let text = NSMutableAttributedString(
                string: said,
                attributes: [.font: Theme.body(12), .foregroundColor: Theme.secondary])
            text.append(
                NSAttributedString(
                    string: shown,
                    attributes: [.font: Theme.body(12), .foregroundColor: Theme.text]))
            line.attributedStringValue = text
            return line
        }
        let after = Theme.wrapping(
            "It runs on this Mac and adds results only when name search finds fewer than 5 files.",
            size: 12,
            color: Theme.secondary)
        func height(_ label: NSTextField) -> CGFloat {
            ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 400)).height ?? 16)
        }
        lead.frame = NSRect(x: 16, y: 14, width: width, height: height(lead))
        example.frame = NSRect(x: 16, y: lead.frame.maxY + 10, width: width, height: 52)
        for y in [0, example.frame.height - 1] {
            example.addSubview(Divider(frame: NSRect(x: 0, y: y, width: width, height: 1)))
        }
        for (index, line) in lines.enumerated() {
            line.frame = NSRect(x: 0, y: 8 + CGFloat(index) * 19, width: width, height: 17)
            example.addSubview(line)
        }
        after.frame = NSRect(x: 16, y: example.frame.maxY + 10, width: width, height: height(after))
        for view in [lead, example, after] { tip.addSubview(view) }
        tip.frame = NSRect(x: 0, y: 0, width: 268, height: after.frame.maxY + 14)
        view.addSubview(tip)
    }

    private func buildForm() {
        for view in form.subviews { view.removeFromSuperview() }
        formParts = []
        let settings = preferences.fileSettings
        var y: CGFloat = 0
        let access: [(NSView, [NSView])] = [
            (Theme.label("Search in", size: 14), [accessPopup]),
            (Theme.label("Access", size: 14), [accessStatus]),
        ]
        section("Access", access, at: &y)
        folderRemoves = paths(
            "Folders", settings.folders, removable: settings.folders.count > 1, #selector(removeFolder),
            add: addFolderButton, at: &y)
        exclusionRemoves = paths(
            "Excluded", settings.exclusions, removable: true, #selector(removeExclusion),
            add: addExclusionButton, at: &y)
        form.frame.size = NSSize(width: column, height: y - Self.gap)
    }

    private func section(_ title: String, _ lines: [(NSView, [NSView])], at y: inout CGFloat) {
        let header = Theme.heading(title)
        header.frame = NSRect(x: 0, y: y, width: column, height: 14)
        form.addSubview(header)
        let group = PreferencesController.rows(lines, at: y + 24, width: column, in: form)
        group.frame.origin.x = 0
        formParts.append((header, group))
        y = group.frame.maxY + Self.gap
    }

    private func layoutForm() {
        for (header, group) in formParts {
            header.frame.size.width = column
            group.reflow(width: column)
        }
        form.frame.size.width = column
    }

    private func paths(
        _ title: String, _ paths: [String], removable: Bool, _ action: Selector, add: NSButton,
        at y: inout CGFloat
    ) -> [NSButton] {
        var removes: [NSButton] = []
        var lines: [(NSView, [NSView])] = []
        for (index, path) in paths.enumerated() {
            let shown = FilesText.display(path, home: home)
            let label = Theme.label(shown, size: 14)
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = path
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let remove = TextButton.link("Remove", target: self, action: action)
            remove.tag = index
            remove.identifier = NSUserInterfaceItemIdentifier(path)
            remove.setAccessibilityLabel("Remove \(shown) from \(title)")
            remove.isHidden = !removable
            if removable { removes.append(remove) }
            lines.append((label as NSView, [remove as NSView]))
        }
        section(title, lines + [(add as NSView, [])], at: &y)
        return removes
    }

    private func buildLog() {
        shownLog = history.log
        for view in logBox.subviews { view.removeFromSuperview() }
        let entries = history.log.entries
        let inner = column
        let gap: CGFloat = 12
        let unit = max(inner - gap * 2, 0) / Self.ledger.reduce(0, +)
        let widths = Self.ledger.map { ($0 * unit).rounded(.down) }
        let starts = [0, widths[0] + gap, widths[0] + widths[1] + gap * 2]
        let title = Theme.heading("Last searches")
        title.frame = NSRect(x: 0, y: 0, width: inner, height: 14)
        logBox.addSubview(title)
        var y: CGFloat = 24
        for (index, name) in ["Query", "By name", "By meaning"].enumerated() {
            let heading = Theme.heading(name)
            let shown = ceil(heading.cell?.cellSize.height ?? 14)
            heading.frame = NSRect(
                x: starts[index], y: y + ((Self.headingHeight - shown) / 2).rounded(), width: widths[index],
                height: shown)
            logBox.addSubview(heading)
        }
        y += Self.headingHeight
        logBox.addSubview(Divider(frame: NSRect(x: 0, y: y - 1, width: inner, height: 1)))
        let rows: [[NSView]] = entries.map { entry in
            let query = Theme.label(entry.query, size: 14)
            query.toolTip = entry.query
            let meaning: [NSTextField] =
                if case .ran(let pass) = entry.meaning { Self.pass(pass, column: "By meaning") } else {
                    [Self.quiet(entry.meaning.text, detail: entry.meaning.detail, column: "By meaning, ")]
                }
            return [query] + Self.pass(entry.name, column: "By name") + meaning
        }
        var cells = rows.map { row in
            [[row[0]], Array(row[1...2]), Array(row[3...])]
        }
        let stacked =
            margin < 32
            || cells.contains { row in
                (1...2).contains { column in
                    let parts = row[column]
                    return parts.count == 2
                        && Self.width(of: parts[0]) + 8 + Self.width(of: parts[1])
                            > min(widths[column], Self.cellLimit)
                }
            }
        if cells.isEmpty {
            let none = Theme.title("No searches yet", size: 15, color: Theme.idle)
            none.toolTip = none.stringValue
            cells = [[[none]]]
        }
        for row in cells {
            var bottom: CGFloat = y + Self.logRowHeight
            var frames: [(NSView, NSRect)] = []
            for (column, parts) in row.enumerated() {
                let width = column == 0 ? widths[0] : min(widths[column], Self.cellLimit)
                let x = column == 0 ? starts[0] : starts[column] + widths[column] - width
                for (part, frame) in Self.cell(parts, x: x, width: width, stacked: column > 0 && stacked) {
                    frames.append((part, frame))
                    bottom = max(bottom, y + frame.maxY + 16)
                }
            }
            let height = bottom - y
            let content = frames.map(\.1).reduce(CGRect.null) { $0.union($1) }
            let shift = ((height - content.height) / 2).rounded() - content.minY
            for (part, frame) in frames {
                part.frame = frame.offsetBy(dx: 0, dy: y + shift)
                logBox.addSubview(part)
            }
            y = bottom
            logBox.addSubview(Divider(frame: NSRect(x: 0, y: y - 1, width: inner, height: 1)))
        }
        let foot = Theme.wrapping("Stays on this Mac. Clears when Ciel quits.", size: 12, color: Theme.idle)
        foot.frame = NSRect(x: 0, y: y + 12, width: inner, height: Self.height(of: foot, width: inner))
        logBox.addSubview(foot)
        logBox.frame = NSRect(
            x: margin, y: card.frame.maxY + Self.gap + 8, width: inner, height: foot.frame.maxY)
    }

    private static func cell(_ parts: [NSView], x: CGFloat, width: CGFloat, stacked: Bool) -> [(
        NSView, NSRect
    )] {
        guard parts.count == 2, let count = parts[0] as? NSTextField, let time = parts[1] as? NSTextField
        else {
            return parts.compactMap { part in
                guard let label = part as? NSTextField else { return nil }
                label.alignment = stacked ? .right : .left
                return (
                    label, NSRect(x: x, y: 0, width: width, height: ceil(label.cell?.cellSize.height ?? 17))
                )
            }
        }
        let high = ceil(count.cell?.cellSize.height ?? 17)
        let low = ceil(time.cell?.cellSize.height ?? 15)
        let timeWidth = min(width, self.width(of: time))
        time.alignment = .right
        if stacked {
            count.alignment = .right
            return [
                (count, NSRect(x: x, y: 0, width: width, height: high)),
                (time, NSRect(x: x + width - timeWidth, y: high + 2, width: timeWidth, height: low)),
            ]
        }
        count.alignment = .left
        let countWidth = max(width - timeWidth - 8, 0)
        let countLine = count.font.map { $0.ascender } ?? high
        let timeLine = time.font.map { $0.ascender } ?? low
        return [
            (count, NSRect(x: x, y: 0, width: countWidth, height: high)),
            (
                time,
                NSRect(
                    x: x + width - timeWidth, y: (countLine - timeLine).rounded(), width: timeWidth,
                    height: low)
            ),
        ]
    }

    private static func pass(_ pass: SearchLog.Pass, column: String) -> [NSTextField] {
        let count = Theme.label(pass.files, size: 14)
        count.toolTip = pass.text
        count.setAccessibilityLabel("\(column), \(pass.files), \(pass.time)")
        let time = mono(12)
        time.attributedStringValue = readout(pass.time, color: Theme.idle)
        time.toolTip = pass.text
        time.setAccessibilityElement(false)
        return [count, time]
    }

    private static func quiet(_ text: String, detail: String, column: String) -> NSTextField {
        let label = Theme.label(text, size: 14, color: Theme.idle)
        label.toolTip = detail
        label.setAccessibilityLabel(column + detail)
        return label
    }

    private static func width(of view: NSView) -> CGFloat {
        guard let label = view as? NSTextField else { return 0 }
        return ceil(label.attributedStringValue.size().width) + 4
    }

    private func arrange() {
        guard !collapsing else { return }
        let top = showsBanner ? bannerHeight + Self.gap : 0
        banner.frame = NSRect(x: margin, y: 0, width: column, height: showsBanner ? bannerHeight : 0)
        card.frame.origin = NSPoint(x: margin, y: 0)
        logBox.frame.origin = NSPoint(x: margin, y: card.frame.maxY + Self.gap + 8)
        form.frame.origin = NSPoint(x: margin, y: logBox.frame.maxY + Self.gap + 8)
        body.frame = NSRect(x: 0, y: top, width: width, height: form.frame.maxY)
        placeTip()
        let height = body.frame.maxY + Self.gap
        view.setFrameSize(NSSize(width: width, height: view.frame.height))
        guard view.frame.height != height else { return }
        view.setFrameSize(NSSize(width: width, height: height))
        onHeightChange?()
    }

    func refresh() {
        let settings = preferences.fileSettings
        let status = store.status
        let filesOn = preferences.fileSearchEnabled
        fileSwitch.state = filesOn ? .on : .off
        fileCount.stringValue = FilesText.count(status.count)
        fileCount.textColor = filesOn ? Theme.text : Theme.idle
        fileCount.setAccessibilityLabel(status.summary)
        fileCaption.attributedStringValue = Self.caption(
            scope: FilesText.scope(
                folders: settings.folders, home: home, blocked: status.access.denied.count),
            updated: status.phase == .indexing
                ? "indexing…" : status.updated.map { "updated " + Self.updatedText($0) },
            milliseconds: history.log.lastNameMilliseconds)
        fileMeter.fraction =
            switch status.phase {
            case .off: 0
            case .indexing: nil
            case .ready: 1
            }
        rebuildButton.isEnabled = status.phase == .ready
        refreshMeaning(filesOn: filesOn)
        layoutCard()
        accessPopup.selectItem(at: FileAccessMode.allCases.firstIndex(of: settings.access) ?? 0)
        let line = Self.accessLine(settings.access, status: status)
        let blocked = line.state == .partly || line.state == .denied
        let note = blocked ? status.access.note : nil
        accessStatus.stringValue = line.text
        accessStatus.textColor = blocked ? Theme.blocked : Theme.secondary
        accessStatus.toolTip = note
        accessStatus.setAccessibilityLabel([line.text, note].compactMap { $0 }.joined(separator: ". "))
        if history.log != shownLog { buildLog() }
        refreshBanner(
            Self.banner(settings.access, status: status), hint: settings.access.allowHint,
            style: bannerStyle(status))
        arrange()
    }

    private func refreshMeaning(filesOn: Bool) {
        let ready = meaning.state == .ready
        let on = filesOn && preferences.meaningSearchEnabled && ready
        if !filesOn {
            bounce?.cancel()
            bounce = nil
        }
        if bounce == nil { meaningSwitch.state = on ? .on : .off }
        meaningSwitch.isEnabled = filesOn
        meaningSwitch.setAccessibilityHelp(filesOn ? nil : "Turn on Search files first")
        let stats = meaningStats()
        meaningCount.stringValue = FilesText.count(stats.embedded)
        meaningCount.textColor = on ? Theme.text : Theme.secondary
        meaningCaption.attributedStringValue = Self.readout(stats.caption, color: Theme.secondary)
        meaningMeter.fraction = stats.fraction
        meaningSize.attributedStringValue = Self.readout(stats.sizeText ?? "", color: Theme.secondary)
        powerNote.stringValue = stats.paceNote ?? ""
        if ready {
            modelText.attributedStringValue = Self.life(stats.model)
        } else {
            modelText.stringValue = FilesText.model(meaning.state, size: meaning.model.size)
            modelText.textColor =
                switch meaning.state {
                case .failed: Theme.text
                default: Theme.secondary
                }
        }
        let model = meaning.state.status(for: meaning.model)
        modelButton.text = model.action.rawValue
        modelButton.isEnabled = model.actionEnabled
        modelButton.setAccessibilityLabel("\(model.action.rawValue) meaning model")
    }

    private static func life(_ life: ModelLife) -> NSAttributedString {
        let font = Theme.body(12)
        let text = NSMutableAttributedString(
            string: life.text, attributes: [.font: font, .foregroundColor: Theme.text])
        if let detail = life.detail {
            text.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            text.append(readout(detail, color: Theme.secondary))
        }
        return text
    }

    private struct Intent {
        let style: MotionStyle
        let access: FolderAccess
        let fullDisk: Bool
        let at: TimeInterval
    }

    private func noteIntent() {
        let status = store.status
        intent = Intent(
            style: Theme.motion(pointer: pointerInput()), access: status.access,
            fullDisk: status.fullDiskAllowed, at: ProcessInfo.processInfo.systemUptime)
    }

    private func bannerStyle(_ status: FileIndexStatus) -> MotionStyle {
        guard let intent, view.window != nil, ProcessInfo.processInfo.systemUptime - intent.at < 5 else {
            intent = nil
            return .still
        }
        if status.access != intent.access || status.fullDiskAllowed != intent.fullDisk { self.intent = nil }
        return intent.style
    }

    private func refreshBanner(_ text: String?, hint: String, style: MotionStyle) {
        if let text {
            bannerText.stringValue = text
            bannerHint.stringValue = hint
            layoutBanner()
        }
        let shows = text != nil
        guard shows != showsBanner else { return }
        showsBanner = shows
        intent = nil
        guard !shows, style != .still else {
            banner.isHidden = !shows
            banner.alphaValue = 1
            return
        }
        showsBanner = true
        collapsing = true
        if style == .full { return collapse(from: body.frame.minY) }
        OffMainCallbacks.animate(
            { context in
                context.duration = 0.2
                banner.animator().alphaValue = 0
            },
            completion: { [weak self] in
                Task { @MainActor in self?.collapsed() }
            })
    }

    private func collapse(from top: CGFloat) {
        OffMainCallbacks.animate { context in
            context.duration = 0.2
            banner.animator().alphaValue = 0
        }
        OffMainCallbacks.animate(
            { context in
                context.duration = 0.32
                context.timingFunction = Theme.easeOut
                banner.animator().frame.size.height = 0
                body.animator().frame.origin.y = top - bannerHeight - Self.gap
                if !tip.isHidden { tip.animator().frame.origin = tipOrigin(shift: -bannerHeight - Self.gap) }
            },
            completion: { [weak self] in
                Task { @MainActor in self?.collapsed() }
            })
    }

    private func collapsed() {
        collapsing = false
        banner.alphaValue = 1
        guard Self.banner(preferences.fileSettings.access, status: store.status) == nil else {
            return refresh()
        }
        showsBanner = false
        banner.isHidden = true
        arrange()
        if !tip.isHidden { placeTip() }
    }

    private func hovered(_ inside: Bool) {
        hover?.cancel()
        guard inside || !tipPinned else { return }
        hover = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(inside ? 400 : 300))
            guard let self, !Task.isCancelled else { return }
            if inside { showTip() } else { hideTip() }
        }
    }

    private func hoveredTip(_ inside: Bool) {
        if inside { hover?.cancel() } else { hovered(false) }
    }

    @objc private func toggleTip() {
        hover?.cancel()
        guard tip.isHidden || !tipPinned else {
            hideTip()
            return
        }
        tipPinned = true
        let clicked = NSApp.currentEvent?.type == .leftMouseUp
        showTip(style: Theme.motion(pointer: clicked))
        tip.scrollToVisible(tip.bounds)
        guard !clicked else { return }
        view.window?.makeFirstResponder(tip)
    }

    private func placeTip() {
        tip.frame.origin = tipOrigin()
    }

    private func tipOrigin(shift: CGFloat = 0) -> NSPoint {
        guard let card = infoButton.superview else { return tip.frame.origin }
        let button = card.convert(infoButton.frame, to: view).offsetBy(dx: 0, dy: shift)
        let shown = view.visibleRect
        let height = tip.frame.height
        let left = card.convert(card.bounds, to: view).minX
        let inside = { (origin: NSPoint) in
            NSPoint(
                x: max(min(origin.x, shown.maxX - self.tip.frame.width), shown.minX),
                y: max(min(origin.y, shown.maxY - height), shown.minY))
        }
        let below = button.maxY + 8
        if below >= shown.minY && below + height <= shown.maxY { return inside(NSPoint(x: left, y: below)) }
        let above = button.minY - 8 - height
        if above >= shown.minY && above + height <= shown.maxY { return inside(NSPoint(x: left, y: above)) }
        return inside(NSPoint(x: button.maxX + 8, y: button.midY - height / 2))
    }

    var watchesForClose: Bool { outsideClicks != nil && resignKey != nil }

    private func showTip(style: MotionStyle = Theme.motion()) {
        guard tip.isHidden, infoButton.superview != nil else { return }
        placeTip()
        view.addSubview(tip, positioned: .above, relativeTo: nil)
        Motion.appear(tip, style: style)
        infoButton.setAccessibilityExpanded(true)
        resignKey = NotificationCenter.default.observe(NSWindow.didResignKeyNotification) { [weak self] in
            guard let self, self.view.window?.isKeyWindow != true else { return }
            self.hideTip()
        }
        outsideClicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window === self.view.window {
                    self.closeTip(forClickAt: self.view.convert(event.locationInWindow, from: nil))
                }
            }
            return event
        }
    }

    func closeTip(forClickAt point: NSPoint) {
        let trigger = infoButton.superview.map { $0.convert(infoButton.frame, to: view) } ?? .zero
        guard !tip.frame.contains(point), !trigger.contains(point) else { return }
        hideTip()
    }

    @discardableResult
    func hideTip() -> Bool {
        hover?.cancel()
        tipPinned = false
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        resignKey = nil
        guard !tip.isHidden else { return false }
        let focused = view.window?.firstResponder === tip
        tip.isHidden = true
        infoButton.setAccessibilityExpanded(false)
        if focused { view.window?.makeFirstResponder(infoButton) }
        return true
    }

    @objc private func toggleFiles() {
        noteIntent()
        preferences.fileSearchEnabled = fileSwitch.state == .on
        onChange?()
        refresh()
    }

    @objc private func toggleMeaning() {
        bounce?.cancel()
        bounce = nil
        guard meaningSwitch.state == .off || meaning.state == .ready else { return refuseMeaning() }
        preferences.meaningSearchEnabled = meaningSwitch.state == .on
        onMeaningChange?()
        refresh()
    }

    func refuseMeaning(
        style: MotionStyle = Theme.motion(pointer: NSApp.currentEvent?.type == .leftMouseUp)
    ) {
        let fetching: Bool =
            switch meaning.state {
            case .downloading, .verifying: true
            default: false
            }
        announce(
            fetching
                ? FilesText.model(meaning.state, size: meaning.model.size)
                : "Download the meaning model first")
        if offersDownload { modelButton.scrollToVisible(modelButton.bounds.insetBy(dx: -8, dy: -8)) }
        guard style == .full else {
            meaningSwitch.state = .off
            if offersDownload { Motion.ring(around: modelButton, style: style) }
            return
        }
        bounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, !Task.isCancelled else { return }
            bounce = nil
            meaningSwitch.springBack()
            guard offersDownload else { return }
            Motion.nudge(modelButton)
            Motion.ring(around: modelButton, style: style)
        }
    }

    private var offersDownload: Bool {
        let status = meaning.state.status(for: meaning.model)
        return status.action == .download && status.actionEnabled && modelButton.isEnabled
    }

    @objc private func allowAccess() { open(FullDiskAccess.settings(for: preferences.fileSettings.access)) }

    func focusTarget(_ focus: Focus) -> NSView {
        switch focus {
        case .access: accessPopup
        case .addFolder: addFolderButton
        case .addExclusion: addExclusionButton
        case .folder(let index): Self.nearest(index, in: folderRemoves) ?? addFolderButton
        case .exclusion(let index): Self.nearest(index, in: exclusionRemoves) ?? addExclusionButton
        }
    }

    private static func nearest(_ index: Int, in buttons: [NSButton]) -> NSButton? {
        buttons.isEmpty ? nil : buttons[min(index, buttons.count - 1)]
    }

    static func banner(_ mode: FileAccessMode, status: FileIndexStatus) -> String? {
        if let text = status.access.banner { return text }
        switch accessLine(mode, status: status).state {
        case .partly, .denied:
            return mode == .fullDisk
                ? "Ciel doesn't have Full Disk Access." : "Ciel can't search your folders."
        case .unchecked, .allowed: return nil
        }
    }

    static func accessLine(
        _ mode: FileAccessMode, status: FileIndexStatus
    ) -> (text: String, state: FolderAccess.State) {
        let state: FolderAccess.State =
            switch mode {
            case .fullDisk: status.fullDiskAllowed ? .allowed : .denied
            case .folders: status.access.state
            }
        switch state {
        case .unchecked: return ("Not checked", state)
        case .allowed: return ("Allowed", state)
        case .partly: return ("Partly allowed", state)
        case .denied: return ("Not allowed", state)
        }
    }

    static func updatedText(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func caption(scope: String, updated: String?, milliseconds: Int?) -> NSAttributedString {
        let plain: [NSAttributedString.Key: Any] = [.font: Theme.body(12), .foregroundColor: Theme.secondary]
        let text = NSMutableAttributedString(string: scope, attributes: plain)
        let search = milliseconds.map { "last search " + FilesText.quantity("\($0)", "ms") }
        for part in [updated, search].compactMap({ $0 }) {
            text.append(NSAttributedString(string: ", ", attributes: plain))
            text.append(readout(part, color: Theme.secondary))
        }
        return text
    }

    static func readout(_ text: String, color: NSColor) -> NSAttributedString {
        let styled = NSMutableAttributedString(
            string: text, attributes: [.font: Theme.body(12), .foregroundColor: color])
        for number in text.matches(of: #/[0-9]+([,.:][0-9]+)*/#) {
            styled.addAttribute(.font, value: Theme.mono(12), range: NSRange(number.range, in: text))
        }
        return styled
    }

    private func save(_ settings: FileSettings, focus: Focus) {
        noteIntent()
        preferences.fileSettings = settings
        onChange?()
        buildForm()
        refresh()
        let target = focusTarget(focus)
        view.window?.makeFirstResponder(target)
        target.scrollToVisible(target.bounds)
    }

    @objc private func chooseAccess() {
        var settings = preferences.fileSettings
        settings.access = FileAccessMode.allCases[max(accessPopup.indexOfSelectedItem, 0)]
        save(settings, focus: .access)
    }

    @objc private func addFolder() {
        guard let path = choose("Add") else { return }
        save(preferences.fileSettings.adding(folder: path), focus: .addFolder)
    }

    @objc private func addExclusion() {
        guard let path = choose("Exclude") else { return }
        save(preferences.fileSettings.adding(exclusion: path), focus: .addExclusion)
    }

    @objc private func removeFolder(_ sender: NSButton) {
        var settings = preferences.fileSettings
        guard let path = sender.identifier?.rawValue, settings.folders.count > 1 else { return }
        settings.folders.removeAll { $0 == path }
        save(settings, focus: .folder(sender.tag))
    }

    @objc private func removeExclusion(_ sender: NSButton) {
        var settings = preferences.fileSettings
        guard let path = sender.identifier?.rawValue else { return }
        settings.exclusions.removeAll { $0 == path }
        save(settings, focus: .exclusion(sender.tag))
    }

    @objc private func rebuild() {
        Task { [store] in await store.rebuild() }
    }

    private static func chooseFolder(_ title: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = title
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.standardizedFileURL.path
    }
}

extension FileIndexStatus {
    var summary: String {
        switch phase {
        case .off: "Off"
        case .indexing: count == 0 ? "Indexing…" : "Indexing… \(count.formatted())"
        case .ready: count == 1 ? "1 file" : "\(count.formatted()) files"
        }
    }
}
