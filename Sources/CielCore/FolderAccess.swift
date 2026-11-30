public struct FolderAccess: Equatable, Sendable {
    public var readable: Set<String>
    public var denied: [String]

    public init(readable: Set<String> = [], denied: [String] = []) {
        self.readable = readable
        self.denied = denied
    }

    public static func check(folders: [String], opens: (String) -> Bool) -> FolderAccess {
        var access = FolderAccess()
        for folder in folders.sorted() {
            if opens(folder) { access.readable.insert(folder) } else { access.denied.append(folder) }
        }
        return access
    }

    public var note: String? {
        guard let last = denied.last else { return nil }
        let names = denied.count == 1 ? last : denied.dropLast().joined(separator: ", ") + " and " + last
        return "No access to " + names
    }
}
