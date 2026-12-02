import AppKit
import CielCore

@MainActor
final class LauncherView: FlippedView, NSTextFieldDelegate, NSTableViewDataSource,
    NSTableViewDelegate
{
    static let width: CGFloat = 640
    static let initialHeight: CGFloat = 68
    var onExecute: ((SearchEntry, String) -> Void)?
    var onDismiss: (() -> Void)?
    var onHeightChange: ((CGFloat) -> Void)?
    var fileSource: any FileSearching = IndexFileSource()
    private let state = LauncherState()
    var results: [SearchEntry] { state.results }
    var filter: SearchEntry.Kind? { state.filter }
    var pendingIconCount: Int { icons.pendingCount }
    private(set) var resultReloadCount = 0
    let searchField = LauncherSearchField()
    let table = NSTableView()
    private let scroll = NSScrollView()
    private let icons = IconCache()
    let scopeButton = NSButton()
    let emptyTitle = Theme.label("No matches", size: 15, weight: .medium)
    let emptyDetail = Theme.label(
        "Try another name, or switch to All.", size: 13, color: Theme.secondary)
    let fileLine = Theme.label("", size: 13, color: Theme.secondary)
    var folderAccess: () -> FolderAccess = { FileIndexStore.shared.status.access }
    let allowAccessButton = TextButton(size: 13, color: Theme.text, target: nil, action: nil)
    var onAllowAccess: (() -> Void)?
    var history = SearchHistory.shared
    private var fileTask: Task<Void, Never>?
    private var fileTaskKey: String?
    private(set) var meaningEnabled = false
    private var graceTask: Task<Void, Never>?
    private(set) var indicatorShownAt: ContinuousClock.Instant?
    private var heldNote: String?
    private let tint = LauncherDragSurface()
    private var displayObserver: Cleanup?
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
        searchField.font = .systemFont(ofSize: 24)
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.textColor = Theme.text
        searchField.delegate = self
        searchField.placeholderString = nil
        searchField.setAccessibilityLabel("Search apps and commands")
        addSubview(searchField)
        scopeButton.bezelStyle = .inline
        scopeButton.font = .systemFont(ofSize: 12, weight: .medium)
        scopeButton.target = self
        scopeButton.action = #selector(nextScope)
        scopeButton.toolTip = "Change category (Tab / Shift–Tab)"
        scopeButton.setAccessibilityHelp("Click or press Tab to change the search category.")
        addSubview(scopeButton)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
        column.width = bounds.width - 16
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
        emptyTitle.alignment = .center
        addSubview(emptyTitle)
        emptyDetail.alignment = .center
        addSubview(emptyDetail)
        fileLine.isHidden = true
        addSubview(fileLine)
        allowAccessButton.text = "Allow Access…"
        allowAccessButton.target = self
        allowAccessButton.action = #selector(allowAccess)
        allowAccessButton.setAccessibilityLabel("Allow access to the blocked folders")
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
        searchField.frame = NSRect(
            x: 24, y: 18, width: bounds.width - (scopeButton.isHidden ? 48 : 140), height: 32)
        scopeButton.frame = NSRect(x: bounds.width - 108, y: 21, width: 88, height: 26)
        let indicator = lineText == nil ? 0 : Theme.rowHeight
        scroll.frame = NSRect(
            x: 8, y: 68, width: bounds.width - 16, height: max(0, bounds.height - 76 - indicator))
        table.tableColumns.first?.width = scroll.contentSize.width
        let below = 68 + CGFloat(results.count) * Theme.rowHeight
        fileLine.frame = NSRect(x: 58, y: below + 13, width: bounds.width - 116, height: 18)
        emptyTitle.frame = NSRect(x: 24, y: 83, width: bounds.width - 48, height: 20)
        emptyDetail.frame = NSRect(x: 24, y: 108, width: bounds.width - 48, height: 18)
        let allow = allowAccessButton.fittingSize.width + 24
        allowAccessButton.frame = NSRect(
            x: ((bounds.width - allow) / 2).rounded(), y: 132, width: allow, height: Theme.rowHeight)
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
            scopeButton.title = name + "  ⇥"
            scopeButton.contentTintColor = Theme.accent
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
        showsIndicator ? "Searching files…" : results.isEmpty || results.count >= 7 ? nil : accessNote
    }

    private func resize() {
        let rows = CGFloat(min(results.count, 7)) * Theme.rowHeight + (results.count > 7 ? 20 : 0)
        let indicator = lineText == nil ? 0 : Theme.rowHeight
        let allows = results.isEmpty && accessNote != nil && onAllowAccess != nil
        let empty: CGFloat = allows ? 184 : 140
        let height = !state.hasQuery ? Self.initialHeight : results.isEmpty ? empty : 76 + rows + indicator
        let waiting = state.fileSearch.isSearching || state.meaningPending
        let holdsNote = results.isEmpty && waiting && !showsIndicator && accessNote != nil
        let noMatches = !state.hasQuery || !results.isEmpty || waiting
        emptyTitle.isHidden = noMatches
        emptyDetail.isHidden = noMatches && !holdsNote
        allowAccessButton.isHidden = !allows || emptyDetail.isHidden
        let kinds = state.fileSearch == .off ? "app name or window command" : "app, file or window command"
        let tryAgain = filter == nil ? "Try another \(kinds)." : "Try another name, or switch to All."
        emptyDetail.stringValue = accessNote ?? tryAgain
        if !showsIndicator { heldNote = accessNote }
        fileLine.stringValue = lineText ?? ""
        fileLine.isHidden = lineText == nil
        scroll.isHidden = results.isEmpty
        onHeightChange?(height)
        needsLayout = true
        layoutSubtreeIfNeeded()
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
                indicatorShownAt = ContinuousClock.now
                resize()
            }
        }
        guard fileTaskKey != key else { return }
        fileTask?.cancel()
        fileTaskKey = key
        let source = fileSource
        let usage = state.usage
        fileTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            let clock = ContinuousClock()
            let began = clock.now
            let files = await source.files(for: key, usage: usage)
            let name = SearchLog.Pass(
                count: files.count, milliseconds: Self.milliseconds(began.duration(to: clock.now)))
            await self?.holdIndicator()
            guard !Task.isCancelled, let self else { return }
            render(state.receiveFiles(files, for: key, meaningFollows: meaningEnabled))
            guard meaningEnabled else {
                history.record(SearchLog.Entry(query: key, name: name, meaning: .off))
                return
            }
            let wanted = MeaningSearch.wanted(query: key, names: files.count)
            let meant = clock.now
            let blended = await source.meaning(for: key, names: files)
            let spent = Self.milliseconds(meant.duration(to: clock.now))
            await holdIndicator()
            guard !Task.isCancelled, meaningEnabled else { return }
            let added = Set(blended.map(\.id)).subtracting(files.map(\.id)).count
            let meaning: SearchLog.Meaning =
                wanted ? .ran(.init(count: added, milliseconds: spent)) : .skipped
            history.record(SearchLog.Entry(query: key, name: name, meaning: meaning))
            render(state.receiveMeaning(blended, for: key))
        }
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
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
