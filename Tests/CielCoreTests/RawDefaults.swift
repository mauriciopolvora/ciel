import CielCore
import Foundation

extension LauncherPlacementStore {
    convenience init(defaults: UserDefaults) { self.init(defaults: SettingsStore(defaults)) }
}

extension UsageHistory {
    convenience init(defaults: UserDefaults) { self.init(defaults: SettingsStore(defaults)) }
}
