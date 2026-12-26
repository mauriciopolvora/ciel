import Foundation

public enum SettingsKey: String, CaseIterable, Sendable {
    case animations, showMenuBarIcon, speechEnabled, fileSearchEnabled, meaningSearchEnabled
    case fileAccess, fileFolders, fileExclusions, onboarded, hadWindowAccess, lastSeenVersion
    case recentUpdate, availableUpdate, shortcuts, usage, lastUsed, picks
    case launcherPlacements = "launcher.placements"
    case retiredSettingsDesign = "designPreview.settings"
    case retiredLauncherDesign = "designPreview.launcher"
}

public struct SettingsStore {
    public static let didChange = UserDefaults.didChangeNotification
    private let defaults: UserDefaults
    private let suite: String?

    public init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        suite = nil
    }

    public init(emptySuite suite: String) {
        defaults = UserDefaults(suiteName: suite)!
        self.suite = suite
        erase()
    }

    /// Opens this store again on another thread, because `UserDefaults` is not Sendable. Nil for a `UserDefaults` that
    /// the caller made, because it does not tell its suite.
    var reopen: (@Sendable () -> SettingsStore)? {
        if let suite { return { SettingsStore(UserDefaults(suiteName: suite)!) } }
        guard defaults === UserDefaults.standard else { return nil }
        return { SettingsStore() }
    }

    public func erase() {
        if let suite { defaults.removePersistentDomain(forName: suite) }
    }

    public func object(forKey key: SettingsKey) -> Any? { defaults.object(forKey: key.rawValue) }

    public func bool(forKey key: SettingsKey) -> Bool { defaults.bool(forKey: key.rawValue) }

    public func string(forKey key: SettingsKey) -> String? { defaults.string(forKey: key.rawValue) }

    public func stringArray(forKey key: SettingsKey) -> [String]? {
        defaults.stringArray(forKey: key.rawValue)
    }

    public func array(forKey key: SettingsKey) -> [Any]? { defaults.array(forKey: key.rawValue) }

    public func dictionary(forKey key: SettingsKey) -> [String: Any]? {
        defaults.dictionary(forKey: key.rawValue)
    }

    public func data(forKey key: SettingsKey) -> Data? { defaults.data(forKey: key.rawValue) }

    public func set(_ value: Any?, forKey key: SettingsKey) { defaults.set(value, forKey: key.rawValue) }

    public func removeObject(forKey key: SettingsKey) { defaults.removeObject(forKey: key.rawValue) }

    public static func systemDictionary(_ key: String, inDomain domain: String) -> [String: Any]? {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? [String: Any]
    }
}
