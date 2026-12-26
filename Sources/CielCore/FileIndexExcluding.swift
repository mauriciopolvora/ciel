extension FileScope {
    /// The exclusions that this scope adds to `old`. nil when anything else differs, also when an added exclusion takes
    /// a folder out of the roots, because then only a walk gives the new index.
    public func exclusions(addedTo old: FileScope) -> Set<String>? {
        var same = self
        same.exclusions = old.exclusions
        let added = Set(exclusions).subtracting(old.exclusions)
        guard same == old, !added.isEmpty, Set(old.exclusions).isSubset(of: exclusions),
            FileRules(scope: self).roots == FileRules(scope: old).roots
        else { return nil }
        return added
    }
}

extension FileIndex {
    /// The index that a new walk of `scope` gives, made without a read of the disk. nil when `scope` changes more than
    /// added exclusions.
    public func excluding(_ scope: FileScope) -> FileIndex? {
        guard let added = scope.exclusions(addedTo: self.scope) else { return nil }
        var copy = FileIndex(scope: scope, lastEventID: lastEventID, deviceUUID: deviceUUID)
        copy.changes = changes
        copy.names = names
        copy.display = display
        copy.displayStarts = displayStarts
        copy.parent = parent
        copy.firstChild = firstChild
        copy.nextSibling = nextSibling
        copy.order = order
        copy.flags = flags
        copy.roots = roots
        copy.live = live
        copy.removed = removed
        for exclusion in added {
            for folder in folders(holding: exclusion) {
                let path = path(of: folder)
                for child in copy.children(of: folder)
                where copy.rules.kind(of: item(child), in: path) == .skip {
                    copy.tombstone(child)
                }
            }
        }
        copy.compactIfSparse()
        copy.updated = Now.date
        return copy
    }

    /// Compares names as `String`, as the rules do, so an exclusion in another Unicode form still finds its folder.
    private func folders(holding exclusion: String) -> [UInt32] {
        let path = Self.components(exclusion).dropLast()
        return roots.flatMap { root -> [UInt32] in
            let start = Self.components(name(root))
            guard path.starts(with: start) else { return [] }
            return path.dropFirst(start.count).reduce([root]) { folders, component in
                folders.flatMap { children(of: $0) }.filter { name($0) == component }
            }
        }
    }

    private static func components(_ path: String) -> [String] {
        path.unicodeScalars.split(separator: "/").map { String($0) }
    }

    private func item(_ node: UInt32) -> DirectoryItem {
        let folder = !flags[Int(node)].isDisjoint(with: [.directory, .package])
        return DirectoryItem(name: name(node), isDirectory: folder, mtime: 0)
    }
}
