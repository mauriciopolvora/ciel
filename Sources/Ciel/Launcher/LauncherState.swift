import CielCore
import Foundation

@MainActor final class LauncherState {
    enum FileSearch: Equatable {
        case off
        case searching(key: String, carried: [SearchEntry])
        case done(key: String, files: [SearchEntry])

        var key: String? {
            switch self {
            case .off: nil
            case .searching(let key, _), .done(let key, _): key
            }
        }

        var rows: [SearchEntry] {
            switch self {
            case .off: []
            case .searching(_, let rows), .done(_, let rows): rows
            }
        }

        var isSearching: Bool {
            if case .searching = self { true } else { false }
        }
    }

    struct Change: Equatable {
        var queryChanged = false
        var hasQueryChanged = false
        var filterChanged = false
        var resultsChanged = false
        var selectionChanged = false
        var fileSearchChanged = false

        var isEmpty: Bool {
            !queryChanged && !hasQueryChanged && !filterChanged && !resultsChanged && !selectionChanged
                && !fileSearchChanged
        }

        static let initial = Change(hasQueryChanged: true, filterChanged: true, selectionChanged: true)
    }

    private(set) var query = ""
    private(set) var filter: SearchEntry.Kind?
    private(set) var results: [SearchEntry] = []
    private(set) var selectedIndex: Int?
    private(set) var fileSearch = FileSearch.off
    private(set) var meaning: [SearchEntry] = []
    private(set) var meaningPending = false
    private(set) var usage = Usage() {
        didSet { index?.usage = usage }
    }
    private(set) var filesEnabled = false
    private(set) var notice: SearchEntry? {
        didSet { indexCatalog() }
    }
    private var apps: [SearchEntry] = []
    private(set) var entries: [SearchEntry] = [] {
        didSet { indexCatalog() }
    }
    private(set) var index: CatalogIndex?
    private(set) var indexing: Task<Void, Never>?
    private var keepsNoSelection = false

    var hasQuery: Bool { !SearchEngine.tokens(in: query).isEmpty }
    var selectedEntry: SearchEntry? { selectedIndex.map { results[$0] } }
    var meaningStart: Int? {
        meaning.isEmpty || meaning.count == results.count ? nil : results.count - meaning.count
    }

    @discardableResult
    func update(entries: [SearchEntry], usage: Usage) -> Change {
        guard self.entries != entries || self.usage != usage else { return Change() }
        return transition(preserveSelection: true) {
            self.usage = usage
            if self.entries != entries { self.entries = entries }
        }
    }

    @discardableResult
    func updateUsage(_ usage: Usage) -> Change {
        update(entries: entries, usage: usage)
    }

    @discardableResult
    func updateEntries(_ entries: [SearchEntry]) -> Change {
        update(entries: entries, usage: usage)
    }

    @discardableResult
    func setFilesEnabled(_ enabled: Bool) -> Change {
        guard filesEnabled != enabled else { return Change() }
        return transition(preserveSelection: true) { filesEnabled = enabled }
    }

    @discardableResult
    func setNotice(_ notice: SearchEntry?) -> Change {
        guard self.notice != notice else { return Change() }
        let hadNotice = selectedEntry?.notice != nil
        var change = transition(preserveSelection: true) { self.notice = notice }
        if hadNotice, let selected = selectedEntry, selected.notice == nil {
            selectedIndex = nil
            keepsNoSelection = true
            change.selectionChanged = true
        }
        return change
    }

    @discardableResult
    func searchFilesAgain() -> Change {
        guard case .done(let key, let files) = fileSearch else { return Change() }
        return commit(preserveSelection: true) { fileSearch = .searching(key: key, carried: files) }
    }

    @discardableResult
    func setQuery(_ query: String, preserveSelection: Bool = false) -> Change {
        guard self.query != query else { return Change() }
        return transition(preserveSelection: preserveSelection) {
            if hasQuery && SearchEngine.tokens(in: query).isEmpty { filter = nil }
            self.query = query
        }
    }

    @discardableResult
    func selectFilter(_ index: Int, query: String? = nil) -> Change {
        let kind: SearchEntry.Kind? = index == 1 ? .application : index == 2 ? .window : nil
        let nextQuery = query ?? self.query
        guard filter != kind || self.query != nextQuery else { return Change() }
        guard notice == nil || filter != nil || !SearchEngine.tokens(in: nextQuery).isEmpty else {
            return Change()
        }
        return transition(preserveSelection: false) {
            filter = kind
            self.query = nextQuery
        }
    }

    @discardableResult
    func reset() -> Change {
        guard !query.isEmpty || filter != nil || selectedIndex != nil else { return Change() }
        return transition(preserveSelection: false) {
            query = ""
            filter = nil
        }
    }

    @discardableResult
    func select(index: Int?) -> Change {
        let nextIndex = index.flatMap { results.indices.contains($0) ? $0 : nil }
        guard selectedIndex != nextIndex else { return Change() }
        selectedIndex = nextIndex
        keepsNoSelection = false
        return Change(selectionChanged: true)
    }

    @discardableResult
    func moveSelection(_ delta: Int) -> Change {
        guard !results.isEmpty else { return Change() }
        return select(index: min(max((selectedIndex ?? -1) + delta, 0), results.count - 1))
    }

    @discardableResult
    func receiveFiles(_ files: [SearchEntry], for key: String, meaningFollows: Bool = false) -> Change {
        guard fileSearch.key == key else { return Change() }
        let names = Set(files.map(\.id))
        let kept = meaningFollows ? meaning.filter { !names.contains($0.id) } : []
        return keepingLostFileUnselected(files + kept) {
            fileSearch = .done(key: key, files: files)
            meaning = kept
            meaningPending = meaningFollows
        }
    }

    @discardableResult
    func receiveMeaning(_ blended: [SearchEntry], for key: String) -> Change {
        guard case .done(let current, let files) = fileSearch, current == key else { return Change() }
        let names = Set(files.map(\.id))
        let fresh = blended.filter { !names.contains($0.id) }
        return keepingLostFileUnselected(files + fresh) {
            meaning = fresh
            meaningPending = false
        }
    }

    @discardableResult
    func dropMeaning() -> Change {
        guard !meaning.isEmpty || meaningPending else { return Change() }
        return keepingLostFileUnselected(fileSearch.rows) {
            meaning = []
            meaningPending = false
        }
    }

    func entry(at index: Int) -> SearchEntry? {
        results.indices.contains(index) ? results[index] : nil
    }

    private func keepingLostFileUnselected(_ files: [SearchEntry], update: () -> Void) -> Change {
        let lost = selectedEntry.map { entry in entry.kind == .file && !files.contains { $0.id == entry.id } }
        var change = commit(preserveSelection: true, update: update)
        if lost == true {
            selectedIndex = nil
            keepsNoSelection = true
            change.selectionChanged = true
        }
        return change
    }

    private func transition(preserveSelection: Bool, update: () -> Void) -> Change {
        commit(preserveSelection: preserveSelection) {
            let previous = fileSearch
            update()
            apps =
                hasQuery
                ? PerformanceTrace.measure("Search") { searchCatalog() }
                : filter == nil ? [notice].compactMap { $0 } : []
            let key = SearchEngine.queryKey(query)
            if !FileMatch.runs(for: key, filter: filter, enabled: filesEnabled) {
                fileSearch = .off
            } else if previous.key != key {
                fileSearch = .searching(
                    key: key, carried: previous.rows.filter { FileMatch.matches($0, query: key) })
            }
            if fileSearch.key != previous.key {
                meaning = []
                meaningPending = false
                keepsNoSelection = false
            }
        }
    }

    private var catalog: [SearchEntry] { entries + [notice].compactMap { $0 } }

    /// A build takes about 120 ms for 10,000 entries on a CI Mac, so it runs off the main thread. `index` is nil until the build for the current catalog ends.
    private func indexCatalog() {
        index = nil
        indexing?.cancel()
        indexing = Task { [weak self, catalog, usage] in
            let built = await Task.detached(priority: .userInitiated) {
                CatalogIndex(catalog, usage: usage)
            }.value
            guard let self, !Task.isCancelled else { return }
            index = built
            index?.usage = self.usage
        }
    }

    private func searchCatalog() -> [SearchEntry] {
        index?.search(query, kind: filter)
            ?? SearchEngine.search(query, entries: catalog, kind: filter, usage: usage)
    }

    private func commit(preserveSelection: Bool, update: () -> Void) -> Change {
        let previousQuery = query
        let previousHasQuery = hasQuery
        let previousFilter = filter
        let previousResults = results
        let previousIndex = selectedIndex
        let previousFileSearch = fileSearch
        let previousPending = meaningPending
        let selectedID = preserveSelection ? selectedEntry?.id : nil
        update()
        results = apps + fileSearch.rows + meaning
        let keepsNone =
            preserveSelection && previousIndex == nil && (!previousResults.isEmpty || keepsNoSelection)
        selectedIndex =
            results.isEmpty
            ? nil : selectedID.flatMap { id in results.firstIndex { $0.id == id } } ?? (keepsNone ? nil : 0)
        if selectedIndex != nil { keepsNoSelection = false }
        return Change(
            queryChanged: previousQuery != query,
            hasQueryChanged: previousHasQuery != hasQuery,
            filterChanged: previousFilter != filter,
            resultsChanged: previousResults != results,
            selectionChanged: previousIndex != selectedIndex,
            fileSearchChanged: previousFileSearch != fileSearch || previousPending != meaningPending)
    }
}
