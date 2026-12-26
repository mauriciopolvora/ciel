import CoreGraphics
import Foundation
import Testing

@testable import CielCore

@Suite("Evidence that an app refused a size")
struct RefusedSizeEvidenceTests {
    private let screen = CGRect(x: 0, y: 30, width: 1200, height: 800)

    @Test("Only a requested origin with another size that holds still proves that the app refused the size")
    func evidenceOfARefusedSize() {
        let rightHalf = CGRect(x: 600, y: 30, width: 600, height: 800)
        let refused = CGRect(x: 600, y: 30, width: 900, height: 800)
        let onScreen = CGPoint(x: 300, y: 30)
        func origin(original: CGRect? = nil, _ frames: [CGRect], held: TimeInterval = 0.02) -> CGPoint? {
            let original = original ?? CGRect(x: 150, y: 160, width: 800, height: 500)
            var settle = FrameSettle(
                original: original, desired: rightHalf, visible: screen, first: original, at: 0)
            for (index, frame) in frames.enumerated() { settle.observe(frame, at: Double(index) * 0.01) }
            return settle.originForRefusedSize(at: Double(frames.count - 1) * 0.01 + held)
        }
        #expect(origin([refused]) == onScreen)
        #expect(origin([refused], held: 0.01) == nil, "the size may still move")
        #expect(origin([refused, refused.insetBy(dx: 1, dy: 0).offsetBy(dx: -1, dy: 0)], held: 0.01) == nil)
        #expect(origin(original: refused, [refused]) == nil, "the app did not answer yet")
        #expect(origin([refused.offsetBy(dx: -40, dy: 0)]) == nil, "the window is still on its way")
        #expect(origin([rightHalf]) == nil, "the app accepted the size")
        #expect(origin([CGRect(x: 600, y: 30, width: 400, height: 800)]) == nil, "the window is on screen")
    }

    @Test("The last retry before the deadline waits for a still frame and never undoes the move on screen")
    func lastChanceRetry() {
        let original = CGRect(x: 150, y: 160, width: 800, height: 500)
        let rightHalf = CGRect(x: 600, y: 30, width: 600, height: 800)
        let refused = CGRect(x: 600, y: 30, width: 900, height: 800)
        let reserve = FrameSettle.visibilityCorrectionReserve
        var settle = FrameSettle(
            original: original, desired: rightHalf, visible: screen, first: original, at: 0)
        settle.observe(refused, at: 0.44)
        #expect(settle.decide(now: 0.45, remaining: reserve) == .keepPolling, "the frame may still move")
        #expect(settle.decide(now: 0.46, remaining: reserve + 0.01) == .keepPolling)
        #expect(settle.decide(now: 0.46, remaining: reserve) == .retry)
        settle.movedOnScreen(to: CGPoint(x: 300, y: 30))
        settle.observe(refused.offsetBy(dx: -40, dy: 0), at: 0.46)
        #expect(settle.decide(now: 0.48, remaining: 0.02) == .keepPolling)
    }
}
