import AppKit
import Testing

@testable import CielApp

@MainActor @Suite
struct SettingsPlacementTests {
    @Test func settingsCentersOnTheGivenScreenNotTheFirstOne() {
        let size = NSSize(width: 560, height: 420)
        let external = NSRect(x: 1512, y: -300, width: 2560, height: 1415)
        let placed = PreferencesController.centered(size, in: external)
        #expect(placed == NSRect(x: 2512, y: 198, width: 560, height: 420))
    }
}
