import CielCore
import Foundation
import Testing

@Suite("Directory lister")
struct DirectoryListerTests {
    static func folder() throws -> String {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ciel-lister-\(UUID().uuidString)"
        ).path
        let files = FileManager.default
        try files.createDirectory(atPath: path + "/sub/deep", withIntermediateDirectories: true)
        try Data("x".utf8).write(to: URL(fileURLWithPath: path + "/note.txt"))
        try files.createSymbolicLink(atPath: path + "/link", withDestinationPath: path + "/sub")
        try files.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: path + "/note.txt")
        return path
    }

    @Test func theListerNamesFilesAndFoldersAndDoesNotFollowLinks() throws {
        let path = try Self.folder()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let items = try POSIXLister().list(path).sorted { $0.name < $1.name }
        #expect(items.map(\.name) == ["link", "note.txt", "sub"])
        #expect(items.map(\.isDirectory) == [false, false, true])
        #expect(items[1].mtime == 1_700_000_000)
        #expect(throws: ListError.missing) { try POSIXLister().list(path + "/link") }
        #expect(throws: ListError.missing) { try POSIXLister().list(path + "/nothing") }
        #expect(throws: ListError.missing) { try POSIXLister().list(path + "/note.txt") }
    }

    @Test(.enabled(if: getuid() != 0)) func aFolderWithoutAccessIsDenied() throws {
        let path = try Self.folder()
        defer {
            chmod(path + "/sub", 0o755)
            try? FileManager.default.removeItem(atPath: path)
        }
        chmod(path + "/sub", 0)
        #expect(throws: ListError.denied) { try POSIXLister().list(path + "/sub") }
        #expect(throws: ListError.denied) { try POSIXLister().probe(path + "/sub") }
    }

    @Test func aProbeOpensAFolderAndFailsLikeAListing() throws {
        let path = try Self.folder()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try POSIXLister().probe(path)
        try POSIXLister().probe(path + "/sub/deep")
        #expect(throws: ListError.missing) { try POSIXLister().probe(path + "/link") }
        #expect(throws: ListError.missing) { try POSIXLister().probe(path + "/nothing") }
        #expect(throws: ListError.missing) { try POSIXLister().probe(path + "/note.txt") }
    }

    @Test func aWalkOverTheRealFolderFindsItsFiles() throws {
        let path = try Self.folder()
        defer { try? FileManager.default.removeItem(atPath: path) }
        var index = FileIndex(scope: FileScope(home: path))
        let stats = index.walk(lister: POSIXLister())
        #expect(stats == WalkStats(directories: 3, entries: 4))
        #expect(index.search("note", usage: Usage()).map(\.title) == ["note.txt"])
    }
}
