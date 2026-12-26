import Foundation

extension FileIndex {
    static let block = 4096

    /// Ors a block of flags before it looks at each one, because this pass reads every entry after each event batch.
    var deniedNodes: [UInt32] {
        flags.withUnsafeBufferPointer { flags in
            var found: [UInt32] = []
            for start in stride(from: 0, to: flags.count, by: Self.block) {
                let nodes = start..<min(start + Self.block, flags.count)
                var seen: UInt8 = 0
                for node in nodes { seen |= flags[node].rawValue }
                guard Flags(rawValue: seen).contains(.denied) else { continue }
                for node in nodes where flags[node].intersection([.denied, .removed]) == .denied {
                    found.append(UInt32(node))
                }
            }
            return found
        }
    }

    /// Brings the folders of one event batch up to date, and lists no folder twice for its own names. macOS sends an
    /// event after its change, so a listing that starts now already shows every change that these events report. A
    /// listing that failed does not count.
    mutating func update(
        subtrees: [String], directories: [String], lister: some DirectoryLister
    ) -> WalkStats {
        var stats = WalkStats()
        var listed = Set<String>()
        func list(_ start: Pending, in index: inout FileIndex) {
            let one = index.run(
                [start], lister: lister, workers: 4, onLevel: { _ in }, onListed: { listed.insert($0) })
            stats = stats + one
        }
        var unknown: [String] = []
        for path in subtrees {
            // WARNING: a subtree event means that macOS lost the events below the folder, so a folder that is still in
            // the index gets its whole walk, also when this batch listed it or its parent.
            if let start = pending(path, descend: true), start.path == path {
                list(start, in: &self)
            } else {
                // A listing walks each new folder that it finds, so a folder that the index does not have needs only
                // the listing of its nearest known folder, not a walk of everything beside it.
                unknown.append(path)
            }
        }
        for path in unknown + directories where !listed.contains(path) {
            guard let start = pending(path, descend: false), !listed.contains(start.path) else { continue }
            list(start, in: &self)
        }
        return stats
    }

    /// Whether `isScanned` holds for the folder or for one above it. It looks once for each part of the path, however
    /// many folders are scanned.
    static func isInside(_ path: String, _ isScanned: (String) -> Bool) -> Bool {
        var path = path
        while !path.isEmpty {
            if isScanned(path) { return true }
            path = parent(of: path)
        }
        return false
    }

    static func parent(of path: String) -> String {
        path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
    }
}
