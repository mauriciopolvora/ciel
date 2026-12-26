import Foundation

/// Holds what a search needs from each entry and not from the query, so a keystroke compares bytes and sorts at most `limit` rows.
/// `search` returns the rows of `SearchEngine.search` in the same order.
public struct CatalogIndex: Sendable {
    public var usage: Usage {
        didSet { if usage != oldValue { readUsage() } }
    }
    private let entries: [SearchEntry]
    private let locale: Locale
    private var titles: [UInt8] = []
    private var titleStarts = [0]
    private var titleBags: [UInt64] = []
    private var words: [UInt64] = []
    private var searchables: [UInt8] = []
    private var searchableStarts = [0]
    private var searchableBags: [UInt64] = []
    private var comparesBytes: [Bool] = []
    private var titlePlaces: [Int?]
    private var counts: [Int] = []
    private var lastUsed: [Double] = []
    private var isPicked: [Bool] = []

    public init(_ entries: [SearchEntry], usage: Usage) {
        self.init(entries, usage: usage, locale: .current)
    }

    init(_ entries: [SearchEntry], usage: Usage, locale: Locale) {
        self.entries = entries
        self.usage = usage
        self.locale = locale
        titlePlaces = Self.titlePlaces(of: entries)
        for entry in entries {
            let title = Array(entry.normalizedTitle.utf8)
            let original = Array(entry.title.utf8)
            let searchable = Self.composed(entry.searchable)
            titles += title
            titleStarts.append(titles.count)
            titleBags.append(NameIndex.bag(title))
            words.append(NameIndex.wordStarts(original.count == title.count ? original : title))
            searchables += searchable
            searchableStarts.append(searchables.count)
            searchableBags.append(
                NameIndex.bag(searchable) | NameIndex.bag(Self.composed(entry.normalizedTitle)))
            comparesBytes.append(Self.isASCII(title) && Self.isASCII(entry.searchable.utf8))
        }
        readUsage()
    }

    /// The order of titles follows the region of the Mac, which can change while Ciel runs.
    var isCurrent: Bool { locale == Locale.current }

    public func search(_ query: String, kind: SearchEntry.Kind? = nil, limit: Int = 60) -> [SearchEntry] {
        guard isCurrent else {
            return SearchEngine.search(query, entries: entries, kind: kind, usage: usage, limit: limit)
        }
        let tokens = SearchEngine.tokens(in: query).map(Token.init)
        guard limit > 0, !tokens.isEmpty else { return [] }
        let key = SearchEngine.queryKey(query)
        let trimmed = SearchEngine.trimmed(query)
        let exactTitles = [Self.composed(key), Self.composed(trimmed)]
        let learned = SearchEngine.learned(key, from: usage.picks)
        var hits: [Hit] = []
        var usesPlaces = true
        titles.withUnsafeBufferPointer { titles in
            searchables.withUnsafeBufferPointer { searchables in
                for index in entries.indices {
                    if let kind, entries[index].kind != kind { continue }
                    let title = UnsafeBufferPointer(
                        rebasing: titles[titleStarts[index]..<titleStarts[index + 1]])
                    let searchable = UnsafeBufferPointer(
                        rebasing: searchables[searchableStarts[index]..<searchableStarts[index + 1]])
                    guard let points = points(index, title, searchable, tokens) else { continue }
                    let exact =
                        comparesBytes[index]
                        ? exactTitles.contains { title.elementsEqual($0) }
                        : entries[index].normalizedTitle == key || entries[index].normalizedTitle == trimmed
                    hits.append(
                        Hit(
                            index: index, exact: exact,
                            learned: isPicked[index] ? learned[entries[index].id, default: 0] : 0,
                            score: points + (exact ? 500 : 0) + counts[index]))
                    if titlePlaces[index] == nil { usesPlaces = false }
                }
            }
        }
        // WARNING: Foundation can order titles outside ASCII as a < b < c < a (seen on Linux with Hangul jamo), so only the sort of `SearchEngine.search` gives its rows.
        let rows = usesPlaces ? first(limit, of: hits) : Array(hits.sorted(by: precedes).prefix(limit))
        return rows.map { entries[$0.index] }
    }

    private struct Token {
        let text: String
        let bytes: [UInt8]
        let bag: UInt64
        let composed: [UInt8]
        let composedBag: UInt64
        let isASCII: Bool
        let edits: Int

        init(_ text: String) {
            self.text = text
            bytes = Array(text.utf8)
            bag = NameIndex.bag(bytes)
            composed = CatalogIndex.composed(text)
            composedBag = NameIndex.bag(composed)
            isASCII = CatalogIndex.isASCII(composed)
            edits = SearchEngine.allowedEdits(text)
        }
    }

    private struct Hit {
        let index: Int
        let exact: Bool
        let learned: Int
        let score: Int
    }

    private func points(
        _ index: Int, _ title: UnsafeBufferPointer<UInt8>, _ searchable: UnsafeBufferPointer<UInt8>,
        _ tokens: [Token]
    ) -> Int? {
        var total = 0
        for token in tokens {
            guard
                let points = comparesBytes[index]
                    ? bytePoints(index, title, searchable, token) : textPoints(index, token)
            else {
                let missing = token.bag & ~titleBags[index]
                guard missing.nonzeroBitCount <= token.edits,
                    let typo = token.bytes.withUnsafeBufferPointer({
                        SearchEngine.typoPoints(title, words[index], $0, token.edits, missing)
                    })
                else { return nil }
                total += typo
                continue
            }
            total += points
        }
        return total
    }

    private func bytePoints(
        _ index: Int, _ title: UnsafeBufferPointer<UInt8>, _ searchable: UnsafeBufferPointer<UInt8>,
        _ token: Token
    ) -> Int? {
        token.composed.withUnsafeBufferPointer { text in
            if token.composedBag & ~titleBags[index] == 0 {
                if NameIndex.equal(title, 0, text) { return title.count == text.count ? 300 : 200 }
                if Self.contains(title, text) { return 130 }
            }
            if token.composedBag & ~searchableBags[index] == 0, Self.contains(searchable, text) { return 60 }
            return nil
        }
    }

    private func textPoints(_ index: Int, _ token: Token) -> Int? {
        if token.isASCII, token.composedBag & ~searchableBags[index] != 0 { return nil }
        let entry = entries[index]
        if entry.normalizedTitle == token.text { return 300 }
        if entry.normalizedTitle.hasPrefix(token.text) { return 200 }
        if entry.normalizedTitle.contains(token.text) { return 130 }
        return entry.searchable.contains(token.text) ? 60 : nil
    }

    /// A hit goes after the hits that are equal to it, so equal hits keep the order of the catalog, as in a stable sort.
    private func first(_ limit: Int, of hits: [Hit]) -> [Hit] {
        var top: [Hit] = []
        for hit in hits {
            if top.count == limit {
                guard precedes(hit, top[limit - 1]) else { continue }
                top.removeLast()
            }
            var low = 0
            var high = top.count
            while low < high {
                let middle = (low + high) / 2
                if precedes(hit, top[middle]) { high = middle } else { low = middle + 1 }
            }
            top.insert(hit, at: low)
        }
        return top
    }

    private func precedes(_ one: Hit, _ other: Hit) -> Bool {
        if one.exact != other.exact { return one.exact }
        if one.learned != other.learned { return one.learned > other.learned }
        if one.score != other.score { return one.score > other.score }
        let used = lastUsed[one.index]
        let otherUsed = lastUsed[other.index]
        if used != otherUsed { return used > otherUsed }
        if let place = titlePlaces[one.index], let otherPlace = titlePlaces[other.index] {
            return place < otherPlace
        }
        return entries[one.index].title.localizedStandardCompare(entries[other.index].title)
            == .orderedAscending
    }

    private mutating func readUsage() {
        let picked = Set(usage.picks.map(\.id))
        counts = entries.map { usage.boost($0.id) }
        lastUsed = entries.map { usage.lastUsed[$0.id, default: 0] }
        isPicked = entries.map { picked.contains($0.id) }
    }

    /// The place of each ASCII title in the order of titles. Equal titles share a place.
    private static func titlePlaces(of entries: [SearchEntry]) -> [Int?] {
        let sorted = entries.indices.filter { isASCII(entries[$0].title.utf8) }
            .sorted { entries[$0].title.localizedStandardCompare(entries[$1].title) == .orderedAscending }
        var places = [Int?](repeating: nil, count: entries.count)
        var place = 0
        var previous: Int?
        for index in sorted {
            if let previous,
                entries[previous].title.localizedStandardCompare(entries[index].title) != .orderedSame
            {
                place += 1
            }
            places[index] = place
            previous = index
        }
        return places
    }

    /// Two strings are equal in Swift when their composed forms have the same bytes: the Kelvin sign is equal to K.
    private static func composed(_ text: String) -> [UInt8] {
        let bytes = Array(text.utf8)
        return isASCII(bytes) ? bytes : Array(text.precomposedStringWithCanonicalMapping.utf8)
    }

    private static func isASCII(_ bytes: some Sequence<UInt8>) -> Bool { bytes.allSatisfy { $0 < 0x80 } }

    private static func contains(_ name: UnsafeBufferPointer<UInt8>, _ text: UnsafeBufferPointer<UInt8>)
        -> Bool
    {
        var at = 0
        while at + text.count <= name.count {
            if name[at] == text[0], NameIndex.equal(name, at, text) { return true }
            at += 1
        }
        return false
    }
}
