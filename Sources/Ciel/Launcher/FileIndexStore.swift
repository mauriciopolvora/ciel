import CielCore
import Foundation
import os

struct FileIndexStatus: Equatable, Sendable {
    enum Phase: Equatable, Sendable { case off, indexing, ready }
    var phase = Phase.off
    var count = 0
    var updated: Date?
    var fullDiskAllowed = false
    var access = FolderAccess()

    func changesResults(since previous: FileIndexStatus) -> Bool {
        (phase == .ready && previous.phase != .ready) || updated != previous.updated
            || access != previous.access
    }
}

actor FileIndexStore {
    typealias Observer = @MainActor @Sendable () -> Void
    static let shared = FileIndexStore()
    private struct Published {
        var index: FileIndex?
        var status = FileIndexStatus()
        var dirty = false
        var generation = 0
        var observers: [Observer] = []
    }
    private nonisolated let published = OSAllocatedUnfairLock(initialState: Published())
    private nonisolated let file: URL?
    private nonisolated let lister: any DirectoryLister
    private var index: FileIndex?
    private var scope: FileScope?
    private var stream: FileEventStream?
    private var receiving: Task<Void, Never>?
    private var generation = 0
    private var pending: [FileEvent] = []
    private var saving: Task<Void, Never>?
    private var walking: Task<Void, Never>?
    private var blocked: [String] = []

    init(file: URL? = FileIndexStore.defaultFile, lister: any DirectoryLister = BulkLister()) {
        self.file = file
        self.lister = lister
    }

    static var defaultFile: URL {
        let identifier = Bundle.main.bundleIdentifier ?? AppIdentity.bundleIdentifier
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(identifier).appendingPathComponent("files.index")
    }

    nonisolated var status: FileIndexStatus { published.withLock { $0.status } }

    nonisolated var isIndexing: Bool { status.phase == .indexing }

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
        guard let settings else { return turnOff() }
        let scope = settings.scope(home: home, fullDiskAllowed: fullDiskAllowed)
        blocked = settings.blockedNames(home: home, fullDiskAllowed: fullDiskAllowed) {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && isFolder.boolValue
        }
        publish { $0.status.fullDiskAllowed = fullDiskAllowed }
        guard scope != self.scope else { return resume() }
        self.scope = scope
        start(scope, fresh: false)
    }

    func recheck() {
        resume()
        guard walking == nil, var index else { return }
        let denied = index.deniedFolders
        guard !denied.isEmpty else { return }
        var listed = 0
        for path in denied { listed += index.walk(lister: lister, under: path).directories }
        guard listed > 0 else { return }
        index.updated = Date()
        self.index = index
        publish(index, phase: .ready, dirty: true)
        scheduleSave()
    }

    private func resume() {
        guard stream == nil, walking == nil, let scope, let index else { return }
        listen(scope, since: index.lastEventID, generation: generation)
    }

    func rebuild() {
        guard let scope else { return }
        if let file { try? FileManager.default.removeItem(at: file) }
        start(scope, fresh: true)
    }

    nonisolated func saveForQuit() {
        let index = published.withLock { state -> FileIndex? in
            guard state.dirty, state.status.phase == .ready else { return nil }
            state.dirty = false
            return state.index
        }
        if let index { write(index) }
    }

    private func turnOff() {
        stop()
        scope = nil
        index = nil
        blocked = []
        if let file { try? FileManager.default.removeItem(at: file) }
        publish { state in
            state.index = nil
            state.dirty = false
            state.status = FileIndexStatus(fullDiskAllowed: state.status.fullDiskAllowed)
        }
    }

    private func stop() {
        generation += 1
        let generation = generation
        published.withLock { $0.generation = generation }
        stream?.stop()
        stream = nil
        receiving?.cancel()
        receiving = nil
        saving?.cancel()
        saving = nil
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
            index = saved
            NSLog("Ciel: file index replayed events since %llu over %d saved files", since, saved?.count ?? 0)
            publish(saved, phase: .ready, dirty: false)
            listen(scope, since: since, generation: generation)
        case .walk:
            index = nil
            listen(scope, since: current, generation: generation)
            walk(scope, since: current, device: device, generation: generation)
        }
    }

    private func listen(_ scope: FileScope, since: UInt64, generation: Int) {
        let (batches, input) = AsyncStream.makeStream(of: [FileEvent].self)
        let stream = FileEventStream(scope: scope, since: since) { _ = input.yield($0) }
        guard stream.start() else {
            input.finish()
            NSLog("Ciel: file events did not start, Ciel tries again at the next activation")
            return
        }
        self.stream = stream
        receiving = Task { [weak self] in
            for await events in batches {
                await self?.receive(events, generation: generation)
            }
        }
    }

    private func walk(_ scope: FileScope, since: UInt64, device: String?, generation: Int) {
        publish(nil, phase: .indexing, dirty: false)
        let lister = lister
        let published = published
        walking = Task.detached(priority: .utility) { [weak self] in
            let begin = ContinuousClock.now
            var fresh = FileIndex(scope: scope)
            _ = fresh.walk(lister: lister) { level in
                let observers = published.withLock { state -> [Observer] in
                    guard state.generation == generation else { return [] }
                    state.index = level
                    state.status.count = level.count
                    return state.observers
                }
                guard !observers.isEmpty else { return }
                Task { @MainActor in
                    for observer in observers { observer() }
                }
            }
            guard !Task.isCancelled else { return }
            fresh.lastEventID = since
            fresh.deviceUUID = device
            fresh.updated = Date()
            let elapsed = (ContinuousClock.now - begin).components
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
        if events.isEmpty {
            publish(walked, phase: .ready, dirty: true)
            scheduleSave()
        } else {
            apply(events)
        }
    }

    private func receive(_ events: [FileEvent], generation: Int) {
        guard generation == self.generation, !events.isEmpty else { return }
        if walking != nil {
            pending += events
        } else {
            apply(events)
        }
    }

    private func apply(_ events: [FileEvent]) {
        guard var index, let scope else { return }
        switch index.apply(events, lister: lister) {
        case .applied:
            index.lastEventID = max(index.lastEventID, events.map(\.id).max() ?? 0)
            index.updated = Date()
            self.index = index
            publish(index, phase: .ready, dirty: true)
            scheduleSave()
        case .fullWalk:
            start(scope, fresh: true)
        }
    }

    private func scheduleSave() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await self?.save()
        }
    }

    private func save() {
        let index = published.withLock { state -> FileIndex? in
            guard state.dirty else { return nil }
            state.dirty = false
            return state.index
        }
        if let index { write(index) }
    }

    private nonisolated func write(_ index: FileIndex) {
        guard let file, let data = try? index.encoded() else { return }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func load(_ scope: FileScope) -> FileIndex? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? FileIndex(decoding: data, scope: scope)
    }

    private func publish(_ index: FileIndex?, phase: FileIndexStatus.Phase, dirty: Bool) {
        let home = scope?.home ?? NSHomeDirectory()
        let names = (index?.deniedFolders ?? []).map { path in
            FileMatch.protectedFolders.first { FileMatch.path(of: $0, home: home) == path }
                ?? (path as NSString).lastPathComponent
        }
        let denied = Set(blocked + names)
        publish { state in
            state.index = index
            state.dirty = state.dirty || dirty
            state.status.phase = phase
            state.status.count = index?.count ?? 0
            state.status.updated = index?.updated
            state.status.access = FolderAccess(denied: denied.sorted())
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

    func meaning(for query: String, names: [SearchEntry]) async -> [SearchEntry] {
        await meaning.search(query, names: names)
    }

    func files(for query: String, usage: Usage) async -> [SearchEntry] {
        let clock = ContinuousClock()
        let deadline = clock.now + waitLimit
        while store.isIndexing, clock.now < deadline {
            guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return [] }
        }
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
    func meaning(for query: String, names: [SearchEntry]) async -> [SearchEntry]
}

extension FileSearching {
    func meaning(for query: String, names: [SearchEntry]) async -> [SearchEntry] { names }
}

enum FullDiskAccess {
    static let settings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    static let folderSettings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!
    static let probes = ["Library/Containers/com.apple.stocks", "Library/Safari"]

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
