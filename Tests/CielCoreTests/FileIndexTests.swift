import CielCore
import Foundation
import Testing

@Suite("File index")
struct FileIndexTests {
    static let home = "/Users/ana"
    static let everything = Set(FileScope.protectedFolders(home: home))

    static func indexed(
        _ paths: [String], protected: Set<String> = everything, exclusions: [String] = [],
        mtimes: [String: Double] = [:], denied: Set<String> = []
    ) -> FileIndex {
        let scope = FileScope(home: home, exclusions: exclusions, protected: protected)
        var index = FileIndex(scope: scope)
        _ = index.walk(lister: MemoryLister(home: home, paths, mtimes: mtimes, denied: denied))
        return index
    }

    static func has(_ index: FileIndex, _ path: String) -> Bool { index.contains(path: home + "/" + path) }

    static let hidden = [
        ".config/tax.txt", "Documents/.git/tax.txt", "Documents/.tax.txt", "Library/Mail/tax.txt",
        "code/site/node_modules/tax/index.js", "code/Pods/tax/a.swift", "code/DerivedData/tax.o",
        "code/__pycache__/tax.pyc", "Applications/Tax.app/Contents/Info.plist",
        "Pictures/Photos Library.photoslibrary/originals/tax.jpg",
        "Library/Mobile Documents/com~apple~Pages/tax.txt", "code/target/debug/tax.o",
    ]
    static let shown = [
        "Documents/Tax 2026.pdf", "Library.txt", "Documents/Library/tax.txt", "Documents/Report.pages",
        "Desktop/v1.2 notes/tax.txt", "Library/Mobile Documents/com~apple~CloudDocs/Documents/tax.txt",
        "Applications/Tax.app", "Pictures/Photos Library.photoslibrary", "Library/CloudStorage/Box/tax.txt",
    ]

    @Test func theWalkListsWhatPeopleOpenAndSkipsTheRest() {
        let index = Self.indexed(Self.hidden + Self.shown + ["code/target/CACHEDIR.TAG"])
        for path in Self.shown { #expect(Self.has(index, path), "\(path)") }
        for path in Self.hidden { #expect(!Self.has(index, path), "\(path)") }
        #expect(!index.search("tax.o", usage: Usage(), limit: 60).contains { $0.title == "tax.o" })
        #expect(index.search("target", usage: Usage()).isEmpty)
    }

    @Test func aPackageIsOneEntry() {
        let index = Self.indexed(["Applications/Tax.app/Contents/MacOS/Tax"])
        #expect(index.search("tax", usage: Usage()).map(\.title) == ["Tax.app"])
    }

    @Test func protectedFoldersStayOutUntilTheScopeAllowsThem() {
        let paths = [
            "Desktop/a.txt", "Documents/b.txt", "Downloads/c.txt", "Library/CloudStorage/Box/d.txt",
            "Library/Mobile Documents/com~apple~CloudDocs/e.txt", "Music/f.txt",
        ]
        let closed = Self.indexed(paths, protected: [])
        #expect(paths.filter { Self.has(closed, $0) } == ["Music/f.txt"])
        let drive = Self.home + "/Library/Mobile Documents/com~apple~CloudDocs"
        let open = Self.indexed(paths, protected: [Self.home + "/Documents", drive])
        #expect(
            paths.filter { Self.has(open, $0) } == [
                "Documents/b.txt", "Library/Mobile Documents/com~apple~CloudDocs/e.txt", "Music/f.txt",
            ])
    }

    @Test func anExclusionSkipsOnlyThatFolder() {
        let index = Self.indexed(["Archive/a.txt", "Archive2/b.txt"], exclusions: [Self.home + "/Archive"])
        #expect(!Self.has(index, "Archive"))
        #expect(!Self.has(index, "Archive/a.txt"))
        #expect(Self.has(index, "Archive2/b.txt"))
    }

    @Test func theWalkGivesTheSameIndexWithOneWorkerOrFour() throws {
        let paths = (0..<40).flatMap { ["d\($0 % 7)/e\($0 % 3)/f\($0).txt", "d\($0 % 5)/g\($0)/"] }
        let lister = MemoryLister(home: Self.home, paths)
        var one = FileIndex(scope: FileScope(home: Self.home))
        var four = one
        var levels: [Int] = []
        _ = one.walk(lister: lister, workers: 1)
        _ = four.walk(lister: lister, workers: 4) { levels.append($0.count) }
        four.updated = one.updated
        #expect(try one.encoded() == four.encoded())
        #expect(levels.count == 3)
        #expect(levels == levels.sorted() && levels.last == four.count)
    }

    @Test func aCanceledWalkStopsAfterTheLevelItIsOn() async {
        let lister = MemoryLister(home: Self.home, ["a/b/c/d.txt"])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            var index = FileIndex(scope: FileScope(home: Self.home))
            _ = index.walk(lister: lister)
            return index
        }
        let index = await task.value
        #expect(!Self.has(index, "a"))
    }

    @Test func aDeniedProtectedFolderIsReported() {
        let denied: Set<String> = [Self.home + "/Documents", Self.home + "/code"]
        let index = Self.indexed(["Documents/a.txt", "code/b.txt"], denied: denied)
        #expect(index.deniedFolders == [Self.home + "/Documents"])
        #expect(Self.has(index, "Documents") && Self.has(index, "code"))
    }

    static let start = ["a/b/c.txt", "a/old.txt", "z.txt"]

    static func reconciled(_ after: [String], _ directory: String, denied: Set<String> = []) -> (
        FileIndex, WalkStats
    ) {
        var index = indexed(start)
        let stats = index.reconcile(
            directory: home + "/" + directory, lister: MemoryLister(home: home, after, denied: denied))
        return (index, stats)
    }

    @Test func reconcileAddsAndRemovesTheChildrenOfOneFolder() {
        let (index, stats) = Self.reconciled(["a/b/c.txt", "a/new.txt", "z.txt"], "a")
        #expect(Self.has(index, "a/new.txt") && !Self.has(index, "a/old.txt") && Self.has(index, "a/b/c.txt"))
        #expect(stats == WalkStats(directories: 1, entries: 1))
        #expect(index.count == 5)
    }

    @Test func reconcileRemovesAGoneSubtree() {
        let (index, _) = Self.reconciled(["a/old.txt", "z.txt"], "a")
        #expect(!Self.has(index, "a/b") && !Self.has(index, "a/b/c.txt"))
        #expect(index.count == 3)
    }

    @Test func reconcileWalksANewFolderButNotAKnownOne() {
        let (index, _) = Self.reconciled(Self.start + ["a/new/deep/x.txt", "a/b/d.txt"], "a")
        #expect(Self.has(index, "a/new/deep/x.txt"))
        #expect(!Self.has(index, "a/b/d.txt"))
    }

    @Test func reconcileTwiceChangesNothing() {
        var index = Self.indexed(Self.start)
        let lister = MemoryLister(home: Self.home, Self.start + ["a/new/x.txt"])
        _ = index.reconcile(directory: Self.home + "/a", lister: lister)
        let once = (count: index.count, changes: index.changes, updated: index.updated)
        let again = index.reconcile(directory: Self.home + "/a", lister: lister)
        #expect(again == WalkStats(directories: 1))
        #expect(index.count == once.count && index.changes == once.changes && index.updated == once.updated)
    }

    @Test func aNewModificationTimeLeavesThePathsStamp() {
        var index = Self.indexed(Self.start)
        let (stamp, changes) = (index.pathsStamp, index.changes)
        let times = ["a/old.txt": 20.0, "a/b": 30]
        _ = index.reconcile(
            directory: Self.home + "/a", lister: MemoryLister(home: Self.home, Self.start, mtimes: times))
        #expect(index.changes == changes + 2 && index.pathsStamp == stamp)
    }

    @Test(arguments: [
        ["a/b/c.txt", "a/new.txt", "z.txt"], ["a/b/c.txt", "z.txt"], start + ["a/more.txt"], ["z.txt"],
    ])
    func aRenamedRemovedOrNewPathMovesThePathsStamp(after: [String]) {
        var index = Self.indexed(Self.start)
        let stamp = index.pathsStamp
        _ = index.reconcile(directory: Self.home + "/a", lister: MemoryLister(home: Self.home, after))
        #expect(index.pathsStamp != stamp)
    }

    @Test func aCacheTagMovesThePathsStampThoughTheCountStays() {
        var index = Self.indexed(["a/x/"])
        for after in [["a/x/CACHEDIR.TAG"], ["a/x/"]] {
            let (stamp, count, paths) = (index.pathsStamp, index.count, index.paths)
            _ = index.reconcile(directory: Self.home + "/a/x", lister: MemoryLister(home: Self.home, after))
            #expect(index.paths != paths && index.count == count && index.pathsStamp != stamp)
        }
    }

    @Test func aRecheckMovesThePathsStampOnlyWhenAccessChanges() {
        var index = Self.indexed(["Documents/plan.txt"])
        let stamp = index.pathsStamp
        index.recheckAccess(lister: MemoryLister(home: Self.home, ["Documents/plan.txt"]))
        #expect(index.pathsStamp == stamp)
        index.recheckAccess(
            lister: MemoryLister(home: Self.home, [], denied: [Self.home + "/Documents"]))
        #expect(index.pathsStamp != stamp)
    }

    @Test func aRebuildOrADecodedIndexHasItsOwnPathsStamp() throws {
        var index = Self.indexed(Self.start)
        let (stamp, count) = (index.pathsStamp, index.count)
        let decoded = try FileIndex(decoding: index.encoded(), scope: index.scope)
        _ = index.walk(lister: MemoryLister(home: Self.home, Self.start))
        #expect(index.count == count && index.pathsStamp != stamp)
        #expect(decoded.pathsStamp != stamp && decoded.pathsStamp != index.pathsStamp)
    }

    @Test func reconcileDropsTheEntriesOfADeniedFolder() {
        let (index, stats) = Self.reconciled([], "a", denied: [Self.home + "/a"])
        #expect(Self.has(index, "a") && !Self.has(index, "a/b/c.txt") && !Self.has(index, "a/old.txt"))
        #expect(index.search("old", usage: Usage()).isEmpty)
        #expect(stats == WalkStats(denied: 1))
    }

    @Test func reconcileRemovesAMissingFolder() {
        let (index, _) = Self.reconciled(["z.txt"], "a")
        #expect(!Self.has(index, "a") && Self.has(index, "z.txt"))
    }

    @Test func reconcileOfAFileRepairsItsFolder() {
        let (index, _) = Self.reconciled(["a/b/c.txt", "z.txt"], "a/old.txt")
        #expect(!Self.has(index, "a/old.txt"))
    }

    @Test func reconcileListsAKnownFolderAgainWhenItsTimeChanged() {
        var index = Self.indexed(Self.start, mtimes: ["a/b": 10])
        let swapped = MemoryLister(
            home: Self.home, ["a/b/new.txt", "a/old.txt", "z.txt"], mtimes: ["a/b": 20])
        _ = index.reconcile(directory: Self.home + "/a", lister: swapped)
        #expect(Self.has(index, "a/b/new.txt") && !Self.has(index, "a/b/c.txt"))
    }

    @Test func removingTheCacheTagBringsTheFolderBack() {
        var index = Self.indexed(["a/x/CACHEDIR.TAG", "a/x/y.txt"])
        #expect(!Self.has(index, "a/x/y.txt"))
        _ = index.reconcile(
            directory: Self.home + "/a/x", lister: MemoryLister(home: Self.home, ["a/x/y.txt"]))
        #expect(Self.has(index, "a/x/y.txt"))
    }

    @Test func reconcileListsAKnownFolderAgainWhenItsTimeChangedInTheSameSecond() {
        var index = Self.indexed(Self.start, mtimes: ["a/b": 10.25])
        let swapped = MemoryLister(
            home: Self.home, ["a/b/new.txt", "a/old.txt", "z.txt"], mtimes: ["a/b": 10.75])
        _ = index.reconcile(directory: Self.home + "/a", lister: swapped)
        #expect(Self.has(index, "a/b/new.txt") && !Self.has(index, "a/b/c.txt"))
    }

    @Test func reconcileOfTheParentListsACachedFolderAgain() {
        var index = Self.indexed(["a/x/CACHEDIR.TAG", "a/x/y.txt"])
        _ = index.reconcile(directory: Self.home + "/a", lister: MemoryLister(home: Self.home, ["a/x/y.txt"]))
        #expect(Self.has(index, "a/x/y.txt"))
    }

    @Test func chosenFolderAccessIsUncheckedAllowedPartlyOrDenied() {
        let documents = Self.home + "/Documents"
        let downloads = Self.home + "/Downloads"
        func access(_ roots: [String], denied: Set<String>) -> FolderAccess {
            var index = FileIndex(scope: FileScope(home: Self.home, roots: roots, protected: Self.everything))
            let paths = ["Documents/a.txt", "Downloads/b.txt", "code/c.txt"]
            _ = index.walk(lister: MemoryLister(home: Self.home, paths, denied: denied))
            return FolderAccess(index: index, blocked: [])
        }
        #expect(FolderAccess(index: nil, blocked: []) == FolderAccess(state: .unchecked))
        #expect(FolderAccess(index: nil, blocked: ["Desktop"]).state == .unchecked)
        #expect(access([documents, downloads], denied: []) == FolderAccess(state: .allowed))
        #expect(
            access([documents, downloads], denied: [documents])
                == FolderAccess(denied: ["Documents"], state: .partly))
        #expect(
            access([documents, downloads], denied: [documents, downloads])
                == FolderAccess(denied: ["Documents", "Downloads"], state: .denied))
        let home = access([Self.home], denied: [documents])
        #expect(home == FolderAccess(denied: ["Documents"], state: .partly))
        #expect(access([Self.home + "/code"], denied: [Self.home + "/code"]).state == .denied)
    }

    @Test func aDeniedRootThatIsGoneIsNoLongerDenied() {
        let documents = Self.home + "/Documents"
        let scope = FileScope(home: Self.home, roots: [documents], protected: Self.everything)
        var index = FileIndex(scope: scope)
        _ = index.walk(lister: MemoryLister(home: Self.home, ["Documents/a.txt"], denied: [documents]))
        #expect(index.deniedFolders == [documents])
        let before = index.changes
        _ = index.walk(lister: MemoryLister(home: Self.home, []), under: documents)
        #expect(index.deniedFolders.isEmpty && index.changes != before)
    }

    @Test func aRecheckProbesEachProtectedFolderOnceAndNoticesAccessBothWays() {
        let documents = Self.home + "/Documents"
        let downloads = Self.home + "/Downloads"
        let paths = ["Documents/plan.txt", "Downloads/a/b/c.txt", "code/x.txt"]
        var index = Self.indexed(paths, denied: [documents])
        #expect(index.deniedFolders == [documents])
        #expect(!Self.has(index, "Documents/plan.txt"))
        let opened = ListedPaths(MemoryLister(home: Self.home, paths))
        index.recheckAccess(lister: opened)
        #expect(index.deniedFolders.isEmpty)
        #expect(Self.has(index, "Documents/plan.txt"))
        #expect(!opened.listed.contains { $0.hasPrefix(Self.home + "/Downloads") })
        #expect(!opened.listed.contains { $0.hasPrefix(Self.home + "/code") })
        #expect(index.search("c.txt", usage: Usage()).map(\.title).contains("c.txt"))
        let taken = ListedPaths(MemoryLister(home: Self.home, paths, denied: [downloads]))
        index.recheckAccess(lister: taken)
        #expect(index.deniedFolders == [downloads])
        #expect(!index.search("c.txt", usage: Usage()).map(\.title).contains("c.txt"))
        #expect(taken.listed.isEmpty)
        #expect(Set(taken.probed).count == taken.probed.count)
        #expect(taken.probed.allSatisfy { $0 == Self.home || Self.everything.contains($0) })
        index.recheckAccess(lister: opened)
        #expect(index.deniedFolders.isEmpty)
        #expect(index.search("c.txt", usage: Usage()).map(\.title).contains("c.txt"))
    }

    @Test func aRecheckBeforeAWalkListsNothingAndStillNoticesAccessBothWays() {
        let documents = Self.home + "/Documents"
        let downloads = Self.home + "/Downloads"
        let paths = ["Documents/plan.txt", "Downloads/a.txt", "code/x.txt"]
        var index = Self.indexed(paths, denied: [documents])
        let lister = ListedPaths(MemoryLister(home: Self.home, paths, denied: [downloads]))
        index.recheckAccess(lister: lister, listsOpened: false)
        #expect(lister.listed.isEmpty)
        #expect(index.deniedFolders == [downloads])
        #expect(!Self.has(index, "Downloads/a.txt") && Self.has(index, "code/x.txt"))
    }

    @Test func aRecheckThatLosesAccessDropsTheNamesAndAdvancesTheUpdateTime() {
        let documents = Self.home + "/Documents"
        let paths = ["Documents/plan.txt", "code/x.txt"]
        var index = Self.indexed(paths)
        index.updated = Date(timeIntervalSince1970: 0)
        index.recheckAccess(lister: MemoryLister(home: Self.home, paths))
        #expect(index.updated == Date(timeIntervalSince1970: 0))
        index.recheckAccess(lister: MemoryLister(home: Self.home, paths, denied: [documents]))
        #expect(index.deniedFolders == [documents])
        #expect(!Self.has(index, "Documents/plan.txt") && Self.has(index, "code/x.txt"))
        #expect(index.updated > Date(timeIntervalSince1970: 0))
    }

    @Test func aDeniedFolderThatARecheckFindsGoneIsNoLongerDenied() {
        let documents = Self.home + "/Documents"
        var index = Self.indexed(["Documents/plan.txt", "code/x.txt"], denied: [documents])
        #expect(index.deniedFolders == [documents])
        index.recheckAccess(lister: MemoryLister(home: Self.home, ["code/x.txt"]))
        #expect(index.deniedFolders.isEmpty)
        #expect(!index.contains(path: documents) && Self.has(index, "code/x.txt"))
    }

    @Test(arguments: ["Library/Mobile Documents/com~apple~CloudDocs", "Library/Mobile Documents"])
    func anExclusionAlsoSkipsAniCloudDriveRoot(excluded: String) {
        let index = Self.indexed(
            ["Library/Mobile Documents/com~apple~CloudDocs/tax.txt", "Documents/tax.txt"],
            exclusions: [Self.home + "/" + excluded])
        #expect(!Self.has(index, "Library/Mobile Documents/com~apple~CloudDocs/tax.txt"))
        #expect(Self.has(index, "Documents/tax.txt"))
    }

    static func applied(_ events: [FileEvent], after: [String]) -> (FileIndex, FileRepair) {
        var index = indexed(start)
        index.lastEventID = 7
        let repair = index.apply(events, lister: MemoryLister(home: home, after))
        return (index, repair)
    }

    @Test(arguments: [FileEvent.Flags.userDropped, .kernelDropped, .idsWrapped, .rootChanged])
    func aDroppedOrMovedStreamAsksForAFullWalk(flag: FileEvent.Flags) {
        let events = [
            FileEvent(path: Self.home + "/a", id: 8), FileEvent(path: Self.home, flags: flag, id: 9),
        ]
        let (index, repair) = Self.applied(events, after: Self.start + ["a/new.txt"])
        guard case .fullWalk = repair else {
            Issue.record("\(repair)")
            return
        }
        #expect(!Self.has(index, "a/new.txt"))
        #expect(index.lastEventID == 7)
    }

    @Test(arguments: ["/Users/ana", "/Users/ana/", "/Users", "/"])
    func aSubdirectoryScanAtOrAboveARootAsksForAFullWalk(path: String) {
        let (_, repair) = Self.applied(
            [FileEvent(path: path, flags: .mustScanSubDirs, id: 9)], after: Self.start)
        #expect(repair == .fullWalk(reason: "must scan subdirectories at \(FileScope(home: path).home)"))
    }

    @Test func aSubdirectoryScanBelowTheRootWalksThatSubtree() {
        let events = [
            FileEvent(path: Self.home + "/a", flags: .mustScanSubDirs, id: 9),
            FileEvent(path: Self.home + "/a/b", id: 8),
        ]
        let (index, repair) = Self.applied(events, after: Self.start + ["a/b/d.txt", "y.txt"])
        #expect(repair == .applied(WalkStats(directories: 2, entries: 1)))
        #expect(Self.has(index, "a/b/d.txt") && !Self.has(index, "y.txt"))
        #expect(index.lastEventID == 9)
    }

    @Test func aFolderEventReconcilesThatFolderOnce() {
        let events = [
            FileEvent(path: Self.home + "/a/", id: 8), FileEvent(path: Self.home + "/a", id: 9),
            FileEvent(path: Self.home + "/a/fresh", id: 10),
        ]
        let (index, repair) = Self.applied(events, after: Self.start + ["a/fresh/x.txt", "a/b/d.txt"])
        #expect(Self.has(index, "a/fresh/x.txt") && !Self.has(index, "a/b/d.txt"))
        #expect(repair == .applied(WalkStats(directories: 2, entries: 2)))
    }

    @Test func eventsInSkippedPlacesChangeNothing() {
        let skipped = [".git", "code/node_modules", "Library/Caches", "Library", "Desktop", "/elsewhere"]
        let events = skipped.enumerated().map { offset, path in
            FileEvent(path: path.hasPrefix("/") ? path : Self.home + "/" + path, id: UInt64(10 + offset))
        }
        let after = Self.start + skipped.filter { !$0.hasPrefix("/") }.map { $0 + "/x.txt" }
        var index = Self.indexed(Self.start, protected: [])
        let updated = index.updated
        let repair = index.apply(events, lister: MemoryLister(home: Self.home, after))
        #expect(repair == .applied(WalkStats()))
        #expect(index.lastEventID == 15 && index.updated == updated)
    }

    static func ranked(
        _ paths: [String], _ query: String, usage: Usage = Usage(), mtimes: [String: Double] = [:]
    )
        -> [String]
    {
        indexed(paths, mtimes: mtimes).search(query, usage: usage).map {
            String(($0.path ?? "").dropFirst(home.count + 1))
        }
    }

    static func pick(_ query: String, _ path: String) -> Usage.Pick {
        Usage.Pick(query: query, id: "file:\(home)/\(path)")
    }

    @Test func anExactNameBeatsALearnedPick() {
        var usage = Usage()
        usage.picks = [Self.pick("notes", "notes-old.txt"), Self.pick("notes", "notes-old.txt")]
        #expect(
            Self.ranked(["notes-old.txt", "notes.txt", "notesy.txt"], "notes", usage: usage) == [
                "notes.txt", "notes-old.txt", "notesy.txt",
            ])
    }

    @Test func aLearnedPickBeatsAHigherScore() {
        var usage = Usage()
        usage.picks = [Self.pick("no", "notebook draft.txt")]
        #expect(Self.ranked(["nor.txt", "notebook draft.txt"], "no") == ["nor.txt", "notebook draft.txt"])
        #expect(
            Self.ranked(["nor.txt", "notebook draft.txt"], "no", usage: usage) == [
                "notebook draft.txt", "nor.txt",
            ])
    }

    @Test func aLearnedPickIsFoundOutsideTheTopMatches() {
        let paths = (0..<60).map { "note \($0).txt" } + ["no.txt"]
        var usage = Usage()
        usage.picks = [Self.pick("not", "note 59.txt"), Self.pick("other", "note 58.txt")]
        let found = Self.ranked(paths, "no", usage: usage)
        #expect(found.prefix(2) == ["no.txt", "note 59.txt"])
        #expect(!found.contains("note 58.txt"))
    }

    @Test func recentUseThenModificationDecideBetweenEqualMatches() {
        let paths = ["a/plan.txt", "b/plan.txt", "c/plan.txt"]
        var usage = Usage()
        usage.lastUsed = ["file:\(Self.home)/c/plan.txt": 500]
        let mtimes = ["a/plan.txt": 100.0, "b/plan.txt": 300]
        #expect(Self.ranked(paths, "plan", usage: usage, mtimes: mtimes) == paths.reversed())
    }

    @Test func shallowerThenPathDecideTheRest() {
        let paths = ["x/y/plan.txt", "b/plan.txt", "a/plan.txt"]
        #expect(Self.ranked(paths, "plan") == ["a/plan.txt", "b/plan.txt", "x/y/plan.txt"])
    }

    @Test func aNewerFileInTheSameSecondBeatsShallowerCopiesPastTheCandidateLimit() {
        let shallow = (0..<40).map { "f\($0)/plan.txt" }
        let deep = "x/y/z/plan.txt"
        var mtimes = Dictionary(uniqueKeysWithValues: shallow.map { ($0, 100.25) })
        mtimes[deep] = 100.75
        let found = Self.indexed(shallow + [deep], mtimes: mtimes).search("plan", usage: Usage(), limit: 1)
        #expect(found.map(\.path) == [Self.home + "/" + deep])
    }

    @Test func theDeepestFolderAtTimeZeroIsStillFound() {
        let deep = (0..<260).map { "d\($0)" }.joined(separator: "/") + "/plan.txt"
        let found = Self.indexed([deep], mtimes: [deep: 0]).search("plan", usage: Usage())
        #expect(found.map(\.path) == [Self.home + "/" + deep])
    }

    @Test func aFileMatchNeedsEachWordInTheNameNotScatteredLetters() {
        let paths = [
            "SinksReachableFromSanitizer.qlx", "arshal_default.go", "Left Half.png", "lefthalf-notes.txt",
            "Statements.pdf", "Bank Statments.pdf",
        ]
        #expect(Self.ranked(paths, "left half") == ["Left Half.png", "lefthalf-notes.txt"])
        #expect(Self.ranked(paths, "statement") == ["Statements.pdf", "Bank Statments.pdf"])
    }

    @Test func aCanceledSearchFindsNothing() async {
        let index = Self.indexed(["plan.txt"])
        let search = Task {
            try? await Task.sleep(for: .seconds(30))
            return index.search("plan", usage: Usage()).count
        }
        search.cancel()
        #expect(await search.value == 0)
    }

    @Test func aRecentlyUsedFileIsFoundEvenWhenTheMatcherCutsIt() {
        let paths = (10..<70).map { "plan \($0).txt" }
        var usage = Usage()
        usage.lastUsed = ["file:\(Self.home)/plan 69.txt": 1]
        #expect(Self.ranked(paths, "plan", usage: usage).first == "plan 69.txt")
    }
}

private final class ListedPaths: DirectoryLister, @unchecked Sendable {
    private let lister: MemoryLister
    private let lock = NSLock()
    private var paths: [String] = []
    private var probes: [String] = []

    init(_ lister: MemoryLister) { self.lister = lister }

    var listed: [String] { lock.withLock { paths } }
    var probed: [String] { lock.withLock { probes } }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        lock.withLock { paths.append(path) }
        return try lister.list(path)
    }

    func probe(_ path: String) throws(ListError) {
        lock.withLock { probes.append(path) }
        try lister.probe(path)
    }
}
