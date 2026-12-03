import CielCore
import Foundation

struct LauncherNotices {
    let preferences: Preferences
    let running: String
    let build: String
    let entries: [WhatsNew]

    func launched(_ launch: WhatsNewLaunch, at now: Date) {
        guard launch.show != nil else { return }
        preferences.recentUpdate = DatedVersion(version: running, date: now)
    }

    func current(at now: Date, canUpdate: Bool = true) -> SearchEntry? {
        if let updated = preferences.recentUpdate,
            !updated.isFresh(at: now, days: LauncherNotice.whatsNewDays)
        {
            preferences.recentUpdate = nil
        }
        if let offer = preferences.availableUpdate, !offer.isFresh(at: now, days: LauncherNotice.offerDays) {
            preferences.availableUpdate = nil
        }
        return LauncherNotice.current(
            running: running, build: build, updated: preferences.recentUpdate,
            available: canUpdate ? preferences.availableUpdate : nil,
            entries: entries, now: now)
    }

    func opened(_ notice: LauncherNotice) {
        if notice == .whatsNew { preferences.recentUpdate = nil }
    }

    func confirmed(_ entry: SearchEntry, at now: Date, canUpdate: Bool = true) -> LauncherNotice? {
        guard let current = current(at: now, canUpdate: canUpdate), current == entry else { return nil }
        return current.notice
    }

    func found(_ offer: UpdateOffer?) {
        preferences.availableUpdate = offer
    }

    var whatsNew: WhatsNew? { entries.first { $0.version == running } }
}
