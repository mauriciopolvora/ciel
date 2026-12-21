import Foundation

public enum EnvironmentName: String, CaseIterable {
    case smokeOutput = "CIEL_SMOKE_OUTPUT"
    case performanceOutput = "CIEL_PERFORMANCE_OUTPUT"
    case recordWhatsNew = "CIEL_RECORD_WHATS_NEW"
    case speechModel = "CIEL_SPEECH_MODEL"
    case meaningModel = "CIEL_MEANING_MODEL"
    case nativeCycles = "CIEL_NATIVE_CYCLES"
    case nativeIdleSeconds = "CIEL_NATIVE_IDLE_SECONDS"
    case nativeMaxP95 = "CIEL_NATIVE_MAX_P95_MS"
    case nativeMaxStartup = "CIEL_NATIVE_MAX_STARTUP_MS"
    case nativeMaxIdleCPU = "CIEL_NATIVE_MAX_IDLE_CPU_PERCENT"
    case nativeMaxGrowth = "CIEL_NATIVE_MAX_GROWTH_MIB"
}

public struct LaunchEnvironment: Sendable {
    private let values: [String: String]

    public init() { values = ProcessInfo.processInfo.environment }

    public subscript(name: EnvironmentName) -> String? { values[name.rawValue] }

    public static subscript(name: EnvironmentName) -> String? { LaunchEnvironment()[name] }
}
