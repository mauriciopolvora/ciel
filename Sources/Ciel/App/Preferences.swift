import CielCore
import Foundation

struct Preferences {
    private let defaults: SettingsStore

    init(defaults: SettingsStore = SettingsStore()) { self.defaults = defaults }

    var animations: Bool {
        get { onUnlessTurnedOff(.animations) }
        nonmutating set { defaults.set(newValue, forKey: .animations) }
    }

    var showMenuBarIcon: Bool {
        get { onUnlessTurnedOff(.showMenuBarIcon) }
        nonmutating set { defaults.set(newValue, forKey: .showMenuBarIcon) }
    }

    var speechEnabled: Bool {
        get { defaults.bool(forKey: .speechEnabled) }
        nonmutating set { defaults.set(newValue, forKey: .speechEnabled) }
    }

    var fileSearchEnabled: Bool {
        get { defaults.bool(forKey: .fileSearchEnabled) }
        nonmutating set { defaults.set(newValue, forKey: .fileSearchEnabled) }
    }

    var meaningSearchEnabled: Bool {
        get { defaults.bool(forKey: .meaningSearchEnabled) }
        nonmutating set { defaults.set(newValue, forKey: .meaningSearchEnabled) }
    }

    var fileSettings: FileSettings {
        get {
            let access = defaults.string(forKey: .fileAccess).flatMap(FileAccessMode.init) ?? .fullDisk
            return FileSettings(
                folders: defaults.stringArray(forKey: .fileFolders) ?? [NSHomeDirectory()],
                exclusions: defaults.stringArray(forKey: .fileExclusions) ?? [], access: access)
        }
        nonmutating set {
            defaults.set(newValue.folders, forKey: .fileFolders)
            defaults.set(newValue.exclusions, forKey: .fileExclusions)
            defaults.set(newValue.access.rawValue, forKey: .fileAccess)
        }
    }

    var onboarded: Bool {
        get { defaults.bool(forKey: .onboarded) }
        nonmutating set { defaults.set(newValue, forKey: .onboarded) }
    }

    var hadWindowAccess: Bool {
        get { defaults.bool(forKey: .hadWindowAccess) }
        nonmutating set { defaults.set(newValue, forKey: .hadWindowAccess) }
    }

    func windowAccessLost(trusted: Bool) -> Bool {
        defer { hadWindowAccess = trusted }
        return hadWindowAccess && !trusted
    }

    var lastSeenVersion: String? {
        get { defaults.string(forKey: .lastSeenVersion) }
        nonmutating set { defaults.set(newValue, forKey: .lastSeenVersion) }
    }

    var recentUpdate: DatedVersion? {
        get { datedVersion(forKey: .recentUpdate) }
        nonmutating set { set(newValue, forKey: .recentUpdate) }
    }

    var availableUpdate: UpdateOffer? {
        get {
            guard let offer = datedVersion(forKey: .availableUpdate),
                let build = defaults.dictionary(forKey: .availableUpdate)?["build"] as? String
            else { return nil }
            return UpdateOffer(build: build, version: offer.version, date: offer.date)
        }
        nonmutating set {
            defaults.set(
                newValue.map {
                    ["build": $0.build, "version": $0.version, "date": $0.date] as [String: Any]
                },
                forKey: .availableUpdate)
        }
    }

    func dropRetiredKeys() {
        for key in [SettingsKey.retiredSettingsDesign, .retiredLauncherDesign] {
            defaults.removeObject(forKey: key)
        }
    }

    private func datedVersion(forKey key: SettingsKey) -> DatedVersion? {
        guard let stored = defaults.dictionary(forKey: key), let version = stored["version"] as? String,
            let date = stored["date"] as? Date
        else { return nil }
        return DatedVersion(version: version, date: date)
    }

    private func set(_ value: DatedVersion?, forKey key: SettingsKey) {
        defaults.set(value.map { ["version": $0.version, "date": $0.date] as [String: Any] }, forKey: key)
    }

    private func onUnlessTurnedOff(_ key: SettingsKey) -> Bool {
        defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }
}
