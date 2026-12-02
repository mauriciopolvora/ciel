import Foundation

public struct SearchLog: Equatable, Sendable {
    public struct Pass: Equatable, Sendable {
        public var count: Int
        public var milliseconds: Int

        public init(count: Int, milliseconds: Int) {
            self.count = count
            self.milliseconds = max(milliseconds, 0)
        }

        public var text: String { "\(count) \(count == 1 ? "file" : "files") · \(milliseconds) ms" }
    }

    public enum Meaning: Equatable, Sendable {
        case off
        case skipped
        case indexing
        case stopped
        case ran(Pass)

        public var text: String {
            switch self {
            case .off: "off"
            case .skipped: "skipped"
            case .indexing: "indexing"
            case .stopped: "stopped"
            case .ran(let pass): pass.text
            }
        }

        public var milliseconds: Int? {
            guard case .ran(let pass) = self else { return nil }
            return pass.milliseconds
        }
    }

    public struct Entry: Equatable, Sendable {
        public var query: String
        public var name: Pass
        public var meaning: Meaning

        public init(query: String, name: Pass, meaning: Meaning) {
            self.query = query
            self.name = name
            self.meaning = meaning
        }
    }

    public static let capacity = 8
    public static let longestBar = 80.0
    public private(set) var entries: [Entry] = []

    public init(entries: [Entry] = []) {
        self.entries = Array(entries.prefix(Self.capacity))
    }

    public mutating func record(_ entry: Entry) {
        let query = entry.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        var entry = entry
        entry.query = query
        if let newest = entries.first?.query.lowercased(),
            query.lowercased().hasPrefix(newest) || newest.hasPrefix(query.lowercased())
        {
            entries[0] = entry
            return
        }
        entries.insert(entry, at: 0)
        if entries.count > Self.capacity { entries.removeLast(entries.count - Self.capacity) }
    }

    public var lastNameMilliseconds: Int? { entries.first?.name.milliseconds }

    public var barScale: Double {
        let longest = entries.flatMap { [$0.name.milliseconds, $0.meaning.milliseconds ?? 0] }.max() ?? 0
        return Self.longestBar / Double(max(longest, Int(Self.longestBar / 2)))
    }

    public func barWidth(_ milliseconds: Int?) -> Double { Double(max(milliseconds ?? 0, 0)) * barScale }

    public static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }
}

public struct MeaningResult: Equatable, Sendable {
    public var entries: [SearchEntry]
    public var meaning: SearchLog.Meaning

    public init(_ entries: [SearchEntry], meaning: SearchLog.Meaning) {
        self.entries = entries
        self.meaning = meaning
    }

    public init(names: [SearchEntry], blended: [SearchEntry], milliseconds: Int) {
        let added = Set(blended.map(\.id)).subtracting(names.map(\.id)).count
        self.init(blended, meaning: .ran(.init(count: added, milliseconds: milliseconds)))
    }
}

public struct MeaningStats: Equatable, Sendable {
    public var embedded: Int
    public var total: Int
    public var bytes: Int64?
    public var waitingForPower: Bool

    public init(embedded: Int = 0, total: Int = 0, bytes: Int64? = nil, waitingForPower: Bool = false) {
        self.embedded = min(max(embedded, 0), max(total, 0))
        self.total = max(total, 0)
        self.bytes = bytes
        self.waitingForPower = waitingForPower && self.embedded < self.total
    }

    public var fraction: Double { total == 0 ? 0 : Double(embedded) / Double(total) }

    public var caption: String {
        total == 0 ? "names understood" : "names understood of \(FilesText.count(total))"
    }

    public var sizeText: String? {
        guard let bytes, bytes > 0 else { return nil }
        return String(format: "%.1f MB on disk", Double(bytes) / 1_048_576)
    }
}

public enum FilesText {
    public static func count(_ value: Int) -> String {
        let digits = String(max(value, 0))
        var grouped = ""
        for (offset, digit) in digits.enumerated() {
            if offset > 0 && (digits.count - offset) % 3 == 0 { grouped.append(",") }
            grouped.append(digit)
        }
        return value < 0 ? "0" : grouped
    }

    public static func scope(folders: [String], home: String, blocked: Int) -> String {
        let place =
            folders == [home]
            ? "files in ~" : "files in \(folders.count) \(folders.count == 1 ? "folder" : "folders")"
        guard blocked > 0 else { return place }
        return place + " (\(blocked) \(blocked == 1 ? "folder" : "folders") blocked)"
    }

    public static func display(_ path: String, home: String) -> String {
        FileSettings.isWithin(path, home) ? "~" + path.dropFirst(home.count) : path
    }

    public static func model(_ state: ModelState, size: String) -> String {
        switch state {
        case .notDownloaded: "Needs a \(size) model, on this Mac only."
        case .downloading(let fraction) where fraction < 1: "Downloading… \(Int(fraction * 100))%"
        case .downloading, .verifying: "Checking…"
        case .ready: "Model ready"
        case .failed(let message): message
        }
    }
}

extension FolderAccess {
    public var names: String? {
        guard let last = denied.last else { return nil }
        return denied.count == 1 ? last : denied.dropLast().joined(separator: ", ") + " and " + last
    }

    public var banner: String? { names.map { "Ciel can't search \($0)." } }
}
