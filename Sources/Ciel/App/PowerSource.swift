import CielCore
import Foundation
import IOKit.ps

enum PowerSource {
    private static let changed = Notification.Name("CielPowerSourceChanged")
    private static let paceChanges = [
        changed, Notification.Name.NSProcessInfoPowerStateDidChange,
        ProcessInfo.thermalStateDidChangeNotification,
    ]
    @MainActor private static var source: CFRunLoopSource?

    static var onAC: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        else { return false }
        return type as String == kIOPMACPowerKey
    }

    static var pace: MeaningPace {
        MeaningPace(
            onAC: onAC, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermal: ProcessInfo.processInfo.thermalState)
    }

    @MainActor static func observe(_ handler: @escaping @MainActor @Sendable () -> Void) -> [Cleanup] {
        // WARNING: macOS posts thermalStateDidChangeNotification only to a process that read thermalState first.
        _ = ProcessInfo.processInfo.thermalState
        start()
        return paceChanges.map { NotificationCenter.default.observe($0, handler: handler) }
    }

    @MainActor private static func start() {
        guard source == nil,
            let created = IOPSNotificationCreateRunLoopSource(
                { _ in NotificationCenter.default.post(name: PowerSource.changed, object: nil) }, nil
            )?.takeRetainedValue()
        else { return }
        source = created
        CFRunLoopAddSource(CFRunLoopGetMain(), created, .commonModes)
    }
}
