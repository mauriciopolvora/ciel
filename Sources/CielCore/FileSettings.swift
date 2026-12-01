import Foundation

public enum FileAccessMode: String, CaseIterable, Sendable {
    case fullDisk, folders

    public var title: String {
        switch self {
        case .fullDisk: "Full Disk Access"
        case .folders: "Chosen folders"
        }
    }

    public var allowHint: String {
        switch self {
        case .fullDisk: "Turn on Ciel in Full Disk Access, then come back."
        case .folders: "Turn on Ciel in Files and Folders, then come back."
        }
    }
}

public struct FileSettings: Equatable, Sendable {
    public var folders: [String]
    public var exclusions: [String]
    public var access: FileAccessMode

    public init(folders: [String], exclusions: [String] = [], access: FileAccessMode = .fullDisk) {
        self.folders = FileSettings.unique(folders)
        self.exclusions = FileSettings.unique(exclusions)
        self.access = access
    }

    public static func standard(home: String) -> FileSettings { FileSettings(folders: [home]) }

    public func allowedProtected(home: String, fullDiskAllowed: Bool) -> Set<String> {
        let protected = FileScope.protectedFolders(home: home)
        if access == .fullDisk { return fullDiskAllowed ? Set(protected) : [] }
        let chosen = folders.filter { folder in !exclusions.contains { FileSettings.isWithin(folder, $0) } }
        return Set(protected.filter { folder in chosen.contains { FileSettings.isWithin($0, folder) } })
    }

    public func scope(home: String, fullDiskAllowed: Bool) -> FileScope {
        let allowed = allowedProtected(home: home, fullDiskAllowed: fullDiskAllowed)
        let blocked = FileScope.protectedFolders(home: home).filter { !allowed.contains($0) } + exclusions
        let roots = folders.filter { folder in
            !blocked.contains { FileSettings.isWithin(folder, $0) }
                && !folders.contains { other in
                    other != folder && FileSettings.isWithin(folder, other)
                        && !FileSettings.hidden(between: other, and: folder, home: home)
                }
        }
        return FileScope(home: home, roots: roots, exclusions: exclusions, protected: allowed)
    }

    public func blockedNames(home: String, fullDiskAllowed: Bool, exists: (String) -> Bool) -> [String] {
        guard access == .fullDisk, !fullDiskAllowed else { return [] }
        return FileMatch.protectedFolders.filter { name in
            let path = FileMatch.path(of: name, home: home)
            return folders.contains { FileSettings.isWithin(path, $0) || FileSettings.isWithin($0, path) }
                && exists(path)
        }
    }

    public func adding(folder: String) -> FileSettings {
        FileSettings(
            folders: folders + [folder], exclusions: exclusions.filter { $0 != folder }, access: access)
    }

    public func adding(exclusion: String) -> FileSettings {
        FileSettings(folders: folders, exclusions: exclusions + [exclusion], access: access)
    }

    public static func isWithin(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    static func hidden(between ancestor: String, and path: String, home: String) -> Bool {
        let tail = path.dropFirst(ancestor.count).split(separator: "/")
        var current = ancestor
        for component in tail {
            if component.hasPrefix(".") || (current == home && component == "Library") { return true }
            current += "/" + component
        }
        return false
    }

    private static func unique(_ paths: [String]) -> [String] {
        var seen: Set<String> = []
        return paths.map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
