import CielCore
import Foundation
import Testing

/// The bytes here are written by hand, so they also hold a writer of records to the format that this reader knows.
@Suite("Meaning index records")
struct MeaningRecordTests {
    static let model = "test"
    static let removedB = Data(
        [0x02, 0, 0, 0x80, 0x2F, 0x62] + [0x47, 0x3C, 0x3C, 0x6E, 0xBA, 0x6C, 0x98, 0x64])

    static func word(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    static func code(_ seed: Int) -> Data {
        Data((0..<MeaningSearch.dimensions).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ seed) })
    }

    /// The path, the scale and the vector of one row, as at the front of the file and in a record.
    static func row(_ path: String, _ seed: Int) -> Data {
        word(UInt32(path.utf8.count)) + Data(path.utf8) + word(Float(0.25).bitPattern) + code(seed)
    }

    static func front(_ rows: [(String, Int)]) -> Data {
        var data = Data("XMIC".utf8)
        for value in [1, MeaningSearch.dimensions, model.utf8.count, rows.count] {
            data += word(UInt32(value))
        }
        data += Data(model.utf8)
        for (path, seed) in rows { data += row(path, seed) }
        return data
    }

    static func load(_ data: Data) throws -> MeaningIndex {
        try MeaningIndex(decoding: data, model: model, dropsTornTail: true)
    }

    /// A new name, a removed one and a new vector for a name, each with the checksum of its record.
    static let records: [Data] = [
        row("/new", 0) + Data([0x83, 0xE2, 0x4C, 0x53, 0xA6, 0xBF, 0x1F, 0x92]), removedB,
        row("/a", 9) + Data([0xC1, 0x0F, 0xBD, 0x40, 0x61, 0x8C, 0x62, 0x1A]),
    ]
    static let base = front([("/a", 1), ("/b", 2), ("/notes/report10", 3)])
    /// What the file says after each record.
    static let states: [[(String, Int)]] = [
        [("/a", 1), ("/b", 2), ("/notes/report10", 3)],
        [("/a", 1), ("/b", 2), ("/notes/report10", 3), ("/new", 0)],
        [("/a", 1), ("/notes/report10", 3), ("/new", 0)],
        [("/a", 9), ("/notes/report10", 3), ("/new", 0)],
    ]

    @Test func aFileWithoutRecordsGivesTheSameRowsByteForByte() throws {
        #expect(try Self.load(Self.base).encoded() == Self.base)
        #expect(try MeaningIndex(decoding: Self.base, model: Self.model).encoded() == Self.base)
    }

    @Test func eachRecordChangesTheRowsBeforeIt() throws {
        var file = Self.base
        for (record, state) in zip(Self.records, Self.states.dropFirst()) {
            file += record
            #expect(try Self.load(file).encoded() == Self.front(state))
        }
    }

    @Test func aCutOrAChangedByteInTheRecordsLosesTheRecordsFromThereAndAtMostOneRow() throws {
        let whole = Self.records.reduce(Self.base, +)
        var ends = [Self.base.count]
        for record in Self.records { ends.append(ends[ends.count - 1] + record.count) }
        for at in Self.base.count..<whole.count {
            let kept = try #require(ends.lastIndex { $0 <= at })
            var changed = whole
            changed[at] ^= 0x01
            var files = [changed]
            if at > ends[kept] { files.append(whole.prefix(at)) }
            let rows = kept == 0 ? Self.states[0].dropLast() : Self.states[kept]
            for file in files {
                #expect(try Self.load(file).encoded() == Self.front(Array(rows)), "byte \(at)")
                #expect(throws: MeaningIndex.FormatError.truncated) {
                    try MeaningIndex(decoding: file, model: Self.model)
                }
            }
        }
    }

    /// The rows have no checksum, so a changed length in the last one must not pass for half a record.
    @Test(arguments: [false, true])
    func aChangedLengthInTheLastRowGivesNoWrongRow(hasRecords: Bool) throws {
        let at = Self.base.count - Self.row("/notes/report10", 3).count
        var accepted = 0
        for bit in 0..<32 {
            var file = Self.base
            file[at + bit / 8] ^= 1 << (bit % 8)
            if hasRecords { file += Self.records.reduce(Data(), +) }
            guard let index = try? Self.load(file) else { continue }
            accepted += 1
            #expect(index.encoded() == Self.front(Array(Self.states[0].dropLast())), "bit \(bit)")
        }
        #expect(accepted > 0)
    }

    @Test func aCutInTheRowsRefusesTheFile() {
        for cut in 0..<Self.base.count {
            #expect(throws: MeaningIndex.FormatError.self) { try Self.load(Self.base.prefix(cut)) }
        }
    }
}
