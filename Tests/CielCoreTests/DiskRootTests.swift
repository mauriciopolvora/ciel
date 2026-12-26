import CielCore
import Testing

@Suite("The disk root as a search folder")
struct DiskRootTests {
    @Test func theWalkOfTheDiskRootListsCloudStorageAndSkipsTheRestOfLibrary() {
        let home = "/Users/ana"
        let settings = FileSettings(folders: [home, "/"])
        let scope = settings.scope(home: home, fullDiskAllowed: true)
        #expect(scope.roots == ["/"])
        let shown = [
            home + "/Library/Mobile Documents/com~apple~CloudDocs/plan.txt",
            home + "/Library/CloudStorage/Box/plan.txt", home + "/Documents/plan.txt", "/Shared/plan.txt",
        ]
        let hidden = home + "/Library/Mail/plan.txt"
        var index = FileIndex(scope: scope)
        _ = index.walk(lister: DiskLister(shown + [hidden]))
        for path in shown { #expect(index.contains(path: path), "\(path)") }
        #expect(!index.contains(path: hidden))
    }
}

private struct DiskLister: DirectoryLister {
    let files: MemoryLister

    init(_ paths: [String]) { files = MemoryLister(home: "", paths) }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        try files.list(path == "/" ? "" : path)
    }
}
