import CoreGraphics
import Foundation

public struct FrameSettle {
    public enum Decision: Equatable {
        case matched
        case constrained
        case yieldForVisibilityCorrection
        case retry
        case keepPolling
    }

    public static let settleInterval: TimeInterval = 0.12
    public static let unchangedRetryDelay: TimeInterval = 0.2
    public static let visibilityCorrectionReserve: TimeInterval = 0.05
    /// One frame of a 60 Hz animation. A frame that holds still for longer is an answer, not a step on the way.
    public static let refusalHold: TimeInterval = 0.017
    static let tolerance: CGFloat = 3

    private let original: CGRect
    private let desired: CGRect
    private let visible: CGRect?
    private let started: TimeInterval
    /// The frame that the decisions read. While the window sits at `onScreenOrigin`, this has the requested origin,
    /// so a window that Ciel moved early settles, retries and reports as one that it did not move.
    public private(set) var last: CGRect
    public private(set) var actual: CGRect
    private var stableSince: TimeInterval
    private var heldSince: TimeInterval
    private var retryFrame: CGRect?
    private var onScreenOrigin: CGPoint?
    /// The retry asked for the requested origin again, because the move on screen did not show yet.
    public private(set) var retriedUnderWay = false

    public init(original: CGRect, desired: CGRect, visible: CGRect?, first: CGRect, at now: TimeInterval) {
        self.original = original
        self.desired = desired
        self.visible = visible
        started = now
        last = first
        actual = first
        stableSince = now
        heldSince = now
    }

    public var isUnchanged: Bool { Self.matches(last, original) }

    public func decide(now: TimeInterval, remaining: TimeInterval) -> Decision {
        if Self.matches(last, desired) { return .matched }
        guard now - stableSince >= Self.settleInterval else {
            // A long animation can end too late for the full hold. The app that dropped the size still gets it again.
            let isLastChance =
                remaining <= Self.visibilityCorrectionReserve && now - heldSince >= Self.refusalHold
            return retryFrame == nil && onScreenOrigin == nil && !isUnchanged && isLastChance
                ? .retry : .keepPolling
        }
        guard let retryFrame else {
            let waitedForUnchanged = now - started >= Self.unchangedRetryDelay
            return appearsSizeConstrained || waitedForUnchanged ? .retry : .keepPolling
        }
        guard Self.matches(last, retryFrame) else { return .keepPolling }
        if appearsSizeConstrained { return .constrained }
        if needsVisibilityCorrection, !isUnchanged, remaining <= Self.visibilityCorrectionReserve {
            return .yieldForVisibilityCorrection
        }
        return .keepPolling
    }

    /// Where a window whose size the app refused is fully on screen, or nil while nothing proves a refusal.
    /// The app must have moved the window to the requested origin and then held another size still.
    public func originForRefusedSize(at now: TimeInterval) -> CGPoint? {
        guard let visible, onScreenOrigin == nil, !isUnchanged,
            Self.matches(last.origin, desired.origin), !Self.matches(last.size, desired.size),
            now - heldSince >= Self.refusalHold
        else { return nil }
        let origin = Self.reachableOrigin(last, in: visible)
        return Self.matches(last.origin, origin) ? nil : origin
    }

    public mutating func movedOnScreen(to origin: CGPoint) { onScreenOrigin = origin }

    public var isWhereCielMovedIt: Bool {
        guard let onScreenOrigin else { return false }
        return Self.matches(actual.origin, onScreenOrigin)
    }

    /// The app has the move on screen but did not show it yet, so it can still land after a size that came late.
    public var hasMoveUnderWay: Bool { onScreenOrigin == nil ? retriedUnderWay : !isWhereCielMovedIt }

    public mutating func observe(_ frame: CGRect, at now: TimeInterval) {
        let previous = last
        // An animation starts slowly, so each new frame counts here, also one within the tolerance.
        if frame != actual { heldSince = now }
        read(frame)
        if !Self.matches(last, previous) { stableSince = now }
    }

    public mutating func retried(_ frame: CGRect, at now: TimeInterval) {
        read(frame)
        if hasMoveUnderWay {
            retriedUnderWay = true
            onScreenOrigin = nil
        }
        retryFrame = last
        stableSince = now
        heldSince = now
    }

    private mutating func read(_ frame: CGRect) {
        actual = frame
        last = isWhereCielMovedIt ? CGRect(origin: desired.origin, size: frame.size) : frame
    }

    private var appearsSizeConstrained: Bool {
        !Self.matches(last.size, original.size) && !Self.matches(last.size, desired.size)
    }

    private var needsVisibilityCorrection: Bool {
        guard let visible else { return false }
        return !Self.matches(last.origin, Self.reachableOrigin(last, in: visible))
    }

    public static func matches(_ actual: CGRect, _ desired: CGRect) -> Bool {
        matches(actual.origin, desired.origin) && matches(actual.size, desired.size)
    }
    public static func matches(_ actual: CGPoint, _ desired: CGPoint) -> Bool {
        abs(actual.x - desired.x) <= tolerance && abs(actual.y - desired.y) <= tolerance
    }
    public static func matches(_ actual: CGSize, _ desired: CGSize) -> Bool {
        abs(actual.width - desired.width) <= tolerance && abs(actual.height - desired.height) <= tolerance
    }
    public static func reachableOrigin(_ frame: CGRect, in visible: CGRect) -> CGPoint {
        CGPoint(
            x: max(visible.minX, min(frame.minX, visible.maxX - frame.width)),
            y: max(visible.minY, min(frame.minY, visible.maxY - frame.height)))
    }
}

public struct FullScreenExit {
    public static let budget: TimeInterval = 1.5
    public static let pollInterval: TimeInterval = 0.03

    private var last: CGRect?
    private var stableSince: TimeInterval?

    public init() {}

    public mutating func observe(fullScreen: Bool?, frame: CGRect?, at now: TimeInterval) -> Bool {
        guard fullScreen == false, let frame else {
            last = nil
            stableSince = nil
            return false
        }
        if let last, FrameSettle.matches(frame, last), let stableSince {
            return now - stableSince >= FrameSettle.settleInterval
        }
        last = frame
        stableSince = now
        return false
    }
}
