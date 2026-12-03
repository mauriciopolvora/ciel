import Foundation

public enum MeaningPace: Equatable, Sendable {
    public enum Pause: Equatable, Sendable {
        case lowPower
        case hot
    }

    case full
    case gentle
    case paused(Pause)

    public static let fullBatch = 16
    public static let gentleBatch = 8
    public static let gentleShare = 4
    public static let gentleRest: Duration = .seconds(2)

    public init(onAC: Bool, lowPower: Bool, thermal: ProcessInfo.ThermalState) {
        if lowPower {
            self = .paused(.lowPower)
        } else if thermal == .serious || thermal == .critical {
            self = .paused(.hot)
        } else {
            self = onAC ? .full : .gentle
        }
    }

    public var batch: Int? {
        switch self {
        case .full: Self.fullBatch
        case .gentle: Self.gentleBatch
        case .paused: nil
        }
    }

    public func rest(after spent: Duration) -> Duration {
        guard self == .gentle else { return .zero }
        return max(spent * (Self.gentleShare - 1), Self.gentleRest)
    }

    public var note: String? {
        switch self {
        case .full: nil
        case .gentle: "Slower on battery"
        case .paused(.lowPower): "Paused in Low Power Mode"
        case .paused(.hot): "Paused while the Mac cools down"
        }
    }
}

public struct ModelLife: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case asleep
        case warming
        case ready
    }

    public enum Wake: Equatable, Sendable {
        case launcher
        case search
        case embedding
        case settings

        var text: String {
            switch self {
            case .launcher: "Woke for the launcher"
            case .search: "Woke for a search"
            case .embedding: "Woke to read file names"
            case .settings: "Woke for Settings"
            }
        }
    }

    public var phase: Phase
    public var wake: Wake?
    public var readyIn: Duration?

    public init(phase: Phase = .asleep, wake: Wake? = nil, readyIn: Duration? = nil) {
        self.phase = phase
        self.wake = wake
        self.readyIn = readyIn
    }

    public var text: String {
        switch phase {
        case .asleep: "Model asleep"
        case .warming: "Model warming up…"
        case .ready: "Model ready"
        }
    }

    public var detail: String? {
        guard let wake else { return nil }
        guard let readyIn else { return wake.text }
        let milliseconds = SearchLog.milliseconds(readyIn)
        let time =
            milliseconds < 1000
            ? FilesText.quantity("\(milliseconds)", "ms")
            : FilesText.quantity(String(format: "%.1f", Double(milliseconds) / 1000), "s")
        return "\(wake.text), ready in \(time)"
    }
}
