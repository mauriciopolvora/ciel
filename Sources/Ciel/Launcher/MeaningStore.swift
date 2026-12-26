import CielCore
import Foundation
import os

private let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "Meaning")

actor MeaningStore {
    static let shared = MeaningStore()
    static let saveDelay: Duration = .seconds(300)

    private struct Shared {
        var index: MeaningIndex?
        var model: MeaningModel?
        var closing: MeaningModel?
        var quitting = false
        var files: FileIndex?
        var generation = 0
        var dirty = false
        /// The size at which the last load or save left the file.
        var fileSize = 0
        var listed: Int?
        var pace = MeaningPace.full
        var shown: MeaningStats?
    }
    private nonisolated let shared = OSAllocatedUnfairLock(initialState: Shared())
    private nonisolated let file: URL?
    private let model: String
    private nonisolated let writer: FileWriter
    private nonisolated let appender: FileAppender
    private nonisolated let writing = NSLock()
    private let ticker: Ticker
    private var version = 0
    private var pruned = -1
    private var finished = -1
    private var backlog = MeaningBacklog()
    private var pace = MeaningPace.paused(.lowPower)
    private(set) var runs = 0
    private(set) var comparisons = 0
    private(set) var worker: Task<Void, Never>?
    private var saving: Task<Void, Never>?

    init(
        file: URL? = MeaningStore.defaultFile, model: ModelFile = .embeddingGemma2,
        ticker: Ticker = .system,
        writer: @escaping FileWriter = { try $0.write(to: $1, options: .atomic) },
        appender: @escaping FileAppender = MeaningFile.append
    ) {
        self.file = file
        self.model = model.sha256
        self.ticker = ticker
        self.writer = writer
        self.appender = appender
    }

    static var defaultFile: URL {
        FileIndexStore.defaultFile.deletingLastPathComponent().appendingPathComponent("meaning.index")
    }

    nonisolated func search(
        _ query: String, names: [SearchEntry], files: @Sendable () -> FileIndex?,
        home: String = NSHomeDirectory()
    ) async -> MeaningResult {
        let began = Now.instant
        guard !Task.isCancelled else { return MeaningResult(names, meaning: .stopped) }
        if let skip = MeaningSearch.skip(query: query, names: names.count) {
            return MeaningResult(names, meaning: .skipped(skip))
        }
        let (generation, index, model) = shared.withLock { ($0.generation, $0.index, $0.model) }
        guard let index, let model else { return MeaningResult(names, meaning: .off) }
        guard let listed = files(), index.count > 0 else { return MeaningResult(names, meaning: .indexing) }
        let answer = try? await model.query(MeaningSearch.query(query))
        if let lost = lost(generation) { return MeaningResult(names, meaning: lost) }
        guard let vector = answer, vector.count == MeaningSearch.dimensions else {
            return MeaningResult(names, meaning: .unavailable)
        }
        let found = await index.nearest(to: vector, limit: FileMatch.rowLimit * 2) { listed.lists(path: $0) }
        if let lost = lost(generation) { return MeaningResult(names, meaning: lost) }
        guard Self.same(listed, files()) else { return MeaningResult(names, meaning: .indexing) }
        let shown = found.filter {
            $0.score >= MeaningSearch.threshold && FileManager.default.fileExists(atPath: $0.path)
        }
        return MeaningResult(
            names: names, blended: MeaningSearch.blend(names: names, meaning: shown, home: home),
            milliseconds: SearchLog.milliseconds(began.duration(to: Now.instant)))
    }

    nonisolated var stats: MeaningStats {
        let (state, file) = (shared.withLock { $0 }, file)
        if let shown = state.shown { return shown }
        guard let model = state.model, let index = state.index else { return MeaningStats() }
        let bytes = file.flatMap {
            try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int64
        }
        return MeaningStats(
            embedded: index.count, total: state.listed ?? state.files?.count ?? 0, bytes: bytes,
            pace: state.pace, model: model.status)
    }

    nonisolated var liveModel: MeaningModel? { shared.withLock { $0.model } }

    nonisolated func wake(_ reason: ModelLife.Wake) {
        guard let model = shared.withLock({ $0.model }) else { return }
        Task { await model.wake(reason) }
    }

    nonisolated func showForCheck(_ stats: MeaningStats?) {
        shared.withLock { $0.shown = stats }
    }

    private nonisolated func lost(_ generation: Int) -> SearchLog.Meaning? {
        if Task.isCancelled { return .stopped }
        return shared.withLock { $0.generation == generation } ? nil : .off
    }

    private static func same(_ files: FileIndex?, _ other: FileIndex?) -> Bool {
        files?.updated == other?.updated && files?.count == other?.count && files?.scope == other?.scope
    }

    func start(_ meaning: MeaningModel) {
        guard shared.withLock({ $0.model == nil && !$0.quitting }) else { return }
        let saved = load()
        shared.withLock {
            $0.index = saved?.index ?? MeaningIndex(model: model)
            $0.fileSize = saved?.size ?? 0
            $0.model = meaning
        }
        version += 1
        run()
    }

    func turnOff() async {
        stop()
        saving?.cancel()
        saving = nil
        pruned = -1
        finished = -1
        backlog = MeaningBacklog()
        let meaning = shared.withLock { state -> MeaningModel? in
            let meaning = state.model
            state = Shared(
                closing: meaning ?? state.closing, quitting: state.quitting,
                generation: state.generation + 1, pace: state.pace, shown: state.shown)
            return meaning
        }
        if let file { writing.withLock { try? FileManager.default.removeItem(at: file) } }
        await meaning?.close()
    }

    /// After this, `start` takes no other model, so none can load while the app quits. The app runs on after its quit
    /// save, so this saves the names that were read since then.
    func close() async {
        stop()
        saveForQuit()
        let (model, closing) = shared.withLock { state in
            state.quitting = true
            return (state.model, state.closing)
        }
        await model?.close()
        await closing?.close()
    }

    func sync(_ files: FileIndex?, pace: MeaningPace) {
        let changed = shared.withLock { state -> Bool in
            state.pace = pace
            let before = state.files?.pathsStamp
            state.files = files
            guard files?.pathsStamp != before else { return false }
            state.listed = nil
            return true
        }
        if changed { version += 1 }
        let lost = files == nil || pace != self.pace
        self.pace = pace
        if lost { stop() }
        run()
    }

    nonisolated func saveForQuit() {
        writing.withLock {
            let due = shared.withLock {
                state -> (index: MeaningIndex, tail: Data?, size: Int, generation: Int)? in
                guard state.dirty, state.index != nil else { return nil }
                state.dirty = false
                let tail = state.index!.takeTail(for: state.fileSize)
                return (state.index!, tail, state.fileSize, state.generation)
            }
            guard let due, let file else { return }
            let size = write(due.index, tail: due.tail, at: due.size, to: file)
            shared.withLock { state in
                guard state.generation == due.generation, state.index != nil else { return }
                if let size {
                    state.fileSize = size
                } else {
                    state.index!.putBack(due.tail)
                    state.dirty = true
                }
            }
        }
    }

    private func stop() {
        worker?.cancel()
        worker = nil
    }

    private func run() {
        guard worker == nil, finished != version, pace.batch != nil || pruned != version,
            let meaning = shared.withLock({ $0.files == nil ? nil : $0.model })
        else { return }
        runs += 1
        let run = runs
        worker = Task(priority: .utility) { await self.work(meaning, run: run) }
    }

    private func work(_ meaning: MeaningModel, run: Int) async {
        let begin = Now.instant
        var seen = -1
        var prunedAt = begin
        var added = 0
        while !Task.isCancelled {
            if seen != version, seen < 0 || backlog.isEmpty || Now.instant - prunedAt > .seconds(60) {
                seen = version
                prunedAt = Now.instant
                prune()
            }
            guard !backlog.isEmpty else {
                finished = seen
                break
            }
            guard let size = pace.batch else { break }
            let batch = backlog.next(size)
            let vectors: [[Float]]
            do {
                vectors = try await meaning.documents(batch.map(MeaningSearch.document), pace: pace)
            } catch {
                let reason = error.localizedDescription
                if !Task.isCancelled { logger.error("embedding stopped: \(reason, privacy: .public)") }
                break
            }
            guard !Task.isCancelled else { break }
            shared.withLock { state in
                guard state.index != nil else { return }
                for (path, vector) in zip(batch, vectors) { state.index?.insert(path, vector: vector) }
                state.dirty = true
            }
            backlog.drop(batch.count)
            added += batch.count
            scheduleSave()
        }
        if added > 0 {
            let seconds = (Now.instant - begin).components.seconds
            logger.log("embedded \(added) file names in \(seconds) s")
        }
        if run == runs { worker = nil }
    }

    private func prune() {
        pruned = version
        guard let files = shared.withLock({ $0.index == nil ? nil : $0.files }) else {
            backlog = MeaningBacklog()
            return
        }
        backlog = follow(files) ?? compare(files)
        let listed = backlog.listed
        let dirty = shared.withLock { state in
            state.listed = listed
            return state.dirty
        }
        if dirty { scheduleSave() }
    }

    /// Nil when the changes since the last pass are not known or do not add up.
    private func follow(_ files: FileIndex) -> MeaningBacklog? {
        guard let change = backlog.change(to: files) else { return nil }
        return shared.withLock { state in
            guard let before = state.index.map({ ($0.count, $0.reused) }) else { return nil }
            // WARNING: change the index in place. A copy here would copy every vector.
            defer { if (state.index!.count, state.index!.reused) != before { state.dirty = true } }
            return MeaningBacklog(change, to: &state.index!)
        }
    }

    /// Outside the lock, because the launcher takes it on the main thread and a pass over every path is slow.
    private func compare(_ files: FileIndex) -> MeaningBacklog {
        // WARNING: never copy the index during a save. The copy has no trace of the records that the save took, so when
        // the save fails and puts them back, storing the copy below would lose them.
        guard var index = writing.withLock({ shared.withLock { $0.index } }) else { return MeaningBacklog() }
        comparisons += 1
        let before = (index.count, index.reused)
        let hadGaps = index.hasGaps
        let backlog = MeaningBacklog(comparing: files, with: &index)
        if before != (index.count, index.reused) || hadGaps != index.hasGaps {
            let compacted = index
            shared.withLock { state in
                guard state.index != nil else { return }
                state.index = compacted
                if (compacted.count, compacted.reused) != before { state.dirty = true }
            }
        }
        return backlog
    }

    private func scheduleSave() {
        guard saving == nil else { return }
        saving = Task(priority: .utility) { [weak self, ticker] in
            try? await ticker.sleep(Self.saveDelay)
            guard !Task.isCancelled else { return }
            await self?.saveNow()
        }
    }

    private func saveNow() {
        saving = nil
        saveForQuit()
    }

    /// Returns the new size of the file, or nil when the file stayed as it was.
    private nonisolated func write(_ index: MeaningIndex, tail: Data?, at size: Int, to file: URL) -> Int? {
        if let tail, (try? appender(tail, file, size)) != nil { return size + tail.count }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = index.encoded()
        return (try? writer(data, file)) == nil ? nil : data.count
    }

    private func load() -> (index: MeaningIndex, size: Int)? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return (try? MeaningIndex(decoding: data, model: model, dropsTornTail: true)).map { ($0, data.count) }
    }
}
