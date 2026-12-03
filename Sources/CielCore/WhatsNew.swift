import Foundation

public struct WhatsNew: Decodable, Equatable, Sendable {
    public struct Feature: Decodable, Equatable, Sendable {
        public let title: String
        public let detail: String
        public let video: String

        public init(title: String, detail: String, video: String) {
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

public struct RecentUpdate: Equatable, Sendable {
    public let version: String
    public let date: Date

    public init(version: String, date: Date) {
        self.version = version
        self.date = date
    }
}

public enum LauncherNotice: String, CaseIterable, Sendable {
    case whatsNew = "notice.whatsNew"
    case update = "notice.update"

    public static let whatsNewDays = 7

    public static func current(
        running: String, updated: RecentUpdate?, available: String?, entries: [WhatsNew], now: Date
    ) -> SearchEntry? {
        if let available, available.compare(running, options: .numeric) == .orderedDescending {
            return update.entry(version: available)
        }
        guard let updated, updated.version == running, entries.contains(where: { $0.version == running }),
            now.timeIntervalSince(updated.date) < TimeInterval(whatsNewDays * 24 * 60 * 60)
        else { return nil }
        return whatsNew.entry(version: running)
    }

    public func entry(version: String) -> SearchEntry {
        switch self {
        case .whatsNew:
            SearchEntry(
                id: rawValue, title: "What's New in Ciel \(version)", subtitle: "Ciel", kind: .utility,
                name: "What's New in Ciel", keywords: "whats new release notes update version")
        case .update:
            SearchEntry(
                id: rawValue, title: "Update to Ciel \(version)", subtitle: "Ciel", kind: .utility,
                name: "Update Ciel", keywords: "what's new whats new release notes install version")
        }
    }
}

extension SearchEntry {
    public var notice: LauncherNotice? { kind == .utility ? LauncherNotice(rawValue: id) : nil }
}
