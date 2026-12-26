import CielCore
import Foundation
import Testing

@Suite("Meaning backlog")
struct MeaningBacklogTests {
    static let home = "/Users/ana"

    struct Dice {
        var state: UInt64
        mutating func roll(_ sides: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % sides
        }
    }

    /// A plain version of the pass over every path. It keeps the text that the model read for each row.
    struct EveryPath {
        var rows: [(path: String, text: String)] = []

        mutating func pending(_ files: FileIndex) -> [String] {
            let paths = files.paths
            var waiting: [String] = []
            for path in paths where !rows.contains(where: { $0.path == path }) {
                let text = MeaningSearch.document(path: path)
                if let row = rows.firstIndex(where: { $0.text == text && !paths.contains($0.path) }) {
                    rows[row].path = path
                } else {
                    waiting.append(path)
                }
            }
            rows.removeAll { !paths.contains($0.path) }
            return waiting
        }

        var index: MeaningIndex {
            var index = MeaningIndex(model: "test")
            for row in rows { index.insert(row.path, vector: vector(row.path)) }
            return index
        }
    }

    static func lister(_ paths: Set<String>) -> MemoryLister { MemoryLister(home: home, paths.sorted()) }

    static func walked(_ paths: Set<String>, excluding exclusions: [String] = []) -> FileIndex {
        var files = FileIndex(scope: FileScope(home: home, exclusions: exclusions.map { home + "/" + $0 }))
        _ = files.walk(lister: lister(paths))
        return files
    }

    static func apply(_ paths: Set<String>, at folder: String, to files: inout FileIndex) {
        let event = FileEvent(path: home + "/" + folder, id: files.lastEventID + 1)
        _ = files.apply([event], lister: lister(paths))
    }

    /// What the model gives for the text of `path`: each byte of the text changes it.
    static func vector(_ path: String) -> [Float] {
        let text = MeaningSearch.document(path: path).utf8
        let sum = text.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xFFFF_FFFF }
        return (0..<MeaningSearch.dimensions).map { Float((sum &* ($0 + 3)) % 251) - 125 }
    }

    /// The files that a move from `before` to `after` leaves to the model, on the fast pass or on the full one.
    static func left(
        _ before: Set<String>, _ after: Set<String>, at folders: [String] = [""], full: Bool
    ) throws -> (index: MeaningIndex, backlog: MeaningBacklog) {
        var files = walked(before)
        var indexes = [MeaningIndex(model: "test")]
        var backlog = MeaningBacklog(comparing: files, with: &indexes[0])
        read(.max, &backlog, &indexes)
        for folder in folders { apply(after, at: folder, to: &files) }
        if full {
            backlog = MeaningBacklog(comparing: files, with: &indexes[0])
        } else {
            let change = try #require(backlog.change(to: files))
            backlog = try #require(MeaningBacklog(change, to: &indexes[0]))
        }
        #expect(indexes[0].paths.allSatisfy(files.lists(path:)))
        #expect(Set(indexes[0].paths).isDisjoint(with: backlog.next(.max)))
        #expect(indexes[0].count + backlog.next(.max).count == files.paths.count)
        #expect(indexes[0] == relearned(indexes[0]))
        return (indexes[0], backlog)
    }

    /// The same rows when the model reads each path again.
    static func relearned(_ index: MeaningIndex) -> MeaningIndex {
        var again = MeaningIndex(model: "test")
        for path in index.paths { again.insert(path, vector: vector(path)) }
        return again
    }

    static func names(_ backlog: MeaningBacklog) -> Set<String> {
        Set(backlog.next(.max).map { String($0.dropFirst(home.count + 1)) })
    }

    static func read(_ count: Int, _ backlog: inout MeaningBacklog, _ indexes: inout [MeaningIndex]) {
        let batch = backlog.next(count)
        for path in batch {
            for row in indexes.indices { indexes[row].insert(path, vector: vector(path)) }
        }
        backlog.drop(batch.count)
    }

    static func filled(_ files: FileIndex) -> (MeaningIndex, MeaningBacklog) {
        var indexes = [MeaningIndex(model: "test")]
        var backlog = MeaningBacklog(comparing: files, with: &indexes[0])
        read(.max, &backlog, &indexes)
        return (indexes[0], backlog)
    }

    /// Changes `paths` once and returns the folder that a file event would name.
    static func change(_ paths: inout Set<String>, _ dice: inout Dice, _ step: Int) -> String {
        let folders = Set(
            paths.flatMap { path in
                let parts = path.split(separator: "/").dropLast()
                return parts.indices.map { parts[...$0].joined(separator: "/") }
            }
        ).sorted()
        let folder = folders.isEmpty ? "" : folders[dice.roll(folders.count)]
        let parent = { (path: String) in path.split(separator: "/").dropLast().joined(separator: "/") }
        let file = paths.isEmpty ? "" : paths.sorted()[dice.roll(paths.count)]
        func move(_ from: String, to: String) {
            for path in paths where path.hasPrefix(from + "/") {
                paths.remove(path)
                paths.insert(to + path.dropFirst(from.count))
            }
        }
        switch dice.roll(9) {
        case 0, 1: paths.insert((folder.isEmpty ? "" : folder + "/") + "new \(step).txt")
        case 2:
            for item in 0..<4 { paths.insert("made \(step)/in \(item % 2)/file \(item).txt") }
            return ""
        case 3, 4:
            paths.remove(file)
            return parent(file)
        case 5:
            paths.remove(file)
            paths.insert((parent(file).isEmpty ? "" : parent(file) + "/") + "renamed \(step).txt")
            return parent(file)
        case 6:
            paths = paths.filter { !$0.hasPrefix(folder + "/") }
            return parent(folder)
        case 7:
            move(folder, to: "moved \(step)" + (dice.roll(2) == 0 ? "" : "/" + folder))
            return dice.roll(2) == 0 ? "" : parent(folder)
        default:
            guard !folder.isEmpty else { return "" }
            let tag = folder + "/CACHEDIR.TAG"
            if paths.remove(tag) == nil { paths.insert(tag) }
        }
        return folder
    }

    @Test(arguments: 0..<12)
    func randomChangesGiveTheRowsAndTheOrderOfAPassOverEveryPath(seed: Int) {
        var dice = Dice(state: UInt64(seed) &* 7919 &+ 1)
        var paths = Set((0..<60).map { "d\($0 % 5)/e\($0 % 3)/f/g\($0 % 2)/file \($0).txt" })
        var files = Self.walked(paths)
        var every = EveryPath()
        var index = MeaningIndex(model: "test")
        var backlog = MeaningBacklog(comparing: files, with: &index)
        var (followed, compared) = (0, 0)
        for step in 0..<80 {
            for _ in 0...dice.roll(3) {
                if dice.roll(25) == 0 {
                    files = Self.walked(paths, excluding: dice.roll(2) == 0 ? ["d1"] : [])
                } else {
                    let folder = Self.change(&paths, &dice, step * 10)
                    Self.apply(paths, at: folder, to: &files)
                    if !folder.isEmpty { Self.apply(paths, at: "", to: &files) }
                }
            }
            if let change = backlog.change(to: files), let next = MeaningBacklog(change, to: &index) {
                backlog = next
                followed += 1
            } else {
                backlog = MeaningBacklog(comparing: files, with: &index)
                compared += 1
            }
            let pending = every.pending(files)
            #expect(backlog.next(.max) == pending)
            #expect(backlog.listed == files.paths.count)
            #expect(index.paths == every.rows.map(\.path) && index == every.index)
            var indexes = [index]
            let count = dice.roll(3) == 0 ? pending.count : dice.roll(6)
            Self.read(count, &backlog, &indexes)
            index = indexes[0]
            every.rows += pending.prefix(count).map { ($0, MeaningSearch.document(path: $0)) }
        }
        #expect(index.reused > 5)
        #expect(followed > 40 && compared > 0)
    }

    @Test func oneNewOneRemovedAndOneRenamedFileNeedNoPassOverEveryPath() throws {
        var paths: Set = ["a/old.txt", "a/kept.txt", "b/gone.txt"]
        var files = Self.walked(paths)
        var (index, backlog) = Self.filled(files)
        paths.formUnion(["a/new.txt", "a/after.txt"])
        paths.subtract(["b/gone.txt", "a/old.txt"])
        for folder in ["a", "b"] { Self.apply(paths, at: folder, to: &files) }
        let change = try #require(backlog.change(to: files))
        backlog = try #require(MeaningBacklog(change, to: &index))
        #expect(Set(backlog.next(.max)) == [Self.home + "/a/new.txt", Self.home + "/a/after.txt"])
        #expect(Set(index.paths) == Set(["a", "a/kept.txt"].map { Self.home + "/" + $0 }))
    }

    @Test func aWaitingFileThatGoesOrMovesLeavesTheBacklogWithoutAFullPass() throws {
        var files = Self.walked(["a/one.txt", "a/three.txt", "a/two.txt"])
        var index = MeaningIndex(model: "test")
        var backlog = MeaningBacklog(comparing: files, with: &index)
        Self.apply(["a/one.txt", "a/four.txt"], at: "a", to: &files)
        let change = try #require(backlog.change(to: files))
        backlog = try #require(MeaningBacklog(change, to: &index))
        #expect(backlog.next(.max) == ["a", "a/one.txt", "a/four.txt"].map { Self.home + "/" + $0 })
        #expect(backlog.next(1) == [Self.home + "/a"] && backlog.next(.max) == files.paths)
    }

    @Test func aFileThatCameAndWentBetweenTwoPassesOrCameBackChangesNothing() throws {
        let paths: Set = ["a/kept.txt", "a/other.txt"]
        var files = Self.walked(paths)
        var (index, backlog) = Self.filled(files)
        let rows = index
        for step in [paths.union(["a/brief.txt"]), paths, ["a/other.txt"], paths] {
            Self.apply(step, at: "a", to: &files)
        }
        let change = try #require(backlog.change(to: files))
        backlog = try #require(MeaningBacklog(change, to: &index))
        #expect(backlog.isEmpty && index == rows)
    }

    @Test func anIndexThatIsNoLaterVersionNeedsAFullPass() throws {
        let paths: Set = ["a/one.txt"]
        let start = Self.walked(paths)
        var (first, second) = (start, start)
        Self.apply(paths.union(["a/first.txt"]), at: "a", to: &first)
        Self.apply(paths.union(["a/other.txt"]), at: "a", to: &second)
        let (_, atStart) = Self.filled(start)
        let (_, atFirst) = Self.filled(first)
        #expect(atStart.change(to: first) != nil && atStart.change(to: second) != nil)
        #expect(atFirst.change(to: second) == nil)
        #expect(atFirst.change(to: start) == nil)
        #expect(atStart.change(to: Self.walked(paths)) == nil)
        #expect(try atStart.change(to: FileIndex(decoding: start.encoded(), scope: start.scope)) == nil)
        #expect(MeaningBacklog().change(to: start) == nil)
    }

    @Test(arguments: [false, true])
    func aRenamedFolderLeavesOnlyTheNamesNearItToTheModel(full: Bool) throws {
        let inside = ["a.txt", "one/b.txt", "one/two/c.txt", "one/two/three/d.txt"]
        let (index, backlog) = try Self.left(
            Set(inside.map { "Old/" + $0 } + ["other.txt"]), Set(inside.map { "New/" + $0 } + ["other.txt"]),
            full: full)
        // The text holds the last two folders, so the new name is in the text of what is one or two levels down.
        #expect(Self.names(backlog) == ["New", "New/a.txt", "New/one", "New/one/b.txt", "New/one/two"])
        #expect(index.reused == 3 && index.contains(Self.home + "/New/one/two/c.txt"))
    }

    @Test(arguments: [false, true])
    func aFolderMovedDeeperKeepsEveryNameWithTheSameTwoFolders(full: Bool) throws {
        let (_, backlog) = try Self.left(
            ["Work/one/a.txt", "Work/one/two/b.txt", "Docs/x/y.txt"],
            ["Docs/x/Work/one/a.txt", "Docs/x/Work/one/two/b.txt", "Docs/x/y.txt"], at: ["", "Docs/x"],
            full: full)
        #expect(Self.names(backlog) == ["Docs/x/Work", "Docs/x/Work/one"])
    }

    @Test(arguments: [false, true])
    func aRowOfAFileThatStaysIsNotTakenAndOneRowServesOneFile(full: Bool) throws {
        let (index, backlog) = try Self.left(
            ["1/p/q/same.txt", "2/p/q/same.txt"], ["1/p/q/same.txt", "3/p/q/same.txt", "4/p/q/same.txt"],
            full: full)
        let left = Self.names(backlog)
        #expect(left.isSuperset(of: ["3", "4"]) && index.contains(Self.home + "/1/p/q/same.txt"))
        // The file with the lowest node gets the row, so both passes choose the same one.
        #expect(left.intersection(["3/p/q/same.txt", "4/p/q/same.txt"]) == ["4/p/q/same.txt"])
    }

    @Test(arguments: [false, true])
    func twoFilesWithOneTextThatMoveEachKeepARow(full: Bool) throws {
        let (index, backlog) = try Self.left(
            ["1/p/q/same.txt", "2/p/q/same.txt"], ["3/p/q/same.txt", "4/p/q/same.txt"], full: full)
        #expect(Self.names(backlog) == ["3", "3/p", "3/p/q", "4", "4/p", "4/p/q"])
        #expect(index.reused == 2)
    }

    @Test(arguments: [false, true])
    func aNameInAnotherUnicodeFormIsAnotherText(full: Bool) throws {
        let (composed, decomposed) = ("caf\u{E9}.txt", "cafe\u{301}.txt")
        let (index, backlog) = try Self.left(
            ["1/p/q/\(composed)", "1/p/q/tea.txt"], ["2/p/q/\(decomposed)", "2/p/q/tea.txt"], full: full)
        let left = backlog.next(.max).map { Array($0.utf8) }
        #expect(left.contains(Array((Self.home + "/2/p/q/" + decomposed).utf8)))
        #expect(index.contains(Self.home + "/2/p/q/tea.txt"))
    }

    @Test(arguments: [false, true])
    func aRowWhoseFileChangedItsUnicodeFormInPlaceIsReadAgainAfterAMove(full: Bool) throws {
        let (composed, decomposed) = ("caf\u{E9}.txt", "cafe\u{301}.txt")
        var (index, _) = Self.filled(Self.walked(["1/p/q/\(composed)", "1/p/q/tea.txt"]))
        var files = Self.walked(["1/p/q/\(decomposed)", "1/p/q/tea.txt"])
        var backlog = MeaningBacklog(comparing: files, with: &index)
        #expect(backlog.isEmpty)
        Self.apply(["2/p/q/\(decomposed)", "2/p/q/tea.txt"], at: "", to: &files)
        if full {
            backlog = MeaningBacklog(comparing: files, with: &index)
        } else {
            let change = try #require(backlog.change(to: files))
            backlog = try #require(MeaningBacklog(change, to: &index))
        }
        #expect(backlog.next(.max).contains(Self.home + "/2/p/q/" + decomposed))
        #expect(index.reused == 1 && index == Self.relearned(index))
    }

    @Test(arguments: [false, true])
    func aFileThatStillWaitsTakesTheRowOfAPathThatGoesLater(full: Bool) throws {
        var files = Self.walked(["1/p/q/a.txt", "1/p/q/b.txt"])
        var (index, backlog) = Self.filled(files)
        for after in [
            ["1/p/q/a.txt", "1/p/q/b.txt", "2/p/q/a.txt", "2/p/q/b.txt"], ["2/p/q/a.txt", "2/p/q/b.txt"],
        ] {
            Self.apply(Set(after), at: "", to: &files)
            if full {
                backlog = MeaningBacklog(comparing: files, with: &index)
            } else {
                let change = try #require(backlog.change(to: files))
                backlog = try #require(MeaningBacklog(change, to: &index))
            }
        }
        #expect(backlog.next(.max) == ["2", "2/p", "2/p/q"].map { Self.home + "/" + $0 })
        #expect(index.reused == 2 && index == Self.relearned(index))
    }

    @Test(arguments: [false, true])
    func afterThePathsGoTheirRowsAreGoneSoALaterAddIsReadAgain(full: Bool) throws {
        var files = Self.walked(["1/p/q/a.txt", "b.txt"])
        var (index, backlog) = Self.filled(files)
        for after in [["b.txt"], ["2/p/q/a.txt", "b.txt"]] {
            Self.apply(Set(after), at: "", to: &files)
            if full {
                backlog = MeaningBacklog(comparing: files, with: &index)
            } else {
                let change = try #require(backlog.change(to: files))
                backlog = try #require(MeaningBacklog(change, to: &index))
            }
        }
        #expect(Self.names(backlog) == ["2", "2/p", "2/p/q", "2/p/q/a.txt"])
        #expect(index.reused == 0 && index.paths == [Self.home + "/b.txt"])
    }

    @Test func aFolderMovedOutOfTheScopeLeavesNoRows() throws {
        let before: Set = ["Work/one/two/a.txt", "Private/b.txt"]
        var files = Self.walked(before, excluding: ["Private"])
        var (index, backlog) = Self.filled(files)
        Self.apply(["Private/Work/one/two/a.txt", "Private/b.txt"], at: "", to: &files)
        let change = try #require(backlog.change(to: files))
        backlog = try #require(MeaningBacklog(change, to: &index))
        #expect(backlog.isEmpty && index.count == 0 && index.reused == 0 && files.paths.isEmpty)
    }

    @Test func aCompactionOrTooManyMovesNeedsAFullPass() throws {
        let many = Set((0..<1100).map { "a/\($0).txt" })
        var files = Self.walked(many)
        let (_, full) = Self.filled(files)
        Self.apply([], at: "", to: &files)
        #expect(files.paths.isEmpty && full.change(to: files) == nil)

        files = Self.walked(many)
        var level: FileIndex?
        _ = files.walk(lister: Self.lister(["a/new.txt"]), under: Self.home + "/a") { level = $0 }
        let (_, before) = Self.filled(try #require(level))
        #expect(level?.paths == files.paths && before.change(to: files) == nil)

        files = Self.walked(["a/one.txt"])
        let (_, small) = Self.filled(files)
        Self.apply(Set((0..<8200).map { "a/\($0).txt" }), at: "a", to: &files)
        #expect(small.change(to: files) == nil)
        let (_, after) = Self.filled(files)
        Self.apply(Set((0..<8201).map { "a/\($0).txt" }), at: "a", to: &files)
        #expect(after.change(to: files) != nil)
    }

    @Test func rowsThatDoNotAddUpNeedAFullPass() throws {
        var paths: Set = ["a/one.txt", "a/two.txt"]
        var files = Self.walked(paths)
        var index = MeaningIndex(model: "test")
        var backlog = MeaningBacklog(comparing: files, with: &index)
        for path in backlog.next(2) { index.insert(path, vector: Self.vector(path)) }
        backlog.drop(3)
        #expect(backlog.isEmpty)
        paths.insert("a/three.txt")
        Self.apply(paths, at: "a", to: &files)
        let change = try #require(backlog.change(to: files))
        #expect(MeaningBacklog(change, to: &index) == nil)
        #expect(MeaningBacklog(comparing: files, with: &index).next(.max).count == 2)
    }

    @Test func tooManyGapsNeedAFullPassThatClosesThem() throws {
        var files = Self.walked(["a/one.txt", "a/two.txt"])
        var (index, backlog) = Self.filled(files)
        #expect(index.hasRoom(removing: 1024) && !index.hasRoom(removing: 1025))
        for row in 0..<1024 {
            index.insert("/gone/\(row)", vector: Self.vector("\(row)"))
            index.remove("/gone/\(row)")
        }
        Self.apply(["a/one.txt"], at: "a", to: &files)
        let change = try #require(backlog.change(to: files))
        #expect(MeaningBacklog(change, to: &index) == nil)
        backlog = MeaningBacklog(comparing: files, with: &index)
        #expect(backlog.isEmpty && !index.hasGaps && Set(index.paths) == Set(files.paths))
    }

    @Test func aRemovedRowLeavesTheOthersInOrderAndOutOfSearchAndTheFile() async throws {
        var (index, kept) = (MeaningIndex(model: "test"), MeaningIndex(model: "test"))
        var same = [Float](repeating: 0, count: MeaningSearch.dimensions)
        same[0] = 1
        for name in ["/a", "/b", "/c", "/d"] { index.insert(name, vector: same) }
        for name in ["/a", "/c", "/d"] { kept.insert(name, vector: same) }
        index.remove("/b")
        index.remove("/missing")
        #expect(index.hasGaps && index.count == 3 && !index.contains("/b"))
        #expect(index.paths == ["/a", "/c", "/d"] && index == kept)
        #expect(await index.nearest(to: same, limit: 9).map(\.path) == ["/a", "/c", "/d"])
        #expect(await index.nearest(to: same.map { -$0 }, limit: 9).map(\.path) == ["/a", "/c", "/d"])
        #expect(index.encoded() == kept.encoded())
        index.insert("/b", vector: same)
        #expect(index.paths == ["/a", "/c", "/d", "/b"])
        index.keep { $0 != "/a" }
        #expect(!index.hasGaps && index.paths == ["/c", "/d", "/b"] && index.contains("/b"))
        for name in index.paths { index.remove(name) }
        #expect(await index.nearest(to: same, limit: 9).isEmpty)
    }
}
