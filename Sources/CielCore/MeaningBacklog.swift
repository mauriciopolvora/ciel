import Foundation

/// The listed files and folders that a meaning index does not hold yet.
public struct MeaningBacklog: Sendable {
    /// What moved between two versions of a file index.
    public struct Change: Sendable {
        fileprivate let files: FileIndex
        fileprivate let gone: Set<String>
        fileprivate let came: [(node: UInt32, path: String)]
        fileprivate let waiting: [UInt32]
        fileprivate let listed: Int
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
        let came = moved.filter(files.isListed).map { (node: $0, path: files.path(of: $0)) }
        let gone = Set(moved.lazy.filter { !files.isListed($0) }.map { files.path(of: $0) })
        return Change(
            files: files, gone: gone.subtracting(came.map(\.path)), came: came,
            waiting: moved.isEmpty ? nodes : nodes.filter { !moved.contains($0) }, listed: files.listed)
    }

    /// Visits only what moved. Nil when the rows and the backlog do not add up to the listed files after it.
    public init?(_ change: Change, to index: inout MeaningIndex) {
        guard index.hasRoom(removing: change.gone.count) else { return nil }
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
        if index.hasGaps || index.paths.contains(where: { !kept.contains($0) }) {
            index.keep { kept.contains($0) }
        }
        let nodes = files.flags.indices.lazy.map(UInt32.init).filter(files.isListed)
        self.init(
            files, listed: paths.count,
            nodes: zip(nodes, paths).filter { !index.contains($0.1) }.map(\.0).reversed())
    }
}
