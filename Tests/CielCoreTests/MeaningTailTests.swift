import CielCore
import Foundation
import Testing

@Suite("Meaning index tail")
struct MeaningTailTests {
    static let model = "test"

    static func vector(_ seed: Int) -> [Float] {
        (0..<MeaningSearch.dimensions).map { Float((seed &* 31 &+ $0 &* 7) % 201) - 100 }
    }

    static func load(_ data: Data) throws -> MeaningIndex {
        try MeaningIndex(decoding: data, model: model, dropsTornTail: true)
    }

    /// A file of three rows, and the states and records of four changes after it.
    static func changed() throws -> (base: Data, tail: Data, states: [MeaningIndex], ends: [Int]) {
        var index = MeaningIndex(model: model)
        for (row, path) in ["/a", "/b é", "/c"].enumerated() { index.insert(path, vector: vector(row)) }
        let base = index.encoded()
        index = try load(base)
        var (tail, states, ends) = (Data(), [index], [base.count])
        let changes: [(inout MeaningIndex) -> Void] = [
            { $0.insert("/new name.pdf", vector: vector(9)) }, { $0.remove("/b é") },
            { $0.insert("/a", vector: vector(12)) }, { $0.keep { $0 != "/new name.pdf" } },
        ]
        for change in changes {
            change(&index)
            let record = index.takeTail(for: base.count + tail.count)
            tail += try #require(record)
            states.append(index)
            ends.append(base.count + tail.count)
        }
        return (base, tail, states, ends)
    }

    /// The state that a file with only the first `kept` whole records loads as. With bytes left over and no whole
    /// record, the last row could be the damaged part, so it is read again too.
    static func loaded(_ states: [MeaningIndex], kept: Int, isWhole: Bool) -> MeaningIndex {
        var state = states[kept]
        if kept == 0, !isWhole { state.remove("/c") }
        return state
    }

    @Test func eachChangeAddsOnlyItsOwnRecord() throws {
        let (base, _, states, ends) = try Self.changed()
        let row = 4 + 4 + MeaningSearch.dimensions + 8
        #expect(
            zip(ends, ends.dropFirst()).map { $1 - $0 } == [
                row + "/new name.pdf".utf8.count, 4 + "/b é".utf8.count + 8, row + 2, 4 + 13 + 8,
            ])
        #expect(states.last?.paths == ["/a", "/c"])
        #expect(base.count > ends[1] - ends[0])
    }

    @Test func aCutAtEachByteOfAnAppendLosesTheChangesFromThereAndAtMostOneRow() throws {
        let (base, tail, states, ends) = try Self.changed()
        let whole = base + tail
        for cut in base.count...whole.count {
            let kept = try #require(ends.lastIndex { $0 <= cut })
            for data in [whole.prefix(cut), whole.prefix(cut) + Data(count: whole.count - cut)] {
                var index = try Self.load(Data(data))
                let isWhole = data.count == ends[kept]
                #expect(index == Self.loaded(states, kept: kept, isWhole: isWhole), "cut at \(cut)")
                let strict = try? MeaningIndex(decoding: Data(data), model: Self.model)
                #expect(strict == (isWhole ? index : nil), "cut at \(cut)")
                let takesAppends = index.takeTail(for: data.count) != nil
                #expect(takesAppends == isWhole, "cut at \(cut)")
            }
        }
    }

    @Test func aChangedByteInAnAppendLosesTheChangesFromThereAndAtMostOneRow() throws {
        let (base, tail, states, ends) = try Self.changed()
        for at in base.count..<base.count + tail.count {
            for flip in [UInt8(0x01), 0x80, 0xFF] {
                var data = base + tail
                data[at] ^= flip
                let kept = try #require(ends.lastIndex { $0 <= at })
                #expect(
                    try Self.load(data) == Self.loaded(states, kept: kept, isWhole: false), "byte \(at)")
            }
        }
    }

    /// The rows have no checksum. A changed bit that moves the end of the rows is refused by a reader that takes no
    /// records, and it must never pass for a torn append with a wrong last row.
    @Test(arguments: [false, true])
    func aChangedBitThatMovesTheEndOfTheRowsGivesNoWrongRow(hasRecords: Bool) throws {
        var index = MeaningIndex(model: Self.model)
        for (row, path) in ["/a", "/notes/report10"].enumerated() {
            index.insert(path, vector: Self.vector(row))
        }
        let base = index.encoded()
        index = try Self.load(base)
        let front = index
        index.insert("/new", vector: Self.vector(9))
        let taken = index.takeTail(for: base.count)
        let tail = try #require(taken)
        let states = [front, index]
        var accepted = 0
        for at in base.indices {
            for bit in 0..<8 {
                var data = base
                data[at] ^= 1 << bit
                guard (try? MeaningIndex(decoding: data, model: Self.model)) == nil,
                    let index = try? Self.load(hasRecords ? data + tail : data)
                else { continue }
                accepted += 1
                let isRight = states.contains { state in
                    var state = state
                    state.keep(where: index.contains)
                    return state == index
                }
                #expect(isRight, "byte \(at) bit \(bit)")
            }
        }
        #expect(accepted > 0)
    }

    @Test func aCutInTheRowsBeforeTheAppendsRebuildsTheIndex() throws {
        let (base, _, _, _) = try Self.changed()
        for cut in 0..<base.count {
            #expect(throws: MeaningIndex.FormatError.self) { try Self.load(base.prefix(cut)) }
        }
        #expect(throws: MeaningIndex.FormatError.header) {
            try MeaningIndex(decoding: base, model: "other", dropsTornTail: true)
        }
    }

    @Test func aFileOfTheFormatBeforeAppendsLoadsAndTakesThem() throws {
        var file = Data("XMIC".utf8)
        func put(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) } }
        for value in [1, UInt32(MeaningSearch.dimensions), 4, 1] { put(value) }
        file += Data("test".utf8)
        put(2)
        file += Data("/a".utf8)
        put(Float(0.5).bitPattern)
        file += Data((0..<MeaningSearch.dimensions).map { UInt8($0 % 100) })
        var index = try Self.load(file)
        #expect(index.paths == ["/a"] && index.encoded() == file)
        index.insert("/b", vector: Self.vector(1))
        let taken = index.takeTail(for: file.count)
        let tail = try #require(taken)
        #expect(try Self.load(file + tail) == index)
    }

    @Test func anIndexWithNoFileOrAFailedWholeSaveNeedsAWholeFile() throws {
        var index = MeaningIndex(model: Self.model)
        index.insert("/a", vector: Self.vector(1))
        let first = index.takeTail(for: 0)
        index.putBack(nil)
        index.insert("/b", vector: Self.vector(2))
        let again = index.takeTail(for: 0)
        #expect(first == nil && again == nil)
        let file = index.encoded()
        index.insert("/c", vector: Self.vector(3))
        let taken = index.takeTail(for: file.count)
        index.remove("/a")
        index.putBack(taken)
        let tail = index.takeTail(for: file.count)
        let (failed, saved) = (try #require(taken), try #require(tail))
        #expect(saved.starts(with: failed) && saved.count > failed.count)
        #expect(try Self.load(file + saved) == index)
        let rest = index.takeTail(for: file.count + saved.count)
        #expect(rest == Data())
    }

    @Test func aNameInAnotherUnicodeFormRemovesTheRowFromTheFile() throws {
        var index = MeaningIndex(model: Self.model)
        index.insert("/caf\u{E9}", vector: Self.vector(1))
        let file = index.encoded()
        index = try Self.load(file)
        index.remove("/cafe\u{301}")
        let taken = index.takeTail(for: file.count)
        let tail = try #require(taken)
        #expect(try Self.load(file + tail).paths.isEmpty && index.count == 0)
    }

    /// The limit is the size of a whole file and 1 MB, so it has to follow the length of a path that a row moved to.
    @Test func aMovedRowMovesTheLimitOfTheFileByTheChangeOfItsPath() throws {
        func files(_ path: String) -> FileIndex {
            var files = FileIndex(scope: FileScope(home: "/h"))
            _ = files.walk(lister: MemoryLister(home: "/h", [path]))
            return files
        }
        var index = MeaningIndex(model: Self.model)
        for path in files("1/p/q/taxes.pdf").paths { index.insert(path, vector: Self.vector(1)) }
        index = try Self.load(index.encoded())
        _ = MeaningBacklog(comparing: files("a longer name/p/q/taxes.pdf"), with: &index)
        #expect(index.reused > 0)
        var (inside, outside, probe) = (index, index, index)
        let tail = probe.takeTail(for: 0)
        let limit = index.encoded().count + (1 << 20) - (try #require(tail)).count
        let (fits, exceeds) = (inside.takeTail(for: limit), outside.takeTail(for: limit + 1))
        #expect(fits == tail && exceeds == nil)
    }

    @Test func recordsOfRemovedNamesNeverFillMoreThanTheFloorOrAQuarterOfTheFile() throws {
        var index = MeaningIndex(model: Self.model)
        for row in 0..<200 { index.insert("/kept/\(row)", vector: Self.vector(row)) }
        var file = index.encoded()
        index = try Self.load(file)
        var (wholes, most) = (0, 0)
        for round in 0..<120 {
            for item in 0..<100 { index.insert("/churn/\(round)/\(item)", vector: Self.vector(item)) }
            for item in 0..<100 { index.remove("/churn/\(round)/\(item)") }
            if let tail = index.takeTail(for: file.count) {
                file += tail
            } else {
                file = index.encoded()
                wholes += 1
            }
            most = max(most, file.count)
        }
        #expect(wholes == 3 && most <= index.encoded().count + 1 << 20)
        #expect(try Self.load(file) == index && index.count == 200)
    }
}
