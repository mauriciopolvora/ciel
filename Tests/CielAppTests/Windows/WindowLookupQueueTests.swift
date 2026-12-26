import CielCore
import Foundation
import Testing
import os

@testable import CielApp

/// Most of these use the real queues, and none of them runs in wall time. Other tests can hold the main actor for longer
/// than the 1 s budget of a lookup. A held lookup that gives up finds no window, and the command then takes the window in
/// front when it runs. So the clock stands still.
@Suite("Window lookups of a hung app")
@MainActor
struct WindowLookupQueueTests {
    @Test("A command on a healthy app does not wait for the lookups of a hung app")
    func hungAppHoldsNoCommand() async throws {
        let hung = QueueApp(isHung: true)
        let healthy = QueueApp()
        let controller = WindowController(
            accessibility: QueueApps(apps: [41: hung, 42: healthy]), clock: StillClock())
        defer { hung.wake() }
        let session = [41, 41, 41].map { controller.capture(ForeignProcess($0)) }
        try await waitUntil { hung.started > 0 }

        controller.minimize(controller.capture(ForeignProcess(42)))
        try await waitUntil { healthy.windows[0].isTarget }
        #expect(hung.finished == 0)

        hung.wake()
        controller.minimize(session[2])
        try await waitUntil { hung.windows[0].isTarget }
    }

    @Test("Lookups that end together each keep the window of their own app")
    func lookupsPinTheirOwnWindow() async throws {
        let hung = (100..<116).map { (pid: pid_t($0), app: QueueApp(isHung: true)) }
        let controller = WindowController(
            accessibility: QueueApps(apps: Dictionary(uniqueKeysWithValues: hung.map { ($0.pid, $0.app) })),
            clock: StillClock())
        defer { for (_, app) in hung { app.wake() } }
        let targets = hung.map { controller.capture(ForeignProcess($0.pid)) }
        try await waitUntil { hung.allSatisfy { $0.app.started == 1 } }

        for (_, app) in hung { app.wake() }
        for index in targets.indices.reversed() {
            controller.minimize(targets[index])
            try await waitUntil { hung[index].app.windows[0].isTarget }
            #expect(hung.map(\.app.windows[0].isTarget) == hung.indices.map { $0 >= index })
        }
    }

    @Test("A lookup does not start while a step of a command runs")
    func lookupStartsAfterTheRunningStep() async throws {
        let app = QueueApp()
        let controller = WindowController(accessibility: QueueApps(apps: [42: app]), clock: StillClock())
        app.windows[0].hold()
        defer { app.windows[0].release() }
        controller.minimize(controller.capture(ForeignProcess(42)))
        try await waitUntil { app.windows[0].isTarget }
        let next = controller.capture(ForeignProcess(42))
        try? await waitUntil(polls: 50) { app.started > 1 }
        #expect(app.started == 1)
        app.windows[0].release()
        try await waitUntil { app.started == 2 }
        withExtendedLifetime(next) {}
    }

    @Test(
        "Ten opens over a hung app ask it once at a time and twice in all, so a command on it waits for two lookups"
    )
    func opensOverOneAppShareTheNextLookup() async throws {
        let hung = QueueApp(isHung: true)
        let controller = WindowController(accessibility: QueueApps(apps: [41: hung]), clock: StillClock())
        defer { hung.wake() }
        let opens = (0..<10).map { _ in controller.capture(ForeignProcess(41)) }
        try await waitUntil { hung.started > 0 }
        try? await waitUntil(polls: 50) { hung.started > 1 }
        #expect(hung.started == 1)

        hung.wake()
        controller.minimize(opens[9])
        try await waitUntil { hung.windows[0].isTarget }
        #expect(hung.started == 2)
    }

    @Test("Two hung apps with several opens each are asked at the same time")
    func appsAreAskedInParallel() async throws {
        let hung = [QueueApp(isHung: true), QueueApp(isHung: true)]
        let controller = WindowController(
            accessibility: QueueApps(apps: [41: hung[0], 42: hung[1]]), clock: StillClock())
        defer { for app in hung { app.wake() } }
        let opens = [41, 41, 42, 42].map { controller.capture(ForeignProcess($0)) }
        try await waitUntil { hung.allSatisfy { $0.started == 1 } }
        #expect(hung.allSatisfy { $0.finished == 0 })
        withExtendedLifetime(opens) {}
    }

    @Test(
        "An open during a lookup takes the window in front at that open, not the one that the lookup already read"
    )
    func openDuringALookupReadsAgain() async throws {
        let app = QueueApp(windows: 2, isHung: true)
        let controller = WindowController(accessibility: QueueApps(apps: [42: app]), clock: StillClock())
        defer { app.wake() }
        let first = controller.capture(ForeignProcess(42))
        try await waitUntil { app.started == 1 }
        try app.windows[0].minimize(timeout: 1)
        let second = controller.capture(ForeignProcess(42))
        app.wake()
        controller.minimize(second)
        try await waitUntil { app.windows[1].isTarget }
        #expect(!app.windows[0].isTarget)
        controller.minimize(first)
        try await waitUntil { app.windows[0].isTarget }
    }

    /// An entry that stays after its lookup ends would hold each later open of that app forever.
    @Test("Each app is asked again after its lookups end, so no entry of it is left")
    func noEntryIsLeftAfterUse() async throws {
        let apps = Dictionary(uniqueKeysWithValues: (100..<116).map { (pid_t($0), QueueApp()) })
        let controller = WindowController(accessibility: QueueApps(apps: apps), clock: StillClock())
        for round in 1...3 {
            for (pid, app) in apps {
                let before = app.started
                let opens = (0..<round).map { _ in controller.capture(ForeignProcess(pid)) }
                try await waitUntil { app.started > before && app.started == app.finished }
                withExtendedLifetime(opens) {}
            }
        }
    }

    @Test("A lookup that runs between commands changes no pinned window and no restore frame")
    func lookupLeavesTheRestoreHistory() throws {
        let app = QueueApp(windows: 2)
        let apps = QueueApps(apps: [42: app])
        let screen = CGRect(x: 0, y: 30, width: 1200, height: 800)
        let displays = [DisplaySnapshot(full: screen, visible: screen)]
        let engine = WindowOperationEngine(accessibility: apps, clock: StillClock())
        let first = engine.capture(ForeignProcess(42))
        _ = try engine.perform(.leftHalf, selection: first, displays: displays)
        try app.windows[0].minimize(timeout: 1)
        let found = WindowOperationEngine.lookUp(ForeignProcess(42), accessibility: apps, clock: StillClock())
        _ = try engine.perform(.maximize, selection: first, displays: displays)
        let second = engine.pin(found)
        #expect(throws: WindowError.noHistory) {
            try engine.perform(.restore, selection: second, displays: displays)
        }
        _ = try engine.perform(.restore, selection: first, displays: displays)
        #expect(
            app.windows[0].frame == WindowAction.leftHalf.frame(in: screen, current: QueueWindow.original))
        #expect(app.windows[1].isTarget)
        #expect(app.windows[1].frame == QueueWindow.original)
    }
}

private struct StillClock: WindowOperationClock {
    let now: TimeInterval = 0
    func sleep(for interval: TimeInterval) {}
}

extension WindowController {
    fileprivate func minimize(_ target: WindowTarget) { perform(.minimize, on: target) { _ in } }
}

private struct QueueApps: WindowAccessibility {
    let apps: [pid_t: QueueApp]
    var isTrusted: Bool { true }
    func application(pid: pid_t) -> any ApplicationWindows { apps[pid] ?? QueueApp(windows: 0) }
    func windowOwners() -> [pid_t] { [] }
}

/// A hung app holds each read of its focused window until `wake`, and answers with the window in front when it was asked.
private final class QueueApp: ApplicationWindows, Sendable {
    let windows: [QueueWindow]
    private let gate = Gate()
    private let reads = OSAllocatedUnfairLock(initialState: (started: 0, finished: 0))

    var started: Int { reads.withLock { $0.started } }
    var finished: Int { reads.withLock { $0.finished } }

    init(windows: Int = 1, isHung: Bool = false) {
        self.windows = (0..<windows).map { _ in QueueWindow() }
        if isHung { gate.close() }
    }

    func wake() { gate.open() }
    func focusedWindow(timeout: TimeInterval) throws -> (any WindowAccess)? {
        let front = windows.first { !$0.isMinimized }
        reads.withLock { $0.started += 1 }
        gate.pass()
        reads.withLock { $0.finished += 1 }
        return front
    }
    func mainWindow(timeout: TimeInterval) throws -> (any WindowAccess)? { nil }
    func windows(timeout: TimeInterval) throws -> [any WindowAccess] { [] }
}

/// The first read of a command makes it the target.
private final class QueueWindow: WindowAccess, Sendable {
    static let original = CGRect(x: 150, y: 160, width: 800, height: 500)
    private let gate = Gate()
    private let state = OSAllocatedUnfairLock(
        initialState: (isTarget: false, isMinimized: false, frame: original))

    var isTarget: Bool { state.withLock { $0.isTarget } }
    var isMinimized: Bool { state.withLock { $0.isMinimized } }
    var frame: CGRect { state.withLock { $0.frame } }

    func hold() { gate.close() }
    func release() { gate.open() }
    func isSameWindow(as other: any WindowAccess) -> Bool { self === other }
    func frame(timeout: TimeInterval) throws -> CGRect { frame }
    func isFullScreen(timeout: TimeInterval) throws -> Bool {
        state.withLock { $0.isTarget = true }
        gate.pass()
        return false
    }
    func exitFullScreen(timeout: TimeInterval) throws {}
    func isSettable(_ attribute: WindowAttribute, timeout: TimeInterval) throws -> Bool { true }
    func setSize(_ size: CGSize, timeout: TimeInterval) throws { state.withLock { $0.frame.size = size } }
    func setPosition(_ point: CGPoint, timeout: TimeInterval) throws {
        state.withLock { $0.frame.origin = point }
    }
    func isMinimized(timeout: TimeInterval) throws -> Bool { isMinimized }
    func isWindow(timeout: TimeInterval) throws -> Bool { true }
    func minimize(timeout: TimeInterval) throws { state.withLock { $0.isMinimized = true } }
    func enhancedUI(timeout: TimeInterval) throws -> Bool? { nil }
    func setEnhancedUI(_ enabled: Bool, timeout: TimeInterval) throws {}
}

/// Blocks each caller while it is closed.
private final class Gate: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (isClosed: false, waiting: 0))
    private let signal = DispatchSemaphore(value: 0)

    func close() { state.withLock { $0.isClosed = true } }
    func open() {
        let waiting = state.withLock { state in
            defer { state = (isClosed: false, waiting: 0) }
            return state.waiting
        }
        for _ in 0..<waiting { signal.signal() }
    }
    func pass() {
        let waits = state.withLock { state in
            if state.isClosed { state.waiting += 1 }
            return state.isClosed
        }
        if waits { signal.wait() }
    }
}
