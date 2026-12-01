public struct FolderAccess: Equatable, Sendable {
    public enum State: Equatable, Sendable { case unchecked, allowed, partly, denied }
    public var denied: [String]
    public var state: State

    public init(denied: [String] = [], state: State? = nil) {
        self.denied = denied
        self.state = state ?? (denied.isEmpty ? .allowed : .partly)
    }

    public init(index: FileIndex?, blocked: [String]) {
        let folders = index?.deniedFolders ?? []
        let names = folders.map { path in
            FileMatch.protectedFolders.first { FileMatch.path(of: $0, home: index?.scope.home ?? "") == path }
                ?? path.split(separator: "/").last.map(String.init) ?? path
        }
        let denied = Set(blocked + names).sorted()
        guard let roots = index?.scope.roots else {
            self.init(denied: denied, state: .unchecked)
            return
        }
        let none = !roots.isEmpty && roots.allSatisfy { folders.contains($0) }
        self.init(denied: denied, state: denied.isEmpty ? .allowed : none ? .denied : .partly)
    }

    public var note: String? {
        guard let last = denied.last else { return nil }
        let names = denied.count == 1 ? last : denied.dropLast().joined(separator: ", ") + " and " + last
        return "No access to " + names
    }
}
