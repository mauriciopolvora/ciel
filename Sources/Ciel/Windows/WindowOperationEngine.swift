import CielCore
import Foundation

final class WindowSelection: Hashable, Sendable {
    fileprivate let id = UUID()
    private let onRelease: (@Sendable (UUID) -> Void)?

    init(onRelease: (@Sendable (UUID) -> Void)? = nil) { self.onRelease = onRelease }
    deinit { onRelease?(id) }
    static func == (lhs: WindowSelection, rhs: WindowSelection) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct FullScreenCheck: Equatable, Sendable {
    let leftFullScreen: Bool
    let budgetStart: TimeInterval
}

/// What a lookup found, for the engine to pin.
struct WindowLookup {
    fileprivate let pid: pid_t?
    fileprivate let window: (any WindowAccess)?
}

protocol WindowOperationClock {
    var now: TimeInterval { get }
    func sleep(for interval: TimeInterval)
}

struct SystemWindowClock: WindowOperationClock {
    var now: TimeInterval { Now.uptime }
    /// macOS groups the wakeups of an app that is not in front, which turns a `Thread.sleep` of 10 ms into 40 to 80 ms.
    func sleep(for interval: TimeInterval) {
        let done = DispatchSemaphore(value: 0)
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .global(qos: .userInteractive))
        timer.schedule(
            deadline: DispatchTime(uptimeNanoseconds: Now.nanoseconds) + interval, leeway: .nanoseconds(0))
        timer.setEventHandler { done.signal() }
        timer.resume()
        done.wait()
        timer.cancel()
    }
}

final class WindowOperationEngine {
    private struct Capture {
        let selectionID: UUID
        let pid: pid_t?
        var window: (any WindowAccess)?
    }

    /// Where Ciel put a window with a refused size, and where it goes when the app takes the size after the command.
    private final class OnScreenMove {
        let window: any WindowAccess
        let requested: CGRect
        let visible: CGRect
        var origin: CGPoint
        var lastSize: CGSize?

        init(window: any WindowAccess, origin: CGPoint, requested: CGRect, visible: CGRect) {
            self.window = window
            self.origin = origin
            self.requested = requested
            self.visible = visible
        }
    }

    private let accessibility: any WindowAccessibility
    private let clock: any WindowOperationClock
    private var captures: [Capture] = []
    private var history: [(window: any WindowAccess, frame: CGRect)] = []
    /// The frame that each window ended at when its app limited the size, with the frame that Ciel had asked for.
    private var limits: [(window: any WindowAccess, desired: CGRect, frame: CGRect, at: TimeInterval)] = []
    private var onScreenMoves: [OnScreenMove] = []
    static let lateSizeChecks = 5
    static let lateSizeInterval: TimeInterval = 0.2
    /// A command that comes during a check waits for it.
    private static let lateSizeTimeout: TimeInterval = 0.05
    static let frameBudget: TimeInterval = 0.5
    /// A slow app can still take the size after the command ends, so only an older limit is an answer.
    private static let limitAge: TimeInterval = 1
    private static let minimizeBudget: TimeInterval = 1
    private static let callTimeout: TimeInterval = 0.25
    private static let pollInterval: TimeInterval = 0.01
    private static let enhancedUIRestoreTimeout: TimeInterval = 0.05
    private static let lookupBudget: TimeInterval = 1
    private static let lookupRetryInterval: TimeInterval = 0.05

    private static func budget(for action: WindowAction) -> TimeInterval {
        action == .minimize ? minimizeBudget : frameBudget
    }

    init(accessibility: any WindowAccessibility, clock: any WindowOperationClock) {
        self.accessibility = accessibility
        self.clock = clock
    }

    func capture(_ process: ForeignProcess?) -> WindowSelection {
        pin(Self.lookUp(process, accessibility: accessibility, clock: clock))
    }

    /// Static, so it cannot touch the captures or the restore history: it is safe on another queue than the commands.
    static func lookUp(
        _ process: ForeignProcess?, accessibility: any WindowAccessibility,
        clock: any WindowOperationClock
    ) -> WindowLookup {
        guard accessibility.isTrusted else { return WindowLookup(pid: nil, window: nil) }
        let window = try? frontWindow(active: process?.pid, accessibility: accessibility, clock: clock)
        return WindowLookup(pid: process?.pid, window: window)
    }

    func pin(_ found: WindowLookup, onRelease: (@Sendable (UUID) -> Void)? = nil) -> WindowSelection {
        let selection = WindowSelection(onRelease: onRelease)
        captures.append(Capture(selectionID: selection.id, pid: found.pid, window: found.window))
        return selection
    }

    func releaseCapture(_ id: UUID) { captures.removeAll { $0.selectionID == id } }

    func leaveFullScreen(_ action: WindowAction, selection: WindowSelection) throws -> FullScreenCheck {
        let window = try window(for: selection)
        let start = clock.now
        let budget = Budget(clock: clock, duration: Self.budget(for: action), from: start)
        let left = try leaveFullScreen(window, check: budget)
        return FullScreenCheck(leftFullScreen: left, budgetStart: left ? clock.now : start)
    }

    func perform(
        _ action: WindowAction, selection: WindowSelection, displays: [DisplaySnapshot],
        budgetStart: TimeInterval? = nil, isolation: isolated (any Actor)? = #isolation
    ) throws -> WindowOutcome {
        let window = try window(for: selection)
        onScreenMoves.removeAll { $0.window.isSameWindow(as: window) }
        defer { followOnScreenMove(of: window, isolation: isolation) }
        let duration = Self.budget(for: action)
        var budget = Budget(clock: clock, duration: duration, from: budgetStart ?? clock.now)
        let leftFullScreen = try leaveFullScreen(window, check: budget)
        if leftFullScreen { budget = Budget(clock: clock, duration: duration, from: clock.now) }
        if action == .minimize {
            try minimize(window, budget: budget)
            return .applied
        }

        let original = try window.frame(timeout: budget.timeout())
        guard let index = WindowGeometry.displayIndex(for: original, displays: displays.map(\.full)) else {
            throw WindowError.noWindow
        }
        let source = displays[index].visible
        var targetVisible = source
        let desired: CGRect
        if action == .restore {
            guard let saved = history.last(where: { $0.window.isSameWindow(as: window) }) else {
                throw WindowError.noHistory
            }
            var restored = saved.frame
            if !displays.contains(where: { $0.visible.intersects(restored) }) {
                restored = WindowAction.center.frame(in: source, current: restored)
            }
            desired = restored
            if let destination = WindowGeometry.displayIndex(for: desired, displays: displays.map(\.full)) {
                targetVisible = displays[destination].visible
            }
        } else if action == .nextDisplay || action == .previousDisplay {
            guard displays.count > 1 else { throw WindowError.oneDisplay }
            let offset = action == .nextDisplay ? 1 : displays.count - 1
            targetVisible = displays[(index + offset) % displays.count].visible
            desired = WindowGeometry.move(original, from: source, to: targetVisible)
        } else {
            desired = action.frame(in: source, current: original)
        }

        guard try window.isSettable(.position, timeout: budget.timeout()) else {
            throw WindowError.unsupported
        }
        let canResize = try window.isSettable(.size, timeout: budget.timeout())
        if !canResize && desired.size != original.size { throw WindowError.unsupported }

        // Only the size can still change here, so an app that answers after this command ends at the desired frame.
        let repeatsLimit = limits.contains {
            $0.window.isSameWindow(as: window) && $0.desired == desired && $0.frame == original
                && original.origin == desired.origin && clock.now - $0.at >= Self.limitAge
        }

        let actual = try withEnhancedUserInterfaceDisabled(window, budget: budget) {
            try update(
                window, from: original, to: desired, canResize: canResize,
                crossesDisplay: targetVisible != source, budget: budget)
            if repeatsLimit, try window.frame(timeout: budget.timeout()) == original { return original }
            let settled = try waitForFrame(
                window, original: original, desired: desired, canResize: canResize,
                visible: targetVisible, budget: budget)
            return try keepReachable(window, settled, desired: desired, in: targetVisible, budget: budget)
        }

        if repeatsLimit, actual == original { return .sizeLimited }
        limits.removeAll { $0.window.isSameWindow(as: window) }
        if !FrameSettle.matches(actual.size, desired.size) {
            limits.append((window, desired, actual, clock.now))
            if limits.count > 24 { limits.removeFirst() }
        }
        history.removeAll { $0.window.isSameWindow(as: window) }
        history.append((window, original))
        if history.count > 24 { history.removeFirst() }
        if !FrameSettle.matches(actual.size, desired.size) { return .sizeLimited }
        if !FrameSettle.matches(actual.origin, desired.origin) { return .positionLimited }
        return .applied
    }

    private func followOnScreenMove(of window: any WindowAccess, isolation: isolated (any Actor)?) {
        guard isolation != nil, let move = onScreenMoves.first(where: { $0.window.isSameWindow(as: window) })
        else { return }
        Task {
            _ = isolation
            for _ in 0..<Self.lateSizeChecks where onScreenMoves.contains(where: { $0 === move }) {
                try? await Task.sleep(for: .seconds(Self.lateSizeInterval))
                checkLateSizes(of: move.window)
            }
            onScreenMoves.removeAll { $0 === move }
        }
    }

    private func remember(
        _ window: any WindowAccess, movedTo origin: CGPoint, for desired: CGRect, in visible: CGRect
    ) {
        onScreenMoves.removeAll { $0.window.isSameWindow(as: window) }
        onScreenMoves.append(
            OnScreenMove(window: window, origin: origin, requested: desired, visible: visible))
    }

    /// Ciel owes the requested place to a window that got its size only after the command.
    /// It moves the window only from the exact place where Ciel put it, so never one that the user moved.
    func checkLateSizes(of window: any WindowAccess) {
        guard let move = onScreenMoves.first(where: { $0.window.isSameWindow(as: window) }),
            let frame = try? window.frame(timeout: Self.lateSizeTimeout)
        else { return }
        // An app can round the size, for example to whole characters. Such a size counts when it held still since the
        // last look, so an animation does not move the window at each step.
        let isFinal = FrameSettle.matches(frame.size, move.requested.size) || frame.size == move.lastSize
        move.lastSize = frame.size
        let place = FrameSettle.reachableOrigin(
            CGRect(origin: move.requested.origin, size: frame.size), in: move.visible)
        guard isFinal, frame.origin == move.origin, !FrameSettle.matches(place, move.origin) else { return }
        move.origin = place
        try? window.setPosition(place, timeout: Self.lateSizeTimeout)
    }

    private func window(for selection: WindowSelection) throws -> any WindowAccess {
        guard accessibility.isTrusted else { throw WindowError.permission }
        guard let captureIndex = captures.firstIndex(where: { $0.selectionID == selection.id }) else {
            throw WindowError.noWindow
        }
        if captures[captureIndex].window == nil {
            captures[captureIndex].window = try Self.frontWindow(
                active: captures[captureIndex].pid, accessibility: accessibility, clock: clock)
        }
        guard let window = captures[captureIndex].window else { throw WindowError.noWindow }
        return window
    }

    private static func frontWindow(
        active: pid_t?, accessibility: any WindowAccessibility, clock: any WindowOperationClock
    ) throws -> (any WindowAccess)? {
        if let active,
            let window = try frontWindow(in: accessibility.application(pid: active), clock: clock)
        {
            return window
        }
        var tried: Set<pid_t> = active.map { [$0] } ?? []
        var busy = false
        for owner in accessibility.windowOwners() {
            guard ForeignProcess(owner) != nil, tried.insert(owner).inserted else { continue }
            do {
                if let window = try frontWindow(in: accessibility.application(pid: owner), clock: clock) {
                    return window
                }
            } catch WindowError.timedOut {
                busy = true
            }
        }
        if busy { throw WindowError.timedOut }
        return nil
    }

    private static func frontWindow(
        in app: any ApplicationWindows, clock: any WindowOperationClock
    ) throws -> (any WindowAccess)? {
        let budget = Budget(clock: clock, duration: lookupBudget)
        while true {
            do {
                return try front(in: app, budget: budget)
            } catch is LookupBusy {
                try budget.pause(Self.lookupRetryInterval)
            }
        }
    }

    private static func front(in app: any ApplicationWindows, budget: Budget) throws -> (any WindowAccess)? {
        var busy = false
        let focused = try attempt(&busy, budget: budget) { try app.focusedWindow(timeout: budget.timeout()) }
        if let focused {
            var roleBusy = false
            if try isWindow(focused, budget: budget, busy: &roleBusy) { return focused }
            if roleBusy { throw LookupBusy() }
        }
        let main = try attempt(&busy, budget: budget) { try app.mainWindow(timeout: budget.timeout()) }
        if let main, try isUsable(main, budget: budget, busy: &busy) { return main }
        let listed = try attempt(&busy, budget: budget) { try app.windows(timeout: budget.timeout()) } ?? []
        for window in listed where try isUsable(window, budget: budget, busy: &busy) {
            return window
        }
        if busy { throw LookupBusy() }
        return nil
    }

    private static func isWindow(
        _ window: any WindowAccess, budget: Budget, busy: inout Bool
    ) throws -> Bool {
        try attempt(&busy, budget: budget) { try window.isWindow(timeout: budget.timeout()) } == true
    }

    private static func isUsable(
        _ window: any WindowAccess, budget: Budget, busy: inout Bool
    ) throws -> Bool {
        let frame = try attempt(&busy, budget: budget) { () throws -> CGRect? in
            if try !window.isWindow(timeout: budget.timeout()) { return nil }
            if try window.isMinimized(timeout: budget.timeout()) { return nil }
            return try window.frame(timeout: budget.timeout())
        }
        return frame != nil
    }

    private static func attempt<T>(_ busy: inout Bool, budget: Budget, _ read: () throws -> T?) throws -> T? {
        do {
            return try read()
        } catch let error as WindowError where isBusy(error, budget: budget) {
            busy = true
            return nil
        } catch WindowError.noWindow, WindowError.rejected(_) {
            return nil
        }
    }

    private static func isBusy(_ error: WindowError, budget: Budget) -> Bool {
        error.isTemporaryMessagingFailure || (error == .timedOut && budget.remaining > 0)
    }

    private struct LookupBusy: Error {}

    private func leaveFullScreen(_ window: any WindowAccess, check: Budget) throws -> Bool {
        guard try window.isFullScreen(timeout: check.timeout()) else { return false }
        let budget = Budget(clock: clock, duration: FullScreenExit.budget)
        try window.exitFullScreen(timeout: budget.timeout())
        var exit = FullScreenExit()
        var lastFullScreen = true
        while true {
            do {
                try budget.pause(FullScreenExit.pollInterval)
            } catch WindowError.timedOut {
                if !lastFullScreen { return true }
                throw WindowError.fullScreen
            }
            let fullScreen = try? window.isFullScreen(timeout: budget.timeout())
            if let fullScreen { lastFullScreen = fullScreen }
            let frame = try? window.frame(timeout: budget.timeout())
            if exit.observe(fullScreen: fullScreen, frame: frame, at: clock.now) { return true }
        }
    }

    private func withEnhancedUserInterfaceDisabled<T>(
        _ window: any WindowAccess, budget: Budget, _ body: () throws -> T
    ) rethrows -> T {
        let disabled =
            (try? window.enhancedUI(timeout: budget.timeout())) == true
            && (try? window.setEnhancedUI(false, timeout: budget.timeout())) != nil
        defer {
            if disabled { try? window.setEnhancedUI(true, timeout: Self.enhancedUIRestoreTimeout) }
        }
        return try body()
    }

    private func keepReachable(
        _ window: any WindowAccess, _ settled: FrameSettle, desired: CGRect, in visible: CGRect,
        budget: Budget
    ) throws -> CGRect {
        let frame = settled.actual
        let reachable = FrameSettle.reachableOrigin(settled.last, in: visible)
        if FrameSettle.matches(frame.origin, reachable) {
            if settled.hasMoveUnderWay {
                try? window.setPosition(reachable, timeout: FrameSettle.visibilityCorrectionReserve)
            }
            return frame
        }
        // Ciel moved the window before the app was done with the size, so it owes the right place even at the deadline.
        let budget =
            settled.isWhereCielMovedIt || settled.retriedUnderWay
            ? Budget(clock: clock, duration: max(budget.remaining, FrameSettle.visibilityCorrectionReserve))
            : budget
        let timeout = try budget.timeout()
        remember(window, movedTo: reachable, for: desired, in: visible)
        try window.setPosition(reachable, timeout: timeout)
        return try waitForFrame(
            window, original: frame, desired: CGRect(origin: reachable, size: frame.size), canResize: false,
            budget: budget
        ).actual
    }

    private func minimize(_ window: any WindowAccess, budget: Budget) throws {
        guard try window.isSettable(.minimized, timeout: budget.timeout()) else {
            throw WindowError.unsupported
        }
        try window.minimize(timeout: budget.timeout())
        while try !reportsMinimized(window, budget: budget) {
            try budget.pause(Self.pollInterval)
        }
    }

    private func reportsMinimized(_ window: any WindowAccess, budget: Budget) throws -> Bool {
        do {
            return try window.isMinimized(timeout: budget.timeout())
        } catch let error as WindowError where error.isTemporaryMessagingFailure {
            return false
        }
    }

    private func update(
        _ window: any WindowAccess, from current: CGRect, to desired: CGRect,
        canResize: Bool, crossesDisplay: Bool = false, budget: Budget
    ) throws {
        if canResize && current.size != desired.size {
            try window.setSize(desired.size, timeout: budget.timeout())
        }
        if current.origin != desired.origin {
            try window.setPosition(desired.origin, timeout: budget.timeout())
        }
        // The second size write repairs apps that clamp their first resize
        // against the previous position.
        if canResize && (current.size != desired.size || crossesDisplay) {
            try window.setSize(desired.size, timeout: budget.timeout())
        }
    }

    private func waitForFrame(
        _ window: any WindowAccess, original: CGRect, desired: CGRect,
        canResize: Bool, visible: CGRect? = nil, budget: Budget
    ) throws -> FrameSettle {
        let first = try window.frame(timeout: budget.timeout())
        var settle = FrameSettle(
            original: original, desired: desired, visible: visible, first: first, at: clock.now)
        while true {
            if let origin = settle.originForRefusedSize(at: clock.now) {
                // When this write fails, the window comes back at the end of the command.
                settle.movedOnScreen(to: origin)
                if let visible { remember(window, movedTo: origin, for: desired, in: visible) }
                try? window.setPosition(origin, timeout: budget.timeout())
            }
            switch settle.decide(now: clock.now, remaining: budget.remaining) {
            case .matched, .constrained, .yieldForVisibilityCorrection:
                return settle
            case .retry:
                if settle.hasMoveUnderWay {
                    try window.setPosition(desired.origin, timeout: budget.timeout())
                }
                try update(window, from: settle.last, to: desired, canResize: canResize, budget: budget)
                let retried = try window.frame(timeout: budget.timeout())
                settle.retried(retried, at: clock.now)
            case .keepPolling:
                break
            }
            do {
                try budget.pause(Self.pollInterval)
                let observed = try window.frame(timeout: budget.timeout())
                settle.observe(observed, at: clock.now)
            } catch WindowError.timedOut {
                if settle.isUnchanged { throw WindowError.timedOut }
                return settle
            }
        }
    }

    private struct Budget {
        let clock: any WindowOperationClock
        let deadline: TimeInterval

        init(clock: any WindowOperationClock, duration: TimeInterval, from start: TimeInterval? = nil) {
            self.clock = clock
            deadline = (start ?? clock.now) + duration
        }
        var remaining: TimeInterval { max(0, deadline - clock.now) }
        func timeout() throws -> TimeInterval {
            let remaining = self.remaining
            guard remaining > 0 else { throw WindowError.timedOut }
            return min(WindowOperationEngine.callTimeout, remaining)
        }
        func pause(_ interval: TimeInterval) throws {
            let remaining = deadline - clock.now
            guard remaining > 0 else { throw WindowError.timedOut }
            clock.sleep(for: min(interval, remaining))
        }
    }
}
