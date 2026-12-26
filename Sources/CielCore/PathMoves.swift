import Foundation

/// The nodes that came into or left `FileIndex.paths`, in order, so a reader of an earlier index can follow without
/// a pass over every path. A stamp names one state of one numbering, so an index that is no later version of the
/// reader's does not have its stamp here.
struct PathMoves: Sendable {
    /// Past this many moves a pass over every path is cheap for each of them, so the log starts again.
    static let limit = 8192

    private(set) var nodes: [UInt32] = []
    private var starts: [(stamp: UUID, at: Int)] = []

    mutating func append(_ node: UInt32) { nodes.append(node) }

    /// Ends one group of moves: `stamp` is the one from before it, and `count` the size of `nodes` then.
    mutating func close(from stamp: UUID, at count: Int) {
        starts.append((stamp, count))
        if nodes.count > Self.limit { self = PathMoves() }
    }

    func since(_ stamp: UUID) -> Set<UInt32>? {
        starts.last { $0.stamp == stamp }.map { Set(nodes[$0.at...]) }
    }
}

extension FileIndex {
    func moved(since stamp: UUID) -> Set<UInt32>? {
        stamp == pathsStamp ? [] : moves.since(stamp)
    }

    func isListed(_ node: UInt32) -> Bool { flags[Int(node)].isDisjoint(with: Flags.unlisted) }

    var listed: Int { flags.reduce(0) { $0 + ($1.isDisjoint(with: Flags.unlisted) ? 1 : 0) } }
}
