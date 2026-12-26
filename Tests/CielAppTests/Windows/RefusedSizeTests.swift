import ApplicationServices
import CielCore
import Foundation
import Testing

@testable import CielApp

@Suite("Windows whose app refuses the size")
struct RefusedSizeTests {
    private let screen = CGRect(x: 0, y: 30, width: 1200, height: 800)
    private let original = CGRect(x: 150, y: 160, width: 800, height: 500)

    private var displays: [DisplaySnapshot] { [DisplaySnapshot(full: screen, visible: screen)] }

    @Test("A window whose size the app refused is on screen again after two reads, and stays there")
    func refusedSizeComesBackAtOnce() throws {
        let fixture = fixture()
        let moves = recordMoves(of: fixture)
        fixture.window.sizeHandler = { size in
            fixture.window.currentFrame.size = CGSize(width: max(size.width, 900), height: size.height)
        }
        let outcome = try fixture.engine.perform(.rightHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .sizeLimited)
        #expect(moves.points == [CGPoint(x: 600, y: 30), CGPoint(x: 300, y: 30)])
        #expect(try #require(moves.times.last) <= 0.03)
        #expect(fixture.window.currentFrame == CGRect(x: 300, y: 30, width: 900, height: 800))
    }

    @Test(
        "A window already at its minimum size is on screen again after two reads, also when the command repeats"
    )
    func minimumSizeWindowComesBackAtOnce() throws {
        let fixture = fixture()
        fixture.window.currentFrame = CGRect(x: 0, y: 30, width: 900, height: 800)
        fixture.window.sizeHandler = { _ in }
        for _ in 0..<2 {
            let start = fixture.clock.now
            let moves = recordMoves(of: fixture)
            let outcome = try fixture.engine.perform(
                .rightHalf, selection: fixture.selection, displays: displays)
            #expect(outcome == .sizeLimited)
            #expect(moves.points == [CGPoint(x: 600, y: 30), CGPoint(x: 300, y: 30)])
            #expect(try #require(moves.times.last) - start <= 0.03)
            #expect(fixture.clock.now - start >= 0.44)
        }
    }

    @Test(
        "A size that comes after the early move still puts the window on the target, also at the deadline",
        arguments: [(arrival: 0.1, readTime: 0.0), (0.35, 0), (0.44, 0.06)])
    func lateSizeAfterTheEarlyMove(arrival: TimeInterval, readTime: TimeInterval) throws {
        let fixture = fixture()
        let moves = recordMoves(of: fixture)
        var requestedSize: CGSize?
        fixture.window.sizeHandler = { requestedSize = $0 }
        fixture.window.readHandler = {
            guard fixture.clock.now >= arrival, let size = requestedSize else { return }
            if fixture.window.currentFrame.size != size { fixture.clock.now += readTime }
            fixture.window.currentFrame.size = size
        }
        let outcome = try fixture.engine.perform(.rightHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .applied)
        #expect(
            moves.points == [CGPoint(x: 600, y: 30), CGPoint(x: 400, y: 30), CGPoint(x: 600, y: 30)])
        #expect(fixture.window.currentFrame == CGRect(x: 600, y: 30, width: 600, height: 800))
        #expect(fixture.clock.now <= 0.51)
    }

    @Test(
        "A size that comes while the early move is under way still ends at the target, also after the retry",
        arguments: [(moveTime: 0.05, arrival: 0.1), (0.1, 0.15), (0.15, 0.32)])
    func sizeBeforeTheEarlyMoveLands(moveTime: TimeInterval, arrival: TimeInterval) throws {
        let fixture = fixture()
        var moves: [(time: TimeInterval, point: CGPoint)] = []
        var size: CGSize?
        fixture.window.sizeHandler = { size = $0 }
        fixture.window.positionHandler = { moves.append((fixture.clock.now + moveTime, $0)) }
        fixture.window.readHandler = {
            while let next = moves.first, fixture.clock.now >= next.time {
                fixture.window.currentFrame.origin = next.point
                moves.removeFirst()
            }
            if let size, fixture.clock.now >= arrival { fixture.window.currentFrame.size = size }
        }
        #expect(try run(.rightHalf, fixture) == .applied)
        fixture.clock.now += 1
        #expect(try fixture.window.frame(timeout: 1) == CGRect(x: 600, y: 30, width: 600, height: 800))
    }

    @Test("A window that moves at once and animates its size is not moved on the way")
    func animatedSizeIsNotARefusal() throws {
        let fixture = fixture()
        fixture.window.currentFrame = screen
        let moves = recordMoves(of: fixture)
        var requested = screen.size
        fixture.window.sizeHandler = { requested = $0 }
        fixture.window.readHandler = {
            // An ease-in at 60 frames per second: its first frame changes the size by less than the tolerance.
            let progress = pow(min(1, floor(fixture.clock.now * 60) / 60 / 0.25), 2)
            fixture.window.currentFrame.size.width =
                (self.screen.width + (requested.width - self.screen.width) * progress).rounded()
        }
        let outcome = try fixture.engine.perform(.rightHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .applied)
        #expect(moves.points == [CGPoint(x: 600, y: 30)])
        #expect(fixture.window.currentFrame == CGRect(x: 600, y: 30, width: 600, height: 800))
    }

    @Test("A window that animates to a refused size moves on screen only when that animation ends")
    func animatedRefusal() throws {
        let fixture = fixture()
        let animation = Animation(fixture, minimumWidth: 900)
        #expect(throws: WindowError.timedOut) {
            try fixture.engine.perform(.rightHalf, selection: fixture.selection, displays: displays)
        }
        #expect(animation.moves.map(\.point) == [CGPoint(x: 600, y: 30), CGPoint(x: 300, y: 30)])
        #expect(try #require(animation.moves.last).time >= 0.25)
        fixture.clock.now += 1
        #expect(
            try fixture.window.frame(timeout: 1) == CGRect(x: 300, y: 30, width: 900, height: 800))
    }

    @Test("An app that drops the size of an animated Maximize gets it again, also when each poll takes 50 ms")
    func animatedMaximizeOnASlowMac() throws {
        let fixture = fixture()
        fixture.window.currentFrame = CGRect(x: 300, y: 430, width: 900, height: 400)
        fixture.clock.slowdown = 5.2
        let animation = Animation(fixture, minimumWidth: 900)
        animation.duration = 0.32
        animation.dropsSizeWhileMoving = true
        _ = try? fixture.engine.perform(.maximize, selection: fixture.selection, displays: displays)
        fixture.clock.now += 1
        #expect(try fixture.window.frame(timeout: 1) == screen)
    }

    @Test("When the early move fails, the window gets one more early move after the retry")
    func failedEarlyMove() throws {
        for fails in [true, false] {
            let fixture = fixture()
            var moves = 0
            var lastMove = 0.0
            fixture.window.sizeHandler = { size in
                fixture.window.currentFrame.size = CGSize(width: max(size.width, 900), height: size.height)
            }
            fixture.window.positionHandler = { point in
                moves += 1
                if moves == 2, fails { throw WindowError.rejected(AXError.cannotComplete.rawValue) }
                if moves != 2 { fixture.window.currentFrame.origin = point }
                lastMove = fixture.clock.now
            }
            let outcome = try fixture.engine.perform(
                .rightHalf, selection: fixture.selection, displays: displays)
            #expect(outcome == .sizeLimited)
            #expect(
                moves == 4, "the retry asks for the requested place again, in case the move only came late")
            #expect(lastMove < 0.2)
            #expect(fixture.clock.now < 0.35)
            #expect(fixture.window.currentFrame == CGRect(x: 300, y: 30, width: 900, height: 800))
        }
    }

    @Test("A repeat on a window that already has the limited size ends at once, and Restore still works")
    func repeatOfALimitedSize() throws {
        let fixture = fixture()
        fixture.window.sizeHandler = { size in
            fixture.window.currentFrame.size = CGSize(width: max(size.width, 700), height: size.height)
        }
        #expect(try run(.leftHalf, fixture) == .sizeLimited)
        let limited = fixture.window.currentFrame
        fixture.clock.now += 1
        let start = fixture.clock.now
        #expect(try run(.leftHalf, fixture) == .sizeLimited)
        #expect(fixture.clock.now - start < 0.01)
        #expect(fixture.window.currentFrame == limited)
        #expect(try run(.restore, fixture) == .applied)
        #expect(fixture.window.currentFrame == original)
    }

    @Test("An app that now accepts the size it limited before gets the size on the repeat")
    func repeatAfterTheLimitIsGone() throws {
        let fixture = fixture()
        fixture.window.sizeHandler = { size in
            fixture.window.currentFrame.size = CGSize(width: max(size.width, 700), height: size.height)
        }
        #expect(try run(.leftHalf, fixture) == .sizeLimited)
        fixture.clock.now += 1
        fixture.window.sizeHandler = nil
        #expect(try run(.leftHalf, fixture) == .applied)
        #expect(fixture.window.currentFrame == CGRect(x: 0, y: 30, width: 600, height: 800))
    }

    @Test("Only the same request on the same frame counts as a repeat, so a silent app still gives a timeout")
    func silentAppIsNotARepeat() throws {
        let fixture = fixture()
        let limited = CGRect(x: 0, y: 30, width: 700, height: 800)
        fixture.window.currentFrame = limited
        fixture.window.sizeHandler = { _ in }
        #expect(throws: WindowError.timedOut) { try run(.leftHalf, fixture) }
        #expect(throws: WindowError.timedOut) { try run(.leftHalf, fixture) }

        fixture.window.currentFrame = original
        fixture.window.sizeHandler = { _ in fixture.window.currentFrame.size = limited.size }
        #expect(try run(.leftHalf, fixture) == .sizeLimited)
        fixture.window.sizeHandler = { _ in }
        fixture.clock.now += 1
        #expect(throws: WindowError.timedOut) { try run(.topLeft, fixture) }
        fixture.window.currentFrame.size.width = 720
        let start = fixture.clock.now
        #expect(throws: WindowError.timedOut) { try run(.leftHalf, fixture) }
        #expect(fixture.clock.now - start >= 0.49)
    }

    @Test(
        "A silent app after a limited Right Half gives a timeout, because its window may still go off screen")
    func silentAppAwayFromTheRequestedOrigin() throws {
        let fixture = fixture()
        fixture.window.sizeHandler = { size in
            fixture.window.currentFrame.size = CGSize(width: max(size.width, 700), height: size.height)
        }
        #expect(try run(.rightHalf, fixture) == .sizeLimited)
        fixture.clock.now += 1
        fixture.window.sizeHandler = { _ in }
        fixture.window.positionHandler = { _ in }
        #expect(throws: WindowError.timedOut) { try run(.rightHalf, fixture) }
    }

    @Test(
        "A slow app ends at the place that its final size asks for, also when it answers after the command",
        arguments: [
            SlowApp(moveTime: 0, sizeStart: 0.4, sizeTime: 0.1),
            SlowApp(moveTime: 0.3, sizeStart: 0.4, sizeTime: 0.25),
            SlowApp(moveTime: 0.18, sizeStart: 0.24, sizeTime: 0, minimumWidth: 900),
        ])
    func slowApps(app: SlowApp) throws {
        let fixture = fixture()
        var moves: [(time: TimeInterval, point: CGPoint)] = []
        var size: (start: TimeInterval, from: CGSize, to: CGSize)?
        fixture.window.positionHandler = { moves.append((fixture.clock.now + app.moveTime, $0)) }
        fixture.window.sizeHandler = {
            let target = CGSize(width: max($0.width, app.minimumWidth), height: $0.height)
            if size?.to != target {
                size = (fixture.clock.now + app.sizeStart, fixture.window.currentFrame.size, target)
            }
        }
        fixture.window.readHandler = {
            while let next = moves.first, fixture.clock.now >= next.time {
                fixture.window.currentFrame.origin = next.point
                moves.removeFirst()
            }
            guard let size, fixture.clock.now >= size.start else { return }
            let done = app.sizeTime == 0 ? 1 : min(1, (fixture.clock.now - size.start) / app.sizeTime)
            fixture.window.currentFrame.size = CGSize(
                width: size.from.width + (size.to.width - size.from.width) * done,
                height: size.from.height + (size.to.height - size.from.height) * done)
        }
        _ = try? run(.rightHalf, fixture)
        for _ in 0..<WindowOperationEngine.lateSizeChecks {
            fixture.clock.now += WindowOperationEngine.lateSizeInterval
            fixture.engine.checkLateSizes(of: fixture.window)
        }
        fixture.clock.now += 1
        let width = max(600, app.minimumWidth)
        let end = CGRect(x: 1200 - width, y: 30, width: width, height: 800)
        #expect(try fixture.window.frame(timeout: 1) == end)
    }

    struct SlowApp: Sendable {
        let moveTime: TimeInterval
        let sizeStart: TimeInterval
        let sizeTime: TimeInterval
        var minimumWidth: CGFloat = 0
    }

    @Test(
        "A late size that the app rounds to whole characters still ends at the requested place",
        arguments: [0.5, 0.55, 0.6, 0.7])
    func lateSizeInWholeCharacters(sizeAt: TimeInterval) throws {
        let fixture = fixture()
        var size: CGSize?
        fixture.window.beforeCall = { _ in fixture.clock.now += 0.02 }
        fixture.window.sizeHandler = {
            size = CGSize(
                width: ($0.width / 7).rounded(.down) * 7, height: ($0.height / 17).rounded(.down) * 17)
        }
        fixture.window.readHandler = {
            if let size, fixture.clock.now >= sizeAt { fixture.window.currentFrame.size = size }
        }
        _ = try? run(.rightHalf, fixture)
        for _ in 0..<WindowOperationEngine.lateSizeChecks {
            fixture.clock.now += WindowOperationEngine.lateSizeInterval
            fixture.engine.checkLateSizes(of: fixture.window)
        }
        #expect(try fixture.window.frame(timeout: 1) == CGRect(x: 600, y: 30, width: 595, height: 799))
    }

    @Test("A size that still changes after the command moves the window only when it holds still")
    func lateSizeInSteps() throws {
        let fixture = fixture()
        _ = lateSize(fixture)
        #expect(try run(.rightHalf, fixture) == .sizeLimited)
        let moves = recordMoves(of: fixture)
        for width: CGFloat in [898, 898, 850, 750, 650, 650, 650] {
            fixture.window.currentFrame.size.width = width
            fixture.engine.checkLateSizes(of: fixture.window)
        }
        #expect(moves.points == [CGPoint(x: 550, y: 30)])
    }

    @Test("A late size does not push a restored window off screen")
    func lateSizeOfARestoreOffScreen() throws {
        let fixture = fixture()
        fixture.window.currentFrame = CGRect(x: 900, y: 160, width: 800, height: 500)
        #expect(try run(.leftHalf, fixture) == .applied)
        fixture.window.sizeHandler = { _ in fixture.window.currentFrame.size = CGSize(width: 600, height: 790)
        }
        #expect(try run(.restore, fixture) == .sizeLimited)
        #expect(fixture.window.currentFrame.origin == CGPoint(x: 600, y: 40))
        fixture.window.currentFrame.size = CGSize(width: 800, height: 500)
        fixture.engine.checkLateSizes(of: fixture.window)
        #expect(fixture.window.currentFrame == CGRect(x: 400, y: 160, width: 800, height: 500))
    }

    @Test("A size that the app rounds up by two points does not leave the window two points off screen")
    func roundedLateSize() throws {
        let fixture = fixture()
        fixture.window.sizeHandler = { _ in }
        fixture.window.readHandler = {
            guard fixture.clock.now >= 0.1 else { return }
            fixture.window.currentFrame.size = CGSize(width: 602, height: 800)
        }
        #expect(try run(.rightHalf, fixture) == .applied)
        fixture.engine.checkLateSizes(of: fixture.window)
        #expect(fixture.window.currentFrame == CGRect(x: 598, y: 30, width: 602, height: 800))
    }

    @Test("A repeat while the app still works on the size does not say that the app limited it")
    func repeatOnASlowApp() throws {
        let fixture = fixture()
        var size: CGSize?
        fixture.window.sizeHandler = { if size == nil { size = $0 } }
        fixture.window.readHandler = {
            if let size, fixture.clock.now >= 0.7 { fixture.window.currentFrame.size = size }
        }
        #expect(try run(.leftHalf, fixture) == .sizeLimited)
        #expect(try run(.leftHalf, fixture) == .applied)
        #expect(fixture.window.currentFrame == CGRect(x: 0, y: 30, width: 600, height: 800))
    }

    @Test("A size that comes only after the command still puts the window on the requested place")
    func sizeAfterTheCommand() throws {
        let fixture = fixture()
        let size = lateSize(fixture)
        #expect(try run(.rightHalf, fixture) == .sizeLimited)
        #expect(fixture.window.currentFrame == CGRect(x: 300, y: 30, width: 900, height: 800))
        fixture.engine.checkLateSizes(of: fixture.window)
        #expect(fixture.window.currentFrame.origin == CGPoint(x: 300, y: 30), "the size did not come yet")
        fixture.window.currentFrame.size = size
        fixture.engine.checkLateSizes(of: fixture.window)
        #expect(fixture.window.currentFrame == CGRect(x: 600, y: 30, width: 600, height: 800))
        let writes = fixture.window.writes.count
        fixture.window.currentFrame.origin = CGPoint(x: 300, y: 30)
        fixture.engine.checkLateSizes(of: fixture.window)
        #expect(fixture.window.writes.count == writes, "one late size gets one move")
        fixture.window.sizeHandler = { fixture.window.currentFrame.size = $0 }
        #expect(try run(.rightHalf, fixture) == .applied, "the late size is not kept as a limit")
    }

    @Test(
        "A late size does not move a window that the user moved, not even by one point",
        arguments: [CGPoint(x: 100, y: 200), CGPoint(x: 301, y: 30)])
    func userMovesBeforeTheLateSize(place: CGPoint) throws {
        let fixture = fixture()
        let size = lateSize(fixture)
        #expect(try run(.rightHalf, fixture) == .sizeLimited)
        fixture.window.currentFrame = CGRect(origin: place, size: size)
        fixture.engine.checkLateSizes(of: fixture.window)
        #expect(fixture.window.currentFrame == CGRect(origin: place, size: size))
    }

    @Test("A newer command on the window ends the wait for a late size, also when it fails")
    func newerCommandBeforeTheLateSize() throws {
        let fixture = fixture()
        let size = lateSize(fixture)
        #expect(try run(.rightHalf, fixture) == .sizeLimited)
        #expect(throws: WindowError.oneDisplay) { try run(.nextDisplay, fixture) }
        fixture.window.currentFrame.size = size
        let writes = fixture.window.writes.count
        fixture.engine.checkLateSizes(of: fixture.window)
        #expect(fixture.window.writes.count == writes)
    }

    @Test("The actor that ran the command also checks for a late size, with no further command")
    func lateSizeOnTheWorker() async throws {
        let worker = Worker(frame: original)
        #expect(await worker.rightHalf(on: displays) == .sizeLimited)
        try await waitFor { await worker.frame == CGRect(x: 600, y: 30, width: 600, height: 800) }
    }

    /// The same shape as the worker of `WindowController`.
    private actor Worker {
        private let window: FakeWindow
        private let engine: WindowOperationEngine
        var frame: CGRect { window.currentFrame }

        init(frame: CGRect) {
            window = FakeWindow(frame: frame)
            engine = WindowOperationEngine(
                accessibility: FakeWindowAccessibility(window: window), clock: SlowableClock())
        }

        func rightHalf(on displays: [DisplaySnapshot]) -> WindowOutcome? {
            let selection = engine.capture(ForeignProcess(42))
            window.sizeHandler = { [window] in
                window.currentFrame.size = CGSize(width: 900, height: $0.height)
            }
            let result = Result { try engine.perform(.rightHalf, selection: selection, displays: displays) }
            window.currentFrame.size = CGSize(width: 600, height: 800)
            return try? result.get()
        }
    }

    /// The app answers with a width of 900 during the command. The result is the size that it takes later.
    private func lateSize(_ fixture: Fixture) -> CGSize {
        fixture.window.sizeHandler = {
            fixture.window.currentFrame.size = CGSize(width: 900, height: $0.height)
        }
        return CGSize(width: 600, height: 800)
    }

    private func run(_ action: WindowAction, _ fixture: Fixture) throws -> WindowOutcome {
        try fixture.engine.perform(action, selection: fixture.selection, displays: displays)
    }

    private final class Moves {
        var points: [CGPoint] = []
        var times: [TimeInterval] = []
    }

    private func recordMoves(of fixture: Fixture) -> Moves {
        let moves = Moves()
        fixture.window.positionHandler = { point in
            moves.points.append(point)
            moves.times.append(fixture.clock.now)
            fixture.window.currentFrame.origin = point
        }
        return moves
    }

    /// Each write starts an animation from the frame of that moment to the newest target.
    private final class Animation {
        var duration: TimeInterval = 0.25
        var moves: [(point: CGPoint, time: TimeInterval)] = []
        var dropsSizeWhileMoving = false
        private let fixture: Fixture
        private var from: CGRect
        private var target: CGRect
        private var started: TimeInterval?

        init(_ fixture: Fixture, minimumWidth: CGFloat) {
            self.fixture = fixture
            from = fixture.window.currentFrame
            target = from
            fixture.window.readHandler = { [self] in advance() }
            fixture.window.sizeHandler = { [self] size in
                if dropsSizeWhileMoving, started == nil || fixture.clock.now - started! < duration {
                    return
                }
                aim(
                    CGRect(
                        origin: target.origin,
                        size: CGSize(width: max(size.width, minimumWidth), height: size.height)))
            }
            fixture.window.positionHandler = { [self] point in
                moves.append((point, fixture.clock.now))
                aim(CGRect(origin: point, size: target.size))
            }
        }

        private func aim(_ frame: CGRect) {
            advance()
            from = fixture.window.currentFrame
            target = frame
            started = fixture.clock.now
        }

        private func advance() {
            guard let started else { return }
            let progress = min(1, (fixture.clock.now - started) / duration)
            func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { progress == 1 ? b : a + (b - a) * progress }
            fixture.window.currentFrame = CGRect(
                x: between(from.minX, target.minX), y: between(from.minY, target.minY),
                width: between(from.width, target.width), height: between(from.height, target.height))
        }
    }

    private func fixture() -> Fixture {
        let clock = SlowableClock()
        let window = FakeWindow(frame: original)
        let engine = WindowOperationEngine(
            accessibility: FakeWindowAccessibility(window: window), clock: clock)
        return Fixture(
            clock: clock, window: window, engine: engine, selection: engine.capture(ForeignProcess(42)))
    }

    private struct Fixture {
        let clock: SlowableClock
        let window: FakeWindow
        let engine: WindowOperationEngine
        let selection: WindowSelection
    }
}

private final class SlowableClock: WindowOperationClock {
    private var time: TimeInterval = 0
    /// Each look at the clock costs a little time, so a read and the decision on it never have the same time.
    var now: TimeInterval {
        get {
            time += 0.000_01
            return time
        }
        set { time = newValue }
    }
    /// How many times longer than asked a sleep takes, as on a busy Mac.
    var slowdown = 1.0
    func sleep(for interval: TimeInterval) { now += interval * slowdown }
}
