public struct FolderAccess: Equatable, Sendable {
    public var readable: Set<String>
    public var denied: [String]

    public init(readable: Set<String> = [], denied: [String] = []) {
        self.readable = readable
        self.denied = denied
    }

    public var note: String? {
        guard let last = denied.last else { return nil }
        let names = denied.count == 1 ? last : denied.dropLast().joined(separator: ", ") + " and " + last
        return "No access to " + names
    }
}
