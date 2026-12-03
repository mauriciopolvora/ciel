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
}
