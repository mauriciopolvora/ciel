import AppKit
import CielCore
import Testing

@testable import CielApp

@MainActor @Suite
struct SettingsRefreshTests {
    @Test func fileAndPowerEventsDoNoWorkWhileSettingsIsClosed() {
        withSettings { settings, _, registrar in
            settings.open(nil, on: nil)
            settings.close()
            let before = Self.attempts(registrar) { settings.refresh() }
            let after = Self.attempts(registrar) { settings.refreshIfVisible() }
            #expect(before == 10)
            #expect(after == 0)
        }
    }

    @Test func fileAndPowerEventsRefreshSettingsWhileItIsVisible() {
        withSettings { settings, speech, registrar in
            settings.open(nil, on: nil)
            defer { settings.close() }
            speech.showForCheck(.failed("Offline"))
            let attempts = Self.attempts(registrar) { settings.refreshIfVisible() }
            #expect(attempts == 10)
            #expect(settings.modelStatus.stringValue == speech.state.status.text)
        }
    }

    @Test func reopeningSettingsShowsWhatChangedWhileItWasClosed() {
        withSettings { settings, speech, _ in
            settings.open(nil, on: nil)
            settings.close()
            let old = settings.modelStatus.stringValue
            speech.showForCheck(.failed("Offline"))
            settings.refreshIfVisible()
            #expect(settings.modelStatus.stringValue == old)
            #expect(speech.state.status.text != old)
            settings.open(nil, on: nil)
            defer { settings.close() }
            #expect(settings.modelStatus.stringValue == speech.state.status.text)
        }
    }

    /// Shortcut registrations tried in 10 calls. Only the launcher shortcut is saved, and it never registers.
    private static func attempts(_ registrar: RefusingRegistrar, _ call: () -> Void) -> Int {
        let before = registrar.attempts
        for _ in 0..<10 { call() }
        return registrar.attempts - before
    }

    private func withSettings(_ body: (SettingsController, ModelStore, RefusingRegistrar) -> Void) {
        withEmptyDefaults { defaults in
            let registrar = RefusingRegistrar()
            let folder = FileManager.default.temporaryDirectory.appending(
                path: "ciel-settings-" + UUID().uuidString)
            let speech = ModelStore(folder: folder)
            let settings = SettingsController(
                hotKeys: HotKeys(defaults: defaults, registrar: registrar, onPress: { _ in }, onChange: {}),
                speech: speech, meaning: ModelStore(model: .embeddingGemma2, folder: folder),
                updater: Updater(), fileStore: FileIndexStore(file: nil),
                preferences: Preferences(defaults: defaults), history: SearchHistory(), open: { _ in })
            body(settings, speech, registrar)
        }
    }
}

@MainActor private final class RefusingRegistrar: HotKeyRegistrar {
    private(set) var attempts = 0

    func register(_ shortcut: Shortcut, handler: @escaping @MainActor (HotKeyEvent) -> Void) throws -> Cleanup
    {
        attempts += 1
        throw HotKeyError.unavailable
    }
}
