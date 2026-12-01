import Foundation

public enum FileMatch {
    public static let rowLimit = 5
    public static let minimumKeyLength = 2
    public static let iCloudDriveName = "iCloud Drive"
    public static let protectedFolders = ["Desktop", "Documents", "Downloads", iCloudDriveName]
    static let iCloudDrive = "/Library/Mobile Documents/com~apple~CloudDocs"

    public static func runs(for key: String, filter: SearchEntry.Kind?, enabled: Bool) -> Bool {
        enabled && filter == nil && key.count >= minimumKeyLength
    }

    public static func scopes(home: String, folders: [String], readable: Set<String>) -> [String] {
        let visible = folders.filter { folder in
            !folder.hasPrefix(".") && folder != "Library"
                && (!protectedFolders.contains(folder) || readable.contains(folder))
        }
        let drive = readable.contains(iCloudDriveName) ? [path(of: iCloudDriveName, home: home)] : []
        return visible.sorted().map { home + "/" + $0 } + drive
    }

    public static func path(of folder: String, home: String) -> String {
        folder == iCloudDriveName ? home + iCloudDrive : home + "/" + folder
    }

    public static func entry(path: String, home: String) -> SearchEntry {
        let slash = path.lastIndex(of: "/") ?? path.startIndex
        let name = String(path[path.index(after: slash)...])
        let parent = slash == path.startIndex ? "/" : String(path[..<slash])
        let drive = home + iCloudDrive
        let subtitle: String
        if parent == drive || parent.hasPrefix(drive + "/") {
            subtitle = "iCloud Drive" + parent.dropFirst(drive.count)
        } else if parent == home || parent.hasPrefix(home + "/") {
            subtitle = "~" + parent.dropFirst(home.count)
        } else {
            subtitle = parent
        }
        return SearchEntry(id: "file:" + path, title: name, subtitle: subtitle, kind: .file, path: path)
    }

    public static func matches(_ entry: SearchEntry, query: String) -> Bool {
        let title = entry.normalizedTitle
        return SearchEngine.tokens(in: query).allSatisfy { token in
            title.ranges(of: token).contains { range in
                guard range.lowerBound > title.startIndex else { return true }
                let before = title[title.index(before: range.lowerBound)]
                return !before.isLetter && !before.isNumber
            }
        }
    }
}
