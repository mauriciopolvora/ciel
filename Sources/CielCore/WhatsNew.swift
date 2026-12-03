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
        remember = running
        guard lastSeen != running, lastSeen != nil || onboarded else { return }
        show = entries.first { $0.version == running }
    }
}
