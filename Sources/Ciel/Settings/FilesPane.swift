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
    static let width: CGFloat = 600
    static let cardWidth: CGFloat = 560
    static let cardHeight: CGFloat = 320
    static let logTop: CGFloat = cardHeight + 24
    static let logRowHeight: CGFloat = 30
    static let bannerTextCap: CGFloat = 36
    static let columns: [CGFloat] = [16, 128, 326]
    static let lane: CGFloat = 40
    let view = FlippedView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    let banner = FillView()
    let bannerText = Theme.wrapping("", size: 13, color: Theme.text)
    let bannerHint = Theme.label("", size: 12, color: Theme.secondary)
    let allowButton = NSButton(title: "Allow Access…", target: nil, action: nil)
    let body = FlippedView()
    let fileSwitch = MonochromeSwitch(frame: .zero)
    let fileCount = FilesPane.number()
    let fileScope = Theme.label("", size: 12, color: Theme.secondary)
    let fileMeter = Meter(frame: .zero)
    let updated = Theme.label("", size: 12, color: Theme.secondary)
    let lastSearch = FilesPane.mono(12)
    let rebuildButton = TextButton(size: 12, color: Theme.secondary, target: nil, action: nil)
    let meaningSwitch = MonochromeSwitch(frame: .zero)
    let infoButton = InfoButton(frame: .zero)
    let tip = TipView(frame: .zero)
    let meaningCount = FilesPane.mono(12)
    let meaningCaption = Theme.label("", size: 12, color: Theme.secondary)
    let meaningMeter = Meter(frame: .zero)
    let meaningSize = Theme.label("", size: 12, color: Theme.secondary)
    let powerNote = Theme.label("", size: 12, color: Theme.secondary)
    let modelText = Theme.wrapping("", size: 12, color: Theme.secondary)
    let modelButton = NSButton(title: "Download", target: nil, action: nil)
    let logBox = FlippedView()
    let form = FlippedView()
    let accessPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let accessStatus = SettingsController.status()
    let addFolderButton = TextButton(size: 14, color: Theme.secondary, target: nil, action: nil)
    let addExclusionButton = TextButton(size: 14, color: Theme.secondary, target: nil, action: nil)
    private(set) var folderRemoves: [NSButton] = []
    private(set) var exclusionRemoves: [NSButton] = []
    private(set) var showsBanner = false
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
        let title = Theme.label("Last searches", size: 12, color: Theme.secondary)
        title.frame = NSRect(x: 36, y: Self.logTop, width: 200, height: 16)
        let note = Theme.label("Stays on this Mac. Clears when Ciel quits.", size: 12, color: Theme.secondary)
        note.alignment = .right
        note.frame = NSRect(x: 240, y: Self.logTop, width: 324, height: 16)
        for view in [title, note, logBox, form] { body.addSubview(view) }
        accessPopup.addItems(withTitles: FileAccessMode.allCases.map(\.title))
        accessPopup.target = self
        accessPopup.action = #selector(chooseAccess)
        accessPopup.font = .systemFont(ofSize: 12)
        accessPopup.setAccessibilityLabel("Access")
        buildTip()
        buildForm()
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

    private static func number() -> NSTextField {
        let label = Theme.label("0", size: 26)
        label.font = .monospacedSystemFont(ofSize: 26, weight: .regular)
        return label
    }

    private static func mono(_ size: CGFloat) -> NSTextField {
        let label = Theme.label("", size: size, color: Theme.secondary)
        label.font = .monospacedSystemFont(ofSize: size, weight: .regular)
        return label
    }

    private func buildBanner() {
        banner.fill = Theme.bannerFill
        banner.ring = Theme.bannerRing
        banner.radius = Theme.groupRadius
        banner.layer?.masksToBounds = true
        banner.isHidden = true
        let dot = FillView(frame: NSRect(x: 16, y: 0, width: 8, height: 8))
        dot.fill = Theme.error
        dot.radius = 4
        dot.autoresizingMask = [.minYMargin, .maxYMargin]
        bannerText.font = .systemFont(ofSize: 13, weight: .medium)
        bannerText.maximumNumberOfLines = 2
        allowButton.bezelStyle = .rounded
        allowButton.font = .systemFont(ofSize: 12)
        allowButton.target = self
        allowButton.action = #selector(allowAccess)
        allowButton.setAccessibilityLabel("Allow access to the blocked folders")
        allowButton.sizeToFit()
        for view in [dot, bannerText, bannerHint, allowButton] { banner.addSubview(view) }
        view.addSubview(banner)
    }

    private func layoutBanner() {
        let width = 560 - 34 - allowButton.frame.width - 28
        let fits =
            bannerText.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 200)).height ?? 18
        let textHeight = min(ceil(fits), Self.bannerTextCap)
        bannerText.frame = NSRect(x: 34, y: 12, width: width, height: textHeight)
        bannerHint.frame = NSRect(x: 34, y: bannerText.frame.maxY + 2, width: width, height: 16)
        bannerHeight = bannerHint.frame.maxY + 12
        banner.subviews.first?.frame.origin.y = (bannerHeight - 8) / 2
        allowButton.frame.origin = NSPoint(
            x: 560 - 16 - allowButton.frame.width,
            y: ((bannerHeight - allowButton.frame.height) / 2).rounded())
    }

    private func heading(
        _ name: String, y: CGFloat, toggle: MonochromeSwitch, label: String, action: Selector, in card: NSView
    ) -> NSTextField {
        let title = Theme.label(name, size: 13, weight: .medium)
        title.sizeToFit()
        title.frame.origin = NSPoint(x: 16, y: y)
        card.addSubview(title)
        toggle.frame = NSRect(x: Self.cardWidth - 16 - 38, y: y - 4, width: 38, height: 28)
        toggle.target = self
        toggle.action = action
        toggle.setAccessibilityLabel(label)
        card.addSubview(toggle)
        return title
    }

    private func buildCard() {
        let inner = Self.cardWidth - 32
        let card = PreferencesController.group(
            NSRect(x: 20, y: 0, width: Self.cardWidth, height: Self.cardHeight), in: body)
        _ = heading(
            "Search files", y: 14, toggle: fileSwitch, label: "Search files", action: #selector(toggleFiles),
            in: card)
        fileCount.frame = NSRect(x: 16, y: 40, width: inner, height: 34)
        fileScope.frame = NSRect(x: 16, y: 76, width: inner, height: 16)
        fileMeter.frame = NSRect(x: 16, y: 102, width: inner, height: 4)
        fileMeter.setAccessibilityLabel("File index")
        rebuildButton.sizeToFit()
        rebuildButton.frame.origin = NSPoint(x: 14, y: 140)
        card.addSubview(Divider(frame: NSRect(x: 16, y: 172, width: inner, height: 1)))
        let title = heading(
            "By meaning", y: 188, toggle: meaningSwitch, label: "Meaning search",
            action: #selector(toggleMeaning), in: card)
        meaningCount.frame = NSRect(x: 16, y: 218, width: 0, height: 16)
        meaningCaption.frame = NSRect(x: 16, y: 218, width: inner, height: 16)
        meaningMeter.frame = NSRect(x: 16, y: 242, width: inner, height: 4)
        meaningMeter.setAccessibilityLabel("File names ready for meaning search")
        for (left, right, y) in [(updated, lastSearch, CGFloat(116)), (meaningSize, powerNote, 256)] {
            left.frame = NSRect(x: 16, y: y, width: inner / 2, height: 16)
            right.frame = NSRect(x: 16 + inner / 2, y: y, width: inner / 2, height: 16)
            right.alignment = .right
        }
        modelButton.bezelStyle = .rounded
        modelButton.font = .systemFont(ofSize: 12)
        modelButton.frame = NSRect(x: Self.cardWidth - 16 - 90, y: 286, width: 90, height: 24)
        modelText.maximumNumberOfLines = 2
        modelText.frame = NSRect(x: 16, y: 282, width: inner - 98, height: 32)
        infoButton.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        infoButton.isBordered = false
        infoButton.imagePosition = .imageOnly
        infoButton.contentTintColor = Theme.secondary
        infoButton.frame = NSRect(x: title.frame.maxX + 4, y: 186, width: 24, height: 24)
        infoButton.target = self
        infoButton.action = #selector(toggleTip)
        infoButton.setAccessibilityLabel("About meaning search")
        infoButton.onHover = { [weak self] inside in self?.hovered(inside) }
        for view in [
            fileCount, fileScope, fileMeter, updated, lastSearch, rebuildButton, meaningCount, meaningCaption,
            meaningMeter, meaningSize, powerNote, modelText, modelButton, infoButton,
        ] {
            card.addSubview(view)
        }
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
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Theme.text,
            ])
        about.append(
            NSAttributedString(
                string: " finds a file by what its name means, not only by its letters."
                    + " It reads names and folders, not what is inside files.",
                attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.text]))
        lead.attributedStringValue = about
        let example = FillView()
        example.fill = Theme.group
        example.radius = Theme.rowRadius
        let lines = [("You type ", "tax papers"), ("It can find ", "IRS 1040 2024.pdf")].map { said, shown in
            let line = Theme.label("", size: 12)
            let text = NSMutableAttributedString(
                string: said,
                attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.secondary])
            text.append(
                NSAttributedString(
                    string: shown,
                    attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.text]))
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
        form.frame.size = NSSize(width: Self.width, height: y - 20)
    }

    private func section(_ title: String, _ lines: [(NSView, [NSView])], at y: inout CGFloat) {
        let header = Theme.label(title, size: 12, color: Theme.secondary)
        header.frame = NSRect(x: 36, y: y, width: 528, height: 16)
        form.addSubview(header)
        y = PreferencesController.rows(lines, at: y + 22, width: 560, in: form).frame.maxY + 20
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
        let log = history.log
        let entries = log.entries
        let height = Self.logRowHeight
        let box = PreferencesController.group(
            NSRect(x: 20, y: 0, width: 560, height: CGFloat(max(entries.count, 1) + 1) * height), in: logBox)
        func cell(_ text: String, x: CGFloat, row: Int, mono: Bool = false, color: NSColor = Theme.text)
            -> NSView
        {
            let label = mono ? Self.mono(12) : Theme.label(text, size: 13, color: color)
            label.stringValue = text
            label.textColor = color
            label.sizeToFit()
            let end = (Self.columns.first { $0 > x } ?? 544) - 8 - (mono ? Self.lane + 8 : 0)
            let width = min(label.frame.width, end - x)
            label.frame = NSRect(
                x: x, y: CGFloat(row) * height + (height - label.frame.height) / 2, width: width,
                height: label.frame.height)
            box.addSubview(label)
            return label
        }
        func bar(after label: NSView, width: Double, row: Int) {
            let end = Self.columns.first { $0 > label.frame.minX }.map { $0 - 8 } ?? box.frame.width - 16
            let width = CGFloat(width) * Self.lane / SearchLog.longestBar
            guard width > 0 else { return }
            let x = end - Self.lane
            let line = FillView(
                frame: NSRect(x: x, y: CGFloat(row) * height + height / 2 - 2, width: width, height: 4))
            line.fill = Theme.secondary
            line.radius = 2
            box.addSubview(line)
        }
        for (name, x) in zip(["Query", "Found by name", "Added by meaning"], Self.columns) {
            _ = cell(name, x: x, row: 0, color: Theme.secondary)
        }
        if entries.isEmpty { _ = cell("No searches yet", x: Self.columns[0], row: 1, color: Theme.secondary) }
        for (index, entry) in entries.enumerated() {
            let row = index + 1
            box.addSubview(Divider(frame: NSRect(x: 16, y: CGFloat(row) * height, width: 528, height: 1)))
            _ = cell(entry.query, x: Self.columns[0], row: row)
            let nameCell = cell(entry.name.text, x: Self.columns[1], row: row, mono: true)
            nameCell.setAccessibilityLabel("Found by name, " + entry.name.text)
            bar(after: nameCell, width: log.barWidth(entry.name.milliseconds), row: row)
            let meaningCell = cell(
                entry.meaning.text, x: Self.columns[2], row: row, mono: true,
                color: entry.meaning.milliseconds == nil ? Theme.secondary : Theme.text)
            if entry.meaning.detail != entry.meaning.text { meaningCell.toolTip = entry.meaning.detail }
            meaningCell.setAccessibilityLabel("Added by meaning, " + entry.meaning.detail)
            bar(after: meaningCell, width: log.barWidth(entry.meaning.milliseconds), row: row)
        }
        box.addSubview(Divider(frame: NSRect(x: 16, y: height, width: 528, height: 1)))
        logBox.frame = NSRect(x: 0, y: Self.logTop + 22, width: Self.width, height: box.frame.height)
    }

    private func arrange() {
        guard !collapsing else { return }
        let top = showsBanner ? 20 + bannerHeight + 16 : 20
        banner.frame = NSRect(x: 20, y: 20, width: 560, height: showsBanner ? bannerHeight : 0)
        form.frame.origin = NSPoint(x: 0, y: logBox.frame.maxY + 24)
        body.frame = NSRect(x: 0, y: top, width: Self.width, height: form.frame.maxY)
        placeTip()
        let height = body.frame.maxY + 20
        guard view.frame.height != height else { return }
        view.setFrameSize(NSSize(width: Self.width, height: height))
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
        accessStatus.textColor = line.state == .allowed ? Theme.success : Theme.secondary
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
        meaningCaption.frame.size.width = Self.cardWidth - 16 - meaningCount.frame.maxX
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
        modelButton.title = model.action.rawValue
        modelButton.isEnabled = model.actionEnabled
        modelButton.setAccessibilityLabel("\(model.action.rawValue) meaning model")
    }

    private static func life(_ life: ModelLife) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 12)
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
                body.animator().frame.origin.y = top - bannerHeight - 16
                if !tip.isHidden { tip.animator().frame.origin = tipOrigin(shift: -bannerHeight - 16) }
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
