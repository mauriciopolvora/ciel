import ApplicationServices
import CielCore
import Foundation
import Testing

@testable import CielApp

@Suite("Window operations")
struct WindowOperationTests {
    private let screen = CGRect(x: 0, y: 30, width: 1200, height: 800)
    private let original = CGRect(x: 150, y: 160, width: 800, height: 500)

    private var displays: [DisplaySnapshot] { [DisplaySnapshot(full: screen, visible: screen)] }

    @Test("The normal path writes size-position-size without waiting")
    func immediateSequence() throws {
        let fixture = fixture()
        let expected = WindowAction.leftHalf.frame(in: screen, current: original)
        let outcome = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .applied)
        #expect(fixture.window.currentFrame == expected)
        #expect(
            fixture.window.writes == [.size(expected.size), .position(expected.origin), .size(expected.size)])
        #expect(fixture.clock.now == 0)
    }

    @Test("The second size write repairs clamping at the old position")
    func repairsOldPositionClamp() throws {
        let fixture = fixture()
        fixture.window.currentFrame = CGRect(x: 1100, y: 160, width: 80, height: 300)
        fixture.window.sizeHandler = { size in
            fixture.window.currentFrame.size = CGSize(
                width: min(size.width, max(80, self.screen.maxX - fixture.window.currentFrame.minX)),
                height: size.height)
        }
        let expected = WindowAction.leftHalf.frame(in: screen, current: fixture.window.currentFrame)
        _ = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(fixture.window.currentFrame == expected)
        #expect(fixture.clock.now == 0)
    }

    @Test("A changed, repeated minimum-size response settles before the full deadline")
    func minimumSizeAndBounds() throws {
        let fixture = fixture()
        fixture.window.sizeHandler = { size in
            fixture.window.currentFrame.size = CGSize(width: max(size.width, 900), height: size.height)
        }
        let outcome = try fixture.engine.perform(.rightHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .sizeLimited)
        #expect(fixture.clock.now >= 0.24)
        #expect(fixture.clock.now < 0.35)
        #expect(fixture.window.currentFrame == CGRect(x: 300, y: 30, width: 900, height: 800))
        #expect(screen.contains(fixture.window.currentFrame))
        let restored = try fixture.engine.perform(.restore, selection: fixture.selection, displays: displays)
        #expect(restored == .sizeLimited)
    }

    @Test("An already-minimum-size window reserves time for a visibility correction")
    func unchangedMinimumSizeRemainsVisible() throws {
        let fixture = fixture()
        fixture.window.currentFrame = CGRect(x: 0, y: 30, width: 900, height: 800)
        fixture.window.sizeHandler = { _ in }
        let outcome = try fixture.engine.perform(.rightHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .sizeLimited)
        #expect(fixture.clock.now >= 0.44)
        #expect(fixture.clock.now <= 0.5)
        #expect(fixture.window.currentFrame == CGRect(x: 300, y: 30, width: 900, height: 800))
        #expect(screen.contains(fixture.window.currentFrame))
    }

    @Test("An unchanged size can be a delayed response, not a minimum size")
    func delayedSize() throws {
        let fixture = fixture()
        var requestedSize: CGSize?
        fixture.window.sizeHandler = { requestedSize = $0 }
        fixture.window.readHandler = {
            if fixture.clock.now >= 0.35, let requestedSize {
                fixture.window.currentFrame.size = requestedSize
            }
        }
        let outcome = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .applied)
        #expect(fixture.clock.now >= 0.35)
        #expect(fixture.clock.now <= 0.5)
    }

    @Test("A window that drops the first write gets it again 0.2 s later")
    func droppedWriteIsRetriedAfterTwoTenths() throws {
        let fixture = fixture()
        fixture.window.sizeHandler = { size in
            if fixture.clock.now > 0 { fixture.window.currentFrame.size = size }
        }
        fixture.window.positionHandler = { point in
            if fixture.clock.now > 0 { fixture.window.currentFrame.origin = point }
        }
        let outcome = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .applied)
        #expect(fixture.clock.now >= 0.2)
        #expect(fixture.clock.now < 0.25)
    }

    @Test("The retry moves the window back when the app moved it while resizing")
    func retryRepairsAMoveTheAppMade() throws {
        let fixture = fixture()
        fixture.window.currentFrame = CGRect(x: 0, y: 30, width: 800, height: 500)
        fixture.window.sizeHandler = { size in
            fixture.window.currentFrame.size = size
            fixture.window.currentFrame.origin.x = 50
        }
        let outcome = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .applied)
        #expect(fixture.window.currentFrame == CGRect(x: 0, y: 30, width: 600, height: 800))
    }

    @Test("A late response from a window that starts off screen still lands on the target")
    func lateResponseFromOffscreenWindow() throws {
        let fixture = fixture()
        fixture.window.currentFrame = CGRect(x: 600, y: 30, width: 900, height: 800)
        var requested = fixture.window.currentFrame
        fixture.window.sizeHandler = { requested.size = $0 }
        fixture.window.positionHandler = { requested.origin = $0 }
        fixture.window.readHandler = {
            if fixture.clock.now >= 0.48 { fixture.window.currentFrame = requested }
        }
        let outcome = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .applied)
        #expect(fixture.window.currentFrame == CGRect(x: 0, y: 30, width: 600, height: 800))
    }

    @Test("Changing animation frames are polled until they reach the target")
    func delayedAnimatedSize() throws {
        let fixture = fixture()
        var requestedSize = original.size
        fixture.window.sizeHandler = { requestedSize = $0 }
        fixture.window.readHandler = {
            let progress = min(1, floor(fixture.clock.now / 0.04) * 0.04 / 0.4)
            fixture.window.currentFrame.size = CGSize(
                width: self.original.width + (requestedSize.width - self.original.width) * progress,
                height: self.original.height + (requestedSize.height - self.original.height) * progress)
        }
        let outcome = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .applied)
        #expect(fixture.clock.now >= 0.4)
        #expect(fixture.clock.now <= 0.5)
    }

    @Test("Ignoring a change produces one timeout and no false restore history")
    func ignoredWrite() throws {
        let fixture = fixture()
        fixture.window.sizeHandler = { _ in }
        fixture.window.positionHandler = { _ in }
        #expect(throws: WindowError.timedOut) {
            try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        }
        #expect(fixture.clock.now == 0.5)
        #expect(throws: WindowError.noHistory) {
            try fixture.engine.perform(.restore, selection: fixture.selection, displays: displays)
        }
        #expect(fixture.clock.now == 0.5)
    }

    @Test("Rejected writes retain their error and restore Enhanced UI")
    func rejectedWriteRestoresEnhancedUI() throws {
        let fixture = fixture()
        fixture.window.enhanced = true
        fixture.window.sizeHandler = { _ in throw WindowError.rejected(AXError.cannotComplete.rawValue) }
        #expect(throws: WindowError.rejected(AXError.cannotComplete.rawValue)) {
            try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        }
        #expect(fixture.window.enhanced == true)
        #expect(fixture.window.writes.first == .enhancedUI(false))
        #expect(fixture.window.writes.last == .enhancedUI(true))
    }

    @Test("Successful commands restore Enhanced UI; unsupported mode is optional")
    func enhancedUIOnSuccess() throws {
        let fixture = fixture()
        fixture.window.enhanced = true
        _ = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(fixture.window.enhanced == true)
        #expect(fixture.window.writes.first == .enhancedUI(false))
        #expect(fixture.window.writes.last == .enhancedUI(true))

        fixture.window.writes.removeAll()
        fixture.window.enhanced = nil
        _ = try fixture.engine.perform(.rightHalf, selection: fixture.selection, displays: displays)
        #expect(!fixture.window.writes.contains(.enhancedUI(false)))
        #expect(!fixture.window.writes.contains(.enhancedUI(true)))
    }

    @Test("Timeout errors also restore Enhanced UI")
    func timeoutRestoresEnhancedUI() throws {
        let fixture = fixture()
        fixture.window.enhanced = true
        fixture.window.sizeHandler = { _ in }
        fixture.window.positionHandler = { _ in }
        #expect(throws: WindowError.timedOut) {
            try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        }
        #expect(fixture.window.enhanced == true)
        #expect(fixture.window.writes.last == .enhancedUI(true))
    }

    @Test("Permission errors perform no writes")
    func preconditions() throws {
        let fixture = fixture()
        fixture.accessibility.isTrusted = false
        #expect(throws: WindowError.permission) {
            try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        }
        #expect(fixture.window.writes.isEmpty)
    }

    @Test("A full-screen window leaves full screen, settles, then snaps on the screen it lands on")
    func leavesFullScreenFirst() throws {
        let fixture = fixture()
        let external = CGRect(x: 1200, y: 0, width: 1600, height: 900)
        let displays = [
            DisplaySnapshot(full: screen, visible: screen),
            DisplaySnapshot(full: external, visible: external),
        ]
        var landed = false
        fixture.window.fullScreen = true
        fixture.window.currentFrame = external
        fixture.window.exitHandler = {}
        fixture.window.fullScreenHandler = { fixture.clock.now < 0.2 }
        fixture.window.readHandler = {
            guard !landed else { return }
            let now = fixture.clock.now
            landed = now >= 0.45
            fixture.window.currentFrame =
                landed ? self.original : CGRect(x: 1600 - 900 * now, y: 100, width: 800, height: 500)
        }
        let outcome = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .applied)
        let expected = WindowAction.leftHalf.frame(in: screen, current: original)
        #expect(fixture.window.currentFrame == expected)
        #expect(
            fixture.window.writes == [
                .exitFullScreen, .size(expected.size), .position(expected.origin), .size(expected.size),
            ])
        #expect(fixture.clock.now >= 0.45 + FrameSettle.settleInterval)
        #expect(fixture.clock.now < FullScreenExit.budget)
    }

    @Test("Every command, minimize included, leaves full screen first")
    func minimizeLeavesFullScreen() throws {
        let fixture = fixture()
        fixture.window.fullScreen = true
        #expect(
            try fixture.engine.perform(.minimize, selection: fixture.selection, displays: displays)
                == .applied)
        #expect(fixture.window.writes == [.exitFullScreen, .minimize])
    }

    @Test("Leaving full screen on its own reports the exit and when the command's budget starts")
    func leaveFullScreenReportsTheExit() throws {
        let fixture = fixture()
        fixture.clock.now = 2
        let windowed = try fixture.engine.leaveFullScreen(.leftHalf, selection: fixture.selection)
        #expect(windowed == FullScreenCheck(leftFullScreen: false, budgetStart: 2))
        #expect(fixture.window.writes.isEmpty)
        fixture.window.fullScreen = true
        let check = try fixture.engine.leaveFullScreen(.leftHalf, selection: fixture.selection)
        #expect(check.leftFullScreen)
        #expect(check.budgetStart > 2)
        #expect(check.budgetStart == fixture.clock.now)
        #expect(fixture.window.writes == [.exitFullScreen])
    }

    @Test("The full screen check and the command share one frame deadline")
    func fullScreenCheckSharesBudget() throws {
        let fixture = fixture()
        fixture.window.beforeCall = { timeout in fixture.clock.now += min(0.08, timeout) }
        let check = try fixture.engine.leaveFullScreen(.leftHalf, selection: fixture.selection)
        #expect(throws: WindowError.timedOut) {
            try fixture.engine.perform(
                .leftHalf, selection: fixture.selection, displays: displays, budgetStart: check.budgetStart)
        }
        #expect(fixture.clock.now <= 0.5)
    }

    @Test("A window that stays in full screen fails at the deadline with no frame writes")
    func stuckInFullScreen() throws {
        let fixture = fixture()
        fixture.window.fullScreen = true
        fixture.window.exitHandler = {}
        #expect(throws: WindowError.fullScreen) {
            try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        }
        #expect(fixture.window.writes == [.exitFullScreen])
        #expect(fixture.clock.now <= FullScreenExit.budget)
    }

    @Test("A window that left full screen but still moves at the deadline takes the command")
    func stillMovingAtTheDeadline() throws {
        let fixture = fixture()
        var reachedDeadline = false
        fixture.window.fullScreen = true
        fixture.window.exitHandler = {}
        fixture.window.fullScreenHandler = { fixture.clock.now < 0.2 }
        fixture.window.readHandler = {
            reachedDeadline = reachedDeadline || fixture.clock.now >= FullScreenExit.budget - 0.03
            if !reachedDeadline {
                fixture.window.currentFrame = self.original.offsetBy(dx: 400 * fixture.clock.now, dy: 0)
            }
        }
        #expect(throws: Never.self) {
            try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        }
        #expect(reachedDeadline)
        #expect(fixture.window.writes.first == .exitFullScreen)
        #expect(fixture.window.writes.count > 1)
    }

    @Test("Leaving full screen waits for the flag and a frame that holds still")
    func fullScreenExitState() {
        var exit = FullScreenExit()
        let moving = CGRect(x: 400, y: 100, width: 800, height: 500)
        let settled = CGRect(x: 150, y: 160, width: 800, height: 500)
        let observations: [(Bool?, CGRect?, TimeInterval)] = [
            (true, settled, 0), (false, moving, 0.03), (false, settled, 0.06),
            (false, settled.offsetBy(dx: 2, dy: 0), 0.12), (nil, settled, 0.15), (false, settled, 0.18),
            (false, nil, 0.21), (false, settled, 0.24), (false, settled, 0.23 + FrameSettle.settleInterval),
            (false, settled, 0.25 + FrameSettle.settleInterval),
        ]
        let done = observations.map { exit.observe(fullScreen: $0.0, frame: $0.1, at: $0.2) }
        #expect(done == Array(repeating: false, count: observations.count - 1) + [true])
    }

    @Test("A nonresizable window can center, but cannot snap to a new size")
    func unsupportedResize() throws {
        let fixture = fixture()
        fixture.window.resizable = false
        #expect(throws: WindowError.unsupported) {
            try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        }
        #expect(fixture.window.writes.isEmpty)
        #expect(
            try fixture.engine.perform(.center, selection: fixture.selection, displays: displays) == .applied)
        #expect(fixture.window.currentFrame.size == original.size)
    }

    @Test("Window commands never target Ciel's own windows")
    func ownProcessIsNeverATarget() {
        let fixture = fixture()
        let own = fixture.engine.capture(ForeignProcess(ProcessInfo.processInfo.processIdentifier))
        #expect(throws: WindowError.noWindow) {
            try fixture.engine.perform(.leftHalf, selection: own, displays: displays)
        }
        #expect(fixture.window.writes.isEmpty)
    }

    @Test("Capture selections remain pinned when a later capture changes the focused window")
    func capturePinning() throws {
        let fixture = fixture()
        let another = FakeWindow(frame: CGRect(x: 300, y: 300, width: 400, height: 300))
        fixture.accessibility.window = another
        let later = fixture.engine.capture(ForeignProcess(42))
        _ = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(another.writes.isEmpty)
        #expect(fixture.window.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
        _ = try fixture.engine.perform(.rightHalf, selection: later, displays: displays)
        #expect(
            another.currentFrame == WindowAction.rightHalf.frame(in: screen, current: another.currentFrame))
    }

    @Test("Cross-display commands and restore keep their geometry")
    func crossDisplayAndRestore() throws {
        let fixture = fixture()
        let other = CGRect(x: -1600, y: -1000, width: 1600, height: 1000)
        let both = displays + [DisplaySnapshot(full: other, visible: other)]
        let expected = WindowGeometry.move(original, from: screen, to: other)
        #expect(
            try fixture.engine.perform(.nextDisplay, selection: fixture.selection, displays: both)
                == .applied)
        #expect(fixture.window.currentFrame == expected)
        #expect(
            try fixture.engine.perform(.restore, selection: fixture.selection, displays: both)
                == .applied)
        #expect(fixture.window.currentFrame == original)
        #expect(fixture.clock.now == 0)
    }

    @Test("Disconnected-display restore keeps the old window reachable")
    func disconnectedDisplayRestore() throws {
        let fixture = fixture()
        let other = CGRect(x: -1600, y: -1000, width: 1600, height: 1000)
        let both = displays + [DisplaySnapshot(full: other, visible: other)]
        _ = try fixture.engine.perform(.nextDisplay, selection: fixture.selection, displays: both)
        _ = try fixture.engine.perform(.maximize, selection: fixture.selection, displays: both)
        _ = try fixture.engine.perform(.restore, selection: fixture.selection, displays: displays)
        #expect(screen.contains(fixture.window.currentFrame))
    }

    @Test("Single-display and missing-window errors remain explicit")
    func missingTargets() throws {
        let fixture = fixture()
        #expect(throws: WindowError.oneDisplay) {
            try fixture.engine.perform(.nextDisplay, selection: fixture.selection, displays: displays)
        }
        let missing = fixture.engine.capture(nil)
        #expect(throws: WindowError.noWindow) {
            try fixture.engine.perform(.leftHalf, selection: missing, displays: displays)
        }
    }

    @Test("Minimize permits a delayed Dock response and has a single budget")
    func delayedMinimize() throws {
        let fixture = fixture()
        fixture.window.minimizeHandler = {}
        fixture.window.minimizedHandler = { fixture.clock.now >= 0.8 }
        #expect(
            try fixture.engine.perform(.minimize, selection: fixture.selection, displays: displays)
                == .applied)
        #expect(fixture.clock.now >= 0.8)
        #expect(fixture.clock.now <= 1)
    }

    @Test("Minimize retries transient Dock state-read failures within its total budget")
    func transientMinimizeReads() throws {
        let fixture = fixture()
        fixture.window.minimizeHandler = {}
        fixture.window.minimizedHandler = {
            if fixture.clock.now < 0.4 { throw WindowError.rejected(AXError.cannotComplete.rawValue) }
            return true
        }
        #expect(
            try fixture.engine.perform(.minimize, selection: fixture.selection, displays: displays)
                == .applied)
        #expect(fixture.clock.now >= 0.4)
        #expect(fixture.clock.now <= 1)
        #expect(fixture.window.writes == [.minimize])
    }

    @Test("Minimize does not retry permission failures as Dock delay")
    func permanentMinimizeReadFailure() throws {
        let fixture = fixture()
        fixture.window.minimizedHandler = { throw WindowError.permission }
        #expect(throws: WindowError.permission) {
            try fixture.engine.perform(.minimize, selection: fixture.selection, displays: displays)
        }
        #expect(fixture.clock.now == 0)
    }

    @Test("IPC calls and fallback attempts share the frame deadline")
    func callsShareBudget() throws {
        let fixture = fixture()
        fixture.window.beforeCall = { timeout in
            #expect(timeout > 0 && timeout <= 0.25)
            fixture.clock.now += min(0.08, timeout)
        }
        #expect(throws: WindowError.timedOut) {
            try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        }
        #expect(fixture.clock.now <= 0.5)
    }

    @Test("Accepted size changes retain an explicit position-limit message")
    func limitedPosition() throws {
        let fixture = fixture()
        fixture.window.positionHandler = { point in
            fixture.window.currentFrame.origin = CGPoint(x: max(100, point.x), y: point.y)
        }
        let outcome = try fixture.engine.perform(.leftHalf, selection: fixture.selection, displays: displays)
        #expect(outcome == .positionLimited)
        #expect(fixture.clock.now == 0.5)
    }

    @Test("Discord and other Electron apps with no focused or main window get their front usable window")
    func electronWindowList() throws {
        let hidden = FakeWindow(frame: original)
        hidden.minimized = true
        let visible = FakeWindow(frame: original)
        let behind = FakeWindow(frame: original)
        let lookup = windowLookup { accessibility, _ in accessibility.listed = [hidden, visible, behind] }
        #expect(
            try lookup.engine.perform(.leftHalf, selection: lookup.selection, displays: displays) == .applied)
        #expect(visible.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
        #expect(hidden.writes.isEmpty)
        #expect(behind.writes.isEmpty)
        #expect(lookup.clock.now == 0)
    }

    @Test("When the active app has no window, the command moves the Discord window in front on screen")
    func discordInFrontOfAnActiveAppWithNoWindow() throws {
        let own = ProcessInfo.processInfo.processIdentifier
        let finder: pid_t = 342
        let discord: pid_t = 6605
        for active in [ForeignProcess(finder), ForeignProcess(own)] {
            let chat = FakeWindow(frame: original)
            let accessibility = FakeWindowAccessibility(window: nil)
            accessibility.apps[discord] = FakeWindowAccessibility(window: nil)
            accessibility.apps[discord]?.listed = [chat]
            accessibility.owners = [own, finder, 7001, 7001, discord, 42]
            let engine = WindowOperationEngine(accessibility: accessibility, clock: FakeWindowClock())
            let selection = engine.capture(active)
            #expect(try engine.perform(.leftHalf, selection: selection, displays: displays) == .applied)
            #expect(accessibility.pids == [finder, 7001, discord])
            #expect(chat.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
        }
    }

    @Test("Finder's desktop as its focused and main window is not a target, so the window in front moves")
    func finderDesktopIsNotAWindow() throws {
        let desktop = FakeWindow(frame: CGRect(x: 0, y: 0, width: 1200, height: 830))
        desktop.isWindowRole = false
        let chat = FakeWindow(frame: original)
        let finder = FakeWindowAccessibility(window: desktop)
        finder.main = desktop
        let accessibility = FakeWindowAccessibility(window: nil)
        accessibility.apps[342] = finder
        accessibility.apps[6605] = FakeWindowAccessibility(window: chat)
        accessibility.owners = [6605]
        let engine = WindowOperationEngine(accessibility: accessibility, clock: FakeWindowClock())
        let selection = engine.capture(ForeignProcess(342))
        #expect(try engine.perform(.leftHalf, selection: selection, displays: displays) == .applied)
        #expect(chat.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
        #expect(desktop.writes.isEmpty)
    }

    @Test("A busy role read on the focused window retries, so the main window behind it does not move")
    func busyRoleReadOnFocusedWindow() throws {
        let dialog = FakeWindow(frame: original)
        var reads = 0
        dialog.roleHandler = {
            reads += 1
            if reads == 1 { throw WindowError.rejected(AXError.cannotComplete.rawValue) }
            return true
        }
        let document = FakeWindow(frame: CGRect(x: 40, y: 40, width: 900, height: 700))
        let accessibility = FakeWindowAccessibility(window: dialog)
        accessibility.main = document
        let engine = WindowOperationEngine(accessibility: accessibility, clock: FakeWindowClock())
        let selection = engine.capture(ForeignProcess(342))
        #expect(try engine.perform(.leftHalf, selection: selection, displays: displays) == .applied)
        #expect(reads == 2)
        #expect(dialog.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
        #expect(document.writes.isEmpty)
    }

    @Test("A busy app in front of Discord times out, and the command still moves the Discord window")
    func busyAppInFrontOfDiscord() throws {
        let clock = FakeWindowClock()
        let chat = FakeWindow(frame: original)
        let busy = FakeWindowAccessibility(window: FakeWindow(frame: original))
        busy.readHandler = { timeout in
            clock.now += timeout
            throw WindowError.rejected(AXError.cannotComplete.rawValue)
        }
        let accessibility = FakeWindowAccessibility(window: nil)
        accessibility.apps[7002] = busy
        accessibility.apps[6605] = FakeWindowAccessibility(window: chat)
        accessibility.owners = [7002, 6605]
        let engine = WindowOperationEngine(accessibility: accessibility, clock: clock)
        let selection = engine.capture(ForeignProcess(342))
        #expect(try engine.perform(.leftHalf, selection: selection, displays: displays) == .applied)
        #expect(accessibility.pids == [342, 7002, 6605])
        #expect(chat.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
    }

    @Test("When every app on screen is busy, the command gives the timeout message")
    func everyAppOnScreenBusy() {
        let clock = FakeWindowClock()
        let busy = FakeWindowAccessibility(window: FakeWindow(frame: original))
        busy.readHandler = { timeout in
            clock.now += timeout
            throw WindowError.rejected(AXError.cannotComplete.rawValue)
        }
        let accessibility = FakeWindowAccessibility(window: nil)
        accessibility.apps[7002] = busy
        accessibility.owners = [7002]
        let engine = WindowOperationEngine(accessibility: accessibility, clock: clock)
        let selection = engine.capture(ForeignProcess(342))
        #expect(throws: WindowError.timedOut) {
            try engine.perform(.leftHalf, selection: selection, displays: displays)
        }
    }

    @Test("An active app with a window stays the target, and the screen is not read")
    func activeAppWithAWindowIsTheTarget() throws {
        let front = FakeWindow(frame: original)
        let discord = FakeWindow(frame: original)
        var accessibility: FakeWindowAccessibility?
        let lookup = windowLookup { fake, _ in
            fake.window = front
            fake.apps[6605] = FakeWindowAccessibility(window: discord)
            fake.owners = [6605, 42]
            accessibility = fake
        }
        _ = try lookup.engine.perform(.leftHalf, selection: lookup.selection, displays: displays)
        #expect(front.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
        #expect(discord.writes.isEmpty)
        #expect(accessibility?.ownersRead == false)
    }

    @Test("Window owners keep the screen order and skip menu bar, invisible and empty windows")
    func screenWindowOwners() {
        let windows = [
            ScreenWindow(pid: 1, layer: 25, alpha: 1, bounds: original),
            ScreenWindow(pid: 2, layer: 0, alpha: 0, bounds: original),
            ScreenWindow(pid: 3, layer: 0, alpha: 1, bounds: .zero),
            ScreenWindow(pid: 6605, layer: 0, alpha: 1, bounds: original),
            ScreenWindow(pid: 42, layer: 0, alpha: 0.5, bounds: original),
        ]
        #expect(ScreenWindow.owners(windows) == [6605, 42])
    }

    @Test("An app with no focused window gets its main window before its window list")
    func mainWindowFallback() throws {
        let main = FakeWindow(frame: original)
        let listed = FakeWindow(frame: original)
        let lookup = windowLookup { accessibility, _ in
            accessibility.main = main
            accessibility.listed = [listed]
        }
        _ = try lookup.engine.perform(.leftHalf, selection: lookup.selection, displays: displays)
        #expect(main.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
        #expect(listed.writes.isEmpty)
    }

    @Test("A busy app that cannot complete its first window reads is asked again within the lookup budget")
    func busyApplication() throws {
        let window = FakeWindow(frame: original)
        let lookup = windowLookup { accessibility, clock in
            accessibility.window = window
            accessibility.readHandler = { timeout in
                #expect(timeout > 0 && timeout <= 0.25)
                guard clock.now >= 0.5 else {
                    clock.now += timeout
                    throw WindowError.rejected(AXError.cannotComplete.rawValue)
                }
            }
        }
        #expect(lookup.clock.now >= 0.5)
        #expect(lookup.clock.now <= 1)
        _ = try lookup.engine.perform(.leftHalf, selection: lookup.selection, displays: displays)
        #expect(window.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
    }

    @Test("An app that stays busy through each 1 s lookup gives a timeout, not the no-window message")
    func stuckApplication() {
        let window = FakeWindow(frame: original)
        let lookup = windowLookup { accessibility, clock in
            accessibility.window = window
            accessibility.readHandler = { timeout in
                #expect(timeout > 0 && timeout <= 0.25)
                clock.now += timeout
                throw WindowError.rejected(AXError.cannotComplete.rawValue)
            }
        }
        #expect(lookup.clock.now > 0.99 && lookup.clock.now < 1.01)
        #expect(throws: WindowError.timedOut) {
            try lookup.engine.perform(.leftHalf, selection: lookup.selection, displays: displays)
        }
        #expect(lookup.clock.now > 1.99 && lookup.clock.now < 2.01)
        #expect(window.writes.isEmpty)
    }

    @Test("A window that the command's own lookup finds late still gets the full layout budget")
    func lateLookupKeepsLayoutBudget() throws {
        let window = FakeWindow(frame: original)
        let lookup = windowLookup { accessibility, clock in
            accessibility.window = window
            accessibility.readHandler = { timeout in
                guard clock.now >= 1.6 else {
                    clock.now += timeout
                    throw WindowError.rejected(AXError.cannotComplete.rawValue)
                }
            }
        }
        let check = try lookup.engine.leaveFullScreen(.leftHalf, selection: lookup.selection)
        #expect(check.budgetStart >= 1.6)
        let outcome = try lookup.engine.perform(
            .leftHalf, selection: lookup.selection, displays: displays, budgetStart: check.budgetStart)
        #expect(outcome == .applied)
        #expect(window.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
    }

    @Test("A window that cannot be read does not hide a usable window behind it")
    func unreadableWindowInList() throws {
        let busy = FakeWindow(frame: original)
        busy.readHandler = { throw WindowError.rejected(AXError.cannotComplete.rawValue) }
        let refused = FakeWindow(frame: original)
        refused.readHandler = { throw WindowError.rejected(AXError.failure.rawValue) }
        let slow = FakeWindow(frame: original)
        slow.readHandler = { throw WindowError.timedOut }
        let movable = FakeWindow(frame: original)
        let lookup = windowLookup { accessibility, _ in
            accessibility.listed = [busy, refused, slow, movable]
        }
        _ = try lookup.engine.perform(.leftHalf, selection: lookup.selection, displays: displays)
        #expect(movable.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
        #expect(busy.writes.isEmpty)
        #expect(refused.writes.isEmpty)
        #expect(slow.writes.isEmpty)
    }

    @Test("A refused focused or main window read still reaches the window list")
    func refusedAttributeReads() throws {
        let window = FakeWindow(frame: original)
        let lookup = windowLookup { accessibility, _ in
            accessibility.focusedError = WindowError.rejected(AXError.failure.rawValue)
            accessibility.mainError = WindowError.rejected(AXError.failure.rawValue)
            accessibility.listed = [window]
        }
        _ = try lookup.engine.perform(.leftHalf, selection: lookup.selection, displays: displays)
        #expect(window.currentFrame == WindowAction.leftHalf.frame(in: screen, current: original))
        #expect(lookup.clock.now == 0)
    }

    @Test("A permission error in the window lookup keeps the permission message")
    func lookupPermission() {
        let lookup = windowLookup { accessibility, _ in
            accessibility.readHandler = { _ in throw WindowError.permission }
        }
        #expect(throws: WindowError.permission) {
            try lookup.engine.perform(.leftHalf, selection: lookup.selection, displays: displays)
        }
    }

    @Test("An app with only minimized or closed windows, or none, gives no window")
    func noUsableWindow() {
        let minimized = FakeWindow(frame: original)
        minimized.minimized = true
        let closed = FakeWindow(frame: original)
        closed.readHandler = { throw WindowError.noWindow }
        let cases: [(main: FakeWindow?, listed: [FakeWindow])] = [
            (nil, []), (nil, [minimized]), (minimized, [minimized]),
            (nil, [closed]), (closed, [minimized, closed]),
        ]
        for (main, listed) in cases {
            let lookup = windowLookup { accessibility, _ in
                accessibility.main = main
                accessibility.listed = listed
            }
            #expect(throws: WindowError.noWindow) {
                try lookup.engine.perform(.leftHalf, selection: lookup.selection, displays: displays)
            }
            #expect(lookup.clock.now == 0)
        }
        #expect(minimized.writes.isEmpty)
        #expect(closed.writes.isEmpty)
    }

    private func windowLookup(
        _ configure: (FakeWindowAccessibility, FakeWindowClock) -> Void
    ) -> (engine: WindowOperationEngine, selection: WindowSelection, clock: FakeWindowClock) {
        let clock = FakeWindowClock()
        let accessibility = FakeWindowAccessibility(window: nil)
        configure(accessibility, clock)
        let engine = WindowOperationEngine(accessibility: accessibility, clock: clock)
        return (engine, engine.capture(ForeignProcess(42)), clock)
    }

    private func fixture() -> Fixture {
        let clock = FakeWindowClock()
        let window = FakeWindow(frame: original)
        let accessibility = FakeWindowAccessibility(window: window)
        let engine = WindowOperationEngine(accessibility: accessibility, clock: clock)
        return Fixture(
            clock: clock, window: window, accessibility: accessibility, engine: engine,
            selection: engine.capture(ForeignProcess(42)))
    }

    private struct Fixture {
        let clock: FakeWindowClock
        let window: FakeWindow
        let accessibility: FakeWindowAccessibility
        let engine: WindowOperationEngine
        let selection: WindowSelection
    }
}

private final class FakeWindowClock: WindowOperationClock {
    var now: TimeInterval = 0
    func sleep(for interval: TimeInterval) { now += interval }
}

private final class FakeWindowAccessibility: WindowAccessibility, ApplicationWindows {
    var isTrusted = true
    var window: (any WindowAccess)?
    var main: (any WindowAccess)?
    var listed: [any WindowAccess] = []
    var readHandler: ((TimeInterval) throws -> Void)?
    var focusedError: (any Error)?
    var mainError: (any Error)?

    init(window: (any WindowAccess)?) { self.window = window }
    var apps: [pid_t: FakeWindowAccessibility] = [:]
    var owners: [pid_t] = []
    private(set) var pids: [pid_t] = []
    private(set) var ownersRead = false
    func application(pid: pid_t) -> any ApplicationWindows {
        pids.append(pid)
        return apps[pid] ?? self
    }
    func windowOwners() -> [pid_t] {
        ownersRead = true
        return owners
    }
    func focusedWindow(timeout: TimeInterval) throws -> (any WindowAccess)? {
        try readHandler?(timeout)
        if let focusedError { throw focusedError }
        return window
    }
    func mainWindow(timeout: TimeInterval) throws -> (any WindowAccess)? {
        try readHandler?(timeout)
        if let mainError { throw mainError }
        return main
    }
    func windows(timeout: TimeInterval) throws -> [any WindowAccess] {
        try readHandler?(timeout)
        return listed
    }
}

private final class FakeWindow: WindowAccess {
    enum Write: Equatable {
        case size(CGSize)
        case position(CGPoint)
        case enhancedUI(Bool)
        case minimize
        case exitFullScreen
    }
    var currentFrame: CGRect
    var writes: [Write] = []
    var fullScreen = false
    var fullScreenHandler: (() -> Bool)?
    var exitHandler: (() -> Void)?
    var resizable = true
    var movable = true
    var minimized = false
    var isWindowRole = true
    var roleHandler: (() throws -> Bool)?
    var enhanced: Bool?
    var sizeHandler: ((CGSize) throws -> Void)?
    var positionHandler: ((CGPoint) throws -> Void)?
    var readHandler: (() throws -> Void)?
    var minimizeHandler: (() throws -> Void)?
    var minimizedHandler: (() throws -> Bool)?
    var beforeCall: ((TimeInterval) -> Void)?

    init(frame: CGRect) { currentFrame = frame }
    func isSameWindow(as other: any WindowAccess) -> Bool { self === other }
    func frame(timeout: TimeInterval) throws -> CGRect {
        beforeCall?(timeout)
        try readHandler?()
        return currentFrame
    }
    func isFullScreen(timeout: TimeInterval) throws -> Bool {
        beforeCall?(timeout)
        return fullScreenHandler?() ?? fullScreen
    }
    func exitFullScreen(timeout: TimeInterval) throws {
        beforeCall?(timeout)
        writes.append(.exitFullScreen)
        if let exitHandler { exitHandler() } else { fullScreen = false }
    }
    func isSettable(_ attribute: WindowAttribute, timeout: TimeInterval) throws -> Bool {
        beforeCall?(timeout)
        switch attribute {
        case .position: return movable
        case .size: return resizable
        case .minimized: return true
        }
    }
    func setSize(_ size: CGSize, timeout: TimeInterval) throws {
        beforeCall?(timeout)
        writes.append(.size(size))
        if let sizeHandler { try sizeHandler(size) } else { currentFrame.size = size }
    }
    func setPosition(_ point: CGPoint, timeout: TimeInterval) throws {
        beforeCall?(timeout)
        writes.append(.position(point))
        if let positionHandler { try positionHandler(point) } else { currentFrame.origin = point }
    }
    func isMinimized(timeout: TimeInterval) throws -> Bool {
        beforeCall?(timeout)
        return try minimizedHandler?() ?? minimized
    }
    func isWindow(timeout: TimeInterval) throws -> Bool {
        beforeCall?(timeout)
        return try roleHandler?() ?? isWindowRole
    }
    func minimize(timeout: TimeInterval) throws {
        beforeCall?(timeout)
        writes.append(.minimize)
        if let minimizeHandler { try minimizeHandler() } else { minimized = true }
    }
    func enhancedUI(timeout: TimeInterval) throws -> Bool? {
        beforeCall?(timeout)
        return enhanced
    }
    func setEnhancedUI(_ enabled: Bool, timeout: TimeInterval) throws {
        beforeCall?(timeout)
        writes.append(.enhancedUI(enabled))
        enhanced = enabled
    }
}
