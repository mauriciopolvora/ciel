import Foundation

extension FileIndex {
    /// The best rows of the matches in `found`, of the files picked for this query and of the files opened before.
    /// The lookup of a path walks every sibling on the way, so only an opened file that can enter the rows gets one.
    func rows(_ query: NameQuery, key: String, usage: Usage, found: Set<UInt32>, limit: Int) -> [Ranked] {
        var opened = OpenedNames(query: query)
        // Equal strings can differ in bytes (Unicode normalization), and the index compares bytes.
        var picks: [[UInt8]: Int] = [:]
        for pick in usage.picks where pick.query.hasPrefix(key) {
            picks[Array(pick.id.utf8), default: 0] += 1
        }
        var learned: [UInt32: Int] = [:]
        for (bytes, count) in picks {
            guard !Task.isCancelled else { return [] }
            let id = String(decoding: bytes, as: UTF8.self)
            guard opened.best(id, recency: 0) != nil, let node = node(forID: id) else { continue }
            learned[node, default: 0] += count
        }
        var seen = found.union(learned.keys)
        var rows = Array(
            seen.compactMap { ranked($0, query, learned: learned[$0, default: 0], usage: usage) }
                .sorted(by: <).prefix(limit))
        func fits(_ row: Ranked) -> Bool { rows.count < limit || row < rows[limit - 1] }
        var matches: [(id: String, best: Ranked)] = []
        for (offset, (id, time)) in usage.lastUsed.enumerated() {
            if offset & 1023 == 0, Task.isCancelled { return [] }
            if let best = opened.best(id, recency: time), fits(best) { matches.append((id, best)) }
        }
        for (id, best) in matches.sorted(by: { $0.best < $1.best }) {
            guard !Task.isCancelled else { return [] }
            guard fits(best) else { break }
            guard let node = node(forID: id), seen.insert(node).inserted,
                let row = ranked(node, query, learned: 0, usage: usage), fits(row)
            else { continue }
            rows.insert(row, at: rows.firstIndex { row < $0 } ?? rows.endIndex)
            rows = Array(rows.prefix(limit))
        }
        return rows
    }

    func ranked(_ node: UInt32, _ query: NameQuery, learned: Int, usage: Usage) -> Ranked? {
        guard flags[Int(node)].isDisjoint(with: Flags.unlisted), let score = names.score(Int(node), query)
        else { return nil }
        let path = path(of: node)
        return Ranked(
            path: path, exact: names.isWhole(Int(node), query), learned: learned, score: score,
            file: !flags[Int(node)].contains(.directory),
            recency: usage.lastUsed["file:" + path] ?? mtime(node), depth: depth(of: node))
    }
}

/// Scores the last name in the id of an opened file, without the index.
struct OpenedNames {
    let query: NameQuery
    private var names = NameIndex()

    init(query: NameQuery) { self.query = query }

    /// The best rank that a file with this id can have when no pick counts for it, or nil when its name does not match.
    /// A name scores highest as a file, and it matches as a folder when it matches as a file.
    /// WARNING: `rows` stops at this rank, so a rank that only `ranked` can reach hides a file.
    mutating func best(_ id: String, recency: Double) -> FileIndex.Ranked? {
        let slash = UInt8(ascii: "/")
        guard id.hasPrefix("file:"), let end = id.utf8.lastIndex(where: { $0 != slash }) else { return nil }
        let path = id.utf8[...end]
        let name = path[(path.lastIndex(of: slash).map { path.index(after: $0) } ?? path.startIndex)...]
        guard hasLetters(name) else { return nil }
        names.append(Substring(name))
        let index = names.count - 1
        guard let score = names.score(index, query) else { return nil }
        return FileIndex.Ranked(
            path: "", exact: names.isWhole(index, query), learned: 0, score: score, file: true,
            recency: recency, depth: 0)
    }

    /// False only when `NameIndex.score` rejects the name for its missing letters.
    private func hasLetters(_ name: Substring.UTF8View) -> Bool {
        var bag: UInt64 = 0
        for byte in name {
            guard byte < 0x80 else { return true }
            bag |= NameIndex.bit(byte &- 65 < 26 ? byte | 0x20 : byte)
        }
        return query.tokens.allSatisfy { ($0.bag & ~bag).nonzeroBitCount <= $0.maxEdits }
    }
}
