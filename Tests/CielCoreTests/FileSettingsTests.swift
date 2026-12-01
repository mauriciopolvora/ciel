import Testing

@testable import CielCore

@Suite("File settings")
struct FileSettingsTests {
    let home = "/Users/ana"

    @Test func theStandardScopeIsHomeWithEveryProtectedFolderOnlyWithFullDiskAccess() {
        let settings = FileSettings.standard(home: home)
        let allowed = settings.scope(home: home, fullDiskAllowed: true)
        #expect(allowed.roots == [home])
        #expect(allowed.protected == Set(FileScope.protectedFolders(home: home)))
        #expect(settings.scope(home: home, fullDiskAllowed: false).protected.isEmpty)
    }

    @Test func chosenFoldersAllowOnlyTheProtectedFoldersTheyPointInto() {
        let settings = FileSettings(folders: [home, home + "/Documents/Work"], access: .folders)
        #expect(settings.allowedProtected(home: home, fullDiskAllowed: true) == [home + "/Documents"])
        let excluded = FileSettings(
            folders: [home, home + "/Documents/Work"], exclusions: [home + "/Documents"], access: .folders)
        #expect(excluded.allowedProtected(home: home, fullDiskAllowed: true).isEmpty)
    }

    @Test func aFolderInsideAnotherIsNoSecondRootUnlessAHiddenFolderLiesBetween() {
        let nested = FileSettings(folders: [home, home + "/Code"])
        #expect(nested.scope(home: home, fullDiskAllowed: true).roots == [home])
        let hidden = FileSettings(folders: [home, home + "/.config", home + "/Library/Notes"])
        #expect(
            hidden.scope(home: home, fullDiskAllowed: true).roots
                == [home, home + "/.config", home + "/Library/Notes"])
    }

    @Test func aFolderInsideAnExclusionOrABlockedProtectedFolderIsNotWalked() {
        let behindBlock = FileSettings(folders: [home, home + "/Desktop/Work"])
        #expect(behindBlock.scope(home: home, fullDiskAllowed: false).roots == [home])
        #expect(
            behindBlock.scope(home: home, fullDiskAllowed: true).roots == [home])
        let inside = FileSettings(folders: [home + "/Desktop/Work"])
        #expect(inside.scope(home: home, fullDiskAllowed: false).roots.isEmpty)
        #expect(inside.blockedNames(home: home, fullDiskAllowed: false, exists: { _ in true }) == ["Desktop"])
        let excluded = FileSettings(folders: [home, home + "/Code/app"], exclusions: [home + "/Code"])
        #expect(excluded.scope(home: home, fullDiskAllowed: true).roots == [home])
        let chosen = FileSettings(folders: [home + "/Desktop/Work"], access: .folders)
        #expect(chosen.scope(home: home, fullDiskAllowed: false).roots == [home + "/Desktop/Work"])
    }

    @Test func blockedNamesAreTheExistingProtectedFoldersWithoutFullDiskAccess() {
        let settings = FileSettings.standard(home: home)
        let exists: (String) -> Bool = { $0 != home + "/Downloads" }
        #expect(settings.blockedNames(home: home, fullDiskAllowed: true, exists: exists).isEmpty)
        let blocked = settings.blockedNames(home: home, fullDiskAllowed: false, exists: exists)
        #expect(blocked == FileMatch.protectedFolders.filter { $0 != "Downloads" })
        let chosen = FileSettings(folders: [home], access: .folders)
        #expect(chosen.blockedNames(home: home, fullDiskAllowed: false, exists: exists).isEmpty)
    }

    @Test func pathsAreUniqueAndAddingAFolderTakesItOutOfTheExclusions() {
        let settings = FileSettings(
            folders: [home, home + "/", home + "/Code/"], exclusions: [home + "/Code"])
        #expect(settings.folders == [home, home + "/Code"])
        let added = settings.adding(folder: home + "/Code")
        #expect(added.exclusions.isEmpty)
        #expect(added.adding(exclusion: home + "/Code").exclusions == [home + "/Code"])
    }

    @Test func withinMatchesWholeComponentsOnly() {
        #expect(FileSettings.isWithin(home + "/Code", home))
        #expect(FileSettings.isWithin(home, home))
        #expect(!FileSettings.isWithin("/Users/anabel", home))
    }
}
