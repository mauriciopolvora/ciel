import CielCore
import Foundation
import os

enum PerformanceTrace {
    private static let signposter = OSSignposter(
        subsystem: AppIdentity.bundleIdentifier, category: "Performance")

    static func measure<Value>(_ name: StaticString, _ operation: () throws -> Value) rethrows -> Value {
        let interval = signposter.beginInterval(name, id: signposter.makeSignpostID())
        defer { signposter.endInterval(name, interval) }
        return try operation()
    }
}

@MainActor enum AppPerformance {
    private(set) static var launchedAt = Now.uptime

    static func markLaunch() {
        launchedAt = Now.uptime
    }

    static var startupMilliseconds: Double {
        (Now.uptime - launchedAt) * 1_000
    }
}
