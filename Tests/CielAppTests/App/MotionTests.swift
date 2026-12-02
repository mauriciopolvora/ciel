import AppKit
import Testing

@testable import CielApp

@MainActor @Suite
struct MotionTests {
    @Test func theIndexingMeterStopsAndStartsWhenMotionIsTurnedOffOrOn() async throws {
        let meter = Meter(frame: NSRect(x: 0, y: 0, width: 200, height: 4))
        meter.still = { false }
        meter.fraction = nil
        #expect(meter.isSliding)
        meter.still = { true }
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        try await waitUntil { !meter.isSliding }
        meter.still = { false }
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        try await waitUntil { meter.isSliding }
        meter.fraction = 1
        #expect(!meter.isSliding)
    }

    @Test func aViewAppearsWithoutAnyFadeWhenMotionIsOff() {
        let view = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        view.isHidden = true
        Motion.appear(view, style: .still)
        #expect(!view.isHidden)
        #expect(view.alphaValue == 1)
        #expect(view.layer?.animationKeys() == nil)
    }

    @Test func reduceMotionFadesWithoutScaleAndTheKeyboardOrTheSwitchStopsMotion() {
        #expect(Theme.motion(pointer: true, reduce: false, animations: true) == .full)
        #expect(Theme.motion(pointer: true, reduce: true, animations: true) == .fade)
        #expect(Theme.motion(pointer: false, reduce: false, animations: true) == .still)
        #expect(Theme.motion(pointer: true, reduce: false, animations: false) == .still)
        let faded = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        faded.isHidden = true
        Motion.appear(faded, style: .fade)
        #expect(!faded.isHidden)
        #expect(faded.layer?.animation(forKey: "appear") == nil)
        let grown = SurfaceView(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        Motion.appear(grown, style: .full)
        #expect(grown.layer?.animation(forKey: "appear") != nil)
    }
}
