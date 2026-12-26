import Foundation

/// One change after the rows of a meaning index file: a path with its new row, or a removed path. Its checksum tells
/// a whole record from one that a crash or a full disk cut off.
struct MeaningRecord {
    static let width = MeaningSearch.dimensions
    private static let removal: UInt32 = 1 << 31

    let path: String
    let row: (scale: Float, code: [Int8])?

    func append(to data: inout Data) {
        let text = Array(path.utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.count + Self.width + 16)
        Self.put(UInt32(text.count) | (row == nil ? Self.removal : 0), in: &bytes)
        bytes += text
        if let row {
            Self.put(row.scale.bitPattern, in: &bytes)
            row.code.withUnsafeBytes { bytes += $0 }
        }
        Self.put(Self.checksum(bytes[...]), in: &bytes)
        data.append(contentsOf: bytes)
    }

    /// Nil, with `offset` unchanged, when no whole record starts there.
    init?(_ bytes: [UInt8], at offset: inout Int) {
        guard bytes.count - offset >= 4 else { return nil }
        let head: UInt32 = Self.value(in: bytes, at: offset)
        let removes = head & Self.removal != 0
        let start = offset + 4
        let size = Int(head & ~Self.removal)
        let end = start + size + (removes ? 0 : 4 + Self.width)
        guard size > 0, bytes.count - 8 >= end,
            Self.value(in: bytes, at: end) == Self.checksum(bytes[offset..<end]),
            let path = String(bytes: bytes[start..<start + size], encoding: .utf8)
        else { return nil }
        self.path = path
        if removes {
            row = nil
        } else {
            let scale = Float(bitPattern: Self.value(in: bytes, at: start + size))
            guard scale.isFinite, scale >= 0 else { return nil }
            row = (scale, bytes[start + size + 4..<end].map { Int8(bitPattern: $0) })
        }
        offset = end + 8
    }

    init(path: String, row: (scale: Float, code: [Int8])? = nil) {
        self.path = path
        self.row = row
    }

    /// Each step maps two sums to two sums, so one changed word always changes the result.
    private static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.withUnsafeBytes { bytes in
            var sum: UInt64 = 0xcbf2_9ce4_8422_2325
            func add(_ word: UInt64) {
                sum = (sum ^ word) &* 0x9e37_79b9_7f4a_7c15
                sum = sum << 29 | sum >> 35
            }
            let whole = bytes.count & ~7
            for at in stride(from: 0, to: whole, by: 8) {
                add(UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: at, as: UInt64.self)))
            }
            add(bytes[whole...].reduce(0) { $0 << 8 | UInt64($1) })
            return sum
        }
    }

    private static func put(_ value: some FixedWidthInteger, in bytes: inout [UInt8]) {
        withUnsafeBytes(of: value.littleEndian) { bytes += $0 }
    }

    private static func value<T: FixedWidthInteger>(in bytes: [UInt8], at offset: Int) -> T {
        bytes.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }
}
