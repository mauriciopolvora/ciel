import Foundation

public struct WhatsNew: Decodable, Equatable, Sendable {
    public struct Video: Decodable, Equatable, Sendable {
        public let file: String
        public let label: String

        public init(file: String, label: String) {
            self.file = file
            self.label = label
        }
    }

    public struct Feature: Decodable, Equatable, Sendable {
        public let title: String
        public let detail: String
        public let video: Video?

        public init(title: String, detail: String, video: Video? = nil) {
            self.title = title
            self.detail = detail
            self.video = video
        }
    }

    public static let file = "whats-new.json"

    public let version: String
    public let features: [Feature]

    public init(version: String, features: [Feature]) {
        self.version = version
        self.features = features
    }

    public static func load(from folder: URL) -> [WhatsNew] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(file)) else { return [] }
        return (try? JSONDecoder().decode([WhatsNew].self, from: data)) ?? []
    }
}

public struct WhatsNewLaunch: Equatable, Sendable {
    public private(set) var show: WhatsNew?
    public private(set) var remember: String?

    public init(running: String, lastSeen: String?, onboarded: Bool, checking: Bool, entries: [WhatsNew]) {
        guard !checking else { return }
        let forward =
            lastSeen.map { running.compare($0, options: .numeric) == .orderedDescending } ?? onboarded
        guard forward else {
            remember = lastSeen ?? running
            return
        }
        remember = running
        show = entries.first { $0.version == running }
    }
}

public protocol Dated {
    var date: Date { get }
}

extension Dated {
    public func isFresh(at now: Date, days: Int) -> Bool {
        let elapsed = now.timeIntervalSince(date)
        return elapsed >= 0 && elapsed < TimeInterval(days * 86_400)
    }
}

public struct DatedVersion: Dated, Equatable, Sendable {
    public let version: String
    public let date: Date

    public init(version: String, date: Date) {
        self.version = version
        self.date = date
    }
}

public struct UpdateOffer: Dated, Equatable, Sendable {
    public let build: String
    public let version: String
    public let date: Date

    public init(build: String, version: String, date: Date) {
        self.build = build
        self.version = version
        self.date = date
    }
}

public enum LauncherNotice: String, CaseIterable, Sendable {
    case whatsNew = "notice.whatsNew"
    case update = "notice.update"

    public static let whatsNewDays = 7
    public static let offerDays = 3

    public static func current(
        running: String, build: String, updated: DatedVersion?, available: UpdateOffer?, entries: [WhatsNew],
        now: Date
    ) -> SearchEntry? {
        if let available, available.isFresh(at: now, days: offerDays),
            available.build.compare(build, options: .numeric) == .orderedDescending
        {
            return update.entry(version: available.version)
        }
        guard let updated, updated.version == running, updated.isFresh(at: now, days: whatsNewDays),
            entries.contains(where: { $0.version == running })
        else { return nil }
        return whatsNew.entry(version: running)
    }

    public func entry(version: String) -> SearchEntry {
        switch self {
        case .whatsNew:
            SearchEntry(
                id: rawValue, title: "What's New in Ciel \(version)", subtitle: "", kind: .utility,
                name: "What's New in Ciel", keywords: "whats new release notes version")
        case .update:
            SearchEntry(
                id: rawValue, title: "Update to Ciel \(version)", subtitle: "", kind: .utility,
                name: "Update to Ciel", keywords: "install upgrade version")
        }
    }
}

extension SearchEntry {
    public var notice: LauncherNotice? { kind == .utility ? LauncherNotice(rawValue: id) : nil }
}
