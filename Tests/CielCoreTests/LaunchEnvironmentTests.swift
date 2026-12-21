import CielCore
import Testing

@Suite("Launch environment")
struct LaunchEnvironmentTests {
    @Test("every variable keeps its shipped name")
    func everyVariableKeepsItsShippedName() {
        #expect(
            EnvironmentName.allCases.map(\.rawValue) == [
                "CIEL_SMOKE_OUTPUT",
                "CIEL_PERFORMANCE_OUTPUT",
                "CIEL_RECORD_WHATS_NEW",
                "CIEL_SPEECH_MODEL",
                "CIEL_MEANING_MODEL",
                "CIEL_NATIVE_CYCLES",
                "CIEL_NATIVE_IDLE_SECONDS",
                "CIEL_NATIVE_MAX_P95_MS",
                "CIEL_NATIVE_MAX_STARTUP_MS",
                "CIEL_NATIVE_MAX_IDLE_CPU_PERCENT",
                "CIEL_NATIVE_MAX_GROWTH_MIB",
            ])
    }
}
