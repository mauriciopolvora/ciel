import CielCore
import Foundation
import Testing

@Suite("What's New")
struct WhatsNewTests {
    let entries = [
        WhatsNew(
            version: "0.8.0",
            features: [
                WhatsNew.Feature(
                    title: "File search", detail: "Files.",
                    video: WhatsNew.Video(file: "file-search.mp4", label: "Files show below apps."))
            ])
    ]

    func launch(_ running: String, lastSeen: String?, onboarded: Bool = true, checking: Bool = false)
        -> WhatsNewLaunch
    {
        WhatsNewLaunch(
            running: running, lastSeen: lastSeen, onboarded: onboarded, checking: checking, entries: entries)
    }

    @Test func anUpdateFromAVersionThatStoredNothingShowsTheEntry() {
        let decision = launch("0.8.0", lastSeen: nil)
        #expect(decision.show == entries[0])
        #expect(decision.remember == "0.8.0")
    }

    @Test func aNewInstallRemembersTheVersionAndShowsNothing() {
        let decision = launch("0.8.0", lastSeen: nil, onboarded: false)
        #expect(decision.show == nil)
        #expect(decision.remember == "0.8.0")
    }

    @Test func anUpdateFromAnOlderSeenVersionShowsTheEntry() {
        #expect(launch("0.8.0", lastSeen: "0.7.0").show == entries[0])
    }

    @Test func theEntryShowsOnceAcrossLaunches() {
        let first = launch("0.8.0", lastSeen: nil)
        let second = launch("0.8.0", lastSeen: first.remember)
        #expect(first.show != nil)
        #expect(second.show == nil)
        #expect(second.remember == "0.8.0")
    }

    @Test func aVersionWithoutAnEntryShowsNothingAndIsRemembered() {
        let decision = launch("0.8.1", lastSeen: "0.8.0")
        #expect(decision.show == nil)
        #expect(decision.remember == "0.8.1")
    }

    @Test func aDowngradeShowsNothingAndKeepsTheNewestSeenVersion() {
        let shown = launch("0.8.0", lastSeen: "0.7.0")
        let newer = launch("0.8.1", lastSeen: shown.remember)
        let back = launch("0.8.0", lastSeen: newer.remember)
        #expect(back.show == nil)
        #expect(back.remember == "0.8.1")
        #expect(launch("0.8.0", lastSeen: back.remember).show == nil)
        #expect(launch("0.10.0", lastSeen: "0.9.0").remember == "0.10.0")
    }

    @Test func aCheckLaunchNeitherShowsNorRemembers() {
        let decision = launch("0.8.0", lastSeen: "0.7.0", checking: true)
        #expect(decision.show == nil)
        #expect(decision.remember == nil)
    }

    @Test func theRepositoryListDecodes() throws {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/WhatsNew")
        let list = WhatsNew.load(from: folder)
        #expect(Set(list.map(\.version)).count == list.count)
        let feature = try #require(list.flatMap(\.features).first { $0.video?.file == "file-search.mp4" })
        #expect(feature.title == "File search")
        #expect(feature.detail == "Turn on Search files in Settings, under Files. Files show below apps.")
        #expect(feature.video?.label.isEmpty == false)
        #expect(feature.video?.label != feature.title)
    }

    @Test func aFeatureWithoutAVideoDecodes() throws {
        let data = Data(
            #"[{"version":"0.8.0","features":[{"title":"New Settings","detail":"A sidebar."}]}]"#.utf8)
        let list = try JSONDecoder().decode([WhatsNew].self, from: data)
        #expect(list.first?.features == [WhatsNew.Feature(title: "New Settings", detail: "A sidebar.")])
    }

    private let launchDay = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func notice(
        running: String = "0.8.0", updated: String? = "0.8.0", daysLater: Double = 1,
        available: String? = nil,
        availableBuild: String = "900"
    ) -> SearchEntry? {
        LauncherNotice.current(
            running: running, build: "800",
            updated: updated.map { DatedVersion(version: $0, date: launchDay) },
            available: available.map { UpdateOffer(build: availableBuild, version: $0, date: launchDay) },
            entries: entries,
            now: launchDay.addingTimeInterval(daysLater * 86_400))
    }

    @Test func theLauncherOffersWhatsNewForAWeekAfterAnUpdate() {
        #expect(notice(daysLater: 0)?.title == "What's New in Ciel 0.8.0")
        #expect(notice(daysLater: 6.9)?.notice == .whatsNew)
        #expect(notice(daysLater: 7) == nil)
        #expect(notice(daysLater: 30) == nil)
        #expect(notice(daysLater: -0.1) == nil)
    }

    @Test func theLauncherOffersNothingForAVersionWithoutAnEntryOrAnotherUpdate() {
        #expect(notice(running: "0.8.1", updated: "0.8.1") == nil)
        #expect(notice(running: "0.8.1", updated: "0.8.0") == nil)
        #expect(notice(updated: nil) == nil)
    }

    @Test func aFoundUpdateTakesThePlaceOfWhatsNew() {
        let update = notice(available: "0.8.1")
        #expect(update?.title == "Update to Ciel 0.8.1")
        #expect(update?.notice == .update)
        #expect(notice(updated: nil, available: "0.10.0")?.notice == .update)
    }

    @Test func aFoundVersionNotConfirmedFor3DaysIsIgnored() {
        #expect(notice(daysLater: 2.9, available: "0.8.1")?.notice == .update)
        #expect(notice(daysLater: 3, available: "0.8.1")?.notice == .whatsNew)
        #expect(notice(daysLater: -0.1, available: "0.8.1") == nil)
    }

    @Test func aFoundBuildThatIsNotNewerIsIgnored() {
        #expect(notice(available: "0.8.1", availableBuild: "800")?.notice == .whatsNew)
        #expect(notice(available: "0.8.1", availableBuild: "799")?.notice == .whatsNew)
        #expect(notice(updated: nil, available: "0.8.1", availableBuild: "800") == nil)
    }

    @Test func aNewerBuildOfTheRunningVersionIsOffered() {
        #expect(notice(available: "0.8.0", availableBuild: "801")?.title == "Update to Ciel 0.8.0")
        #expect(notice(available: "0.8.0", availableBuild: "1000")?.notice == .update)
    }

    @Test(arguments: ["what's new", "whats new", "new", "release notes"])
    func aWhatsNewQueryFindsOnlyWhatsNew(_ query: String) throws {
        let whatsNew = try #require(notice())
        let update = try #require(notice(available: "0.8.1"))
        let other = SearchEntry(id: "news", title: "Newsreader", subtitle: "Applications", kind: .application)
        #expect(
            SearchEngine.search(query, entries: [other, whatsNew], kind: nil, usage: Usage()).contains(
                whatsNew))
        #expect(
            !SearchEngine.search(query, entries: [other, update], kind: nil, usage: Usage()).contains(update))
    }

    @Test(arguments: ["update", "install", "upgrade", "update to ciel", "update to"])
    func anUpdateQueryFindsOnlyTheUpdate(_ query: String) throws {
        let whatsNew = try #require(notice())
        let update = try #require(notice(available: "0.8.1"))
        #expect(SearchEngine.search(query, entries: [update], kind: nil, usage: Usage()) == [update])
        #expect(
            !SearchEngine.search(query, entries: [whatsNew], kind: nil, usage: Usage()).contains(whatsNew))
    }

    @Test(arguments: ["0.8", "0.8.0", "0.8.1", "in ciel 0.8"])
    func aTypedVersionDoesNotFindTheNotice(_ query: String) throws {
        let whatsNew = try #require(notice())
        let update = try #require(notice(available: "0.8.1"))
        let found = SearchEngine.search(query, entries: [whatsNew, update], kind: nil, usage: Usage())
        #expect(found.isEmpty)
    }

    @Test func onlyAUtilityRowWithANoticeIDIsANotice() {
        #expect(SearchEntry(id: "notice.update", title: "", subtitle: "", kind: .application).notice == nil)
        #expect(SearchEntry(id: "settings", title: "", subtitle: "", kind: .utility).notice == nil)
    }
}
