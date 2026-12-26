import AppKit
import CielCore

@MainActor
final class LauncherView: FlippedView, NSTextFieldDelegate, NSTableViewDataSource,
    NSTableViewDelegate
{
    static let width: CGFloat = 640
    static let initialHeight: CGFloat = 68
    static let listTop: CGFloat = 77
    static let listChrome: CGFloat = 89
    static let margin: CGFloat = 26
    static let meaningDelay: Duration = .milliseconds(40)
    var onExecute: ((SearchEntry, String) -> Void)?
    var onDismiss: (() -> Void)?
    var onHeightChange: ((CGFloat) -> Void)?
    var fileSource: any FileSearching = IndexFileSource()
    private let state = LauncherState()
    var results: [SearchEntry] { state.results }
    var entries: [SearchEntry] { state.entries }
    var filter: SearchEntry.Kind? { state.filter }
    var pendingIconCount: Int { icons.pendingCount }
    private(set) var resultReloadCount = 0
    let searchField = LauncherSearchField()
    let table = NSTableView()
    private let scroll = NSScrollView()
    private let icons = IconCache()
    let scopeButton = NSButton()
    let emptyTitle = Theme.title("No matches", size: 17, color: Theme.secondary)
    let emptyDetail = Theme.label(
        "Try another name, or switch to All.", size: 13, color: Theme.idle)
    let fileLine = Theme.label("", size: 13, color: Theme.idle)
    private let listRule = Divider()
    private let noteRule = FillView()
    var folderAccess: () -> FolderAccess = { FileIndexStore.shared.status.access }
    let allowAccessButton = TextButton(size: 13, color: Theme.text, underline: true, target: nil, action: nil)
    var onAllowAccess: (() -> Void)?
    var history = SearchHistory.shared
    var ticker = Ticker.system
    private var fileTask: Task<Void, Never>?
    private var fileTaskKey: String?
    private(set) var meaningEnabled = false
    private var graceTask: Task<Void, Never>?
    private(set) var indicatorShownAt: ContinuousClock.Instant?
    private var heldNote: String?
    private let tint = LauncherDragSurface()
    private var displayObserver: Cleanup?
    private var scrollObservers: [Cleanup] = []
    private var liveScroll = false
    private var settle: Task<Void, Never>?
    private var showKeys = false
    private var applyingSelection = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Theme.panelRadius
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        appearance = NSAppearance(named: .darkAqua)
        tint.wantsLayer = true
        addSubview(tint)
        searchField.font = Theme.body(27, weight: .light)
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.textColor = Theme.text
        searchField.delegate = self
        searchField.placeholderString = nil
        searchField.setAccessibilityLabel("Search apps and commands")
        addSubview(searchField)
        scopeButton.isBordered = false
        scopeButton.target = self
        scopeButton.action = #selector(nextScope)
        scopeButton.toolTip = "Change category (Tab / Shift–Tab)"
        scopeButton.setAccessibilityHelp("Click or press Tab to change the search category.")
        addSubview(scopeButton)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
        column.width = bounds.width
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.rowHeight = Theme.rowHeight
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .regular
        table.style = .plain
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.focusRingType = .none
        table.allowsEmptySelection = true
        table.setAccessibilityLabel("Search results")
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll)
        observeScrolling()
        addSubview(listRule)
        noteRule.fill = Theme.blocked
        noteRule.takesClicks = false
        noteRule.isHidden = true
        addSubview(noteRule)
        addSubview(emptyTitle)
        addSubview(emptyDetail)
        fileLine.isHidden = true
        addSubview(fileLine)
        allowAccessButton.text = "Allow Access…"
        allowAccessButton.target = self
        allowAccessButton.action = #selector(allowAccess)
        allowAccessButton.setAccessibilityLabel("Allow access to the blocked folders")
        allowAccessButton.setAccessibilityHelp("Press Option-Return in the search field.")
        allowAccessButton.toolTip = "⌥↩"
        allowAccessButton.isHidden = true
        addSubview(allowAccessButton)
        updateSurface()
        displayObserver = NSWorkspace.shared.notificationCenter.observe(
            NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
        ) { [weak self] in
            self?.updateSurface()
        }
        render(.initial)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func observeScrolling() {
        let center = NotificationCenter.default
        let list = ObjectIdentifier(scroll)
        let clip = ObjectIdentifier(scroll.contentView)
        scroll.contentView.postsBoundsChangedNotifications = true
        scrollObservers = [
            center.observe(NSScrollView.willStartLiveScrollNotification) { [weak self] sender in
                guard sender == list, let self else { return }
                liveScroll = true
                settle?.cancel()
            },
            center.observe(NSScrollView.didEndLiveScrollNotification) { [weak self] sender in
                guard sender == list, let self else { return }
                liveScroll = false
                snapToRow(style: window == nil ? .still : Theme.motion())
            },
            center.observe(NSView.boundsDidChangeNotification) { [weak self] sender in
                guard sender == clip, let self, !liveScroll else { return }
                settle?.cancel()
                settle = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled, let self, !liveScroll else { return }
                    snapToRow(style: .still)
                }
            },
        ]
    }

    private func snapToRow(style: MotionStyle) {
        settle?.cancel()
        settle = nil
        let clip = scroll.contentView
        let row = Theme.rowHeight
        let last = max(0, table.frame.height - clip.bounds.height)
        let target = min(max((clip.bounds.origin.y / row).rounded() * row, 0), last)
        guard abs(target - clip.bounds.origin.y) > 0.5 else { return }
        let origin = NSPoint(x: clip.bounds.origin.x, y: target)
        guard style == .full else {
            clip.scroll(to: origin)
            scroll.reflectScrolledClipView(clip)
            return
        }
        OffMainCallbacks.animate { context in
            context.duration = Theme.hoverDuration
            context.timingFunction = Theme.easeOut
            clip.animator().setBoundsOrigin(origin)
        }
        scroll.reflectScrolledClipView(clip)
    }

    private func updateSurface() {
        tint.layer?.backgroundColor = Theme.cg(Theme.surface, in: self)
        layer?.borderColor = Theme.cg(
            Theme.border.withAlphaComponent(Theme.increaseContrast ? 1 : 0.55), in: self)
        table.needsDisplay = true
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSurface()
    }
    override func layout() {
        super.layout()
        tint.frame = bounds
        let margin = Self.margin
        let scope = ceil(scopeButton.attributedTitle.size().width) + 4
        scopeButton.frame = NSRect(x: bounds.width - margin - scope, y: 24, width: scope, height: 20)
        searchField.frame = NSRect(
            x: margin, y: 16, width: bounds.width - margin * 2 - (scopeButton.isHidden ? 0 : scope + 16),
            height: 36)
        listRule.frame = NSRect(x: 0, y: Self.initialHeight, width: bounds.width, height: 1)
        let indicator = lineText == nil ? 0 : Theme.rowHeight
        scroll.frame = NSRect(
            x: 0, y: Self.listTop, width: bounds.width,
            height: max(0, bounds.height - Self.listChrome - indicator))
        table.tableColumns.first?.width = scroll.contentSize.width
        let below = Self.listTop + CGFloat(shownRows) * Theme.rowHeight
        let width = bounds.width - margin * 2
        let blocked = lineText != nil && lineText == accessNote
        let inline = blocked && !allowAccessButton.isHidden
        let allow = allowAccessButton.fittingSize.width
        let note = ceil(fileLine.attributedStringValue.size().width) + 4
        fileLine.frame = NSRect(
            x: margin, y: below + (blocked ? 11 : 13), width: inline ? min(note, width - allow - 12) : width,
            height: blocked ? 22 : 18)
        emptyTitle.frame = NSRect(x: margin, y: 82, width: width, height: 24)
        emptyDetail.frame = NSRect(x: margin, y: emptyTitle.isHidden ? 82 : 110, width: width, height: 22)
        if inline {
            allowAccessButton.frame = NSRect(
                x: fileLine.frame.maxX + 12, y: fileLine.frame.minY, width: allow, height: 22)
            allowAccessButton.frame.origin.y +=
                (fileLine.firstBaselineOffsetFromTop - allowAccessButton.titleBaseline).rounded()
        } else {
            allowAccessButton.frame = NSRect(
                x: margin - 2, y: emptyDetail.frame.maxY + 8, width: allow, height: 22)
        }
        if blocked {
            noteRule.frame = NSRect(
                x: 0, y: fileLine.frame.minY, width: Theme.rule, height: fileLine.frame.height)
        } else {
            let bottom = allowAccessButton.isHidden ? emptyDetail.frame.maxY : allowAccessButton.frame.maxY
            noteRule.frame = NSRect(
                x: 0, y: emptyDetail.frame.minY, width: Theme.rule, height: bottom - emptyDetail.frame.minY)
        }
    }
    @objc private func allowAccess() { onAllowAccess?() }
    func reset() {
        searchField.stringValue = ""
        showKeys = false
        render(state.reset())
        updateHints()
        window?.makeFirstResponder(searchField)
    }
    func update(entries: [SearchEntry], usage: Usage) {
        render(state.update(entries: entries, usage: usage))
    }
    func updateUsage(_ usage: Usage) {
        render(state.updateUsage(usage))
    }
    func updateEntries(_ entries: [SearchEntry]) {
        render(state.updateEntries(entries))
    }
    func setNotice(_ notice: SearchEntry?) {
        render(state.setNotice(notice))
    }
    func setFileSearch(enabled: Bool) {
        render(state.setFilesEnabled(enabled))
    }
    func setMeaning(enabled: Bool) {
        guard meaningEnabled != enabled else { return }
        meaningEnabled = enabled
        guard !enabled else { return }
        if case .done(let key, _) = state.fileSearch, key == fileTaskKey { fileTask?.cancel() }
        render(state.dropMeaning())
    }
    func searchFilesAgain() {
        let change = state.searchFilesAgain()
        fileTask?.cancel()
        fileTaskKey = nil
        if change.isEmpty {
            followFileSearch()
            resize()
        } else {
            render(change)
        }
    }
    func selectFilter(_ index: Int) {
        render(state.selectFilter(index, query: searchField.stringValue))
    }
    @objc private func nextScope() {
        selectFilter(filter == nil ? 1 : filter == .application ? 2 : 0)
        window?.makeFirstResponder(searchField)
    }
    func setQuickKeys(_ visible: Bool) {
        guard showKeys != visible else { return }
        showKeys = visible
        updateHints()
    }
    @objc private func clicked() {
        guard results.indices.contains(table.clickedRow) else { return }
        onExecute?(results[table.clickedRow], state.query)
    }
    func executeSelected() {
        guard let entry = state.selectedEntry else { return }
        onExecute?(entry, state.query)
    }
    func execute(at index: Int) { if let entry = state.entry(at: index) { onExecute?(entry, state.query) } }
    func controlTextDidBeginEditing(_ obj: Notification) {
        if let editor = searchField.currentEditor() as? NSTextView {
            editor.allowsUndo = true
            editor.insertionPointColor = Theme.text
            editor.selectedTextAttributes = [.backgroundColor: Theme.selection, .foregroundColor: Theme.text]
        }
    }
    func controlTextDidChange(_ obj: Notification) { updateResults() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            move(1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            move(-1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if state.selectedEntry == nil, !allowAccessButton.isHidden {
                allowAccess()
            } else {
                executeSelected()
            }
            return true
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            if !allowAccessButton.isHidden { allowAccess() }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onDismiss?()
            return true
        case #selector(NSResponder.insertTab(_:)):
            selectFilter(filter == nil ? 1 : filter == .application ? 2 : 0)
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            selectFilter(filter == nil ? 2 : filter == .application ? 0 : 1)
            return true
        default: return false
        }
    }
    private func move(_ delta: Int) {
        render(state.moveSelection(delta))
    }
    func updateResults(preserveSelection: Bool = false) {
        render(state.setQuery(searchField.stringValue, preserveSelection: preserveSelection))
    }
    private func render(_ change: LauncherState.Change) {
        guard !change.isEmpty else { return }
        PerformanceTrace.measure("LauncherUpdate") { apply(change) }
    }
    private func apply(_ change: LauncherState.Change) {
        if change.filterChanged {
            let name = filter == .application ? "Apps" : filter == .window ? "Windows" : "All"
            let title = NSMutableAttributedString(
                string: name,
                attributes: [.font: Theme.body(12), .foregroundColor: Theme.secondary])
            title.append(
                NSAttributedString(
                    string: " ⇥",
                    attributes: [.font: Theme.body(12), .foregroundColor: Theme.idle]))
            scopeButton.attributedTitle = title
            scopeButton.setAccessibilityLabel("Search category: " + name)
        }
        if change.hasQueryChanged {
            scopeButton.isHidden = !state.hasQuery
        }
        if change.queryChanged {
            window?.invalidateCursorRects(for: searchField)
            if let editor = searchField.currentEditor() as? NSTextView {
                window?.invalidateCursorRects(for: editor)
            }
        }
        applyingSelection = true
        defer { applyingSelection = false }
        // Refresh row count before resizing can trigger AppKit layout.
        if change.resultsChanged {
            resultReloadCount += 1
            table.reloadData()
        }
        if change.fileSearchChanged { followFileSearch() }
        let layoutChanged = change.resultsChanged || change.hasQueryChanged || change.filterChanged
        if layoutChanged || change.fileSearchChanged { resize() }
        if change.resultsChanged || change.selectionChanged {
            let previous = table.selectedRow
            if let index = state.selectedIndex {
                if table.selectedRow != index {
                    table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                }
                table.scrollRowToVisible(index)
            } else if table.selectedRow >= 0 {
                table.deselectAll(nil)
            }
            updateHints(rows: change.resultsChanged ? nil : [previous, table.selectedRow])
        } else if change.fileSearchChanged, let index = state.selectedIndex {
            table.scrollRowToVisible(index)
        }
    }
    private var showsIndicator: Bool { indicatorShownAt != nil && results.count < 7 }
    private var accessNote: String? {
        switch state.fileSearch {
        case .done(_, let files) where files.isEmpty && state.meaning.isEmpty: folderAccess().note
        case .searching(_, let carried) where carried.isEmpty && heldNote == folderAccess().note: heldNote
        default: nil
        }
    }
    private var lineText: String? {
        showsIndicator ? "Searching files…" : results.isEmpty ? nil : accessNote
    }
    private var shownRows: Int { min(results.count, lineText == nil ? 7 : 6) }

    private func resize() {
        let rows = CGFloat(shownRows) * Theme.rowHeight
        let indicator = lineText == nil ? 0 : Theme.rowHeight
        let lineBlocked = lineText != nil && lineText == accessNote
        let canAllow = accessNote != nil && onAllowAccess != nil
        let allows = results.isEmpty && canAllow
        let empty: CGFloat = allows ? 184 : 144
        let height =
            !results.isEmpty
            ? Self.listChrome + rows + indicator : state.hasQuery ? empty : Self.initialHeight
        let waiting = state.fileSearch.isSearching || state.meaningPending
        let holdsNote = results.isEmpty && waiting && !showsIndicator && accessNote != nil
        let noMatches = !state.hasQuery || !results.isEmpty || waiting
        emptyTitle.isHidden = noMatches
        emptyDetail.isHidden = noMatches && !holdsNote
        allowAccessButton.isHidden = !canAllow || (results.isEmpty ? emptyDetail.isHidden : !lineBlocked)
        let kinds = state.fileSearch == .off ? "app name or window command" : "app, file or window command"
        let tryAgain = filter == nil ? "Try another \(kinds)." : "Try another name, or switch to All."
        emptyDetail.stringValue = accessNote ?? tryAgain
        style(emptyDetail, blocked: accessNote != nil)
        if !showsIndicator { heldNote = accessNote }
        fileLine.stringValue = lineText ?? ""
        fileLine.isHidden = lineText == nil
        style(fileLine, blocked: lineBlocked)
        noteRule.isHidden = results.isEmpty ? emptyDetail.isHidden || accessNote == nil : !lineBlocked
        scroll.isHidden = results.isEmpty
        onHeightChange?(height)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func style(_ label: NSTextField, blocked: Bool) {
        label.font = blocked ? Theme.voice(15) : Theme.body(13)
        label.textColor = blocked ? Theme.note : Theme.idle
    }

    private func followFileSearch() {
        guard case .searching(let key, _) = state.fileSearch else {
            if fileTaskKey != nil, state.fileSearch.key == fileTaskKey {
                if !state.meaningPending { stopIndicator() }
            } else {
                cancelFileSearch()
            }
            return
        }
        if graceTask == nil {
            graceTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self else { return }
                indicatorShownAt = Now.instant
                resize()
            }
        }
        guard fileTaskKey != key else { return }
        fileTask?.cancel()
        fileTaskKey = key
        let source = fileSource
        let usage = state.usage
        let meaningDue = ticker.now() + Self.meaningDelay
        fileTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let began = Now.instant
            let files = await source.files(for: key, usage: usage)
            let name = SearchLog.Pass(
                count: files.count, milliseconds: SearchLog.milliseconds(began.duration(to: Now.instant)))
            guard !Task.isCancelled, let self else { return }
            let pending = SearchLog.Entry(query: key, name: name, meaning: meaningEnabled ? .searching : .off)
            let ticket = history.record(pending)
            await holdIndicator()
            guard !Task.isCancelled else { return history.finish(ticket, meaning: .stopped) }
            render(state.receiveFiles(files, for: key, meaningFollows: meaningEnabled))
            guard meaningEnabled else { return history.finish(ticket, meaning: .off) }
            try? await ticker.sleep(max(meaningDue - ticker.now(), .zero))
            guard !Task.isCancelled else { return history.finish(ticket, meaning: .stopped) }
            let result = await source.meaning(for: key, names: files)
            history.finish(ticket, meaning: result.meaning)
            await holdIndicator()
            guard !Task.isCancelled, meaningEnabled else { return }
            render(state.receiveMeaning(result.entries, for: key))
        }
    }

    private func holdIndicator() async {
        guard showsIndicator, let shown = indicatorShownAt else { return }
        try? await Task.sleep(until: shown + .milliseconds(300), clock: .continuous)
    }

    func cancelFileSearch() {
        fileTask?.cancel()
        fileTaskKey = nil
        stopIndicator()
    }

    private func stopIndicator() {
        graceTask?.cancel()
        graceTask = nil
        indicatorShownAt = nil
    }

    func invalidateIcons(paths: Set<String>) {
        icons.invalidate(paths: paths)
        for index in visibleRows() {
            guard let entry = state.entry(at: index), let path = entry.path, paths.contains(path),
                let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ResultCell
            else { continue }
            cell.configure(
                entry, index: index, icons: icons, selected: index == state.selectedIndex,
                showKeys: showKeys)
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { results.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard results.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? ResultCell) ?? ResultCell()
        cell.identifier = id
        cell.configure(
            results[row], index: row, icons: icons, selected: row == table.selectedRow, showKeys: showKeys)
        return cell
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("row")
        let view = (tableView.makeView(withIdentifier: id, owner: self) as? ResultRow) ?? ResultRow()
        view.identifier = id
        view.opensMeaning = row == state.meaningStart
        return view
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !applyingSelection else { return }
        state.select(index: table.selectedRow)
        updateHints()
    }
    private func visibleRows() -> Range<Int> {
        let visible = table.rows(in: table.visibleRect)
        guard visible.location != NSNotFound else { return 0..<0 }
        let end = min(visible.location + visible.length, results.count)
        return min(visible.location, end)..<end
    }
    private func updateHints(rows: [Int]? = nil) {
        for index in rows ?? Array(visibleRows()) where index >= 0 {
            (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ResultCell)?
                .mark(index: index, selected: index == table.selectedRow, showKeys: showKeys)
        }
    }
}
