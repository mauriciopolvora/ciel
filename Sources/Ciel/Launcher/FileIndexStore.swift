import CielCore
import Foundation
import os

struct FileIndexStatus: Equatable, Sendable {
    enum Phase: Equatable, Sendable { case off, indexing, ready }
    var phase = Phase.off
    var count = 0
    var updated: Date?
    var fullDiskAllowed = false
    var access = FolderAccess(state: .unchecked)

    func changesResults(since previous: FileIndexStatus) -> Bool {
        (phase == .ready && previous.phase != .ready) || updated != previous.updated
            || access != previous.access
    }
}

typealias FileWriter = @Sendable (Data, URL) throws -> Void
typealias FileWalker = @Sendable (@escaping @Sendable () -> FileIndex) async -> FileIndex

actor FileIndexStore {
    typealias Observer = @MainActor @Sendable () -> Void
    static let shared = FileIndexStore()
    static let saveDelay: Duration = .seconds(300)
    static let newIndexSaveDelay: Duration = .seconds(5)

    private enum Unsaved: Int { case nothing, eventID, index }

    private struct Published {
        var index: FileIndex?
        var status = FileIndexStatus()
        var unsaved = Unsaved.nothing
        var savedEventID: UInt64 = 0
        var generation = 0
        var observers: [Observer] = []
    }
    private nonisolated let published = OSAllocatedUnfairLock(initialState: Published())
    private nonisolated let file: URL?
    private nonisolated let lister: any DirectoryLister
    private nonisolated let writer: FileWriter
    private let walker: FileWalker
    private nonisolated let writing = NSLock()
    private let ticker: Ticker
    private var index: FileIndex?
    private var scope: FileScope?
    private var stream: FileEventStream?
    private var receiving: Task<Void, Never>?
    private(set) var generation = 0
    private var pending: [FileEvent] = []
    private var saving: (task: Task<Void, Never>, due: Duration)?
    /// The next save is of a new index, or takes names out of the file that Ciel may no longer keep. True until a save succeeds.
    private var savesSoon = false
    private var walking: Task<Void, Never>?
    private var blocked: [String] = []

    init(
        file: URL? = FileIndexStore.defaultFile, lister: any DirectoryLister = BulkLister(),
        ticker: Ticker = .system,
        writer: @escaping FileWriter = { try $0.write(to: $1, options: .atomic) },
        walker: @escaping FileWalker = { $0() }
    ) {
        self.file = file
        self.lister = lister
        self.writer = writer
        self.walker = walker
        self.ticker = ticker
    }

    static var defaultFile: URL {
        let identifier = Bundle.main.bundleIdentifier ?? AppIdentity.bundleIdentifier
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(identifier).appendingPathComponent("files.index")
    }

    nonisolated var status: FileIndexStatus { published.withLock { $0.status } }

    nonisolated var isIndexing: Bool { status.phase == .indexing }

    /// True while a walk keeps the complete old index. A first walk publishes no update time until it ends.
    nonisolated var isRescanning: Bool {
        let status = status
        return status.phase == .indexing && status.updated != nil
    }

    nonisolated var readyIndex: FileIndex? {
        published.withLock { $0.status.phase == .ready ? $0.index : nil }
    }

    nonisolated func observe(_ observer: @escaping Observer) {
        published.withLock { $0.observers.append(observer) }
    }

    nonisolated func search(_ query: String, usage: Usage) -> [SearchEntry] {
        guard !Task.isCancelled, let index = published.withLock({ $0.index }) else { return [] }
        let found = index.search(query, usage: usage)
        return Task.isCancelled ? [] : found
    }

    nonisolated func showForCheck(_ status: FileIndexStatus) {
        published.withLock { $0.status = status }
    }

    func configure(_ settings: FileSettings?, fullDiskAllowed: Bool, home: String = NSHomeDirectory()) {
        publish { $0.status.fullDiskAllowed = fullDiskAllowed }
        guard let settings else { return turnOff() }
        let scope = settings.scope(home: home, fullDiskAllowed: fullDiskAllowed)
        blocked = settings.blockedNames(home: home, fullDiskAllowed: fullDiskAllowed) {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && isFolder.boolValue
        }
        guard scope != self.scope else { return resume() }
        let narrowed = walking == nil ? index?.excluding(scope) : nil
        self.scope = scope
        guard let narrowed, replays(narrowed, scope: scope) else { return start(scope, fresh: false) }
        stop()
        index = narrowed
        publish(narrowed, phase: .ready, unsaved: .index)
        scheduleSave(soon: true)
        listen(scope, since: narrowed.lastEventID, generation: generation)
    }

    private func replays(_ index: FileIndex, scope: FileScope) -> Bool {
        let device = FileEventStream.deviceUUID(for: scope.home)
        let current = FileEventStream.currentEventID()
        return CatchUp.decide(saved: index, scope: scope, currentUUID: device, currentEventID: current)
            == .replay(since: index.lastEventID)
    }

    func recheck() {
        resume()
        guard walking == nil, let old = index else { return }
        var index = old
        index.recheckAccess(lister: lister)
        guard index.changes != old.changes else { return }
        self.index = index
        publish(index, phase: .ready, unsaved: .index)
        scheduleSave(soon: index.lost != old.lost)
    }

    private func resume() {
        guard stream == nil, walking == nil, let scope, let index else { return }
        listen(scope, since: index.lastEventID, generation: generation)
    }

    func rebuild() {
        guard let scope else { return }
        deleteFile()
        start(scope, fresh: true)
    }

    nonisolated func saveForQuit() {
        writing.withLock {
            let (index, unsaved, saved) = published.withLock { state -> (FileIndex?, Unsaved, UInt64) in
                guard state.status.phase == .ready else { return (nil, .nothing, 0) }
                defer { state.unsaved = .nothing }
                return (state.index, state.unsaved, state.savedEventID)
            }
            guard let file, let index, unsaved != .nothing else { return }
            let done =
                unsaved == .eventID && (try? index.saveEventID(in: file, replacing: saved)) != nil
                || write(index, to: file)
            published.withLock { state in
                if done { state.savedEventID = index.lastEventID } else { state.unsaved = .index }
            }
        }
    }

    nonisolated func deleteFile() {
        guard let file else { return }
        writing.withLock { try? FileManager.default.removeItem(at: file) }
    }

    private func turnOff() {
        stop()
        scope = nil
        index = nil
        blocked = []
        publish { state in
            state.index = nil
            state.unsaved = .nothing
            state.status = FileIndexStatus(fullDiskAllowed: state.status.fullDiskAllowed)
        }
        deleteFile()
    }

    private func stop() {
        generation += 1
        let generation = generation
        published.withLock { $0.generation = generation }
        stream?.stop()
        stream = nil
        receiving?.cancel()
        receiving = nil
        saving?.task.cancel()
        saving = nil
        savesSoon = false
        walking?.cancel()
        walking = nil
        pending = []
    }

    private func start(_ scope: FileScope, fresh: Bool) {
        stop()
        let generation = generation
        let current = FileEventStream.currentEventID()
        let device = FileEventStream.deviceUUID(for: scope.home)
        let saved = fresh ? nil : load(scope)
        switch CatchUp.decide(saved: saved, scope: scope, currentUUID: device, currentEventID: current) {
        case .replay(let since):
            var checked = saved
            checked?.recheckAccess(lister: lister)
            let changed = checked?.changes != saved?.changes
            index = checked
            NSLog(
                "Ciel: file index replayed events since %llu over %d saved files", since, checked?.count ?? 0)
            publish { $0.savedEventID = since }
            publish(checked, phase: .ready, unsaved: changed ? .index : .nothing)
            if changed { scheduleSave(soon: checked?.lost != saved?.lost) }
            listen(scope, since: since, generation: generation)
        case .walk:
            // WARNING: only an index of the same scope stays searchable during the walk: the one in memory for a rescan, the saved one for a launch. After a scope change the old rows can be of files that the user just put out of scope, and the saved names of a folder that lost its access must not show. So the old rows go before the access check, which waits for a slow volume.
            if !fresh {
                publish { $0.index = nil }
                index = saved
                index?.recheckAccess(lister: lister, listsOpened: false)
            }
            listen(scope, since: current, generation: generation)
            walk(scope, since: current, device: device, generation: generation)
        }
    }

    private func listen(_ scope: FileScope, since: UInt64, generation: Int) {
        let inbox = FileEventInbox()
        let stream = FileEventStream(scope: scope, since: since) { inbox.put($0) }
        guard stream.start() else {
            NSLog("Ciel: file events did not start, Ciel tries again at the next activation")
            return
        }
        self.stream = stream
        receiving = Task { [weak self] in
            for await _ in inbox.arrivals {
                await self?.receive(inbox.take(), generation: generation)
            }
        }
    }

    private func walk(_ scope: FileScope, since: UInt64, device: String?, generation: Int) {
        publish(index, phase: .indexing, unsaved: .nothing)
        let keepsOld = index != nil
        let lister = lister
        let published = published
        walking = Task.detached(priority: .utility) { [weak self, walker] in
            let begin = Now.instant
            var fresh = await walker {
                var fresh = FileIndex(scope: scope)
                _ = fresh.walk(lister: lister) { level in
                    let observers = published.withLock { state -> [Observer] in
                        guard state.generation == generation else { return [] }
                        if !keepsOld { state.index = level }
                        state.status.count = level.count
                        return state.observers
                    }
                    guard !observers.isEmpty else { return }
                    Task { @MainActor in
                        for observer in observers { observer() }
                    }
                }
                return fresh
            }
            guard !Task.isCancelled else { return }
            fresh.lastEventID = since
            fresh.deviceUUID = device
            fresh.updated = Now.date
            let elapsed = (Now.instant - begin).components
            let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            NSLog("Ciel: file index walked %d files in %.2f s", fresh.count, seconds)
            await self?.finish(fresh, generation: generation)
        }
    }

    private func finish(_ walked: FileIndex, generation: Int) {
        guard generation == self.generation else { return }
        walking = nil
        index = walked
        let events = pending
        pending = []
        scheduleSave(soon: true)
        if events.isEmpty {
            publish(walked, phase: .ready, unsaved: .index)
        } else {
            apply(events, unsaved: .index)
        }
    }

    func receive(_ events: [FileEvent], generation: Int) {
        guard generation == self.generation, !events.isEmpty else { return }
        if walking != nil {
            pending += events
        } else {
            apply(events, unsaved: .eventID)
        }
    }

    private func apply(_ events: [FileEvent], unsaved: Unsaved) {
        guard let old = index, let scope else { return }
        var index = old
        switch index.apply(events, lister: lister) {
        case .applied:
            index.lastEventID = max(index.lastEventID, events.map(\.id).max() ?? 0)
            self.index = index
            publish(index, phase: .ready, unsaved: index.changes == old.changes ? unsaved : .index)
            scheduleSave(soon: index.lost != old.lost)
        case .fullWalk:
            start(scope, fresh: true)
        }
    }

    /// Keeps the save that comes first, so no later file event can postpone it.
    private func scheduleSave(soon: Bool) {
        savesSoon = savesSoon || soon
        let delay = savesSoon ? Self.newIndexSaveDelay : Self.saveDelay
        let due = ticker.now() + delay
        if let saving, saving.due <= due { return }
        saving?.task.cancel()
        let task = Task { [weak self, ticker] in
            try? await ticker.sleep(delay)
            guard !Task.isCancelled else { return }
            await self?.save()
        }
        saving = (task, due)
    }

    private func save() {
        saving?.task.cancel()
        saving = nil
        saveForQuit()
        if published.withLock({ $0.unsaved == .nothing }) { savesSoon = false }
    }

    private nonisolated func write(_ index: FileIndex, to file: URL) -> Bool {
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? writer(index.encoded(), file)) != nil
    }

    private func load(_ scope: FileScope) -> FileIndex? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? FileIndex(decoding: data, scope: scope)
    }

    private func publish(_ index: FileIndex?, phase: FileIndexStatus.Phase, unsaved: Unsaved) {
        let access = FolderAccess(index: index, blocked: blocked)
        publish { state in
            state.index = index
            if unsaved.rawValue > state.unsaved.rawValue { state.unsaved = unsaved }
            state.status.phase = phase
            state.status.count = phase == .indexing ? 0 : index?.count ?? 0
            state.status.updated = index?.updated
            state.status.access = access
        }
    }

    private func publish(_ change: @Sendable (inout Published) -> Void) {
        let observers = published.withLock { state -> [Observer] in
            let before = state.status
            change(&state)
            return state.status == before ? [] : state.observers
        }
        guard !observers.isEmpty else { return }
        Task { @MainActor in
            for observer in observers { observer() }
        }
    }
}

struct IndexFileSource: FileSearching {
    let store: FileIndexStore
    let meaning: MeaningStore
    let waitLimit: Duration

    init(store: FileIndexStore = .shared, meaning: MeaningStore = .shared, waitLimit: Duration = .seconds(10))
    {
        self.store = store
        self.meaning = meaning
        self.waitLimit = waitLimit
    }

    func meaning(for query: String, names: [SearchEntry]) async -> MeaningResult {
        await meaning.search(query, names: names, files: { [store] in store.readyIndex })
    }

    /// A rescan answers from the complete old index, and so does the walk of a launch with a saved one. A first walk has
    /// only some folders and the old index can miss a new file, so without such an answer it waits for the walk. The
    /// launcher searches again when the walk ends.
    func files(for query: String, usage: Usage) async -> [SearchEntry] {
        let deadline = Now.instant + waitLimit
        var searchedOld = false
        while store.isIndexing, Now.instant < deadline {
            if !searchedOld, store.isRescanning {
                searchedOld = true
                let found = await search(query, usage: usage)
                if !found.isEmpty { return found }
            }
            guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return [] }
        }
        return await search(query, usage: usage)
    }

    private func search(_ query: String, usage: Usage) async -> [SearchEntry] {
        guard !Task.isCancelled else { return [] }
        let store = store
        let search = Task.detached(priority: .userInitiated) { store.search(query, usage: usage) }
        return await withTaskCancellationHandler {
            await search.value
        } onCancel: {
            search.cancel()
        }
    }
}

protocol FileSearching: Sendable {
    func files(for query: String, usage: Usage) async -> [SearchEntry]
    func meaning(for query: String, names: [SearchEntry]) async -> MeaningResult
}

extension FileSearching {
    func meaning(for query: String, names: [SearchEntry]) async -> MeaningResult {
        MeaningResult(names, meaning: .off)
    }
}

enum FullDiskAccess {
    static let settings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    static let folderSettings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!
    static let probes = ["Library/Containers/com.apple.stocks", "Library/Safari"]

    static func settings(for mode: FileAccessMode) -> URL { mode == .fullDisk ? settings : folderSettings }

    static func isAllowed(home: String = NSHomeDirectory()) -> Bool {
        for probe in probes {
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: home + "/" + probe)
                return true
            } catch CocoaError.fileReadNoSuchFile {
                continue
            } catch {
                return false
            }
        }
        return false
    }
}
