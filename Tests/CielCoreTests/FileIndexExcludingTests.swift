import Foundation
import Testing

@testable import CielCore

@Suite("File index excluding")
struct FileIndexExcludingTests {
    static let home = "/Users/ana"
    static let precomposed = "Caf\u{E9}"
    static let decomposed = "Cafe\u{301}"
    static let paths = [
        "Archive/old/a.txt", "Archive/b.txt", "Archive2/c.txt", "Code/app/README.md",
        "Code/app/src/main.swift",
        "Code/app/src/deep/x.txt", "Code/Tool.app/Contents/Info.plist", "Documents/plan.txt", "notes.txt",
        "Library/CloudStorage/Box/d.txt", "Library/Notes/n.txt", ".config/ciel/e.txt",
        precomposed + "/menu.txt",
        "target/CACHEDIR.TAG", "target/debug/f.o",
    ]
    static let settings = FileSettings(
        folders: [home, home + "/.config", home + "/Library/Notes"], exclusions: [home + "/Archive2"])
    static let queries = ["a", "c", "menu", "readme", "app", "x.txt", "src", "plan", "box", "target"]

    static func walked(_ settings: FileSettings, _ lister: MemoryLister, home: String = home) -> FileIndex {
        var index = FileIndex(scope: settings.scope(home: home, fullDiskAllowed: true))
        _ = index.walk(lister: lister)
        index.lastEventID = 42
        index.deviceUUID = "U1"
        return index
    }

    static func expectSame(_ index: FileIndex, _ walked: FileIndex, _ comment: Comment) throws {
        var index = index
        index.updated = walked.updated
        #expect(index.count == walked.count, comment)
        #expect(index.paths == walked.paths, comment)
        #expect(index.deniedFolders == walked.deniedFolders, comment)
        for query in queries {
            #expect(index.search(query, usage: Usage()) == walked.search(query, usage: Usage()), comment)
        }
        #expect(try index.encoded() == walked.encoded(), comment)
    }

    static let excluded = [
        "Archive", "Archive/", "Code/app/src", "Code/app/src/main.swift", "Code/Tool.app", "Code",
        "Documents",
        "Library/Notes/n.txt", ".config/ciel", precomposed, decomposed, decomposed + "/menu.txt", "missing",
        "Archive/missing", "Code/link/app", "code", "Code//app", "target", "target/debug", ".hidden", "Arch",
    ]

    @Test(arguments: excluded)
    func anAddedExclusionGivesTheIndexOfANewWalk(path: String) throws {
        let lister = MemoryLister(home: Self.home, Self.paths, mtimes: ["Code/app": 50, "Archive": 60.5])
        let after = Self.settings.adding(exclusion: Self.home + "/" + path)
        let index = try #require(
            Self.walked(Self.settings, lister).excluding(after.scope(home: Self.home, fullDiskAllowed: true)))
        try Self.expectSame(index, Self.walked(after, lister), "\(path)")
        #expect(index.lastEventID == 42 && index.deviceUUID == "U1")
    }

    @Test func anExclusionMatchesANameInTheOtherUnicodeForm() throws {
        let scope = Self.settings.adding(exclusion: Self.home + "/" + Self.decomposed)
            .scope(home: Self.home, fullDiskAllowed: true)
        let before = Self.walked(Self.settings, MemoryLister(home: Self.home, Self.paths))
        let index = try #require(before.excluding(scope))
        #expect(before.search("menu", usage: Usage()).count == 1)
        #expect(index.search("menu", usage: Usage()).isEmpty)
    }

    @Test func anExclusionAroundAnEarlierOneAndTwoAtOnceGiveTheIndexOfANewWalk() throws {
        let lister = MemoryLister(home: Self.home, Self.paths)
        let inner = Self.settings.adding(exclusion: Self.home + "/Code/app/src")
        let outer = inner.adding(exclusion: Self.home + "/Code")
        let first = try #require(
            Self.walked(Self.settings, lister).excluding(inner.scope(home: Self.home, fullDiskAllowed: true)))
        let scope = outer.scope(home: Self.home, fullDiskAllowed: true)
        let second = try #require(first.excluding(scope))
        try Self.expectSame(second, Self.walked(outer, lister), "one after the other")
        let both = try #require(Self.walked(Self.settings, lister).excluding(scope))
        try Self.expectSame(both, Self.walked(outer, lister), "both at once")
    }

    @Test func aDeniedFolderLeavesTheAccessListWithItsExclusion() throws {
        let documents = Self.home + "/Documents"
        let index = Self.walked(
            Self.settings, MemoryLister(home: Self.home, Self.paths, denied: [documents]))
        #expect(index.deniedFolders == [documents])
        let scope = Self.settings.adding(exclusion: documents).scope(home: Self.home, fullDiskAllowed: true)
        #expect(try #require(index.excluding(scope)).deniedFolders.isEmpty)
    }

    @Test func eventsFromAnExcludedFolderAreIgnored() throws {
        let scope = Self.settings.adding(exclusion: Self.home + "/Code")
            .scope(home: Self.home, fullDiskAllowed: true)
        var index = try #require(
            Self.walked(Self.settings, MemoryLister(home: Self.home, Self.paths)).excluding(scope))
        let lister = MemoryLister(home: Self.home, Self.paths + ["Code/app/new.txt", "Documents/new.txt"])
        let events = ["", "/Code", "/Code/app", "/Documents"].enumerated().map { number, path in
            FileEvent(path: Self.home + path, id: 100 + UInt64(number))
        }
        _ = index.apply(events, lister: lister)
        #expect(index.contains(path: Self.home + "/Documents/new.txt"))
        #expect(!index.contains(path: Self.home + "/Code"))
    }

    static let scope = settings.scope(home: home, fullDiskAllowed: true)
    static let added = [home + "/Archive2", home + "/Code"]

    static func changed(_ change: (inout FileSettings) -> Void, fullDisk: Bool = true) -> FileScope {
        var next = settings
        change(&next)
        return next.scope(home: home, fullDiskAllowed: fullDisk)
    }

    static let otherChanges: [(String, FileScope)] = [
        ("nothing", scope),
        ("an exclusion removed", changed { $0.exclusions = [] }),
        ("one added, one removed", changed { $0.exclusions = [home + "/Code"] }),
        (
            "a folder added",
            changed {
                $0.folders.append("/Volumes/Work")
                $0.exclusions = added
            }
        ),
        (
            "a folder removed",
            changed {
                $0.folders.removeLast()
                $0.exclusions = added
            }
        ),
        (
            "the folders in another order",
            changed {
                $0.folders.reverse()
                $0.exclusions = added
            }
        ),
        (
            "chosen folders only",
            changed {
                $0.access = .folders
                $0.exclusions = added
            }
        ),
        ("no Full Disk Access", changed({ $0.exclusions = added }, fullDisk: false)),
        ("a folder that is a root", changed { $0.exclusions.append(home + "/.config") }),
        ("a folder that holds a root", changed { $0.exclusions.append(home + "/Library") }),
        ("the home folder", changed { $0.exclusions.append(home) }),
        (
            "a cloud folder that is its own root",
            changed { $0.exclusions.append(home + "/Library/CloudStorage") }
        ),
        (
            "another home",
            settings.adding(exclusion: home + "/Code").scope(home: "/Users/bo", fullDiskAllowed: true)
        ),
    ]

    @Test(arguments: otherChanges.indices)
    func everyOtherChangeNeedsAWalk(row: Int) {
        let (change, next) = Self.otherChanges[row]
        #expect(next.exclusions(addedTo: Self.scope) == nil, "\(change)")
        let index = FileIndex(scope: Self.scope)
        #expect(index.excluding(next)?.count == nil, "\(change)")
    }

    @Test func onlyTheAddedExclusionsCount() {
        #expect(
            Self.changed { $0.exclusions = Self.added }.exclusions(addedTo: Self.scope) == [
                Self.home + "/Code"
            ])
        let two = Self.changed {
            $0.exclusions.insert(contentsOf: [Self.home + "/a", Self.home + "/b"], at: 0)
        }
        #expect(two.exclusions(addedTo: Self.scope) == [Self.home + "/a", Self.home + "/b"])
    }

    struct Random {
        var state: UInt64

        mutating func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }

        mutating func pick<T>(_ list: [T]) -> T { list[next(list.count)] }
    }

    static let names = [
        "a", "A", "a b", "app", "Archive", "Archive2", precomposed, decomposed, ".config", ".git",
        "node_modules", "Tool.app", "Library", "CloudStorage", "Notes", "Documents", "Desktop",
        "Mobile Documents",
        "com~apple~CloudDocs", "x.txt", "README.md", "CACHEDIR.TAG", "\u{1F1F5}\u{1F1F9}", "deep", "src",
    ]

    static func path(_ random: inout Random, depth: Int) -> String {
        (0...random.next(depth)).map { _ in random.pick(names) }.joined(separator: "/")
    }

    /// Returns false when the change needs a walk.
    static func compare(seed: UInt64) throws -> Bool {
        var random = Random(state: seed &* 0x9E37_79B9_7F4A_7C15)
        let paths = (0..<(5 + random.next(60))).map { _ in path(&random, depth: 5) }
        let mtimes = Dictionary(
            paths.map { ($0, Double(random.next(1000)) / 4) }, uniquingKeysWith: { one, _ in one })
        let folders = [
            home, home + "/" + path(&random, depth: 2), home + "/.config", home + "/Library/Notes",
        ]
        let denied: Set<String> = random.next(4) == 0 ? [home + "/" + random.pick(paths)] : []
        let lister = MemoryLister(home: home, paths, mtimes: mtimes, denied: denied)
        var settings = FileSettings(
            folders: Array(folders.prefix(1 + random.next(4))),
            exclusions: (0..<random.next(3)).map { _ in home + "/" + path(&random, depth: 3) },
            access: random.next(4) == 0 ? .folders : .fullDisk)
        var index = walked(settings, lister)
        var narrowed = false
        for _ in 0..<(1 + random.next(3)) {
            let known = random.pick(paths).split(separator: "/")
            let inside = known.prefix(1 + random.next(known.count)).joined(separator: "/")
            let target = random.next(4) == 0 ? path(&random, depth: 3) : inside
            settings = settings.adding(exclusion: home + "/" + target)
            let expected = walked(settings, lister)
            guard let next = index.excluding(expected.scope) else {
                index = expected
                continue
            }
            try expectSame(next, expected, "seed \(seed), \(settings)")
            index = next
            narrowed = true
        }
        return narrowed
    }

    @Test func randomTreesGiveTheIndexOfANewWalk() throws {
        let narrowed = try (1...300).filter { try Self.compare(seed: $0) }.count
        #expect(narrowed > 150)
    }
}
