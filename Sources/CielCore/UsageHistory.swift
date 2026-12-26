import Foundation

public struct Usage: Equatable, Sendable {
    public struct Pick: Equatable, Sendable {
        public let query: String
        public let id: String

        public init(query: String, id: String) {
            self.query = query
            self.id = id
        }
    }

    public var counts: [String: Int]
    public var lastUsed: [String: Double]
    /// Oldest first, at most `UsageHistory.pickLimit`.
    public var picks: [Pick]

    public init(counts: [String: Int] = [:], lastUsed: [String: Double] = [:], picks: [Pick] = []) {
        self.counts = counts
        self.lastUsed = lastUsed
        self.picks = picks
    }
}

/// What the user opened, in memory at once and on disk soon after. One write of the whole history takes 13 ms at 1,000
/// items and 79 ms at 5,000, so it runs off the main thread, once for all the opens of `saveDelay`.
@MainActor
public final class UsageHistory {
    /// One value of the history on its way to disk. The background write and the quit both ask for the only turn.
    private struct Write: Sendable {
        let part: Part
        let usage: Usage
        let ended = DispatchSemaphore(value: 0)
        private let turn = DispatchSemaphore(value: 0)

        init(_ part: Part, of usage: Usage) {
            self.part = part
            self.usage = usage
            turn.signal()
        }

        func takeTurn() -> Bool { turn.wait(timeout: Self.deadline(milliseconds: 0)) == .success }

        func hasEnded(within milliseconds: UInt64) -> Bool {
            ended.wait(timeout: Self.deadline(milliseconds: milliseconds)) == .success
        }

        private static func deadline(milliseconds: UInt64) -> DispatchTime {
            DispatchTime(uptimeNanoseconds: Now.nanoseconds + milliseconds * 1_000_000)
        }
    }

    public typealias Sleep = @Sendable (Duration) async throws -> Void
    public nonisolated static let pickLimit = 500
    /// A crash loses the opens of this window, and those that the running write did not save yet.
    public nonisolated static let saveDelay: Duration = .seconds(2)

    private enum Part: CaseIterable { case counts, lastUsed, picks }

    private let defaults: SettingsStore
    private let sleep: Sleep
    private let reopen: (@Sendable () -> SettingsStore)?
    private let writes: OperationQueue
    private var unsaved: Set<Part> = []
    private var writing: Write?
    private var saving: Task<Void, Never>?
    private var quitting = false
    /// The quit did not see the end of a background write, so each later save also goes behind that write.
    private var savesAgain = false
    public private(set) var usage: Usage

    public init(
        defaults: SettingsStore = SettingsStore(), reopen: (@Sendable () -> SettingsStore)? = nil,
        writes: OperationQueue = OperationQueue(),
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }
    ) {
        self.defaults = defaults
        self.reopen = reopen ?? defaults.reopen
        self.writes = writes
        self.sleep = sleep
        usage = Usage(
            counts: Self.counts(in: defaults), lastUsed: Self.lastUsed(in: defaults),
            picks: Self.picks(in: defaults))
        writes.name = "app.ciel.usage-history"
        writes.maxConcurrentOperationCount = 1
        writes.qualityOfService = .utility
    }

    public func record(_ id: String, query: String? = nil, at date: Date = Now.date) {
        usage.counts[id] = min(Int.max - 1, max(0, usage.counts[id, default: 0])) + 1
        usage.lastUsed[id] = date.timeIntervalSince1970
        unsaved.formUnion([.counts, .lastUsed])
        if let key = query.map(SearchEngine.queryKey), !key.isEmpty {
            usage.picks.append(Usage.Pick(query: key, id: id))
            usage.picks.removeFirst(max(0, usage.picks.count - Self.pickLimit))
            unsaved.insert(.picks)
        }
        scheduleSave()
    }

    /// Saves the opens that are not on disk yet. A later open is written at once.
    public func saveForQuit() {
        quitting = true
        saving?.cancel()
        if let writing {
            unsaved.insert(writing.part)
            if !writing.takeTurn() { savesAgain = !waitForEnd(of: writing) }
        }
        writing = nil
        save()
    }

    /// Lets a write that runs reach the store first, so it cannot land on top of newer values, and returns whether it
    /// ended. A read of the store waits for a write that is in `UserDefaults`, so the limit counts only the time around it.
    ///
    /// WARNING: never wait only for the end. A write posts `SettingsStore.didChange` on its own thread and then waits for
    /// the observers that run on the main queue, which this call holds. Its value is in the store by then.
    private func waitForEnd(of write: Write) -> Bool {
        for _ in 0..<20 {
            if write.hasEnded(within: 50) { return true }
            if isStored(write) { return false }
        }
        return false
    }

    private func isStored(_ write: Write) -> Bool {
        switch write.part {
        case .counts: Self.counts(in: defaults) == write.usage.counts
        case .lastUsed: Self.lastUsed(in: defaults) == write.usage.lastUsed
        case .picks: Self.picks(in: defaults) == write.usage.picks
        }
    }

    /// `UserDefaults` blocks each read of a setting while it writes one, so the parts go one by one and return to the main
    /// actor in between: a read on the main thread waits for one part at most.
    private func scheduleSave() {
        guard !quitting, let reopen else { return save() }
        guard saving == nil else { return }
        saving = Task {
            try? await sleep(Self.saveDelay)
            for part in Part.allCases where !Task.isCancelled && unsaved.contains(part) {
                unsaved.remove(part)
                let write = Write(part, of: usage)
                writing = write
                await withCheckedContinuation { written in
                    writes.addOperation {
                        if write.takeTurn() {
                            Self.write(part, of: write.usage, to: reopen())
                            write.ended.signal()
                        }
                        written.resume()
                    }
                }
                writing = nil
            }
            guard !Task.isCancelled else { return }
            saving = nil
            if !unsaved.isEmpty { scheduleSave() }
        }
    }

    private func save() {
        for part in Part.allCases where unsaved.contains(part) {
            Self.write(part, of: usage, to: defaults)
            guard savesAgain, let reopen else { continue }
            writes.addOperation { [usage] in Self.write(part, of: usage, to: reopen()) }
        }
        unsaved = []
    }

    private static func counts(in store: SettingsStore) -> [String: Int] {
        store.dictionary(forKey: .usage) as? [String: Int] ?? [:]
    }

    private static func lastUsed(in store: SettingsStore) -> [String: Double] {
        store.dictionary(forKey: .lastUsed) as? [String: Double] ?? [:]
    }

    private static func picks(in store: SettingsStore) -> [Usage.Pick] {
        (store.array(forKey: .picks) ?? []).compactMap { row -> Usage.Pick? in
            guard let row = row as? [String: Any], let query = row["query"] as? String,
                let id = row["id"] as? String
            else { return nil }
            return Usage.Pick(query: query, id: id)
        }
    }

    private nonisolated static func write(_ part: Part, of usage: Usage, to store: SettingsStore) {
        switch part {
        case .counts: store.set(usage.counts, forKey: .usage)
        case .lastUsed: store.set(usage.lastUsed, forKey: .lastUsed)
        case .picks: store.set(usage.picks.map { ["query": $0.query, "id": $0.id] }, forKey: .picks)
        }
    }
}
