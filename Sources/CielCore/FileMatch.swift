import Foundation

public enum FileMatch {
    public struct Candidate: Equatable, Sendable {
        public let path: String
        public let lastUsed: Double

        public init(path: String, lastUsed: Double) {
            self.path = path
            self.lastUsed = lastUsed
        }
    }

    public static let rowLimit = 5
    public static let candidateLimit = 2000
    public static let gatherTime = DispatchTimeInterval.seconds(10)
    public static let minimumKeyLength = 2
    public static let iCloudDriveName = "iCloud Drive"
    public static let protectedFolders = ["Desktop", "Documents", "Downloads", iCloudDriveName]
    static let iCloudDrive = "/Library/Mobile Documents/com~apple~CloudDocs"
    private static let packages: Set<String> = [
        "app", "appex", "band", "bundle", "fcpbundle", "framework", "imovielibrary", "kext", "key",
        "logicx", "musiclibrary", "numbers", "pages", "photoslibrary", "playground", "plugin", "rtfd",
        "sparsebundle", "xcassets", "xcodeproj", "xcworkspace",
    ]

    public static func runs(for key: String, filter: SearchEntry.Kind?, enabled: Bool) -> Bool {
        enabled && filter == nil && key.count >= minimumKeyLength
    }

    public static func spotlightQuery(for query: String) -> String? {
        let tokens = SearchEngine.tokens(in: query)
        guard !tokens.isEmpty else { return nil }
        let names = tokens.map { "kMDItemFSName == \"\(escape($0))*\"cdw" }
        return (names + ["kMDItemContentTypeTree != \"com.apple.application-bundle\""])
            .joined(separator: " && ")
    }

    static func escape(_ token: String) -> String {
        var escaped = ""
        for character in token {
            if "\\\"*?".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        return escaped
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

    public static func isListed(_ path: String, home: String) -> Bool {
        let components = path.split(separator: "/")
        guard path.hasPrefix("/"), let name = components.last, !name.isEmpty else { return false }
        if path.hasPrefix(home + "/Library/"), !path.hasPrefix(home + iCloudDrive + "/") { return false }
        if components.contains(where: { $0.hasPrefix(".") || $0 == "node_modules" }) { return false }
        return !components.dropLast().contains { component in
            guard let dot = component.lastIndex(of: ".") else { return false }
            return packages.contains(component[component.index(after: dot)...].lowercased())
        }
    }

    public static func listed(_ candidates: some Sequence<Candidate>, home: String) -> [Candidate] {
        var seen: Set<String> = []
        return candidates.filter { candidate in
            isListed(candidate.path, home: home) && seen.insert(candidate.path).inserted
        }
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

    public static func rank(
        _ candidates: [Candidate], query: String, home: String, usage: Usage, limit: Int = rowLimit,
        keep: Int = candidateLimit
    ) -> [SearchEntry] {
        var usage = usage
        var entries = listed(candidates, home: home).map { candidate in
            let entry = entry(path: candidate.path, home: home)
            usage.lastUsed[entry.id] = max(usage.lastUsed[entry.id, default: 0], candidate.lastUsed)
            return entry
        }
        if entries.count > keep {
            let key = SearchEngine.queryKey(query)
            let picked = Set(usage.picks.filter { $0.query.hasPrefix(key) }.map(\.id))
            let lastUsed = usage.lastUsed
            let tier = { (entry: SearchEntry) in
                entry.normalizedTitle == key ? 0 : picked.contains(entry.id) ? 1 : 2
            }
            entries = Array(
                entries.sorted { one, other in
                    guard tier(one) == tier(other) else { return tier(one) < tier(other) }
                    return lastUsed[one.id, default: 0] > lastUsed[other.id, default: 0]
                }.prefix(keep))
        }
        return SearchEngine.search(query, entries: entries, kind: .file, usage: usage, limit: limit)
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
