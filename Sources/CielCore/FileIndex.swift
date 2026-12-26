import Foundation

public struct WalkStats: Equatable, Sendable {
    public var directories: Int
    public var entries: Int
    public var skipped: Int
    public var denied: Int

    public init(directories: Int = 0, entries: Int = 0, skipped: Int = 0, denied: Int = 0) {
        self.directories = directories
        self.entries = entries
        self.skipped = skipped
        self.denied = denied
    }

    static func + (one: WalkStats, other: WalkStats) -> WalkStats {
        WalkStats(
            directories: one.directories + other.directories, entries: one.entries + other.entries,
            skipped: one.skipped + other.skipped, denied: one.denied + other.denied)
    }
}

public struct FileIndex: Sendable {
    struct Flags: OptionSet, Sendable {
        let rawValue: UInt8
        static let directory = Flags(rawValue: 1)
        static let package = Flags(rawValue: 2)
        static let cache = Flags(rawValue: 4)
        static let root = Flags(rawValue: 8)
        static let removed = Flags(rawValue: 16)
        static let denied = Flags(rawValue: 32)
        static let unlisted: Flags = [.cache, .root, .removed]
    }

    struct Pending {
        let node: UInt32
        let path: String
        let depth: Int
        let mtime: Double?
        let descend: Bool
    }

    static let none = UInt32.max
    static let slack = 32
    static let compactFloor = 1024

    public let scope: FileScope
    public var lastEventID: UInt64 = 0
    public var deviceUUID: String?
    public var updated: Date
    public internal(set) var changes = 0
    /// Moves only when `paths` can change, so not for a new modification time. Unique, because a walk starts again
    /// and can end at an equal count.
    public internal(set) var pathsStamp = UUID()
    var moves = PathMoves()
    let rules: FileRules
    var names = NameIndex()
    var display: [UInt8] = []
    var displayStarts: [UInt32] = [0]
    var parent: [UInt32] = []
    var firstChild: [UInt32] = []
    var nextSibling: [UInt32] = []
    var order: [UInt64] = []
    var flags: [Flags] = []
    var roots: [UInt32] = []
    var live = 0
    var removed = 0

    public init(scope: FileScope) {
        self.scope = scope
        rules = FileRules(scope: scope)
        updated = Date(timeIntervalSince1970: 0)
        for root in rules.roots { roots.append(append(root, parent: Self.none, flags: [.root, .directory])) }
    }

    public var count: Int { live - roots.count }

    public var byteCount: Int {
        names.byteCount + display.capacity + displayStarts.capacity * 4 + parent.capacity * 4
            + firstChild.capacity * 4 + nextSibling.capacity * 4 + order.capacity * 8 + flags.capacity
            + roots.capacity * 4
    }

    public var deniedFolders: [String] {
        let protected = Set(FileScope.protectedFolders(home: scope.home))
        return flags.indices.compactMap { node in
            guard flags[node].contains(.denied), !flags[node].contains(.removed) else { return nil }
            let path = path(of: UInt32(node))
            return flags[node].contains(.root) || protected.contains(path) ? path : nil
        }
    }

    public func contains(path: String) -> Bool {
        guard let found = nearest(FileScope.trim(path)) else { return false }
        return found.exact && !flags[Int(found.node)].contains(.root)
    }
}

extension FileIndex {
    static let fraction: UInt64 = 0x7F_FFFF

    static func key(folder: Bool, mtime: Double, depth: Int) -> UInt64 {
        let clamped = min(max(mtime, 0), Double(UInt32.max))
        let seconds = UInt64(clamped)
        let part = min(UInt64((clamped - Double(seconds)) * Double(fraction + 1)), fraction)
        return (folder ? 1 << 63 : 0) | (UInt64(UInt32.max) - seconds) << 31 | (fraction - part) << 8
            | UInt64(min(max(depth, 0), 254))
    }

    func mtime(_ node: UInt32) -> Double {
        let key = order[Int(node)]
        return Double(UInt64(UInt32.max) - (key >> 31 & 0xFFFF_FFFF))
            + Double(Self.fraction - (key >> 8 & Self.fraction)) / Double(Self.fraction + 1)
    }

    func depth(of node: UInt32) -> Int {
        var depth = 0
        var current = node
        while parent[Int(current)] != Self.none {
            depth += 1
            current = parent[Int(current)]
        }
        return depth
    }

    func name(_ node: UInt32) -> String {
        let start = Int(displayStarts[Int(node)])
        let end = Int(displayStarts[Int(node) + 1])
        guard start == end else { return String(decoding: display[start..<end], as: UTF8.self) }
        return String(decoding: names.folded(Int(node)), as: UTF8.self)
    }

    func nameEquals(_ node: UInt32, _ text: Substring.UTF8View) -> Bool {
        let start = Int(displayStarts[Int(node)])
        let end = Int(displayStarts[Int(node) + 1])
        guard start == end else { return display[start..<end].elementsEqual(text) }
        return names.folded(Int(node)).elementsEqual(text)
    }

    func path(of node: UInt32) -> String {
        var parts: [String] = []
        var current = node
        while true {
            parts.append(name(current))
            guard parent[Int(current)] != Self.none else { break }
            current = parent[Int(current)]
        }
        let root = parts.removeLast()
        guard !parts.isEmpty else { return root }
        return (root == "/" ? "" : root) + "/" + parts.reversed().joined(separator: "/")
    }

    func children(of node: UInt32) -> [UInt32] {
        var found: [UInt32] = []
        var child = firstChild[Int(node)]
        while child != Self.none {
            if !flags[Int(child)].contains(.removed) { found.append(child) }
            child = nextSibling[Int(child)]
        }
        return found
    }

    func nearest(_ path: String) -> (node: UInt32, exact: Bool)? {
        guard let root = rules.root(of: path),
            let rootIndex = rules.roots.firstIndex(of: root)
        else { return nil }
        var node = roots[rootIndex]
        for component in path.dropFirst(root.count).split(separator: "/") {
            var child = firstChild[Int(node)]
            while child != Self.none {
                if !flags[Int(child)].contains(.removed), nameEquals(child, component.utf8) { break }
                child = nextSibling[Int(child)]
            }
            guard child != Self.none else { return (node, false) }
            node = child
        }
        return (node, true)
    }

    func node(forID id: String) -> UInt32? {
        guard id.hasPrefix("file:"), let found = nearest(String(id.dropFirst(5))), found.exact,
            !flags[Int(found.node)].contains(.root)
        else { return nil }
        return found.node
    }

    @discardableResult
    mutating func append(_ name: String, parent owner: UInt32, flags kind: Flags, mtime: Double = 0) -> UInt32
    {
        let node = UInt32(flags.count)
        names.append(name, isDirectory: kind.contains(.directory))
        if !names.folded(Int(node)).elementsEqual(name.utf8) { display.append(contentsOf: name.utf8) }
        displayStarts.append(UInt32(display.count))
        parent.append(owner)
        firstChild.append(Self.none)
        if owner == Self.none {
            nextSibling.append(Self.none)
            order.append(NameIndex.excluded)
        } else {
            nextSibling.append(firstChild[Int(owner)])
            firstChild[Int(owner)] = node
            order.append(Self.key(folder: kind.contains(.directory), mtime: mtime, depth: depth(of: node)))
        }
        flags.append(kind)
        live += 1
        changes += 1
        moves.append(node)
        return node
    }

    mutating func tombstone(_ node: UInt32) {
        var stack = [node]
        while let current = stack.popLast() {
            stack.append(contentsOf: children(of: current))
            guard !flags[Int(current)].contains(.root) else { continue }
            flags[Int(current)].insert(.removed)
            order[Int(current)] = NameIndex.excluded
            live -= 1
            removed += 1
            changes += 1
            moves.append(current)
        }
    }

    mutating func set(_ flag: Flags, _ value: Bool, on node: UInt32) {
        guard flags[Int(node)].contains(flag) != value else { return }
        if value { flags[Int(node)].insert(flag) } else { flags[Int(node)].remove(flag) }
        changes += 1
        if !flag.isDisjoint(with: Flags.unlisted) { moves.append(node) }
    }

    mutating func tombstoneChildren(of node: UInt32) {
        for child in children(of: node) { tombstone(child) }
    }
}

extension FileIndex {
    public mutating func walk(
        lister: some DirectoryLister, under path: String? = nil, workers: Int = 4,
        onLevel: (FileIndex) -> Void = { _ in }
    ) -> WalkStats {
        guard let path else {
            self = FileIndex(scope: scope, lastEventID: lastEventID, deviceUUID: deviceUUID)
            let start = roots.map { Pending(node: $0, path: name($0), depth: 0, mtime: nil, descend: true) }
            let stats = run(start, lister: lister, workers: workers, onLevel: onLevel)
            updated = Now.date
            self = compacted()
            return stats
        }
        guard let start = pending(FileScope.trim(path), descend: true) else { return WalkStats() }
        return run([start], lister: lister, workers: workers, onLevel: onLevel)
    }

    public mutating func recheckAccess(lister: some DirectoryLister) {
        let before = changes
        let paths = roots.map { path(of: $0) } + FileScope.protectedFolders(home: scope.home)
        for path in Set(paths).sorted() {
            guard let found = nearest(path), found.exact, flags[Int(found.node)].contains(.directory),
                !flags[Int(found.node)].contains(.removed)
            else { continue }
            do throws(ListError) {
                try lister.probe(path)
                if flags[Int(found.node)].contains(.denied) { _ = walk(lister: lister, under: path) }
            } catch {
                let pending = Pending(
                    node: found.node, path: path, depth: depth(of: found.node), mtime: nil, descend: false)
                var stats = WalkStats()
                _ = merge(pending, .failure(error), stats: &stats)
            }
        }
        compactIfSparse()
        if changes != before { updated = Now.date }
    }

    public mutating func reconcile(directory: String, lister: some DirectoryLister) -> WalkStats {
        guard let start = pending(FileScope.trim(directory), descend: false) else { return WalkStats() }
        return run([start], lister: lister, workers: 4, onLevel: { _ in })
    }

    init(scope: FileScope, lastEventID: UInt64, deviceUUID: String?) {
        self.init(scope: scope)
        self.lastEventID = lastEventID
        self.deviceUUID = deviceUUID
    }

    func pending(_ path: String, descend: Bool) -> Pending? {
        guard var node = nearest(path)?.node else { return nil }
        if !flags[Int(node)].contains(.directory) { node = parent[Int(node)] }
        guard node != Self.none, !flags[Int(node)].contains(.removed) else { return nil }
        return Pending(
            node: node, path: self.path(of: node), depth: depth(of: node), mtime: nil, descend: descend)
    }

    mutating func run(
        _ start: [Pending], lister: some DirectoryLister, workers: Int, onLevel: (FileIndex) -> Void
    ) -> WalkStats {
        var stats = WalkStats()
        let before = changes
        var level = start
        while !level.isEmpty, !Task.isCancelled {
            let results = Self.list(level.map(\.path), lister: lister, workers: workers)
            var next: [Pending] = []
            for (pending, result) in zip(level, results) {
                next += merge(pending, result, stats: &stats)
            }
            level = next
            onLevel(self)
        }
        if changes != before { updated = Now.date }
        compactIfSparse()
        return stats
    }

    mutating func compactIfSparse() {
        if removed > max(Self.compactFloor, live / 4) { self = compacted() }
    }

    mutating func merge(
        _ pending: Pending, _ result: Result<[DirectoryItem], ListError>, stats: inout WalkStats
    ) -> [Pending] {
        let before = moves.nodes.count
        defer {
            if moves.nodes.count != before {
                moves.close(from: pathsStamp, at: before)
                pathsStamp = UUID()
            }
        }
        let node = pending.node
        let items: [DirectoryItem]
        switch result {
        case .success(let listed): items = listed
        case .failure(.missing):
            set(.denied, false, on: node)
            if flags[Int(node)].contains(.root) { tombstoneChildren(of: node) } else { tombstone(node) }
            return []
        case .failure(let error):
            if error == .denied {
                set(.denied, true, on: node)
                tombstoneChildren(of: node)
            }
            stats.denied += 1
            return []
        }
        stats.directories += 1
        set(.denied, false, on: node)
        if items.contains(where: { $0.name == FileRules.cacheTag }) {
            tombstoneChildren(of: node)
            set(.cache, true, on: node)
            order[Int(node)] = NameIndex.excluded
            return []
        }
        if flags[Int(node)].contains(.cache) {
            set(.cache, false, on: node)
            let mtime = pending.mtime ?? 0
            order[Int(node)] = Self.key(folder: true, mtime: mtime, depth: pending.depth)
        }
        var known: [String: UInt32] = [:]
        for child in children(of: node) { known[name(child)] = child }
        var seen = Set<UInt32>()
        var next: [Pending] = []
        let depth = pending.depth + 1
        for item in items {
            let kind = rules.kind(of: item, in: pending.path)
            if kind == .skip {
                stats.skipped += 1
                continue
            }
            let shape: Flags = kind == .folder ? .directory : kind == .package ? .package : []
            let path = (pending.path == "/" ? "" : pending.path) + "/" + item.name
            if let child = known[item.name], flags[Int(child)].intersection([.directory, .package]) == shape {
                seen.insert(child)
                let cached = flags[Int(child)].contains(.cache)
                let key = Self.key(folder: kind == .folder, mtime: item.mtime, depth: depth)
                let changed = cached || key != order[Int(child)]
                if !cached, key != order[Int(child)] {
                    order[Int(child)] = key
                    changes += 1
                }
                if kind == .folder, pending.descend || changed {
                    next.append(
                        Pending(
                            node: child, path: path, depth: depth, mtime: item.mtime, descend: pending.descend
                        ))
                }
                continue
            }
            let child = append(item.name, parent: node, flags: shape, mtime: item.mtime)
            stats.entries += 1
            if kind == .folder {
                next.append(Pending(node: child, path: path, depth: depth, mtime: item.mtime, descend: true))
            }
        }
        for child in known.values where !seen.contains(child) { tombstone(child) }
        return next
    }

    static func list(
        _ paths: [String], lister: some DirectoryLister, workers: Int
    ) -> [Result<[DirectoryItem], ListError>] {
        let lanes = max(1, min(workers, paths.count))
        guard lanes > 1 else {
            return paths.map { path in Result { () throws(ListError) in try lister.list(path) } }
        }
        let results = Listing(paths.count)
        DispatchQueue.concurrentPerform(iterations: lanes) { _ in
            while let index = results.claim() {
                results.store(index, Result { () throws(ListError) in try lister.list(paths[index]) })
            }
        }
        return results.done()
    }

    final class Listing: @unchecked Sendable {
        private let lock = NSLock()
        private var cursor = 0
        private var slots: [Result<[DirectoryItem], ListError>?]

        init(_ count: Int) { slots = Array(repeating: nil, count: count) }

        func claim() -> Int? {
            lock.withLock {
                guard cursor < slots.count else { return nil }
                cursor += 1
                return cursor - 1
            }
        }

        func store(_ index: Int, _ result: Result<[DirectoryItem], ListError>) {
            lock.withLock { slots[index] = result }
        }

        func done() -> [Result<[DirectoryItem], ListError>] {
            lock.withLock { slots.map { $0 ?? .failure(.failed(0)) } }
        }
    }
}

extension FileIndex {
    public mutating func apply(_ events: [FileEvent], lister: some DirectoryLister) -> FileRepair {
        let full: FileEvent.Flags = [.userDropped, .kernelDropped, .idsWrapped, .rootChanged]
        if let event = events.first(where: { !$0.flags.isDisjoint(with: full) }) {
            return .fullWalk(reason: Self.reason(event.flags))
        }
        var subtrees: [String] = []
        var directories: [String] = []
        for event in events where !event.flags.contains(.historyDone) {
            let path = FileScope.trim(event.path)
            if event.flags.contains(.mustScanSubDirs) {
                let covers = rules.roots.contains {
                    $0 == path || $0.hasPrefix(path == "/" ? "/" : path + "/")
                }
                if covers { return .fullWalk(reason: "must scan subdirectories at \(path)") }
            }
            guard rules.isRelevant(path) else { continue }
            if event.flags.contains(.mustScanSubDirs) {
                subtrees.append(path)
            } else {
                directories.append(path)
            }
        }
        let walks = Self.outermost(subtrees)
        let covered = { (path: String) in walks.contains { path == $0 || path.hasPrefix($0 + "/") } }
        var stats = WalkStats()
        for path in walks { stats = stats + walk(lister: lister, under: path) }
        var done = Set<String>()
        for path in directories where !covered(path) && done.insert(path).inserted {
            stats = stats + reconcile(directory: path, lister: lister)
        }
        lastEventID = max(lastEventID, events.map(\.id).max() ?? 0)
        return .applied(stats)
    }

    static func outermost(_ paths: [String]) -> [String] {
        var kept: [String] = []
        for path in Set(paths).sorted() where !kept.contains(where: { path.hasPrefix($0 + "/") }) {
            kept.append(path)
        }
        return kept
    }

    static func reason(_ flags: FileEvent.Flags) -> String {
        if flags.contains(.rootChanged) { return "a watched root moved or changed" }
        if flags.contains(.idsWrapped) { return "event ids wrapped" }
        if flags.contains(.kernelDropped) { return "the kernel dropped events" }
        return "the event stream dropped events"
    }
}

extension FileIndex {
    struct Ranked {
        let path: String
        let exact: Bool
        let learned: Int
        let score: Int32
        let file: Bool
        let recency: Double
        let depth: Int

        static func < (one: Ranked, other: Ranked) -> Bool {
            if one.exact != other.exact { return one.exact }
            if one.learned != other.learned { return one.learned > other.learned }
            if one.score != other.score { return one.score > other.score }
            if one.file != other.file { return one.file }
            if one.recency != other.recency { return one.recency > other.recency }
            if one.depth != other.depth { return one.depth < other.depth }
            return one.path < other.path
        }
    }

    public func search(_ query: String, usage: Usage, limit: Int = FileMatch.rowLimit) -> [SearchEntry] {
        let parsed = NameQuery(query, loose: false)
        guard limit > 0, !parsed.isEmpty else { return [] }
        let key = SearchEngine.queryKey(query)
        var learned: [UInt32: Int] = [:]
        var candidates = Set(
            names.search(parsed, limit: limit + Self.slack, order: order).map { UInt32($0.index) })
        for pick in usage.picks where pick.query.hasPrefix(key) {
            guard let node = node(forID: pick.id) else { continue }
            learned[node, default: 0] += 1
            candidates.insert(node)
        }
        for id in usage.lastUsed.keys {
            if let node = node(forID: id) { candidates.insert(node) }
        }
        let ranked = candidates.compactMap { node -> Ranked? in
            guard flags[Int(node)].isDisjoint(with: Flags.unlisted),
                let score = names.score(Int(node), parsed)
            else { return nil }
            let path = path(of: node)
            return Ranked(
                path: path, exact: names.isWhole(Int(node), parsed), learned: learned[node, default: 0],
                score: score, file: !flags[Int(node)].contains(.directory),
                recency: usage.lastUsed["file:" + path] ?? mtime(node), depth: depth(of: node))
        }
        return ranked.sorted(by: <).prefix(limit).map { FileMatch.entry(path: $0.path, home: scope.home) }
    }
}
