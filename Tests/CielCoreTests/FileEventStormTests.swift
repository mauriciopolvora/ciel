import Foundation
import Testing

@testable import CielCore

/// A disk that sends the events macOS sends: one for each folder whose list of names changed.
private struct Disk: DirectoryLister {
    static let home = "/Users/ana"
    static let scope = FileScope(
        home: home, exclusions: [home + "/Archive"], protected: Set(FileScope.protectedFolders(home: home)))

    private var folders: [String: [String: DirectoryItem]] = [home: [:]]
    private var clock = 1.0
    private var id: UInt64 = 1

    var paths: [String] { folders.keys.sorted() }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        guard let items = folders[path] else { throw .missing }
        return items.values.sorted { $0.name < $1.name }
    }

    func has(_ path: String) -> Bool {
        let (parent, name) = Self.split(path)
        return folders[parent]?[name] != nil
    }

    static func split(_ path: String) -> (parent: String, name: String) {
        let cut = path.lastIndex(of: "/") ?? path.startIndex
        return (String(path[..<cut]), String(path[path.index(after: cut)...]))
    }

    mutating func event(_ path: String, _ flags: FileEvent.Flags = []) -> FileEvent {
        id += 1
        return FileEvent(path: path + "/", flags: flags, id: id)
    }

    private mutating func set(_ item: DirectoryItem?, at path: String) {
        let (parent, name) = Self.split(path)
        folders[parent]?[name] = item
        clock += 1
        let (above, folder) = Self.split(parent)
        folders[above]?[folder]?.mtime = clock
    }

    mutating func add(_ path: String, folder: Bool = false) -> [FileEvent] {
        clock += 1
        set(DirectoryItem(name: Self.split(path).name, isDirectory: folder, mtime: clock), at: path)
        if folder { folders[path] = [:] }
        return [event(Self.split(path).parent)]
    }

    mutating func remove(_ path: String) -> [FileEvent] {
        let gone = folders.keys.filter { $0 == path || $0.hasPrefix(path + "/") }.sorted(by: >)
        for folder in gone { folders[folder] = nil }
        set(nil, at: path)
        return gone.map { event($0) } + [event(Self.split(path).parent)]
    }

    mutating func move(_ path: String, to target: String) -> [FileEvent] {
        guard var item = folders[Self.split(path).parent]?[Self.split(path).name] else { return [] }
        for folder in folders.keys.filter({ $0 == path || $0.hasPrefix(path + "/") }) {
            folders[target + folder.dropFirst(path.count)] = folders.removeValue(forKey: folder)
        }
        item.name = Self.split(target).name
        set(nil, at: path)
        set(item, at: target)
        return [event(Self.split(path).parent), event(Self.split(target).parent)]
    }

    func indexed() -> FileIndex {
        var index = FileIndex(scope: Self.scope)
        _ = index.walk(lister: self)
        return index
    }
}

@Suite("File event storms")
struct FileEventStormTests {
    enum Shape: String, CaseIterable {
        case nested, flatFolders, flatFiles, checkout, ignored, brief

        /// The folders that changed and are still there, and the parent of a new storm folder.
        var listings: Int {
            switch self {
            case .nested, .flatFolders: 202
            case .flatFiles, .ignored: 2
            case .checkout: 40
            case .brief: 1
            }
        }
    }

    private static let home = Disk.home
    private static let storm = home + "/Downloads/storm"

    private static func start(_ shape: Shape) -> Disk {
        var disk = Disk()
        for path in ["Downloads", "Documents", "Documents/quiet"] {
            _ = disk.add(home + "/" + path, folder: true)
        }
        _ = disk.add(home + "/Documents/quiet/plan.txt")
        guard shape == .checkout else { return disk }
        _ = disk.add(storm, folder: true)
        for folder in 0..<40 {
            _ = disk.add(storm + "/d\(folder)", folder: true)
            for file in 0..<5 { _ = disk.add(storm + "/d\(folder)/f\(file).txt") }
        }
        return disk
    }

    private static func run(_ shape: Shape, on disk: inout Disk) -> [FileEvent] {
        var events: [FileEvent] = []
        if shape != .checkout { events += disk.add(storm, folder: true) }
        switch shape {
        case .nested, .ignored, .brief:
            var known = [storm]
            if shape == .ignored {
                known = [storm + "/node_modules"]
                events += disk.add(known[0], folder: true)
            }
            for number in 0..<200 {
                let path = known[number / 5] + "/d\(number)"
                events += disk.add(path, folder: true)
                known.append(path)
                for file in 0..<3 { events += disk.add(path + "/f\(file).txt") }
            }
            if shape == .brief { events += disk.remove(storm) }
        case .flatFolders:
            for number in 0..<200 {
                events += disk.add(storm + "/d\(number)", folder: true)
                events += disk.add(storm + "/d\(number)/a.txt")
            }
        case .flatFiles:
            for number in 0..<500 { events += disk.add(storm + "/f\(number).txt") }
        case .checkout:
            for folder in 0..<40 {
                for file in 0..<5 {
                    let path = storm + "/d\(folder)/f\(file).txt"
                    events += disk.remove(path) + disk.add(path)
                }
            }
        }
        return events
    }

    private static func stats(_ repair: FileRepair) throws -> WalkStats {
        guard case .applied(let stats) = repair else {
            Issue.record("\(repair)")
            throw CancellationError()
        }
        return stats
    }

    private static func expectRescan(_ index: FileIndex, _ disk: Disk, _ note: String = "") {
        let fresh = disk.indexed()
        #expect(index.paths.sorted() == fresh.paths.sorted(), "\(note)")
        #expect(index.count == fresh.count, "\(note)")
    }

    @Test(arguments: Shape.allCases)
    func oneBatchOfAStormListsEachFolderOnceAndEqualsARescan(shape: Shape) throws {
        var disk = Self.start(shape)
        var index = disk.indexed()
        let events = Self.run(shape, on: &disk)
        #expect(events.count >= 400)
        let stats = try Self.stats(index.apply(events, lister: disk))
        #expect(stats.directories == shape.listings)
        Self.expectRescan(index, disk)
        #expect(index.lastEventID == events.last?.id)
    }

    @Test(arguments: Shape.allCases)
    func aStormInManyBatchesEqualsTheSameStormInOne(shape: Shape) throws {
        var disk = Self.start(shape)
        var (split, merged) = (disk.indexed(), disk.indexed())
        let events = Self.run(shape, on: &disk)
        for first in stride(from: 0, to: events.count, by: 7) {
            _ = split.apply(Array(events[first..<min(first + 7, events.count)]), lister: disk)
        }
        _ = merged.apply(events, lister: disk)
        #expect(split.paths.sorted() == merged.paths.sorted())
        #expect(split.lastEventID == merged.lastEventID)
        Self.expectRescan(merged, disk)
    }

    @Test func aLoneFileListsItsFolderOnly() throws {
        var disk = Self.start(.flatFiles)
        var index = disk.indexed()
        let events = disk.add(Self.home + "/Documents/quiet/new.txt")
        let stats = try Self.stats(index.apply(events, lister: disk))
        #expect(stats == WalkStats(directories: 1, entries: 1))
        #expect(index.contains(path: Self.home + "/Documents/quiet/new.txt"))
    }

    @Test func aRenameKeepsTheFilesThatChangedJustBeforeIt() throws {
        var disk = Self.start(.checkout)
        var index = disk.indexed()
        let folder = Self.storm + "/d1"
        let moved = Self.home + "/Documents/kept"
        var events = disk.add(folder + "/late.txt") + disk.add(folder + "/sub", folder: true)
        events += disk.add(folder + "/sub/deep.txt") + disk.move(folder, to: moved)
        events += disk.add(moved + "/sub/after.txt")
        _ = index.apply(events, lister: disk)
        Self.expectRescan(index, disk)
        #expect(index.contains(path: moved + "/sub/after.txt") && !index.contains(path: folder))
    }

    @Test(arguments: [false, true])
    func theLastOfADeleteAndACreateOfOnePathWins(exists: Bool) {
        var disk = Self.start(.checkout)
        var index = disk.indexed()
        let path = Self.storm + "/d1"
        var events = disk.remove(path) + disk.add(path, folder: true) + disk.add(path + "/new.txt")
        if !exists { events += disk.remove(path) }
        _ = index.apply(events, lister: disk)
        Self.expectRescan(index, disk)
        #expect(index.contains(path: path + "/new.txt") == exists)
        #expect(!index.contains(path: path + "/f0.txt"))
    }

    @Test func eventsUnderAnExclusionListNothing() throws {
        var disk = Self.start(.flatFiles)
        _ = disk.add(Self.home + "/Archive", folder: true)
        var index = disk.indexed()
        let events = (0..<50).flatMap { disk.add(Self.home + "/Archive/f\($0).txt") }
        #expect(try Self.stats(index.apply(events, lister: disk)) == WalkStats())
        #expect(index.lastEventID == events.last?.id)
        Self.expectRescan(index, disk)
    }

    @Test(
        arguments: [FileEvent.Flags.userDropped, .kernelDropped, .idsWrapped, .rootChanged], [0, 200, 500])
    func aFlagThatNeedsAFullWalkSurvivesAMerge(flag: FileEvent.Flags, position: Int) {
        var disk = Self.start(.flatFiles)
        var index = disk.indexed()
        let (before, id) = (index.paths, index.lastEventID)
        var events = Self.run(.flatFiles, on: &disk)
        events.insert(disk.event(Self.home, flag), at: position)
        guard case .fullWalk = index.apply(events, lister: disk) else {
            Issue.record("\(flag) at \(position) was lost")
            return
        }
        #expect(index.paths == before && index.lastEventID == id)
    }

    @Test func aSubtreeScanOfAFolderFromTheSameBatchWalksThatFolderOnly() throws {
        var disk = Self.start(.checkout)
        var index = disk.indexed()
        let made = Self.storm + "/made"
        var events = disk.add(made, folder: true)
        _ = disk.add(made + "/sub", folder: true)
        _ = disk.add(made + "/sub/deep.txt")
        events = [disk.event(made, .mustScanSubDirs)] + events
        let stats = try Self.stats(index.apply(events, lister: disk))
        Self.expectRescan(index, disk)
        // The parent, the new folder and its subfolder. Not the 40 folders beside it.
        #expect(stats.directories == 3)
    }

    @Test(arguments: [false, true])
    func aSubtreeScanOfADeletedFolderLeavesTheFoldersBesideItAlone(parentFirst: Bool) throws {
        var disk = Self.start(.checkout)
        var index = disk.indexed()
        _ = disk.remove(Self.storm + "/d1")
        let scan = disk.event(Self.storm + "/d1", .mustScanSubDirs)
        let parent = disk.event(Self.storm)
        let stats = try Self.stats(index.apply(parentFirst ? [parent, scan] : [scan, parent], lister: disk))
        #expect(stats.directories == 1)
        Self.expectRescan(index, disk)
    }

    @Test(arguments: [false, true])
    func aSubtreeScanOfADeletedFolderWithoutItsParentLeavesTheFoldersBesideItAlone(known: Bool) throws {
        var disk = Self.start(.checkout)
        var index = disk.indexed()
        let path = Self.storm + (known ? "/d1" : "/brief")
        if known { _ = disk.remove(path) }
        let stats = try Self.stats(index.apply([disk.event(path, .mustScanSubDirs)], lister: disk))
        #expect(stats.directories == (known ? 0 : 1))
        Self.expectRescan(index, disk)
    }

    /// The other side of the case above: macOS lost the events below a folder that is still there.
    @Test(arguments: [false, true])
    func aSubtreeScanOfAFolderThatStaysWalksItAlsoWhenItsParentIsListed(parentFirst: Bool) {
        var disk = Self.start(.checkout)
        let deep = Self.storm + "/d1/x/y"
        for folder in ["/d1/x", "/d1/x/y"] { _ = disk.add(Self.storm + folder, folder: true) }
        var index = disk.indexed()
        _ = disk.add(deep + "/lost.txt")
        _ = disk.add(Self.storm + "/d1/z.txt")
        var events = [disk.event(Self.storm + "/d1", .mustScanSubDirs)]
        let parent = disk.add(Self.storm + "/beside.txt")
        events = parentFirst ? parent + events : events + parent
        _ = index.apply(events, lister: disk)
        #expect(index.contains(path: deep + "/lost.txt") && index.contains(path: Self.storm + "/beside.txt"))
        Self.expectRescan(index, disk)
    }

    @Test(arguments: [false, true])
    func aFolderThatIsDeletedAndMadeAgainInOneBatchIsWalked(parentFirst: Bool) {
        var disk = Self.start(.checkout)
        var index = disk.indexed()
        let path = Self.storm + "/d1"
        _ = disk.remove(path)
        for folder in ["", "/x", "/x/y"] { _ = disk.add(path + folder, folder: true) }
        _ = disk.add(path + "/x/y/new.txt")
        let (scan, parent) = (disk.event(path, .mustScanSubDirs), disk.event(Self.storm))
        _ = index.apply(parentFirst ? [parent, scan] : [scan, parent], lister: disk)
        #expect(index.contains(path: path + "/x/y/new.txt") && !index.contains(path: path + "/f0.txt"))
        Self.expectRescan(index, disk)
    }

    @Test func aSubtreeScanUnderAnExclusionListsNothing() throws {
        var disk = Self.start(.flatFiles)
        for folder in ["/Archive", "/Archive/old"] { _ = disk.add(Self.home + folder, folder: true) }
        var index = disk.indexed()
        _ = disk.add(Self.home + "/Archive/old/new.txt")
        let events = ["/Archive", "/Archive/old"].map { disk.event(Self.home + $0, .mustScanSubDirs) }
        #expect(try Self.stats(index.apply(events, lister: disk)) == WalkStats())
        Self.expectRescan(index, disk)
    }

    @Test func manySubtreeScansCostOneLookForEachPartOfAPath() {
        let scans = (0..<10_000).map { Self.storm + "/d\($0)" }
        let all = Set(scans)
        var looks = 0
        for path in scans {
            let inside = FileIndex.isInside(FileIndex.parent(of: path)) {
                looks += 1
                return all.contains($0)
            }
            #expect(!inside)
        }
        #expect(looks == 10_000 * 4)
        #expect(FileIndex.outermost(scans).count == 10_000)
    }

    @Test func onlyAFolderBelowAnotherScanIsLeftOut() {
        let scans = ["/u/a/x/y", "/u/a", "/u/a b", "/u/a/x", "/u/ab", "/u/a"]
        #expect(FileIndex.outermost(scans) == ["/u/a", "/u/a b", "/u/ab"])
    }

    @Test func aFolderWhoseFirstListingFailedIsListedAgain() {
        var disk = Self.start(.flatFiles)
        var index = disk.indexed()
        let events = Self.run(.flatFiles, on: &disk)
        let flaky = Flaky(disk: disk, path: Self.storm)
        _ = index.apply(events, lister: flaky)
        #expect(flaky.failures.wait(timeout: Flaky.past) == .timedOut)
        Self.expectRescan(index, disk)
    }

    @Test func theDeniedFoldersAreTheSameFarIntoALargeIndex() {
        var disk = Self.start(.flatFiles)
        for number in 0..<9000 { _ = disk.add(Self.home + "/f\(number).txt") }
        _ = disk.add(Self.home + "/z", folder: true)
        var index = disk.indexed()
        #expect(index.deniedFolders.isEmpty)
        let denied: Set<String> = [
            Self.home + "/Downloads", Self.home + "/Documents", Self.home + "/z",
        ]
        let events = denied.sorted().map { disk.event($0) }
        _ = index.apply(events, lister: Denying(disk: disk, denied: denied))
        #expect(index.deniedFolders.sorted() == [Self.home + "/Documents", Self.home + "/Downloads"])
        let gone = disk.remove(Self.home + "/Downloads")
        _ = index.apply(gone, lister: Denying(disk: disk, denied: denied))
        #expect(index.deniedFolders == [Self.home + "/Documents"])
    }

    @Test func theNamesOfALostFolderAreCountedAlsoWhenTheIndexCompacts() {
        let work = Self.home + "/Code/Work"
        let paths = (0...FileIndex.compactFloor).map { "Code/Work/f\($0).txt" }
        var index = FileIndex(scope: FileScope(home: Self.home))
        _ = index.walk(lister: MemoryLister(home: Self.home, paths))
        #expect(index.lost == 0 && index.count == paths.count + 2)
        let denying = MemoryLister(home: Self.home, paths, denied: [work])
        _ = index.apply([FileEvent(path: work, id: 1)], lister: denying)
        #expect(index.removed == 0)
        #expect(index.lost == paths.count)
    }

    @Test func randomStormsInRandomMergesEqualARescan() {
        for seed in 0..<Self.sequences { Self.random(UInt64(seed)) }
    }

    static let sequences = 300
    private static let names = ["a", "b", "c", "Archive", "node_modules", ".git", "x.app", "CACHEDIR.TAG"]

    private static func random(_ seed: UInt64) {
        var random = Seeded(state: seed)
        var disk = Disk()
        for name in ["a", "b", "Archive"] { _ = disk.add(home + "/" + name, folder: true) }
        for _ in 0..<random.next(30) { _ = change(&disk, &random) }
        var index = disk.indexed()
        var waiting: [FileEvent] = []
        for _ in 0..<(1 + random.next(80)) {
            waiting += random.next(4) == 0 ? lostChange(&disk, &random) : change(&disk, &random)
            guard random.next(12) == 0 else { continue }
            _ = index.apply(waiting, lister: disk)
            waiting = []
        }
        if random.next(4) == 0, let one = waiting.randomElement(using: &random) {
            // As macOS does when it runs out of room: one event for the folder in place of those under it.
            let top = String(one.path.dropLast())
            waiting.removeAll { $0.path.hasPrefix(one.path) }
            waiting.insert(disk.event(top, .mustScanSubDirs), at: random.next(waiting.count + 1))
        }
        switch index.apply(waiting, lister: disk) {
        case .applied: break
        case .fullWalk: _ = index.walk(lister: disk)
        }
        expectRescan(index, disk, "seed \(seed)")
    }

    /// Changes that macOS reports as one subtree event, because it lost the events below the folder.
    private static func lostChange(_ disk: inout Disk, _ random: inout Seeded) -> [FileEvent] {
        let inside = disk.paths.filter { $0 != home }
        guard !inside.isEmpty else { return [] }
        var folder = inside[random.next(inside.count)]
        var events: [FileEvent] = []
        let kind = random.next(4)
        if kind == 0 || kind == 1 { events = Array(disk.remove(folder).suffix(1)) }
        if kind == 2 { folder += "/new \(random.next(1 << 30))" }
        if kind == 1 || kind == 2 { events += disk.add(folder, folder: true) }
        if kind != 0 {
            for _ in 0..<(1 + random.next(6)) {
                let below = disk.paths.filter { $0 == folder || $0.hasPrefix(folder + "/") }
                let path = below[random.next(below.count)] + "/" + names[random.next(names.count)]
                _ = disk.has(path) ? disk.remove(path) : disk.add(path, folder: random.next(2) == 0)
            }
        }
        events.insert(disk.event(folder, .mustScanSubDirs), at: random.next(events.count + 1))
        return events
    }

    private static func change(_ disk: inout Disk, _ random: inout Seeded) -> [FileEvent] {
        let folder = disk.paths[random.next(disk.paths.count)]
        let path = folder + "/" + names[random.next(names.count)]
        switch random.next(10) {
        case 0..<4:
            return disk.has(path) ? disk.remove(path) + disk.add(path) : disk.add(path)
        case 4..<8 where !disk.has(path):
            return disk.add(path, folder: true)
        case 8 where folder != home:
            return disk.remove(folder)
        default:
            let parents = disk.paths.filter { $0 != folder && !$0.hasPrefix(folder + "/") }
            guard folder != home, let parent = parents.randomElement(using: &random) else { return [] }
            // A new name each time: a folder that leaves and comes back inside one batch keeps its time, and no
            // version of the index notices what changed below it.
            return disk.move(folder, to: parent + "/moved \(random.next(1 << 30))")
        }
    }
}

private struct Seeded: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func next(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
}

private struct Denying: DirectoryLister {
    let disk: Disk
    let denied: Set<String>

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        if denied.contains(path), disk.has(path) { throw .denied }
        return try disk.list(path)
    }
}

private struct Flaky: DirectoryLister {
    static let past = DispatchTime(uptimeNanoseconds: 1)

    let disk: Disk
    let path: String
    let failures = DispatchSemaphore(value: 0)

    init(disk: Disk, path: String) {
        (self.disk, self.path) = (disk, path)
        failures.signal()
    }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        if path == self.path, failures.wait(timeout: Self.past) == .success { throw .failed(5) }
        return try disk.list(path)
    }
}
