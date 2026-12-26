import Foundation

public struct SearchEntry: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case application, window, utility, file }
    public let id: String
    public let title: String
    public let subtitle: String
    public let kind: Kind
    public let path: String?
    public let action: WindowAction?
    public let searchable: String
    public let normalizedTitle: String

    public init(
        id: String, title: String, subtitle: String, kind: Kind, path: String? = nil,
        action: WindowAction? = nil, name: String? = nil, keywords: String = ""
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.path = path
        self.action = action
        self.normalizedTitle = SearchEngine.normalize(name ?? title)
        self.searchable = SearchEngine.normalize((name ?? title) + " " + keywords)
    }

    public static var commands: [SearchEntry] {
        WindowAction.allCases.map {
            SearchEntry(
                id: $0.id, title: $0.title, subtitle: "Window Management",
                kind: .window, action: $0, keywords: $0.keywords)
        }
    }

    public static let utilities = UtilityCommand.allCases.map(\.entry)

    public var utility: UtilityCommand? { kind == .utility ? UtilityCommand(rawValue: id) : nil }
}

public enum UtilityCommand: String, CaseIterable, Sendable {
    case settings, rescan

    public var entry: SearchEntry {
        switch self {
        case .settings:
            SearchEntry(
                id: rawValue, title: "Ciel Settings", subtitle: "Preferences", kind: .utility,
                keywords: "hotkey shortcut permission accessibility login")
        case .rescan:
            SearchEntry(
                id: rawValue, title: "Rescan Applications", subtitle: "Ciel", kind: .utility,
                keywords: "refresh index apps")
        }
    }
}

public enum SearchEngine {
    public static func normalize(_ value: String) -> String {
        value.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    public static func tokens(in query: String) -> [String] {
        normalize(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// The form a query is matched and remembered in, so a pick recorded for a query is found again by it.
    public static func queryKey(_ query: String) -> String {
        tokens(in: query).joined(separator: " ")
    }

    public static func search(
        _ query: String, entries: [SearchEntry], kind: SearchEntry.Kind? = nil, usage: Usage = Usage(),
        limit: Int = 60
    ) -> [SearchEntry] {
        let tokens = tokens(in: query)
        guard limit > 0, !tokens.isEmpty else { return [] }
        let key = queryKey(query)
        let trimmed = trimmed(query)
        let learned = learned(key, from: usage.picks)
        return entries.compactMap { entry -> Ranked? in
            if let kind, entry.kind != kind { return nil }
            var score = 0
            for token in tokens {
                if entry.normalizedTitle == token {
                    score += 300
                } else if entry.normalizedTitle.hasPrefix(token) {
                    score += 200
                } else if entry.normalizedTitle.contains(token) {
                    score += 130
                } else if entry.searchable.contains(token) {
                    score += 60
                } else if let typo = typoPoints(entry, token) {
                    score += typo
                } else {
                    return nil
                }
            }
            let exact = entry.normalizedTitle == key || entry.normalizedTitle == trimmed
            if exact { score += 500 }
            return Ranked(
                entry: entry, exact: exact, learned: learned[entry.id, default: 0],
                score: score + usage.boost(entry.id),
                lastUsed: usage.lastUsed[entry.id, default: 0])
        }.sorted {
            if $0.exact != $1.exact { return $0.exact }
            if $0.learned != $1.learned { return $0.learned > $1.learned }
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.lastUsed != $1.lastUsed { return $0.lastUsed > $1.lastUsed }
            return $0.entry.title.localizedStandardCompare($1.entry.title) == .orderedAscending
        }.prefix(limit).map(\.entry)
    }

    static func trimmed(_ query: String) -> String {
        normalize(query).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func learned(_ key: String, from picks: [Usage.Pick]) -> [String: Int] {
        var learned: [String: Int] = [:]
        for pick in picks where pick.query.hasPrefix(key) { learned[pick.id, default: 0] += 1 }
        return learned
    }

    static func allowedEdits(_ token: String) -> Int { token.count < 4 ? 0 : token.count < 13 ? 1 : 2 }

    private static func typoPoints(_ entry: SearchEntry, _ token: String) -> Int? {
        var folded = entry.normalizedTitle
        var original = entry.title
        var token = token
        let edits = allowedEdits(token)
        return folded.withUTF8 { name in
            original.withUTF8 { original in
                token.withUTF8 { text in
                    typoPoints(
                        name, NameIndex.wordStarts(original.count == name.count ? original : name), text,
                        edits, NameIndex.bag(text) & ~NameIndex.bag(name))
                }
            }
        }
    }

    static func typoPoints(
        _ name: UnsafeBufferPointer<UInt8>, _ words: UInt64, _ text: UnsafeBufferPointer<UInt8>,
        _ edits: Int, _ missing: UInt64
    ) -> Int? {
        guard !name.isEmpty, !text.isEmpty else { return nil }
        let subsequence = missing == 0 ? NameIndex.subsequence(name, name.count, words, text) : nil
        let typo =
            edits > 0 && missing.nonzeroBitCount <= edits
            ? NameIndex.typo(name, name.count, words, text, edits) : nil
        var points = acronymPoints(name, words, text)
        if let subsequence { points = max(points ?? 0, min(45, Int(subsequence - Tier.subsequence) / 2)) }
        if let typo {
            let typoPoints =
                typo >= Tier.anchoredTypo
                ? min(55, 30 + Int(typo - Tier.anchoredTypo) / 5) : typo >= Tier.typo + 60 ? 40 : 25
            points = max(points ?? 0, typoPoints)
        }
        guard let points else { return nil }
        let skipped = subsequence != nil && typo != nil && withinOneWord(name, text)
        return min(55, points + (skipped ? 3 : 0))
    }

    private static func acronymPoints(
        _ name: UnsafeBufferPointer<UInt8>, _ words: UInt64, _ text: UnsafeBufferPointer<UInt8>
    ) -> Int? {
        guard text.count >= 2 else { return nil }
        var initials = 0
        var matched = 0
        var mask = words
        while mask != 0 {
            let index = mask.trailingZeroBitCount
            mask &= mask - 1
            initials += 1
            if matched < text.count, name[index] == text[matched] { matched += 1 }
        }
        guard matched == text.count else { return nil }
        return min(55, 45 + 10 * text.count / initials)
    }

    private static func withinOneWord(_ name: UnsafeBufferPointer<UInt8>, _ text: UnsafeBufferPointer<UInt8>)
        -> Bool
    {
        var matched = 0
        for byte in name {
            if !NameIndex.isAlphanumeric(byte) {
                matched = 0
            } else if byte == text[matched] {
                matched += 1
                if matched == text.count { return true }
            }
        }
        return false
    }

    private struct Ranked {
        let entry: SearchEntry
        let exact: Bool
        let learned: Int
        let score: Int
        let lastUsed: Double
    }
}

extension Usage {
    func boost(_ id: String) -> Int { min(max(0, counts[id, default: 0]), 30) }
}
