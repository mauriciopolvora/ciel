import Foundation

/// The listed files and folders that a meaning index does not hold yet.
public struct MeaningBacklog: Sendable {
    /// What moved between two versions of a file index.
    public struct Change: Sendable {
        fileprivate let files: FileIndex
        fileprivate let gone: Set<String>
        /// What is new, and what still waited and is in `twins`.
        fileprivate let came: [(node: UInt32, path: String)]
        fileprivate let twins: (gone: [MeaningName], fresh: [MeaningName])
        fileprivate let waiting: [UInt32]
        fileprivate let listed: Int
    }

    /// The paths that are gone and the new ones that share a name with one of them, so only these can share a text.
    fileprivate struct Twins {
        var gone: [MeaningName] = []
        /// Lowest first.
        var nodes: [UInt32] = []

        /// Compares the names first, because building every text is slow.
        init(of gone: some Collection<String>, among nodes: [UInt32], in files: FileIndex) {
            guard !gone.isEmpty, !nodes.isEmpty else { return }
            func name(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }
            let names = Set(gone.map(name))
            let nodes = nodes.filter { names.contains(files.name($0)) }
            let shared = Set(nodes.map(files.name))
            guard !shared.isEmpty else { return }
            self.gone = gone.filter { shared.contains(name($0)) }.map(MeaningName.init)
            self.nodes = nodes.sorted()
        }
    }

    public let listed: Int
    private let stamp: UUID?
    private var files: FileIndex?
    /// Highest first, so the next one to read is the last.
    private var nodes: [UInt32]

    public init() {
        listed = 0
        stamp = nil
        nodes = []
    }

    private init(_ files: FileIndex, listed: Int, nodes: [UInt32]) {
        self.listed = listed
        stamp = files.pathsStamp
        self.files = nodes.isEmpty ? nil : files
        self.nodes = nodes
    }

    public var isEmpty: Bool { nodes.isEmpty }

    public func next(_ size: Int) -> [String] {
        guard let files else { return [] }
        return nodes.suffix(size).reversed().map { files.path(of: $0) }
    }

    public mutating func drop(_ count: Int) {
        nodes.removeLast(min(count, nodes.count))
        if nodes.isEmpty { files = nil }
    }

    /// Nil when `files` cannot tell what moved since this backlog, and then only `init(comparing:with:)` can.
    public func change(to files: FileIndex) -> Change? {
        guard let stamp, let moved = files.moved(since: stamp) else { return nil }
        var came = moved.filter(files.isListed).map { (node: $0, path: files.path(of: $0)) }
        let gone = Set(moved.lazy.filter { !files.isListed($0) }.map { files.path(of: $0) })
            .subtracting(came.map(\.path))
        var waiting = moved.isEmpty ? nodes : nodes.filter { !moved.contains($0) }
        let twins = Twins(of: gone, among: came.map(\.node) + waiting, in: files)
        let fresh = twins.nodes.map { MeaningName(files.path(of: $0)) }
        let late = zip(twins.nodes, fresh).filter { !moved.contains($0.0) }.map { (node: $0, path: $1.path) }
        if !late.isEmpty {
            came += late
            waiting.removeAll(where: Set(late.map(\.node)).contains)
        }
        return Change(
            files: files, gone: gone, came: came, twins: (twins.gone, fresh), waiting: waiting,
            listed: files.listed)
    }

    /// Visits only what moved. Nil when the rows and the backlog do not add up to the listed files after it.
    public init?(_ change: Change, to index: inout MeaningIndex) {
        guard index.hasRoom(removing: change.gone.count) else { return nil }
        index.reuse(change.twins.gone, for: change.twins.fresh)
        for path in change.gone { index.remove(path) }
        let fresh = change.came.filter { !index.contains($0.path) }.map(\.node)
        guard index.count + change.waiting.count + fresh.count == change.listed else { return nil }
        self.init(
            change.files, listed: change.listed,
            nodes: fresh.isEmpty ? change.waiting : (fresh + change.waiting).sorted(by: >))
    }

    /// Visits every listed path and every row.
    public init(comparing files: FileIndex, with index: inout MeaningIndex) {
        let paths = files.paths
        let kept = Set(paths)
        let gone = index.paths.filter { !kept.contains($0) }
        let nodes = files.flags.indices.lazy.map(UInt32.init).filter(files.isListed)
        var fresh = zip(nodes, paths).filter { !index.contains($0.1) }
        let twins = Twins(of: gone, among: fresh.map(\.0), in: files)
        if !twins.nodes.isEmpty {
            index.reuse(twins.gone, for: twins.nodes.lazy.map { MeaningName(files.path(of: $0)) })
            fresh.removeAll { index.contains($0.1) }
        }
        if index.hasGaps || !gone.isEmpty { index.keep { kept.contains($0) } }
        self.init(files, listed: paths.count, nodes: fresh.map(\.0).reversed())
    }
}
