import CielCore
import Foundation

struct LauncherNotices {
    let preferences: Preferences
    let running: String
    let entries: [WhatsNew]

    func launched(_ launch: WhatsNewLaunch, at now: Date) {
        guard launch.show != nil else { return }
        preferences.recentUpdate = DatedVersion(version: running, date: now)
    }

    func current(at now: Date) -> SearchEntry? {
        if let updated = preferences.recentUpdate,
            !updated.isFresh(at: now, days: LauncherNotice.whatsNewDays)
        {
            preferences.recentUpdate = nil
        }
        return LauncherNotice.current(
            running: running, updated: preferences.recentUpdate, available: preferences.availableUpdate,
            entries: entries, now: now)
    }

    func opened(_ notice: LauncherNotice) {
        if notice == .whatsNew { preferences.recentUpdate = nil }
    }

    func found(_ version: String?) { preferences.availableUpdate = version }

    var whatsNew: WhatsNew? { entries.first { $0.version == running } }
}
