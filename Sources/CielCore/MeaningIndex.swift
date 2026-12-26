import Foundation

public struct MeaningMatch: Equatable, Sendable {
    public let path: String
    public let score: Float

    public init(path: String, score: Float) {
        self.path = path
        self.score = score
    }
}

public enum MeaningSearch {
    public static let dimensions = 256
    public static let minimumQueryLength = 3
    public static let threshold: Float = 0.7

    public static func document(path: String) -> String {
        let parts = path.split(separator: "/")
        let name = parts.last.map(String.init) ?? path
        let folders = parts.dropLast().suffix(2).joined(separator: " / ")
        return "title: \(name) | text: \(folders)"
    }

    public static func query(_ text: String) -> String {
        "task: search result | query: \(text.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    public static func reduce(_ embedding: [Float]) -> [Float] {
        let head = Array(embedding.prefix(dimensions))
        let norm = head.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard head.count == dimensions, norm > 0, norm.isFinite else { return [] }
        return head.map { $0 / norm }
    }

    public static func skip(query: String, names: Int) -> SearchLog.Meaning.Skip? {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).count < minimumQueryLength {
            return .shortQuery
        }
        return names < FileMatch.rowLimit ? nil : .namesFilled
    }

    public static func blend(names: [SearchEntry], meaning: [MeaningMatch], home: String) -> [SearchEntry] {
        var seen = Set(names.map(\.id))
        var rows = Array(names.prefix(FileMatch.rowLimit))
        for match in meaning where rows.count < FileMatch.rowLimit && match.score >= threshold {
            let entry = FileMatch.entry(path: match.path, home: home)
            if seen.insert(entry.id).inserted { rows.append(entry) }
        }
        return rows
    }
}

/// A path with the text that the model reads for it. The text is bytes, because two strings with other bytes, such as
/// "é" in its two forms, can be equal and the model reads them as other text.
struct MeaningName: Sendable {
    let path: String
    let text: [UInt8]

    init(_ path: String) {
        self.path = path
        text = Array(MeaningSearch.document(path: path).utf8)
    }
}

extension FileIndex {
    public var paths: [String] {
        flags.indices.compactMap { node in
            flags[node].isDisjoint(with: Flags.unlisted) ? path(of: UInt32(node)) : nil
        }
    }

    public func lists(path: String) -> Bool {
        guard let found = nearest(FileScope.trim(path)), found.exact else { return false }
        return flags[Int(found.node)].isDisjoint(with: Flags.unlisted)
    }
}

public struct MeaningIndex: Equatable, Sendable {
    public enum FormatError: Error, Equatable { case header, truncated }

    public let model: String
    /// How many rows went from a path that is gone to a new one.
    public private(set) var reused = 0
    private var names: [String] = []
    private var codes: [Int8] = []
    /// A negative scale marks a gap: the row of a removed path. `keep` closes the gaps.
    private var scales: [Float] = []
    private var rows: [String: Int] = [:]
    private var pathBytes = 0
    /// The changes that the file of this index does not have. Nil when only a whole file can bring it up to date.
    private var tail: Data?

    private static let magic: UInt32 = 0x4349_4d58
    private static let version: UInt32 = 1
    private static let width = MeaningSearch.dimensions
    private static let parallelRows = 8192
    private static let cancelRows = 4096
    private static let gapFloor = 1024
    private static let wasteFloor = 1 << 20
    private typealias Lane = SIMD16<Int8>

    public init(model: String) { self.model = model }

    public var count: Int { rows.count }

    public var paths: [String] {
        hasGaps ? names.indices.lazy.filter { scales[$0] >= 0 }.map { names[$0] } : names
    }

    public var hasGaps: Bool { names.count > rows.count }

    /// Gaps take memory and search time, so past a quarter of the rows `keep` has to close them first.
    public func hasRoom(removing removals: Int) -> Bool {
        names.count - rows.count + removals <= max(Self.gapFloor, count / 4)
    }

    public static func == (one: MeaningIndex, other: MeaningIndex) -> Bool {
        let (one, other) = (one.closed(), other.closed())
        return one.model == other.model && one.names == other.names && one.scales == other.scales
            && one.codes == other.codes
    }

    private func closed() -> MeaningIndex {
        var copy = self
        if hasGaps { copy.keep { _ in true } }
        return copy
    }

    public func contains(_ path: String) -> Bool { rows[path] != nil }

    public mutating func insert(_ path: String, vector: [Float]) {
        guard vector.count == Self.width else { return }
        let (code, scale) = Self.quantize(vector)
        put(path, code: code, scale: scale)
        record(MeaningRecord(path: path, row: (scale, code)))
    }

    private mutating func put(_ path: String, code: [Int8], scale: Float) {
        if let row = rows[path] {
            codes.replaceSubrange(row * Self.width..<(row + 1) * Self.width, with: code)
            scales[row] = scale
        } else {
            rows[path] = names.count
            names.append(path)
            codes.append(contentsOf: code)
            scales.append(scale)
            pathBytes += path.utf8.count
        }
    }

    private mutating func record(_ change: MeaningRecord) {
        if tail != nil { change.append(to: &tail!) }
    }

    /// Leaves a gap, so the other rows stay where they are.
    public mutating func remove(_ path: String) {
        guard let row = rows.removeValue(forKey: path) else { return }
        pathBytes -= names[row].utf8.count
        names[row] = ""
        scales[row] = -1
        record(MeaningRecord(path: path))
    }

    public mutating func keep(where kept: (String) -> Bool) {
        var count = 0
        for row in names.indices where scales[row] >= 0 {
            let path = names[row]
            guard kept(path) else {
                rows[path] = nil
                pathBytes -= path.utf8.count
                record(MeaningRecord(path: path))
                continue
            }
            if row != count {
                names[count] = path
                scales[count] = scales[row]
                rows[path] = count
                codes.withUnsafeMutableBufferPointer { codes in
                    let base = codes.baseAddress!
                    (base + count * Self.width).update(from: base + row * Self.width, count: Self.width)
                }
            }
            count += 1
        }
        names.removeLast(names.count - count)
        scales.removeLast(scales.count - count)
        codes.removeLast(codes.count - count * Self.width)
    }

    /// Gives the row of a path in `gone` to a path in `fresh` with the same text, so the model does not read that text
    /// again. The lowest row goes first, so the order of `gone` does not matter. A row keeps its name when a file changes
    /// to the other form of "é" in place, and then the model did not read the text of the path in `gone`.
    mutating func reuse(_ gone: some Sequence<MeaningName>, for fresh: some Sequence<MeaningName>) {
        let old = gone.compactMap { name -> (row: Int, text: [UInt8])? in
            guard let row = rows[name.path], names[row].utf8.elementsEqual(name.path.utf8) else { return nil }
            return (row, name.text)
        }
        var spare: [[UInt8]: [Int]] = [:]
        for (row, text) in old.sorted(by: { $0.row > $1.row }) { spare[text, default: []].append(row) }
        for name in fresh where rows[name.path] == nil {
            guard let row = spare[name.text]?.popLast() else { continue }
            rows[names[row]] = nil
            rows[name.path] = row
            pathBytes += name.path.utf8.count - names[row].utf8.count
            record(MeaningRecord(path: names[row]))
            let code = Array(codes[row * Self.width..<(row + 1) * Self.width])
            record(MeaningRecord(path: name.path, row: (scales[row], code)))
            names[row] = name.path
            reused += 1
        }
    }

    public func nearest(
        to query: [Float], limit: Int, where listed: @escaping @Sendable (String) -> Bool = { _ in true }
    ) async -> [MeaningMatch] {
        guard query.count == Self.width, limit > 0, count > 0, !Task.isCancelled else { return [] }
        let (code, scale) = Self.quantize(query)
        let slots = names.count
        let parts = slots < Self.parallelRows ? 1 : max(1, ProcessInfo.processInfo.activeProcessorCount)
        let size = (slots + parts - 1) / parts
        let best = await withTaskGroup(of: [(row: Int, score: Float)].self) { group in
            for start in stride(from: 0, to: slots, by: size) {
                group.addTask {
                    self.best(in: start..<min(start + size, slots), query: code, limit: limit, where: listed)
                }
            }
            var all: [(row: Int, score: Float)] = []
            for await part in group { all += part }
            return all
        }
        guard !Task.isCancelled else { return [] }
        return best.sorted { $0.score > $1.score || ($0.score == $1.score && $0.row < $1.row) }
            .prefix(limit).map { MeaningMatch(path: names[$0.row], score: $0.score * scale) }
    }

    private static func quantize(_ vector: [Float]) -> (code: [Int8], scale: Float) {
        let peak = vector.reduce(0) { max($0, abs($1)) }
        let scale = peak > 0 && peak.isFinite ? peak / 127 : 0
        return (vector.map { scale > 0 ? Int8(max(-127, min(127, ($0 / scale).rounded()))) : 0 }, scale)
    }

    private func best(
        in range: Range<Int>, query: [Int8], limit: Int, where listed: (String) -> Bool
    ) -> [(row: Int, score: Float)] {
        var top: [(row: Int, score: Float)] = []
        codes.withUnsafeBytes { codes in
            query.withUnsafeBytes { query in
                scales.withUnsafeBufferPointer { scales in
                    for row in range {
                        if row % Self.cancelRows == 0, Task.isCancelled { return }
                        let base = row * Self.width
                        var sum = SIMD16<Int32>()
                        for offset in stride(from: 0, to: Self.width, by: 16) {
                            let one = codes.loadUnaligned(fromByteOffset: base + offset, as: Lane.self)
                            let two = query.loadUnaligned(fromByteOffset: offset, as: Lane.self)
                            sum &+= SIMD16(truncatingIfNeeded: one) &* SIMD16(truncatingIfNeeded: two)
                        }
                        let score = Float(sum.wrappedSum()) * scales[row]
                        guard top.count < limit || score > top[top.count - 1].score, scales[row] >= 0,
                            listed(names[row])
                        else { continue }
                        let at = top.firstIndex { $0.score < score } ?? top.count
                        top.insert((row, score), at: at)
                        if top.count > limit { top.removeLast() }
                    }
                }
            }
        }
        return top
    }

    public func encoded() -> Data {
        var data = Data()
        let modelBytes = Array(model.utf8)
        for value in [Self.magic, Self.version, UInt32(Self.width), UInt32(modelBytes.count), UInt32(count)] {
            append(value, to: &data)
        }
        data.append(contentsOf: modelBytes)
        for row in names.indices where scales[row] >= 0 {
            let bytes = Array(names[row].utf8)
            append(UInt32(bytes.count), to: &data)
            data.append(contentsOf: bytes)
            append(scales[row].bitPattern, to: &data)
            codes[row * Self.width..<(row + 1) * Self.width].withUnsafeBytes { data.append(contentsOf: $0) }
        }
        return data
    }

    /// The size of `encoded()`.
    private var encodedSize: Int { 20 + model.utf8.count + pathBytes + count * (8 + Self.width) }

    /// The bytes to add to a file of `size` bytes that has every change up to the last call. Nil when the caller has to
    /// write `encoded()` instead: there is no such file, or the records of removed names would fill a quarter of it.
    public mutating func takeTail(for size: Int) -> Data? {
        defer { tail = Data() }
        guard let tail, size + tail.count <= encodedSize + max(Self.wasteFloor, encodedSize / 4) else {
            return nil
        }
        return tail
    }

    /// For a save that failed: the next `takeTail` gives these bytes again, or nil again.
    public mutating func putBack(_ taken: Data?) {
        tail = taken.map { $0 + (tail ?? Data()) }
    }

    /// With `dropsTornTail`, a file that ends in half a record gives the rows from before it, and its next save writes
    /// the whole file. The rows have no checksum, and a damaged length in the last one also leaves bytes over. So when
    /// not even one record is whole, that row goes too.
    public init(decoding data: Data, model: String, dropsTornTail: Bool = false) throws {
        var reader = Reader(bytes: [UInt8](data))
        let header = try (0..<5).map { _ in try reader.word() }
        guard header[0] == Self.magic, header[1] == Self.version, header[2] == UInt32(Self.width) else {
            throw FormatError.header
        }
        guard try reader.text(Int(header[3])) == model else { throw FormatError.header }
        self.init(model: model)
        for _ in 0..<header[4] {
            let path = try reader.text(Int(try reader.word()))
            let scale = Float(bitPattern: try reader.word())
            let code = try reader.take(Self.width).map { Int8(bitPattern: $0) }
            guard rows[path] == nil, scale.isFinite, scale >= 0 else { throw FormatError.header }
            put(path, code: code, scale: scale)
        }
        let end = reader.offset
        while let change = MeaningRecord(reader.bytes, at: &reader.offset) {
            if let row = change.row {
                put(change.path, code: row.code, scale: row.scale)
            } else {
                remove(change.path)
            }
        }
        guard !reader.atEnd else {
            tail = Data()
            return
        }
        guard dropsTornTail else { throw FormatError.truncated }
        if reader.offset == end, let last = names.last { remove(last) }
    }

    private func append(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        var atEnd: Bool { offset == bytes.count }

        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, bytes.count - offset >= count else { throw FormatError.truncated }
            defer { offset += count }
            return bytes[offset..<offset + count]
        }

        mutating func word() throws -> UInt32 {
            try take(4).reversed().reduce(0) { $0 << 8 | UInt32($1) }
        }

        mutating func text(_ count: Int) throws -> String {
            guard let text = String(bytes: try take(count), encoding: .utf8) else { throw FormatError.header }
            return text
        }
    }
}
