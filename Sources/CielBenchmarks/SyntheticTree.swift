import CielCore
import Foundation

struct SplitMix {
    var state: UInt64

    init(_ seed: UInt64) { state = seed }

    mutating func next(_ bound: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((value ^ (value >> 31)) % UInt64(bound))
    }

    mutating func pick<T>(_ list: [T]) -> T { list[next(list.count)] }
}

struct SyntheticTree: DirectoryLister {
    static let home = "/Users/bench"
    static let top = [
        "Desktop", "Documents", "Downloads", "Pictures", "Music", "Movies", "code", "Projects", "Work",
    ]
    static let folders = [
        "src", "Sources", "lib", "assets", "docs", "test", "Tests", "components", "build", "scripts",
        "public",
        "Clients", "Acme", "Hooli", "Reports", "Invoices", "Taxes", "Photos", "Trips", "Lisbon", "2023",
        "2024",
        "2025", "Archive", "Drafts", "Notes", "design", "api", "web", "app", "site", "server", "config",
        "old",
    ]
    static let words = [
        "budget", "meeting", "notes", "report", "plan", "proposal", "contract", "summary", "draft", "review",
        "invoice", "receipt", "statement", "letter", "minutes", "agenda", "roadmap", "brief", "offer",
        "quote",
    ]
    static let code = [
        "Search", "View", "Model", "Store", "Index", "Query", "Panel", "Window", "Engine", "Client", "Server",
        "Router", "Cache", "Config", "Settings", "Launcher", "Parser", "Token", "Event", "Stream", "Helper",
    ]
    static let known = [
        "README.md", "package.json", "package-lock.json", "tsconfig.json", "tsconfig.base.json", "Dockerfile",
        "docker-compose.yml", "Makefile", "Cargo.toml", "Cargo.lock", "CHANGELOG.md", "main.swift",
        "Search.swift", "favicon.ico", "index.d.ts", "index.ts", "LICENSE", "webpack.config.js",
        "eslint.config.js", "Invoice 2024-03 Acme.pdf", "Tax Return 2023.pdf", "Resume Maria Silva.pdf",
    ]

    let scope: FileScope
    let usage: Usage
    private let tree: [String: [DirectoryItem]]

    init(entries: Int, seed: UInt64) {
        var random = SplitMix(seed)
        var tree: [String: [DirectoryItem]] = [Self.home: []]
        var taken: [String: Set<String>] = [Self.home: []]
        var folders: [(path: String, depth: Int)] = []
        var files: [String] = []
        var count = 0
        func add(_ name: String, in parent: String, folder: Bool) -> String? {
            guard taken[parent, default: []].insert(name).inserted else { return nil }
            let mtime = Double(1_580_000_000 + random.next(200_000_000))
            tree[parent, default: []].append(DirectoryItem(name: name, isDirectory: folder, mtime: mtime))
            count += 1
            let path = parent + "/" + name
            if folder {
                tree[path] = []
                taken[path] = []
            }
            return path
        }
        for name in Self.top {
            if let path = add(name, in: Self.home, folder: true) { folders.append((path, 1)) }
        }
        while folders.count < entries / 9 {
            let parent = random.pick(folders)
            guard parent.depth < 7 else { continue }
            let base = random.pick(Self.folders)
            let name = random.next(3) == 0 ? base : "\(base) \(random.next(1000))"
            if let path = add(name, in: parent.path, folder: true) {
                folders.append((path, parent.depth + 1))
            }
        }
        var downloads: [String] = []
        while downloads.count < min(10_000, entries / 10) {
            let folder = Self.home + "/Downloads"
            if let path = add(Self.fileName(&random), in: folder, folder: false) { downloads.append(path) }
        }
        while count < entries {
            let parent = random.pick(folders)
            if let path = add(Self.fileName(&random), in: parent.path, folder: false) { files.append(path) }
        }
        var usage = Usage()
        let opened = (0..<3000).map { random.pick($0 % 3 == 0 ? downloads : files) }
        for path in opened {
            usage.lastUsed["file:" + path] = Double(1_700_000_000 + random.next(9_000_000))
        }
        for index in 0..<50 { usage.lastUsed["app:\(index)"] = 1_700_000_000 }
        usage.picks = (0..<UsageHistory.pickLimit).map { _ in
            let path = random.pick(opened)
            let name = path[path.index(after: path.lastIndex(of: "/") ?? path.startIndex)...].lowercased()
            return Usage.Pick(
                query: SearchEngine.queryKey(String(name.prefix(2 + random.next(5)))), id: "file:" + path)
        }
        self.tree = tree
        self.usage = usage
        scope = FileScope(home: Self.home, protected: Set(FileScope.protectedFolders(home: Self.home)))
    }

    static func fileName(_ random: inout SplitMix) -> String {
        switch random.next(100) {
        case 0..<30:
            let extensions = ["pdf", "docx", "txt", "md", "pages", "xlsx", "key"]
            let year = 2018 + random.next(9)
            return
                "\(random.pick(words).capitalized) \(random.pick(words)) \(year).\(random.pick(extensions))"
        case 30..<60:
            let extensions = ["swift", "ts", "tsx", "js", "py", "rs", "go", "json", "css"]
            return random.pick(code) + random.pick(code) + "." + random.pick(extensions)
        case 60..<70:
            return String(format: "IMG_%04d.HEIC", random.next(10_000))
        case 70..<80:
            return String(
                format: "Screenshot 2026-%02d-%02d at %02d.%02d.%02d.png", 1 + random.next(12),
                1 + random.next(28),
                random.next(24), random.next(60), random.next(60))
        case 80..<90:
            return "photo \(random.next(5000)).jpg"
        default:
            return random.pick(known)
        }
    }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        guard let items = tree[path] else { throw .missing }
        return items
    }
}
