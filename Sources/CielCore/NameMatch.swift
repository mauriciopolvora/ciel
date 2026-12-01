import Foundation

public struct NameIndex: Sendable {
    public static let excluded = UInt64.max
    static let folder = UInt16.max
    private(set) var bytes: [UInt8] = []
    private(set) var starts: [UInt32] = [0]
    private(set) var bags: [UInt64] = []
    private(set) var words: [UInt64] = []
    private(set) var stems: [UInt16] = []

    public var count: Int { bags.count }

    public init() {}

    public init(names: some Sequence<some StringProtocol>) {
        for name in names { append(name) }
    }

    public mutating func append(_ name: some StringProtocol, isDirectory: Bool = false) {
        let original = Array(name.utf8)
        let ascii = original.allSatisfy { $0 < 0x80 }
        let folded =
            ascii ? original.map { $0 &- 65 < 26 ? $0 | 0x20 : $0 } : Array(Self.fold(String(name)).utf8)
        bytes.append(contentsOf: folded)
        starts.append(UInt32(bytes.count))
        bags.append(Self.bag(folded))
        words.append(Self.wordStarts(ascii ? original : folded))
        let dot = folded.lastIndex(of: 46).flatMap { $0 > 0 ? $0 : nil }
        stems.append(isDirectory ? Self.folder : UInt16(min(dot ?? folded.count, Int(Self.folder) - 1)))
    }

    mutating func append(contentsOf other: NameIndex, at index: Int) {
        bytes.append(contentsOf: other.bytes[Int(other.starts[index])..<Int(other.starts[index + 1])])
        starts.append(UInt32(bytes.count))
        bags.append(other.bags[index])
        words.append(other.words[index])
        stems.append(other.stems[index])
    }

    mutating func reserve(_ names: Int, bytes count: Int) {
        bytes.reserveCapacity(count)
        starts.reserveCapacity(names + 1)
        bags.reserveCapacity(names)
        words.reserveCapacity(names)
        stems.reserveCapacity(names)
    }

    init(bytes: [UInt8], starts: [UInt32], bags: [UInt64], words: [UInt64], stems: [UInt16]) {
        self.bytes = bytes
        self.starts = starts
        self.bags = bags
        self.words = words
        self.stems = stems
    }

    var byteCount: Int {
        bytes.capacity + starts.capacity * 4 + bags.capacity * 8 + words.capacity * 8 + stems.capacity * 2
    }

    func folded(_ index: Int) -> ArraySlice<UInt8> {
        bytes[Int(starts[index])..<Int(starts[index + 1])]
    }

    public static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    @inline(__always) static func bit(_ byte: UInt8) -> UInt64 {
        switch byte {
        case 97...122: 1 << UInt64(byte - 97)
        case 48...57: 1 << UInt64(byte - 48 + 26)
        case 46: 1 << 36
        case 45: 1 << 37
        case 95: 1 << 38
        case 32: 1 << 39
        default: 1 << UInt64(40 + byte % 24)
        }
    }

    static func bag(_ bytes: some Sequence<UInt8>) -> UInt64 { bytes.reduce(0) { $0 | bit($1) } }

    @inline(__always) static func isAlphanumeric(_ byte: UInt8) -> Bool {
        (byte | 0x20) &- 97 < 26 || byte &- 48 < 10 || byte >= 0x80
    }

    static func wordStarts<Bytes: RandomAccessCollection<UInt8>>(_ original: Bytes) -> UInt64
    where Bytes.Index == Int {
        var mask: UInt64 = 0
        for index in 0..<min(original.count, 64) {
            let byte = original[index]
            guard isAlphanumeric(byte) else { continue }
            guard index > 0 else {
                mask |= 1
                continue
            }
            let previous = original[index - 1]
            let camel = byte &- 65 < 26 && previous &- 97 < 26
            let digits = (byte &- 48 < 10) != (previous &- 48 < 10)
            if !isAlphanumeric(previous) || camel || digits { mask |= 1 << UInt64(index) }
        }
        return mask
    }
}

public struct NameQuery: Sendable {
    struct Token: Sendable {
        let offset: Int
        let count: Int
        let bag: UInt64
        let maxEdits: Int
    }

    let bytes: [UInt8]
    let tokens: [Token]
    let whole: [UInt8]
    let loose: Bool

    public init(_ query: String, loose: Bool = true) {
        let words = NameIndex.fold(query).split(whereSeparator: { $0.isWhitespace })
        var bytes: [UInt8] = []
        var tokens: [Token] = []
        for word in words {
            let token = Array(word.utf8)
            let edits = token.count < 4 ? 0 : token.count < 8 ? 1 : 2
            tokens.append(
                Token(offset: bytes.count, count: token.count, bag: NameIndex.bag(token), maxEdits: edits))
            bytes.append(contentsOf: token)
        }
        self.bytes = bytes
        self.tokens = tokens
        self.whole = Array(words.joined(separator: " ").utf8)
        self.loose = loose
    }

    public var isEmpty: Bool { tokens.isEmpty }
}

public struct NameMatch: Sendable, Equatable {
    public let index: Int
    public let score: Int32
}

enum Tier {
    static let exact: Int32 = 1000
    static let stem: Int32 = 900
    static let prefix: Int32 = 800
    static let wordPrefix: Int32 = 600
    static let substring: Int32 = 450
    static let anchoredTypo: Int32 = 350
    static let subsequence: Int32 = 100
    static let typo: Int32 = 0
    static let wholeQuery: Int32 = 2000
    static let fileName: Int32 = 50
}

extension NameIndex {
    public func search(_ query: NameQuery, limit: Int, order: [UInt64]) -> [NameMatch] {
        guard !query.isEmpty, limit > 0, count > 0 else { return [] }
        var top = Top(limit)
        withNames(query) { score in
            for index in 0..<count {
                if index & 4095 == 0, Task.isCancelled { return }
                guard let value = score(index), order[index] != Self.excluded else { continue }
                top.push(value, index, order)
            }
        }
        return top.items
    }

    public func score(_ index: Int, _ query: NameQuery) -> Int32? {
        guard !query.isEmpty else { return nil }
        return withNames(query) { $0(index) }
    }

    public func isWhole(_ index: Int, _ query: NameQuery) -> Bool {
        let name = folded(index)
        return name.elementsEqual(query.whole) || name.prefix(stem(index)).elementsEqual(query.whole)
    }

    func stem(_ index: Int) -> Int {
        stems[index] == Self.folder ? Int(starts[index + 1] - starts[index]) : Int(stems[index])
    }

    private func withNames<T>(_ query: NameQuery, _ body: ((Int) -> Int32?) -> T) -> T {
        bytes.withUnsafeBufferPointer { names in
            query.bytes.withUnsafeBufferPointer { tokens in
                query.whole.withUnsafeBufferPointer { whole in
                    body { index in
                        let start = Int(starts[index])
                        let name = UnsafeBufferPointer(rebasing: names[start..<Int(starts[index + 1])])
                        let file = stems[index] != Self.folder
                        let stem = file ? Int(stems[index]) : name.count
                        return Self.score(
                            name, stem, file, bags[index], words[index], query.tokens, tokens, whole,
                            query.loose)
                    }
                }
            }
        }
    }

    @inline(__always)
    static func score(
        _ name: UnsafeBufferPointer<UInt8>, _ stem: Int, _ file: Bool, _ bag: UInt64, _ words: UInt64,
        _ tokens: [NameQuery.Token], _ query: UnsafeBufferPointer<UInt8>, _ whole: UnsafeBufferPointer<UInt8>,
        _ loose: Bool
    ) -> Int32? {
        var total: Int32 = 0
        for token in tokens {
            let text = UnsafeBufferPointer(rebasing: query[token.offset..<token.offset + token.count])
            let missing = token.bag & ~bag
            var best: Int32?
            if missing == 0 { best = strict(name, stem, file, words, text, loose) }
            if token.maxEdits > 0, missing.nonzeroBitCount <= token.maxEdits, best ?? 0 < Tier.substring,
                let typo = typo(name, stem, words, text, token.maxEdits)
            {
                best = max(best ?? typo, typo)
            }
            guard let best else { return nil }
            total += best
        }
        if equal(name, 0, whole) && (name.count == whole.count || stem == whole.count) {
            total += Tier.wholeQuery
        }
        return total
    }

    @inline(__always)
    static func equal(_ name: UnsafeBufferPointer<UInt8>, _ at: Int, _ text: UnsafeBufferPointer<UInt8>)
        -> Bool
    {
        if at + text.count > name.count { return false }
        var index = 0
        while index < text.count {
            if name[at + index] != text[index] { return false }
            index += 1
        }
        return true
    }

    @inline(__always) static func lengthBonus(_ extra: Int) -> Int32 { Int32(max(0, 50 - extra)) }

    @inline(__always) static func extra(_ name: Int, _ stem: Int, _ end: Int, _ count: Int) -> Int {
        (end <= stem ? stem : name) - count
    }

    static func strict(
        _ name: UnsafeBufferPointer<UInt8>, _ stem: Int, _ file: Bool, _ words: UInt64,
        _ text: UnsafeBufferPointer<UInt8>, _ loose: Bool = true
    ) -> Int32? {
        let length = name.count
        let count = text.count
        guard count <= length else { return nil }
        if equal(name, 0, text) {
            if length == count { return Tier.exact + (file ? Tier.fileName : 0) }
            if stem == count { return Tier.exact }
            let bonus = lengthBonus(extra(length, stem, count, count))
            return (name[count] == 46 ? Tier.stem : Tier.prefix) + bonus
        }
        let first = text[0]
        var best: Int32 = -1
        var index = 1
        while index + count <= length {
            if name[index] == first, equal(name, index, text) {
                let bonus = lengthBonus(extra(length, stem, index + count, count))
                if index < 64 && words & (1 << UInt64(index)) != 0 { return Tier.wordPrefix + bonus }
                if best < 0 { best = Tier.substring + bonus }
            }
            index += 1
        }
        if best >= 0 { return best }
        return loose ? subsequence(name, stem, words, text) : nil
    }

    static func subsequence(
        _ name: UnsafeBufferPointer<UInt8>, _ stem: Int, _ words: UInt64, _ text: UnsafeBufferPointer<UInt8>
    ) -> Int32? {
        let length = name.count
        let count = text.count
        var matched = 0
        var end = -1
        var index = 0
        while index < length {
            if name[index] == text[matched] {
                matched += 1
                if matched == count {
                    end = index
                    break
                }
            }
            index += 1
        }
        guard end >= 0 else { return nil }
        matched = count - 1
        var start = end
        while start >= 0 {
            if name[start] == text[matched] {
                if matched == 0 { break }
                matched -= 1
            }
            start -= 1
        }
        var raw = 0
        var next = 0
        var last = -2
        for position in start...end where next < count && name[position] == text[next] {
            if position < 64 && words & (1 << UInt64(position)) != 0 { raw += 30 }
            if position == last + 1 { raw += 15 }
            last = position
            next += 1
        }
        raw -= 3 * (end - start + 1 - count) + start
        return Tier.subsequence + Int32(min(max(raw, 0), 200))
            + lengthBonus(extra(length, stem, end + 1, count))
    }

    static func typo(
        _ name: UnsafeBufferPointer<UInt8>, _ stem: Int, _ words: UInt64, _ text: UnsafeBufferPointer<UInt8>,
        _ edits: Int
    ) -> Int32? {
        let length = name.count
        guard length > 0 else { return nil }
        if name[0] == text[0] {
            let distance = distance(name, 0, text, edits)
            if distance <= edits {
                let bonus = lengthBonus(extra(length, stem, min(length, text.count), text.count))
                return Tier.anchoredTypo + (distance == 1 ? 50 : 0) + bonus
            }
        }
        var best = edits + 1
        var mask = words & (length >= 64 ? ~0 : (1 << UInt64(length)) - 1) & ~1
        while mask != 0, best > 1 {
            let offset = mask.trailingZeroBitCount
            mask &= mask - 1
            guard name[offset] == text[0] else { continue }
            best = min(best, distance(name, offset, text, edits))
        }
        guard best <= edits else { return nil }
        return Tier.typo + Int32(90 - 30 * best)
    }

    static func distance(
        _ name: UnsafeBufferPointer<UInt8>, _ offset: Int, _ text: UnsafeBufferPointer<UInt8>, _ edits: Int
    ) -> Int {
        let count = text.count
        let width = min(name.count - offset, count + edits)
        if width < count - edits { return edits + 1 }
        return withUnsafeTemporaryAllocation(of: Int.self, capacity: 3 * (width + 1)) { rows in
            guard let base = rows.baseAddress else { return edits + 1 }
            var before = base
            var previous = base + (width + 1)
            var current = previous + (width + 1)
            for column in 0...width { previous[column] = column }
            for row in 1...count {
                current[0] = row
                var smallest = row
                let wanted = text[row - 1]
                for column in 1...width {
                    let found = name[offset + column - 1]
                    var value = min(
                        previous[column] + 1, current[column - 1] + 1,
                        previous[column - 1] + (wanted == found ? 0 : 1))
                    if row > 1, column > 1, wanted == name[offset + column - 2], text[row - 2] == found {
                        value = min(value, before[column - 2] + 1)
                    }
                    current[column] = value
                    smallest = min(smallest, value)
                }
                if smallest > edits { return edits + 1 }
                (before, previous, current) = (previous, current, before)
            }
            var result = edits + 1
            for column in max(1, count - edits)...width { result = min(result, previous[column]) }
            return result
        }
    }
}

struct Top {
    private(set) var items: [NameMatch] = []
    let limit: Int

    init(_ limit: Int) {
        self.limit = limit
        items.reserveCapacity(limit + 1)
    }

    @inline(__always) static func better(_ score: Int32, _ index: Int, _ other: NameMatch, _ order: [UInt64])
        -> Bool
    {
        score > other.score || (score == other.score && order[index] < order[other.index])
    }

    @inline(__always) mutating func push(_ score: Int32, _ index: Int, _ order: [UInt64]) {
        if items.count == limit, !Top.better(score, index, items[limit - 1], order) { return }
        var position = items.count
        while position > 0, Top.better(score, index, items[position - 1], order) { position -= 1 }
        items.insert(NameMatch(index: index, score: score), at: position)
        if items.count > limit { items.removeLast() }
    }
}
