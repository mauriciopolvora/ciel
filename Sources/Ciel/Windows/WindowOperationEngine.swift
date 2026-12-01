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

protocol WindowOperationClock {
    var now: TimeInterval { get }
    func sleep(for interval: TimeInterval)
}

private struct SystemWindowClock: WindowOperationClock {
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    func sleep(for interval: TimeInterval) { Thread.sleep(forTimeInterval: interval) }
}

final class WindowOperationEngine {
    private struct Capture {
        let selectionID: UUID
        let pid: pid_t?
        var window: (any WindowAccess)?
    }

    private let accessibility: any WindowAccessibility
    private let clock: any WindowOperationClock
    private var captures: [Capture] = []
    private var history: [(window: any WindowAccess, frame: CGRect)] = []
    static let frameBudget: TimeInterval = 0.5
    private static let minimizeBudget: TimeInterval = 1
    private static let callTimeout: TimeInterval = 0.25
    private static let pollInterval: TimeInterval = 0.01
    private static let enhancedUIRestoreTimeout: TimeInterval = 0.05
    private static let lookupBudget: TimeInterval = 1
    private static let lookupRetryInterval: TimeInterval = 0.05

    private static func budget(for action: WindowAction) -> TimeInterval {
        action == .minimize ? minimizeBudget : frameBudget
    }

    init(accessibility: any WindowAccessibility, clock: (any WindowOperationClock)? = nil) {
        self.accessibility = accessibility
        self.clock = clock ?? SystemWindowClock()
    }

    func capture(
        _ process: ForeignProcess?, onRelease: (@Sendable (UUID) -> Void)? = nil
    ) -> WindowSelection {
        let selection = WindowSelection(onRelease: onRelease)
        let trusted = accessibility.isTrusted
        let pid = trusted ? process?.pid : nil
        captures.append(
            Capture(
                selectionID: selection.id, pid: pid,
                window: trusted ? (try? frontWindow(active: pid)) : nil))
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
        budgetStart: TimeInterval? = nil
    ) throws -> WindowOutcome {
        let window = try window(for: selection)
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

        let actual = try withEnhancedUserInterfaceDisabled(window, budget: budget) {
            try update(
                window, from: original, to: desired, canResize: canResize,
                crossesDisplay: targetVisible != source, budget: budget)
            let settled = try waitForFrame(
                window, original: original, desired: desired, canResize: canResize,
                visible: targetVisible, budget: budget)
            return try keepReachable(window, settled, in: targetVisible, budget: budget)
        }

        history.removeAll { $0.window.isSameWindow(as: window) }
        history.append((window, original))
        if history.count > 24 { history.removeFirst() }
        if !FrameSettle.matches(actual.size, desired.size) { return .sizeLimited }
        if !FrameSettle.matches(actual.origin, desired.origin) { return .positionLimited }
        return .applied
    }

    private func window(for selection: WindowSelection) throws -> any WindowAccess {
        guard accessibility.isTrusted else { throw WindowError.permission }
        guard let captureIndex = captures.firstIndex(where: { $0.selectionID == selection.id }) else {
            throw WindowError.noWindow
        }
        if captures[captureIndex].window == nil {
            captures[captureIndex].window = try frontWindow(active: captures[captureIndex].pid)
        }
        guard let window = captures[captureIndex].window else { throw WindowError.noWindow }
        return window
    }

    private func frontWindow(active: pid_t?) throws -> (any WindowAccess)? {
        if let active, let window = try frontWindow(pid: active) { return window }
        var tried: Set<pid_t> = active.map { [$0] } ?? []
        var busy = false
        for owner in accessibility.windowOwners() {
            guard ForeignProcess(owner) != nil, tried.insert(owner).inserted else { continue }
            do {
                if let window = try frontWindow(pid: owner) { return window }
            } catch WindowError.timedOut {
                busy = true
            }
        }
        if busy { throw WindowError.timedOut }
        return nil
    }

    private func frontWindow(pid: pid_t) throws -> (any WindowAccess)? {
        let app = accessibility.application(pid: pid)
        let budget = Budget(clock: clock, duration: Self.lookupBudget)
        while true {
            do {
                return try Self.front(in: app, budget: budget)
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
        _ window: any WindowAccess, _ frame: CGRect, in visible: CGRect, budget: Budget
    ) throws -> CGRect {
        let reachable = FrameSettle.reachableOrigin(frame, in: visible)
        if FrameSettle.matches(frame.origin, reachable) { return frame }
        try window.setPosition(reachable, timeout: budget.timeout())
        return try waitForFrame(
            window, original: frame, desired: CGRect(origin: reachable, size: frame.size), canResize: false,
            budget: budget)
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
    ) throws -> CGRect {
        let first = try window.frame(timeout: budget.timeout())
        var settle = FrameSettle(
            original: original, desired: desired, visible: visible, first: first, at: clock.now)
        while true {
            switch settle.decide(now: clock.now, remaining: budget.remaining) {
            case .matched, .constrained, .yieldForVisibilityCorrection:
                return settle.last
            case .retry:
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
                return settle.last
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
