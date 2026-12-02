import AppKit
import Testing

@testable import CielApp

@MainActor @Suite
struct MotionTests {
    @Test func theIndexingMeterStopsAndStartsWhenMotionIsTurnedOffOrOn() async throws {
        let meter = Meter(frame: NSRect(x: 0, y: 0, width: 200, height: 4))
        var still = false
        meter.still = { still }
        meter.fraction = nil
        #expect(meter.isSliding)
        still = true
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        try await waitUntil { !meter.isSliding }
        still = false
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        try await waitUntil { meter.isSliding }
        meter.fraction = 1
        #expect(!meter.isSliding)
    }

    @Test func aViewAppearsWithoutAnyFadeWhenMotionIsOff() {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        view.isHidden = true
        Motion.appear(view, still: true)
        #expect(!view.isHidden)
        #expect(view.alphaValue == 1)
        #expect(view.layer?.animationKeys() == nil)
    }
}
