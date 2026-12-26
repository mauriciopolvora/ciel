import CielCore
import Foundation
import Testing

@Suite("File index coding")
struct FileIndexCodingTests {
    static let home = "/Users/ana"
    static let scope = FileScope(home: home, protected: [home + "/Documents"])
    static let paths = [
        "Documents/Tax 2026.pdf", "code/site/README.md", "code/site/Ünïcode Notes.txt", "a/b/c/",
    ]

    static func sample() -> FileIndex {
        var index = FileIndex(scope: scope)
        _ = index.walk(
            lister: MemoryLister(home: home, paths + ["gone/x.txt"], mtimes: ["code/site/README.md": 50]))
        _ = index.reconcile(directory: home, lister: MemoryLister(home: home, paths))
        index.lastEventID = 42
        index.deviceUUID = "8A1C-F00D"
        return index
    }

    @Test func anIndexWithTombstonesRoundTrips() throws {
        let index = Self.sample()
        let decoded = try FileIndex(decoding: index.encoded(), scope: Self.scope)
        #expect(decoded.count == index.count)
        #expect(
            decoded.lastEventID == 42 && decoded.deviceUUID == "8A1C-F00D" && decoded.updated == index.updated
        )
        for query in ["tax", "readme", "unicode", "c", "x.txt"] {
            #expect(decoded.search(query, usage: Usage()) == index.search(query, usage: Usage()), "\(query)")
        }
        #expect(!decoded.contains(path: Self.home + "/gone"))
        #expect(try decoded.encoded() == index.encoded())
    }

    @Test func savingTheEventIDChangesOnlyTheEventIDInTheFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ciel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        var index = Self.sample()
        #expect(throws: (any Error).self) { try index.saveEventID(in: file, replacing: 42) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try index.encoded().write(to: file)
        index.lastEventID = 0x0102_0304_0506_0708
        try index.saveEventID(in: file, replacing: 42)
        #expect(try Data(contentsOf: file) == index.encoded())
        index.lastEventID += 1
        #expect(throws: FileIndexError.corrupt) { try index.saveEventID(in: file, replacing: 42) }
        #expect(try Data(contentsOf: file) != index.encoded())
    }

    @Test func aDecodedIndexKeepsReconciling() throws {
        var decoded = try FileIndex(decoding: Self.sample().encoded(), scope: Self.scope)
        let lister = MemoryLister(home: Self.home, Self.paths + ["code/site/new.txt"])
        _ = decoded.reconcile(directory: Self.home + "/code/site", lister: lister)
        #expect(decoded.contains(path: Self.home + "/code/site/new.txt"))
        #expect(decoded.contains(path: Self.home + "/code/site/README.md"))
    }

    @Test func aMissingDeviceUUIDRoundTrips() throws {
        var index = Self.sample()
        index.deviceUUID = nil
        #expect(try FileIndex(decoding: index.encoded(), scope: Self.scope).deviceUUID == nil)
    }

    static func decode(_ data: Data, scope: FileScope = scope) throws {
        _ = try FileIndex(decoding: data, scope: scope)
    }

    @Test func decodeRejectsABadFile() throws {
        let data = try Self.sample().encoded()
        var version = data
        version[8] &+= 1
        #expect(throws: FileIndexError.version) { try Self.decode(version) }
        #expect(throws: FileIndexError.scope) { try Self.decode(data, scope: FileScope(home: Self.home)) }
        #expect(throws: FileIndexError.truncated) { try Self.decode(data.prefix(data.count - 3)) }
        #expect(throws: FileIndexError.truncated) { try Self.decode(data.prefix(30)) }
        #expect(throws: FileIndexError.truncated) { try Self.decode(data.prefix(4)) }
        #expect(throws: FileIndexError.corrupt) { try Self.decode(data + [0]) }
        var magic = data
        magic[0] = UInt8(ascii: "X")
        #expect(throws: FileIndexError.corrupt) { try Self.decode(magic) }
    }

    @Test func decodeRejectsABrokenTree() throws {
        let data = try Self.sample().encoded()
        let roots = data.count - 4
        var broken = data
        broken[roots] = 0xFF
        #expect(throws: FileIndexError.corrupt) { try Self.decode(broken) }
    }

    static func saved(uuid: String? = "U1", id: UInt64 = 1_000) -> FileIndex {
        var index = FileIndex(scope: scope)
        index.deviceUUID = uuid
        index.lastEventID = id
        return index
    }

    static let decisions: [(FileIndex?, FileScope, String?, UInt64, CatchUp)] = [
        (saved(), scope, "U1", 1_000, .replay(since: 1_000)),
        (saved(), scope, "U1", 1_000 + CatchUp.maximumGap - 1, .replay(since: 1_000)),
        (nil, scope, "U1", 5_000, .walk(reason: "no saved index")),
        (saved(), FileScope(home: home), "U1", 5_000, .walk(reason: "the scope changed")),
        (saved(uuid: nil), scope, "U1", 5_000, .walk(reason: "no device UUID")),
        (saved(), scope, nil, 5_000, .walk(reason: "no device UUID")),
        (saved(), scope, "U2", 5_000, .walk(reason: "the device UUID changed")),
        (saved(id: 0), scope, "U1", 5_000, .walk(reason: "no saved event id")),
        (saved(), scope, "U1", 999, .walk(reason: "the saved event id is ahead of the device")),
        (saved(), scope, "U1", 1_000 + CatchUp.maximumGap, .walk(reason: "too many events since the save")),
    ]

    @Test(arguments: decisions.indices)
    func catchUpReplaysOnlyAGapItCanTrust(row: Int) {
        let (saved, scope, uuid, id, expected) = Self.decisions[row]
        #expect(CatchUp.decide(saved: saved, scope: scope, currentUUID: uuid, currentEventID: id) == expected)
    }

    @Test func theScopeHashIsStableAndSeesEveryField() {
        let base = FileScope(home: "/Users/ana/", roots: ["/Users/ana"], exclusions: ["/Users/ana/x"])
        #expect(base.hash == FileScope(home: "/Users/ana", exclusions: ["/Users/ana/x/"]).hash)
        let changed = [
            FileScope(home: "/Users/bo", roots: ["/Users/ana"], exclusions: ["/Users/ana/x"]),
            FileScope(home: "/Users/ana", roots: ["/Users"], exclusions: ["/Users/ana/x"]),
            FileScope(home: "/Users/ana"),
            FileScope(home: "/Users/ana", exclusions: ["/Users/ana/x"], protected: ["/Users/ana/Desktop"]),
        ]
        #expect(Set(changed.map(\.hash) + [base.hash]).count == 5)
    }

    @Test func reorderedRootsGetANewHashBecauseTheIndexNumbersRootsInOrder() {
        let first = FileScope(home: "/Users/ana", roots: ["/Users/ana/a", "/Users/ana/b"])
        let second = FileScope(home: "/Users/ana", roots: ["/Users/ana/b", "/Users/ana/a"])
        #expect(first.hash != second.hash)
    }
}
