import Foundation

public struct FileScope: Codable, Equatable, Sendable {
    public var home: String
    public var roots: [String]
    public var exclusions: [String]
    public var protected: Set<String>

    public init(home: String, roots: [String]? = nil, exclusions: [String] = [], protected: Set<String> = [])
    {
        let home = Self.trim(home)
        self.home = home
        self.roots = (roots ?? [home]).map(Self.trim)
        self.exclusions = exclusions.map(Self.trim)
        self.protected = Set(protected.map(Self.trim))
    }

    public var hash: UInt64 {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        var parts: [String] = ["\(FileRules.version)", home]
        parts += roots
        parts.append("")
        parts += exclusions.sorted()
        parts.append("")
        parts += protected.sorted()
        for part in parts {
            for byte in part.utf8 + [0] {
                value = (value ^ UInt64(byte)) &* 0x100_0000_01b3
            }
        }
        return value
    }

    public static func protectedFolders(home: String) -> [String] {
        let home = trim(home)
        return ["Desktop", "Documents", "Downloads"].map { home + "/" + $0 }
            + [home + FileMatch.iCloudDrive, home + FileRules.cloudStorage]
    }

    static func trim(_ path: String) -> String {
        var path = path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}

struct FileRules: Sendable {
    enum Kind: Equatable { case skip, file, folder, package }

    static let version = 2
    static let library = "/Library"
    static let cloudStorage = "/Library/CloudStorage"
    static let cacheTag = "CACHEDIR.TAG"
    static let skippedFolders: Set<String> = [
        "node_modules", "bower_components", "Pods", "Carthage", "DerivedData", "__pycache__", "site-packages",
    ]
    static let packages: Set<String> = [
        "app", "appex", "band", "bundle", "fcpbundle", "framework", "imovielibrary", "kext", "key",
        "logicx", "musiclibrary", "numbers", "pages", "photoslibrary", "playground", "plugin", "rtfd",
        "sparsebundle", "xcassets", "xcodeproj", "xcworkspace",
    ]

    let roots: [String]
    let blocked: Set<String>
    private let parents: Set<String>

    init(scope: FileScope) {
        let library = scope.home + Self.library
        let allowed = FileScope.protectedFolders(home: scope.home).filter { scope.protected.contains($0) }
        let hidden = FileScope.protectedFolders(home: scope.home).filter { !scope.protected.contains($0) }
        blocked = Set(scope.exclusions + hidden + [library])
        parents = Set(blocked.map { ($0 as NSString).deletingLastPathComponent })
        let extra = allowed.filter { path in
            path.hasPrefix(library + "/") && scope.roots.contains { FileSettings.isWithin(path, $0) }
                && !scope.exclusions.contains { FileSettings.isWithin(path, $0) }
        }
        roots = scope.roots + extra.filter { !scope.roots.contains($0) }
    }

    func kind(of item: DirectoryItem, in directory: String) -> Kind {
        if item.name.hasPrefix(".") { return .skip }
        if parents.contains(directory), blocked.contains(directory + "/" + item.name) { return .skip }
        guard item.isDirectory else { return .file }
        if Self.skippedFolders.contains(item.name) { return .skip }
        return Self.isPackage(item.name) ? .package : .folder
    }

    static func isPackage(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return false }
        return packages.contains(name[name.index(after: dot)...].lowercased())
    }

    func root(of path: String) -> String? {
        roots.filter { path == $0 || path.hasPrefix($0 == "/" ? "/" : $0 + "/") }.max { $0.count < $1.count }
    }

    func isRelevant(_ path: String) -> Bool {
        guard let root = root(of: path) else { return false }
        var directory = root
        for name in path.dropFirst(root.count).split(separator: "/") {
            let name = String(name)
            if name.hasPrefix(".") || Self.skippedFolders.contains(name) { return false }
            directory = directory == "/" ? "/" + name : directory + "/" + name
            if blocked.contains(directory) { return false }
        }
        return true
    }
}
