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
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class TipView: SurfaceView {
    private var focused = false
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
    let fileHeading = Theme.heading("Search files")
    let meaningHeading = Theme.heading("By meaning")
    let divider = Divider(frame: .zero)
    let fileSwitch = MonochromeSwitch(frame: .zero)
    let fileCount = Theme.title("0", size: 64)
    let fileScope = Theme.label("", size: 12, color: Theme.secondary)
    let fileMeter = Meter(frame: .zero)
    let updated = Theme.label("", size: 12, color: Theme.secondary)
    let lastSearch = FilesPane.mono(12)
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
    let addFolderButton = TextButton(size: 14, color: Theme.secondary, target: nil, action: nil)
    let addExclusionButton = TextButton(size: 14, color: Theme.secondary, target: nil, action: nil)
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
    private var bannerHeight: CGFloat = 64
    private var tipPinned = false
    private var outsideClicks: Any?
    private var resignKey: Cleanup?
    private var hover: Task<Void, Never>?
    private var bounce: Task<Void, Never>?
    private var collapsing = false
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
    }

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
        bannerRule.fill = Theme.error
        bannerText.font = Theme.serif(16, italic: true)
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
        for right in [lastSearch, powerNote] { right.alignment = .right }
        modelButton.alignment = .right
        modelText.maximumNumberOfLines = 2
        infoButton.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        infoButton.isBordered = false
        infoButton.imagePosition = .imageOnly
        infoButton.contentTintColor = Theme.tertiary
        infoButton.target = self
        infoButton.action = #selector(toggleTip)
        infoButton.setAccessibilityLabel("About meaning search")
        infoButton.onHover = { [weak self] inside in self?.hovered(inside) }
        for view in [
            fileHeading, fileSwitch, fileCount, fileScope, fileMeter, updated, lastSearch, rebuildButton,
            divider,
            meaningHeading, meaningSwitch, infoButton, meaningCount, meaningCaption, meaningMeter,
            meaningSize,
            powerNote, modelText, modelButton,
        ] {
            card.addSubview(view)
        }
    }

    private func layoutCard() {
        let inner = column
        var y: CGFloat = 0
        func heading(_ title: NSTextField, _ toggle: MonochromeSwitch) {
            title.sizeToFit()
            title.frame.origin = NSPoint(x: 0, y: y + ((28 - title.frame.height) / 2).rounded())
            toggle.frame = NSRect(x: inner - 38, y: y, width: 38, height: 28)
            y += 28
        }
        func line(_ left: NSTextField, _ right: NSTextField, gap: CGFloat) {
            left.frame = NSRect(x: 0, y: y + gap, width: inner / 2, height: 16)
            right.frame = NSRect(x: inner / 2, y: y + gap, width: inner / 2, height: 16)
            Self.split(left, right)
            y += gap + 16
        }
        heading(fileHeading, fileSwitch)
        fileCount.font = Typography.font(.number, size: margin < 32 ? 48 : 64)
        let count = ceil(fileCount.cell?.cellSize.height ?? 76)
        fileCount.frame = NSRect(x: 0, y: y + 4, width: inner, height: count)
        fileScope.frame = NSRect(x: 0, y: fileCount.frame.maxY + 2, width: inner, height: 16)
        fileMeter.frame = NSRect(x: 0, y: fileScope.frame.maxY + 14, width: inner, height: 2)
        y = fileMeter.frame.maxY
        line(updated, lastSearch, gap: 10)
        rebuildButton.sizeToFit()
        rebuildButton.frame.origin = NSPoint(x: -2, y: y + 10)
        divider.frame = NSRect(x: 0, y: rebuildButton.frame.maxY + 20, width: inner, height: 1)
        y = divider.frame.maxY + 20
        let top = y
        heading(meaningHeading, meaningSwitch)
        infoButton.frame = NSRect(x: meaningHeading.frame.maxX + 4, y: top + 2, width: 24, height: 24)
        meaningCount.frame = NSRect(x: 0, y: y + 10, width: meaningCount.frame.width, height: 16)
        meaningCaption.frame = NSRect(
            x: meaningCount.frame.maxX, y: y + 10, width: max(inner - meaningCount.frame.maxX, 0), height: 16)
        meaningMeter.frame = NSRect(x: 0, y: meaningCount.frame.maxY + 12, width: inner, height: 2)
        y = meaningMeter.frame.maxY
        line(meaningSize, powerNote, gap: 10)
        modelText.frame = NSRect(x: 0, y: y + 16, width: max(inner - 98, 0), height: 32)
        let baseline = modelText.frame.minY + modelText.firstBaselineOffsetFromTop
        modelButton.sizeToFit()
        modelButton.frame = NSRect(
            x: inner - 90 + 2, y: (baseline - modelButton.firstBaselineOffsetFromTop).rounded(), width: 90,
            height: modelButton.frame.height)
        card.frame = NSRect(x: margin, y: 0, width: inner, height: modelText.frame.maxY)
    }

    private func buildTip() {
        tip.isFloating = true
        tip.refreshSurface()
        tip.isHidden = true
        tip.setAccessibilityElement(true)
        tip.setAccessibilityRole(.group)
        tip.setAccessibilityLabel("About meaning search")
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
        let example = FillView()
        example.fill = Theme.group
        example.radius = Theme.rowRadius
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
        for (index, line) in lines.enumerated() {
            line.frame = NSRect(x: 12, y: 8 + CGFloat(index) * 19, width: width - 24, height: 17)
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
            let remove = TextButton(size: 12, color: Theme.secondary, target: self, action: action)
            remove.text = "Remove"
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
        let height = Self.logRowHeight
        let inner = column
        let gap: CGFloat = 12
        let unit = max(inner - gap * 2, 0) / Self.ledger.reduce(0, +)
        let widths = Self.ledger.map { ($0 * unit).rounded(.down) }
        let starts = [0, widths[0] + gap, widths[0] + widths[1] + gap * 2]
        let title = Theme.heading("Last searches")
        title.frame = NSRect(x: 0, y: 0, width: inner, height: 14)
        logBox.addSubview(title)
        let top: CGFloat = 24
        func cell(_ label: NSTextField, _ text: String, column: Int, row: Int) -> NSTextField {
            if label.attributedStringValue.length == 0 { label.stringValue = text }
            label.toolTip = text
            let shown = ceil(label.cell?.cellSize.height ?? 17)
            label.frame = NSRect(
                x: starts[column], y: top + CGFloat(row) * height + ((height - shown) / 2).rounded(),
                width: widths[column], height: shown)
            logBox.addSubview(label)
            return label
        }
        func quiet(_ text: String) -> NSTextField {
            Theme.title(text, size: 13, italic: true, color: Theme.tertiary)
        }
        for (index, name) in ["Query", "Found by name", "Added by meaning"].enumerated() {
            _ = cell(Theme.heading(name), name, column: index, row: 0)
        }
        if entries.isEmpty { _ = cell(quiet("No searches yet"), "No searches yet", column: 0, row: 1) }
        for (index, entry) in entries.enumerated() {
            let row = index + 1
            _ = cell(Theme.label("", size: 13.5), entry.query, column: 0, row: row)
            let nameCell = cell(Self.mono(12), entry.name.text, column: 1, row: row)
            nameCell.setAccessibilityLabel("Found by name, " + entry.name.text)
            let timed = entry.meaning.milliseconds != nil
            let meaningCell = cell(
                timed ? Self.mono(12) : quiet(entry.meaning.text), entry.meaning.text, column: 2, row: row)
            meaningCell.toolTip = entry.meaning.detail
            meaningCell.setAccessibilityLabel("Added by meaning, " + entry.meaning.detail)
        }
        let rows = max(entries.count, 1)
        for row in 1...rows + 1 {
            logBox.addSubview(
                Divider(frame: NSRect(x: 0, y: top + CGFloat(row) * height - 1, width: inner, height: 1)))
        }
        let foot = Theme.title(
            "Stays on this Mac. Clears when Ciel quits.", size: 15, italic: true, color: Theme.tertiary)
        foot.frame = NSRect(x: 0, y: top + CGFloat(rows + 1) * height + 12, width: inner, height: 20)
        logBox.addSubview(foot)
        logBox.frame = NSRect(
            x: margin, y: card.frame.maxY + Self.gap + 8, width: inner, height: foot.frame.maxY)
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
        fileCount.textColor = filesOn ? Theme.text : Theme.selectedSecondary
        fileCount.setAccessibilityLabel(status.summary)
        fileScope.stringValue = FilesText.scope(
            folders: settings.folders, home: home, blocked: status.access.denied.count)
        fileMeter.fraction =
            switch status.phase {
            case .off: 0
            case .indexing: nil
            case .ready: 1
            }
        updated.stringValue =
            status.phase == .indexing
            ? "Indexing…" : status.updated.map { "Updated " + Self.updatedText($0) } ?? ""
        lastSearch.stringValue = history.log.lastNameMilliseconds.map { "last search \($0) ms" } ?? ""
        Self.split(updated, lastSearch)
        rebuildButton.isEnabled = status.phase == .ready
        refreshMeaning(filesOn: filesOn)
        accessPopup.selectItem(at: FileAccessMode.allCases.firstIndex(of: settings.access) ?? 0)
        let line = Self.accessLine(settings.access, status: status)
        let blocked = line.state == .partly || line.state == .denied
        let note = blocked ? status.access.note : nil
        accessStatus.stringValue = line.text
        accessStatus.textColor = blocked ? Theme.error : Theme.secondary
        accessStatus.toolTip = note
        accessStatus.setAccessibilityLabel([line.text, note].compactMap { $0 }.joined(separator: ". "))
        if history.log != shownLog { buildLog() }
        refreshBanner(Self.banner(settings.access, status: status), hint: settings.access.allowHint)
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
        meaningCount.frame.size.width = ceil(meaningCount.attributedStringValue.size().width) + 4
        meaningCaption.stringValue = stats.caption
        meaningCaption.frame.origin.x = meaningCount.frame.maxX
        meaningCaption.frame.size.width = max(column - meaningCount.frame.maxX, 0)
        meaningMeter.fraction = stats.fraction
        meaningSize.stringValue = stats.sizeText ?? ""
        powerNote.stringValue = stats.paceNote ?? ""
        Self.split(meaningSize, powerNote)
        if ready {
            modelText.attributedStringValue = Self.life(stats.model)
        } else {
            modelText.stringValue = FilesText.model(meaning.state, size: meaning.model.size)
            modelText.textColor =
                switch meaning.state {
                case .failed: Theme.error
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
            text.append(
                NSAttributedString(
                    string: "\n" + detail, attributes: [.font: font, .foregroundColor: Theme.secondary]))
        }
        return text
    }

    private func refreshBanner(_ text: String?, hint: String) {
        if let text {
            bannerText.stringValue = text
            bannerHint.stringValue = hint
            layoutBanner()
        }
        let shows = text != nil
        guard shows != showsBanner else { return }
        showsBanner = shows
        guard !shows, view.window != nil, !Theme.reduceMotion else {
            banner.isHidden = !shows
            banner.alphaValue = 1
            return
        }
        showsBanner = true
        collapsing = true
        collapse(from: body.frame.minY)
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
        guard inside else {
            if !tipPinned { hideTip() }
            return
        }
        hover = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            showTip()
        }
    }

    @objc private func toggleTip() {
        hover?.cancel()
        guard tip.isHidden || !tipPinned else {
            hideTip()
            return
        }
        tipPinned = true
        let clicked = NSApp.currentEvent?.type == .leftMouseUp
        showTip(still: !clicked || Theme.reduceMotion)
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

    private func showTip(still: Bool = Theme.reduceMotion) {
        guard tip.isHidden, infoButton.superview != nil else { return }
        placeTip()
        view.addSubview(tip, positioned: .above, relativeTo: nil)
        Motion.appear(tip, still: still)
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
        if focused { view.window?.makeFirstResponder(infoButton) }
        return true
    }

    @objc private func toggleFiles() {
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

    private func refuseMeaning() {
        announce("Download the meaning model first")
        guard NSApp.currentEvent?.type == .leftMouseUp, !Theme.reduceMotion else {
            meaningSwitch.state = .off
            Motion.ring(around: modelButton)
            return
        }
        bounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, !Task.isCancelled else { return }
            bounce = nil
            meaningSwitch.springBack()
            if !Theme.reduceMotion { Motion.nudge(modelButton) }
            Motion.ring(around: modelButton)
        }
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

    private static func split(_ left: NSTextField, _ right: NSTextField) {
        let start = left.frame.minX
        let end = right.frame.maxX
        let text = right.stringValue.isEmpty ? 0 : ceil(right.attributedStringValue.size().width) + 6
        let width = min(text, end - start)
        right.frame = NSRect(x: end - width, y: right.frame.minY, width: width, height: right.frame.height)
        left.frame.size.width = max(0, end - width - 8 - start)
    }

    private func save(_ settings: FileSettings, focus: Focus) {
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
