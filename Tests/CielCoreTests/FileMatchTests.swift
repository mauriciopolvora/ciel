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
        let folders = ["Library", "Documents", ".Trash", "Desktop", ".config"]
        let scopes = FileMatch.scopes(home: home, folders: folders)
        #expect(scopes == ["/Users/ana/Desktop", "/Users/ana/Documents"])
    }

    @Test func fileSearchRunsOnlyUnderAllForTwoOrMoreCharacters() {
        #expect(FileMatch.runs(for: "ta", filter: nil))
        #expect(!FileMatch.runs(for: "t", filter: nil))
        #expect(!FileMatch.runs(for: "tax", filter: .application))
        #expect(!FileMatch.runs(for: "tax", filter: .window))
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
