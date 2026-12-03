import Foundation
import IOKit.ps

enum PowerSource {
    static let changed = Notification.Name("CielPowerSourceChanged")
    @MainActor private static var source: CFRunLoopSource?

    static var onAC: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        else { return false }
        return type as String == kIOPMACPowerKey
    }

    @MainActor static func start() {
        guard source == nil,
            let created = IOPSNotificationCreateRunLoopSource(
                { _ in NotificationCenter.default.post(name: PowerSource.changed, object: nil) }, nil
            )?.takeRetainedValue()
        else { return }
        source = created
        CFRunLoopAddSource(CFRunLoopGetMain(), created, .commonModes)
    }
}
