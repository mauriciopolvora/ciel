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
        public enum Skip: Equatable, Sendable {
            case shortQuery
            case namesFilled
        }

        case off
        case unavailable
        case skipped(Skip)
        case indexing
        case searching
        case stopped
        case ran(Pass)

        public var text: String {
            switch self {
            case .off: "off"
            case .unavailable: "unavailable"
            case .skipped: "skipped"
            case .indexing: "indexing"
            case .searching: "searching…"
            case .stopped: "stopped"
            case .ran(let pass): pass.text
            }
        }

        public var detail: String {
            switch self {
            case .skipped(.shortQuery):
                "skipped, the query is shorter than \(MeaningSearch.minimumQueryLength) characters"
            case .skipped(.namesFilled): "skipped, name search already filled the list"
            default: text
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
    private var tickets: [Int] = []
    private var issued = 0

    public init(entries: [Entry] = []) {
        self.entries = Array(entries.prefix(Self.capacity))
        tickets = Array(0..<self.entries.count)
        issued = self.entries.count
    }

    @discardableResult
    public mutating func record(_ entry: Entry) -> Int? {
        let query = entry.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        var entry = entry
        entry.query = query
        issued += 1
        if let newest = entries.first?.query.lowercased(),
            query.lowercased().hasPrefix(newest) || newest.hasPrefix(query.lowercased())
        {
            entries[0] = entry
            tickets[0] = issued
            return issued
        }
        entries.insert(entry, at: 0)
        tickets.insert(issued, at: 0)
        if entries.count > Self.capacity {
            entries.removeLast(entries.count - Self.capacity)
            tickets.removeLast(tickets.count - Self.capacity)
        }
        return issued
    }

    public mutating func finish(_ ticket: Int?, meaning: Meaning) {
        guard let ticket, let index = tickets.firstIndex(of: ticket), entries[index].meaning == .searching
        else { return }
        entries[index].meaning = meaning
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
    public var pace: MeaningPace
    public var model: ModelLife

    public init(
        embedded: Int = 0, total: Int = 0, bytes: Int64? = nil, pace: MeaningPace = .full,
        model: ModelLife = ModelLife()
    ) {
        self.embedded = min(max(embedded, 0), max(total, 0))
        self.total = max(total, 0)
        self.bytes = bytes
        self.pace = pace
        self.model = model
    }

    public var paceNote: String? { embedded < total ? pace.note : nil }

    public var fraction: Double { total == 0 ? 0 : Double(embedded) / Double(total) }

    public var caption: String {
        total == 0 ? "file names ready" : "of \(FilesText.count(total)) file names ready"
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
