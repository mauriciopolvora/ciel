import Foundation

public enum Now {
    public static var date: Date { Date() }
    public static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    public static var instant: ContinuousClock.Instant { .now }
    public static var nanoseconds: UInt64 { DispatchTime.now().uptimeNanoseconds }
}
