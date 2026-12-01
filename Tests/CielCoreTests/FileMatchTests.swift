import CielCore
import Testing

@Suite("File match")
struct FileMatchTests {
    let home = "/Users/ana"
    let notApplication = #"kMDItemContentTypeTree != "com.apple.application-bundle""#

    @Test func spotlightQueryMatchesTheStartOfAWordForEveryToken() {
        let terms = [#"kMDItemFSName == "tax*"cdw"#, #"kMDItemFSName == "report*"cdw"#, notApplication]
        #expect(FileMatch.spotlightQuery(for: "  Tax  Réport ") == terms.joined(separator: " && "))
    }

    @Test func spotlightQueryEscapesQuotesWildcardsAndBackslashes() {
        let terms = [#"kMDItemFSName == "a\"b\*c\\d\?e*"cdw"#, notApplication]
        #expect(FileMatch.spotlightQuery(for: #"a"b*c\d?e"#) == terms.joined(separator: " && "))
    }

    @Test func spotlightQueryIsNilWithoutATerm() {
        #expect(FileMatch.spotlightQuery(for: "   ") == nil)
    }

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

    @Test(arguments: [
        "/Users/ana/.config/tax.txt",
        "/Users/ana/Documents/.git/tax.txt",
        "/Users/ana/Documents/.tax.txt",
        "/Users/ana/Library/Mail/tax.txt",
        "/Users/ana/code/site/node_modules/tax/index.js",
        "/Users/ana/Applications/Tax.app/Contents/Info.plist",
        "/Users/ana/Pictures/Photos Library.photoslibrary/originals/tax.jpg",
        "relative/tax.txt",
    ])
    func hiddenLibraryDependencyAndPackageContentsAreNotListed(path: String) {
        #expect(!FileMatch.isListed(path, home: home))
    }

    @Test(arguments: [
        "/Users/ana/Documents/Tax 2026.pdf",
        "/Users/ana/Library.txt",
        "/Users/ana/Documents/Library/tax.txt",
        "/Users/ana/Documents/Report.pages",
        "/Users/ana/Desktop/v1.2 notes/tax.txt",
        "/Users/ana/Library/Mobile Documents/com~apple~CloudDocs/Documents/tax.txt",
    ])
    func ordinaryFilesAreListed(path: String) {
        #expect(FileMatch.isListed(path, home: home))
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
        let pages = "/Users/ana/Library/Mobile Documents/com~apple~Pages/tax.txt"
        #expect(!FileMatch.isListed(pages, home: home))
    }

    @Test func aReadmeUnderAHomeFolderIsKeptBehindManyNodeModulesReadmes() {
        let packages = (0..<300).map { index in
            FileMatch.Candidate(path: "\(home)/Developer/app/node_modules/pkg\(index)/README.md", lastUsed: 1)
        }
        let readme = FileMatch.Candidate(path: home + "/Developer/personal-git/ciel/README.md", lastUsed: 0)
        #expect(FileMatch.listed(packages + [readme, readme], home: home) == [readme])
        let ranked = FileMatch.rank(
            packages + [readme], query: "readme", home: home, usage: Usage(), keep: 200)
        #expect(ranked.map(\.subtitle) == ["~/Developer/personal-git/ciel"])
    }

    @Test func overTheCapRankKeepsAnExactNameAndALearnedPickBeforeTheMostRecent() {
        let recent = (0..<6).map { index in
            FileMatch.Candidate(path: "\(home)/Developer/app\(index)/README.md", lastUsed: Double(10 + index))
        }
        let exact = FileMatch.Candidate(path: home + "/Developer/old/readme", lastUsed: 1)
        let picked = FileMatch.Candidate(path: home + "/Developer/picked/README.md", lastUsed: 2)
        let usage = Usage(picks: [.init(query: "readme", id: "file:" + picked.path)])
        let ranked = FileMatch.rank(
            recent + [exact, picked], query: "readme", home: home, usage: usage, limit: 4, keep: 4)
        #expect(ranked.map(\.id) == [exact, picked, recent[5], recent[4]].map { "file:" + $0.path })
        let one = FileMatch.rank(
            recent + [exact, picked], query: "readme", home: home, usage: usage, limit: 1, keep: 1)
        #expect(one.map(\.id) == ["file:" + exact.path])
    }

    @Test func rankKeepsFiveListedFilesAndBreaksTiesByRecentUse() {
        let visible = (0..<8).map {
            FileMatch.Candidate(path: "/Users/ana/Documents/notes \($0).txt", lastUsed: Double($0))
        }
        let hidden = FileMatch.Candidate(path: "/Users/ana/.notes/notes 9.txt", lastUsed: 99)
        let ranked = FileMatch.rank(visible + [hidden], query: "notes", home: home, usage: Usage())
        let titles = ["notes 7.txt", "notes 6.txt", "notes 5.txt", "notes 4.txt", "notes 3.txt"]
        #expect(ranked.map(\.title) == titles)
    }

    @Test func rankPutsALearnedPickFirstAndDropsDuplicates() {
        let picked = "/Users/ana/Documents/notes 1.txt"
        let candidates = [
            FileMatch.Candidate(path: "/Users/ana/Documents/notes 2.txt", lastUsed: 10),
            FileMatch.Candidate(path: picked, lastUsed: 1),
            FileMatch.Candidate(path: picked, lastUsed: 1),
        ]
        let usage = Usage(picks: [Usage.Pick(query: "no", id: "file:" + picked)])
        let ranked = FileMatch.rank(candidates, query: "no", home: home, usage: usage)
        #expect(ranked.map(\.path) == [picked, "/Users/ana/Documents/notes 2.txt"])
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
