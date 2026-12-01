import CielCore
import Testing

@Suite("File match")
struct FileMatchTests {
    let home = "/Users/ana"

    @Test func scopesAreTheVisibleFoldersOfHomeWithoutLibrary() {
        let folders = ["Library", "Documents", ".Trash", "Desktop", ".config", "code"]
        let scopes = FileMatch.scopes(home: home, folders: folders, readable: ["Desktop", "Documents"])
        #expect(scopes == ["/Users/ana/Desktop", "/Users/ana/Documents", "/Users/ana/code"])
    }

    @Test func scopesSkipAProtectedFolderThatDidNotOpen() {
        let folders = ["Desktop", "Documents", "Downloads", "Movies", "code"]
        let scopes = FileMatch.scopes(home: home, folders: folders, readable: ["Documents"])
        #expect(scopes == ["/Users/ana/Documents", "/Users/ana/Movies", "/Users/ana/code"])
    }

    @Test func scopesAddICloudDriveOnlyWhenItOpened() {
        let drive = "/Users/ana/Library/Mobile Documents/com~apple~CloudDocs"
        let opened = FileMatch.scopes(home: home, folders: ["code"], readable: ["iCloud Drive"])
        #expect(opened == ["/Users/ana/code", drive])
        #expect(FileMatch.scopes(home: home, folders: ["code"], readable: []) == ["/Users/ana/code"])
    }

    @Test func fileSearchRunsOnlyWhenOnUnderAllForTwoOrMoreCharacters() {
        #expect(FileMatch.runs(for: "ta", filter: nil, enabled: true))
        #expect(!FileMatch.runs(for: "ta", filter: nil, enabled: false))
        #expect(!FileMatch.runs(for: "t", filter: nil, enabled: true))
        #expect(!FileMatch.runs(for: "tax", filter: .application, enabled: true))
        #expect(!FileMatch.runs(for: "tax", filter: .window, enabled: true))
    }

    @Test func folderAccessSortsWhatOpenedAndWhatDidNot() {
        let access = FolderAccess.check(folders: ["Downloads", "Desktop", "Documents"]) { $0 == "Documents" }
        #expect(access.readable == ["Documents"])
        #expect(access.denied == ["Desktop", "Downloads"])
        #expect(access.note == "No access to Desktop and Downloads")
    }

    @Test func folderAccessNoteNamesEachDeniedFolder() {
        #expect(FolderAccess(readable: ["Desktop"]).note == nil)
        #expect(FolderAccess(denied: ["Downloads"]).note == "No access to Downloads")
        let all = FolderAccess(denied: ["Desktop", "Documents", "Downloads"])
        #expect(all.note == "No access to Desktop, Documents and Downloads")
        let drive = FolderAccess.check(folders: FileMatch.protectedFolders) { _ in false }
        #expect(drive.note == "No access to Desktop, Documents, Downloads and iCloud Drive")
    }

    @Test func entryShowsTheNameAndTheFolderUnderHomeAsTilde() {
        let entry = FileMatch.entry(path: "/Users/ana/Documents/Taxes/Tax 2026.pdf", home: home)
        #expect(entry.id == "file:/Users/ana/Documents/Taxes/Tax 2026.pdf")
        #expect(entry.title == "Tax 2026.pdf")
        #expect(entry.subtitle == "~/Documents/Taxes")
        #expect(entry.kind == .file)
        #expect(entry.path == "/Users/ana/Documents/Taxes/Tax 2026.pdf")
        #expect(FileMatch.entry(path: "/Users/ana/tax.txt", home: home).subtitle == "~")
        #expect(FileMatch.entry(path: "/Users/anabel/tax.txt", home: home).subtitle == "/Users/anabel")
    }

    @Test func entryShowsAFileInICloudDriveUnderICloudDrive() {
        let drive = "/Users/ana/Library/Mobile Documents/com~apple~CloudDocs"
        let document = FileMatch.entry(path: drive + "/Documents/tax.txt", home: home)
        #expect(document.subtitle == "iCloud Drive/Documents")
        #expect(FileMatch.entry(path: drive + "/tax.txt", home: home).subtitle == "iCloud Drive")
    }

    @Test func matchesNeedsEveryTokenAtTheStartOfAWord() {
        let entry = FileMatch.entry(path: "/Users/ana/Documents/Tax-Report 2026.pdf", home: home)
        #expect(FileMatch.matches(entry, query: "tax"))
        #expect(FileMatch.matches(entry, query: "rep 20"))
        #expect(FileMatch.matches(entry, query: "réport"))
        #expect(!FileMatch.matches(entry, query: "port"))
        #expect(!FileMatch.matches(entry, query: "tax invoice"))
    }
}
