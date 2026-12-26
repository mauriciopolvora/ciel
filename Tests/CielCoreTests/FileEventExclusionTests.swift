import Testing

@testable import CielCore

@Suite("File event exclusions")
struct FileEventExclusionTests {
    static let home = "/Users/ana"
    static let library = home + "/Library"

    static func exclusions(folders: [String], fullDiskAllowed: Bool = false) throws -> [String] {
        let settings = FileSettings(folders: folders, exclusions: [home + "/Archive"])
        let scope = settings.scope(home: home, fullDiskAllowed: fullDiskAllowed)
        try #require(scope.roots == folders)
        return FileEventStream.exclusions(for: scope)
    }

    @Test(arguments: ["/Caches", "/Containers", "/Group Containers", "/Logs"], ["", "/Work/Reports"])
    func aChosenFolderInANoisyLibraryFolderGetsItsEvents(noisy: String, inside: String) throws {
        let exclusions = try Self.exclusions(folders: [Self.home, Self.library + noisy + inside])
        let others = FileEventStream.noisy.map { Self.home + $0 }.filter { $0 != Self.library + noisy }
        #expect(others.count == 3)
        #expect(exclusions == others + [Self.home + "/Archive"])
    }

    @Test func theChosenLibraryGetsItsEvents() throws {
        let exclusions = try Self.exclusions(folders: [Self.home, Self.library])
        #expect(!exclusions.contains(Self.library))
    }

    @Test func aLibraryWithNoChosenFolderSendsNoEvents() throws {
        #expect(try Self.exclusions(folders: [Self.home]) == [Self.library, Self.home + "/Archive"])
    }

    @Test func cloudStorageKeepsTheNoisyLibraryFoldersQuiet() throws {
        let exclusions = try Self.exclusions(folders: [Self.home], fullDiskAllowed: true)
        #expect(exclusions == FileEventStream.noisy.map { Self.home + $0 } + [Self.home + "/Archive"])
    }
}
