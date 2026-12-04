import Carbon
import CielCore
import Foundation
import Testing

@testable import CielApp

@MainActor @Suite("Shipped ids and stored formats survive renames")
struct SavedDataTests {
    private nonisolated static let shippedWindowIDs: [String: WindowAction] = [
        "window.leftHalf": .leftHalf, "window.rightHalf": .rightHalf,
        "window.firstThreeFourths": .firstThreeFourths, "window.lastThreeFourths": .lastThreeFourths,
        "window.centerThreeFourths": .centerThreeFourths, "window.maximize": .maximize,
        "window.almostMaximize": .almostMaximize, "window.center": .center,
        "window.nextDisplay": .nextDisplay, "window.previousDisplay": .previousDisplay,
        "window.restore": .restore, "window.topHalf": .topHalf, "window.bottomHalf": .bottomHalf,
        "window.topLeft": .topLeft, "window.topRight": .topRight, "window.bottomLeft": .bottomLeft,
        "window.bottomRight": .bottomRight, "window.minimize": .minimize,
    ]

    private nonisolated static let shippedShortcutKeys: [(String, HotKeyCommand)] =
        [("launcher", .launcher), ("dictation", .dictation)]
        + shippedWindowIDs.map { ($0.key, .window($0.value)) }

    @Test func everyShippedEntryIDStillResolves() {
        let entries = Dictionary(
            uniqueKeysWithValues: (SearchEntry.commands + SearchEntry.utilities).map { ($0.id, $0) })
        for (id, action) in Self.shippedWindowIDs {
            #expect(entries[id]?.action == action, "\(id)")
        }
        #expect(entries["settings"]?.utility == .settings)
        #expect(entries["rescan"]?.utility == .rescan)
    }

    @Test func togglesAreOnUntilTurnedOffUnderTheirShippedKeys() {
        withEmptyDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            #expect(preferences.animations)
            #expect(preferences.showMenuBarIcon)
            preferences.animations = false
            preferences.showMenuBarIcon = false
            #expect(defaults.object(forKey: "animations") as? Bool == false)
            #expect(defaults.object(forKey: "showMenuBarIcon") as? Bool == false)
            #expect(!preferences.animations)
            #expect(!preferences.showMenuBarIcon)
        }
    }

    @Test func everySettingReadsTheValueSavedUnderItsShippedKey() {
        let shipped = [
            "animations", "availableUpdate", "designPreview.launcher", "designPreview.settings", "fileAccess",
            "fileExclusions", "fileFolders", "fileSearchEnabled", "hadWindowAccess", "lastSeenVersion",
            "lastUsed", "launcher.placements", "meaningSearchEnabled", "onboarded", "picks", "recentUpdate",
            "shortcuts", "showMenuBarIcon", "speechEnabled", "usage",
        ]
        withEmptyDefaults { defaults in
            for key in shipped { defaults.set(key, forKey: key) }
            let store = SettingsStore(defaults)
            #expect(SettingsKey.allCases.compactMap { store.string(forKey: $0) }.sorted() == shipped.sorted())
        }
    }

    @Test func speechStaysOffUntilTurnedOnUnderItsShippedKey() {
        withEmptyDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            #expect(!preferences.speechEnabled)
            preferences.speechEnabled = true
            #expect(defaults.object(forKey: "speechEnabled") as? Bool == true)
            #expect(Preferences(defaults: defaults).speechEnabled)
        }
    }

    @Test func onboardingStaysUnfinishedUntilSetUnderItsShippedKey() {
        withEmptyDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            #expect(!preferences.onboarded)
            preferences.onboarded = true
            #expect(defaults.object(forKey: "onboarded") as? Bool == true)
            #expect(Preferences(defaults: defaults).onboarded)
        }
    }

    @Test func launcherNoticesKeepTheirShippedKeys() {
        withEmptyDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
            preferences.recentUpdate = DatedVersion(version: "0.8.0", date: date)
            let available = UpdateOffer(build: "1764000000", version: "0.8.1", date: date)
            preferences.availableUpdate = available
            let stored = defaults.dictionary(forKey: "recentUpdate")
            #expect(stored?["version"] as? String == "0.8.0")
            #expect(stored?["date"] as? Date == date)
            let offer = defaults.dictionary(forKey: "availableUpdate")
            #expect(offer?["build"] as? String == "1764000000")
            #expect(offer?["version"] as? String == "0.8.1")
            #expect(offer?["date"] as? Date == date)
            #expect(
                Preferences(defaults: defaults).recentUpdate == DatedVersion(version: "0.8.0", date: date))
            #expect(Preferences(defaults: defaults).availableUpdate == available)
            defaults.set(["version": "0.8.1", "date": date], forKey: "availableUpdate")
            #expect(Preferences(defaults: defaults).availableUpdate == nil)
            preferences.recentUpdate = nil
            preferences.availableUpdate = nil
            #expect(defaults.object(forKey: "recentUpdate") == nil)
            #expect(defaults.object(forKey: "availableUpdate") == nil)
        }
    }

    @Test func aDesignChosenInAPrototypeBuildIsDropped() {
        withEmptyDefaults { defaults in
            defaults.set("b", forKey: "designPreview.settings")
            defaults.set("c", forKey: "designPreview.launcher")
            defaults.set(false, forKey: "animations")
            Preferences(defaults: defaults).dropRetiredKeys()
            #expect(defaults.object(forKey: "designPreview.settings") == nil)
            #expect(defaults.object(forKey: "designPreview.launcher") == nil)
            #expect(defaults.object(forKey: "animations") as? Bool == false)
        }
    }

    @Test(arguments: shippedShortcutKeys)
    func aShortcutSavedUnderAShippedKeyFiresItsCommand(key: String, command: HotKeyCommand) throws {
        try withEmptyDefaults { defaults in
            let saved = Shortcut(keyCode: UInt32(kVK_F13), modifiers: UInt32(controlKey))
            defaults.set(try JSONEncoder().encode([key: saved]), forKey: "shortcuts")
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) }, onChange: {})
            registrar.press(saved)
            #expect(pressed == [command])
            let changed = Shortcut(keyCode: UInt32(kVK_F14), modifiers: UInt32(controlKey))
            try hotKeys.update(command, to: changed)
            let data = try #require(defaults.data(forKey: "shortcuts"))
            #expect(try JSONDecoder().decode([String: Shortcut].self, from: data)[key] == changed)
        }
    }

    @Test func launcherShortcutDefaultsToControlOptionSpace() {
        withEmptyDefaults { defaults in
            let hotKeys = HotKeys(
                defaults: defaults, registrar: FakeHotKeyRegistrar(), onPress: { _ in }, onChange: {})
            #expect(hotKeys.shortcut(for: .launcher) == .launcher)
        }
    }

    @Test func shortcutsInTheStoredFormatStillLoad() {
        withEmptyDefaults { defaults in
            defaults.set(
                Data(
                    #"{"launcher":{"keyCode":49,"modifiers":256},"window.maximize":{"keyCode":36,"modifiers":6144},"dictation":{"keyCode":54,"modifiers":0}}"#
                        .utf8),
                forKey: "shortcuts")
            let hotKeys = HotKeys(
                defaults: defaults, registrar: FakeHotKeyRegistrar(), onPress: { _ in }, onChange: {})
            #expect(hotKeys.shortcut(for: .launcher)?.display == "⌘Space")
            #expect(hotKeys.shortcut(for: .window(.maximize))?.display == "⌃⌥↩")
            #expect(hotKeys.shortcut(for: .dictation) == .modifier(.rightCommand))
            #expect(hotKeys.shortcut(for: .dictation)?.display == "Right ⌘")
        }
    }

    @Test func bundleIdentifierMatchesInfoPlist() throws {
        #expect(try infoPlist()["CFBundleIdentifier"] as? String == AppIdentity.bundleIdentifier)
    }
}
