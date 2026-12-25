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
}
