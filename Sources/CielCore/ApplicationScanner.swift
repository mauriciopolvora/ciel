import Foundation

public enum ApplicationScanner {
    public static var defaultRoots: [URL] {
        [
            "/Applications", NSHomeDirectory() + "/Applications", "/System/Applications",
            "/System/Library/CoreServices/Applications", "/System/Library/CoreServices/Finder.app",
            "/System/Cryptexes/App/System/Applications",
        ].map { URL(fileURLWithPath: $0) }
    }

    public static func scan(roots: [URL] = defaultRoots, excluding identifier: String? = nil) -> [SearchEntry]
    {
        var memo = ApplicationMemo()
        return scan(roots: roots, excluding: identifier, memo: &memo)
    }

    /// Gives the same entries as a scan with an empty memo, and reads only the apps that changed since the last scan.
    public static func scan(
        roots: [URL], excluding identifier: String? = nil, memo: inout ApplicationMemo
    ) -> [SearchEntry] {
        let fm = FileManager.default
        var entries: [SearchEntry] = []
        var seen = Set<String>()
        memo.beginScan()
        func visit(_ url: URL, path: String, depth: Int) {
            guard depth <= 5 else { return }
            if url.pathExtension.lowercased() == "app" {
                guard let app = memo.app(at: url, path: path), let entry = app.entry,
                    app.identifier != identifier, seen.insert(app.identifier).inserted
                else { return }
                entries.append(entry)
                return
            }
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                values.isDirectory == true, values.isSymbolicLink != true
            else { return }
            let children =
                (try? fm.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles])) ?? []
            for child in children.map({ (url: $0, path: $0.path) }).sorted(by: { $0.path < $1.path }) {
                visit(child.url, path: child.path, depth: depth + 1)
            }
        }
        for root in roots { visit(root, path: root.path, depth: 0) }
        memo.endScan()
        return entries.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

/// The apps of the last scan. The next scan reuses an app while its path leads to the same unchanged Info.plist,
/// because an entry holds nothing else: no localized name and no icon.
public struct ApplicationMemo: Sendable {
    struct App: Sendable {
        let identifier: String
        /// Nil for an app that search does not list.
        let entry: SearchEntry?
    }

    private var last: [String: (stamp: FileStamp, app: App)] = [:]
    private var current: [String: (stamp: FileStamp, app: App)] = [:]
    private var startedAt = 0
    private let now: @Sendable () -> Int
    /// The Info.plist files that the last scan read.
    private(set) var reads = 0

    public init() { self.init(now: { time(nil) }) }

    init(now: @escaping @Sendable () -> Int) { self.now = now }

    mutating func beginScan() {
        startedAt = now()
        reads = 0
        current.reserveCapacity(last.count)
    }

    /// Forgets each app that the scan did not find, so an app that comes back is read again.
    mutating func endScan() {
        last = current
        current = [:]
    }

    mutating func app(at url: URL, path: String) -> App? {
        // The stamp comes before the read. A write between the two leaves an old stamp, and the next scan reads again.
        let stamp = FileStamp(path: path + "/Contents/Info.plist")
        if let stamp, let known = last[path], known.stamp == stamp {
            current[path] = known
            return known.app
        }
        reads += 1
        // A failed read is not kept: access can come back with no change to the file.
        guard let bundle = BundleInfo(appAt: url) else { return nil }
        let app = App(
            identifier: bundle.identifier,
            entry: bundle.isUserFacing
                ? SearchEntry(
                    id: "app." + bundle.identifier, title: bundle.displayName, subtitle: "Application",
                    kind: .application, path: path, keywords: url.deletingPathExtension().lastPathComponent)
                : nil)
        if let stamp, stamp.isSettled(at: startedAt) { current[path] = (stamp, app) }
        return app
    }
}

/// Identifies one version of a file, behind any symbolic links in its path.
struct FileStamp: Equatable {
    private let device: Int
    private let inode: UInt64
    private let size: Int64
    private let modified: Int
    private let modifiedNanoseconds: Int
    /// The kernel sets the change time on each write and attribute change. No file call can set it back.
    private let changed: Int
    private let changedNanoseconds: Int

    init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        device = Int(info.st_dev)
        inode = UInt64(info.st_ino)
        size = Int64(info.st_size)
        modified = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changed = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
    }

    /// A volume can keep times in steps of up to 2 seconds. Two writes in one step can give the same stamp, so a
    /// scan trusts only a stamp from an earlier step.
    func isSettled(at seconds: Int) -> Bool { changed + 2 < seconds }

    // WARNING: the dead-code check does not see the `==` that Swift writes, so each field is compared here by hand.
    static func == (one: FileStamp, other: FileStamp) -> Bool {
        one.device == other.device && one.inode == other.inode && one.size == other.size
            && one.modified == other.modified && one.modifiedNanoseconds == other.modifiedNanoseconds
            && one.changed == other.changed && one.changedNanoseconds == other.changedNanoseconds
    }
}

struct BundleInfo {
    let identifier: String
    let displayName: String
    let isBackgroundOnly: Bool
    let isMenuBarApp: Bool

    /// Launch Services treats a menu bar app as visible even when it is also background-only.
    var isUserFacing: Bool { !isBackgroundOnly || isMenuBarApp }

    init?(appAt url: URL) {
        // Bundle caches Info.plist and can hide an app update.
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let identifier = info["CFBundleIdentifier"] as? String
        else { return nil }
        self.identifier = identifier
        displayName =
            info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String
            ?? url.deletingPathExtension().lastPathComponent
        isBackgroundOnly = Self.flag(info["LSBackgroundOnly"])
        isMenuBarApp = Self.flag(info["LSUIElement"])
    }

    /// Launch Services accepts Bool, number, and string flags ("1", "YES", "true") and reads them as `boolValue` does.
    private static func flag(_ value: Any?) -> Bool {
        switch value {
        case let number as NSNumber: number.boolValue
        case let string as String: (string as NSString).boolValue
        default: false
        }
    }
}
