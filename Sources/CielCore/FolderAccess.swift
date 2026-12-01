public struct FolderAccess: Equatable, Sendable {
    public var denied: [String]

    public init(denied: [String] = []) {
        self.denied = denied
    }

    public var note: String? {
        guard let last = denied.last else { return nil }
        let names = denied.count == 1 ? last : denied.dropLast().joined(separator: ", ") + " and " + last
        return "No access to " + names
    }
}
