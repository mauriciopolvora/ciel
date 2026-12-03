import CielCore
import Foundation
import Testing

@testable import CielApp

@MainActor @Suite("Launcher notices")
struct LauncherNoticesTests {
    private let entries = [
        WhatsNew(
            version: "0.8.0",
            features: [WhatsNew.Feature(title: "File search", detail: "Files.", video: "file-search.mp4")])
    ]
    private let launchDay = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func make(_ defaults: UserDefaults, running: String = "0.8.0") -> LauncherNotices {
        LauncherNotices(
            preferences: Preferences(defaults: defaults), running: running,
            build: running.replacingOccurrences(of: ".", with: ""), entries: entries)
    }

    private func offer(_ version: String, at date: Date) -> UpdateOffer {
        UpdateOffer(build: version.replacingOccurrences(of: ".", with: ""), version: version, date: date)
    }

    private func launch(_ running: String, lastSeen: String?) -> WhatsNewLaunch {
        WhatsNewLaunch(
            running: running, lastSeen: lastSeen, onboarded: true, checking: false, entries: entries)
    }

    @Test func anUpdateShowsWhatsNewInTheLauncherUntilItIsOpenedThere() {
        withEmptyDefaults { defaults in
            let notices = make(defaults)
            notices.launched(launch("0.8.0", lastSeen: "0.7.0"), at: launchDay)
            let shown = notices.current(at: launchDay.addingTimeInterval(3 * 86_400))
            #expect(shown?.notice == .whatsNew)
            #expect(notices.whatsNew == entries[0])
            notices.opened(.whatsNew)
            #expect(notices.current(at: launchDay.addingTimeInterval(3 * 86_400)) == nil)
            #expect(make(defaults).current(at: launchDay) == nil)
        }
    }

    @Test func theLauncherStopsOfferingWhatsNewAfterAWeek() {
        withEmptyDefaults { defaults in
            let notices = make(defaults)
            notices.launched(launch("0.8.0", lastSeen: "0.7.0"), at: launchDay)
            #expect(notices.current(at: launchDay.addingTimeInterval(7 * 86_400 - 1)) != nil)
            #expect(notices.current(at: launchDay.addingTimeInterval(7 * 86_400)) == nil)
        }
    }

    @Test func anExpiredRowStaysGoneAfterTheClockGoesBack() {
        withEmptyDefaults { defaults in
            let notices = make(defaults)
            notices.launched(launch("0.8.0", lastSeen: "0.7.0"), at: launchDay)
            #expect(notices.current(at: launchDay.addingTimeInterval(8 * 86_400)) == nil)
            #expect(notices.current(at: launchDay.addingTimeInterval(86_400)) == nil)
        }
    }

    @Test func aRowDatedAfterTheClockIsNotOffered() {
        withEmptyDefaults { defaults in
            make(defaults).launched(launch("0.8.0", lastSeen: "0.7.0"), at: launchDay)
            #expect(make(defaults).current(at: launchDay.addingTimeInterval(-60)) == nil)
        }
    }

    @Test func aLaunchThatShowsNoWhatsNewOffersNone() {
        withEmptyDefaults { defaults in
            make(defaults).launched(launch("0.8.0", lastSeen: "0.8.0"), at: launchDay)
            #expect(make(defaults).current(at: launchDay) == nil)
            make(defaults, running: "0.8.1").launched(launch("0.8.1", lastSeen: "0.8.0"), at: launchDay)
            #expect(make(defaults, running: "0.8.1").current(at: launchDay) == nil)
        }
    }

    @Test func aDowngradeAndReturnDoesNotBringBackAnOpenedRow() {
        withEmptyDefaults { defaults in
            let first = launch("0.8.0", lastSeen: "0.7.0")
            make(defaults).launched(first, at: launchDay)
            make(defaults).opened(.whatsNew)
            let newer = launch("0.8.1", lastSeen: first.remember)
            make(defaults, running: "0.8.1").launched(newer, at: launchDay)
            make(defaults).launched(launch("0.8.0", lastSeen: newer.remember), at: launchDay)
            #expect(make(defaults).current(at: launchDay) == nil)
        }
    }

    @Test func aFoundUpdateShowsUntilSparkleClearsIt() {
        withEmptyDefaults { defaults in
            let notices = make(defaults, running: "0.7.0")
            notices.found(offer("0.8.0", at: launchDay))
            let shown = notices.current(at: launchDay)
            #expect(shown?.notice == .update)
            #expect(shown?.title == "Update to Ciel 0.8.0")
            notices.opened(.update)
            #expect(notices.current(at: launchDay)?.notice == .update)
            notices.found(nil)
            #expect(notices.current(at: launchDay) == nil)
        }
    }

    @Test func aBusyUpdaterHidesTheUpdateRowAndKeepsTheOffer() {
        withEmptyDefaults { defaults in
            let notices = make(defaults)
            notices.launched(launch("0.8.0", lastSeen: "0.7.0"), at: launchDay)
            notices.found(offer("0.8.1", at: launchDay))
            #expect(notices.current(at: launchDay, canUpdate: false)?.notice == .whatsNew)
            #expect(make(defaults, running: "0.7.0").current(at: launchDay, canUpdate: false) == nil)
            #expect(notices.current(at: launchDay, canUpdate: true)?.notice == .update)
        }
    }

    @Test func onlyTheNoticeThatIsStillCurrentRuns() throws {
        try withEmptyDefaults { defaults in
            let notices = make(defaults, running: "0.7.0")
            notices.found(offer("0.8.0", at: launchDay))
            let shown = try #require(notices.current(at: launchDay))
            #expect(notices.confirmed(shown, at: launchDay) == .update)
            #expect(notices.confirmed(shown, at: launchDay, canUpdate: false) == nil)
            notices.found(offer("0.8.1", at: launchDay))
            #expect(notices.confirmed(shown, at: launchDay) == nil)
            notices.found(nil)
            #expect(notices.confirmed(shown, at: launchDay) == nil)
        }
    }

    @Test func aFoundUpdateThatNoCheckConfirmsFor3DaysIsDropped() {
        withEmptyDefaults { defaults in
            let notices = make(defaults, running: "0.7.0")
            notices.found(offer("0.8.0", at: launchDay))
            #expect(notices.current(at: launchDay.addingTimeInterval(2 * 86_400))?.notice == .update)
            notices.found(offer("0.8.0", at: launchDay.addingTimeInterval(2 * 86_400)))
            #expect(notices.current(at: launchDay.addingTimeInterval(4 * 86_400))?.notice == .update)
            #expect(notices.current(at: launchDay.addingTimeInterval(5 * 86_400)) == nil)
            #expect(notices.current(at: launchDay.addingTimeInterval(4 * 86_400)) == nil)
        }
    }

    @Test func anUpdateFoundBeforeTheInstallIsGoneOnceItRuns() {
        withEmptyDefaults { defaults in
            make(defaults, running: "0.7.0").found(offer("0.8.0", at: launchDay))
            let updated = make(defaults)
            updated.launched(launch("0.8.0", lastSeen: "0.7.0"), at: launchDay)
            #expect(updated.current(at: launchDay)?.notice == .whatsNew)
        }
    }
}
