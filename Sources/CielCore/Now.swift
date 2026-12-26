import Foundation

public enum Now {
    public static var date: Date { Date() }
    public static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    public static var instant: ContinuousClock.Instant { .now }
    public static var nanoseconds: UInt64 { DispatchTime.now().uptimeNanoseconds }

    public static var cpuSeconds: Double {
        var time = timespec()
        clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)
        return Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000
    }
}
