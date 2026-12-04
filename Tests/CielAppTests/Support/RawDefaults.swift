import CielCore
import Foundation

@testable import CielApp

extension Preferences {
    init(defaults: UserDefaults) { self.init(defaults: SettingsStore(defaults)) }
}

extension HotKeys {
    convenience init(
        defaults: UserDefaults, registrar: any HotKeyRegistrar,
        onPress: @escaping (HotKeyCommand) -> Void, onRelease: @escaping (HotKeyCommand) -> Void = { _ in },
        onCancel: @escaping (HotKeyCommand) -> Void = { _ in }, onChange: @escaping () -> Void
    ) {
        self.init(
            defaults: SettingsStore(defaults), registrar: registrar, onPress: onPress, onRelease: onRelease,
            onCancel: onCancel, onChange: onChange)
    }
}
