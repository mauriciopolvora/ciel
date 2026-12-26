import Foundation

public enum FileIndexError: Error, Equatable, Sendable {
    case version, scope, truncated, corrupt
}

extension FileIndex {
    static let magic = Array("CIELFIDX".utf8)
    static let formatVersion: UInt32 = 2
    static let eventIDOffset = UInt64(magic.count + 4 + 8)

    public func encoded() throws -> Data {
        let source = removed > 0 ? compacted() : self
        var writer = Writer()
        writer.data.append(contentsOf: Self.magic)
        writer.put(Self.formatVersion)
        writer.put(scope.hash)
        writer.put(lastEventID)
        writer.put(updated.timeIntervalSinceReferenceDate.bitPattern)
        if let uuid = deviceUUID { writer.put(Array(uuid.utf8)) } else { writer.put(UInt64.max) }
        writer.put(source.names.bytes)
        writer.put(source.names.starts)
        writer.put(source.names.bags)
        writer.put(source.names.words)
        writer.put(source.names.stems)
        writer.put(source.display)
        writer.put(source.displayStarts)
        writer.put(source.parent)
        writer.put(source.order)
        writer.put(source.flags.map(\.rawValue))
        writer.put(source.roots)
        return writer.data
    }

    /// WARNING: only for a file that holds every change of this index. A newer event id on an older index skips the
    /// events between them at the next launch, so their files stay wrong. A file without the `saved` id is another
    /// copy, such as one from a backup, so this throws.
    public func saveEventID(in file: URL, replacing saved: UInt64) throws {
        var (old, new) = (Writer(), Writer())
        old.put(saved)
        new.put(lastEventID)
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: Self.eventIDOffset)
        guard try handle.read(upToCount: old.data.count) == old.data else { throw FileIndexError.corrupt }
        try handle.seek(toOffset: Self.eventIDOffset)
        try handle.write(contentsOf: new.data)
    }

    public init(decoding data: Data, scope: FileScope) throws(FileIndexError) {
        let parsed = data.withUnsafeBytes { bytes in
            Result { () throws(FileIndexError) in try Self.parse(Reader(bytes: bytes), scope: scope) }
        }
        self = try parsed.get()
    }

    static func parse(_ reader: Reader, scope: FileScope) throws(FileIndexError) -> FileIndex {
        var reader = reader
        guard reader.bytes.count >= magic.count else { throw .truncated }
        guard reader.bytes.prefix(magic.count).elementsEqual(magic) else { throw .corrupt }
        reader.offset = magic.count
        guard try reader.take(UInt32.self) == formatVersion else { throw .version }
        guard try reader.take(UInt64.self) == scope.hash else { throw .scope }
        var index = FileIndex(scope: scope)
        index.lastEventID = try reader.take(UInt64.self)
        index.updated = Date(timeIntervalSinceReferenceDate: Double(bitPattern: try reader.take(UInt64.self)))
        let length = try reader.take(UInt64.self)
        if length != UInt64.max {
            reader.offset -= 8
            index.deviceUUID = String(decoding: try reader.array(UInt8.self), as: UTF8.self)
        }
        let names = NameIndex(
            bytes: try reader.array(UInt8.self), starts: try reader.array(UInt32.self),
            bags: try reader.array(UInt64.self), words: try reader.array(UInt64.self),
            stems: try reader.array(UInt16.self))
        let display = try reader.array(UInt8.self)
        let displayStarts = try reader.array(UInt32.self)
        let parent = try reader.array(UInt32.self)
        let order = try reader.array(UInt64.self)
        let flags = try reader.array(UInt8.self).map(Flags.init(rawValue:))
        let roots = try reader.array(UInt32.self)
        guard reader.offset == reader.bytes.count else { throw .corrupt }
        let count = parent.count
        let valid =
            names.count == count && names.words.count == count && names.stems.count == count
            && order.count == count && flags.count == count
            && Self.isRanges(names.starts, total: names.bytes.count, count: count)
            && Self.isRanges(displayStarts, total: display.count, count: count)
            && parent.indices.allSatisfy { parent[$0] == none || Int(parent[$0]) < $0 }
            && roots.count == index.rules.roots.count
            && roots.allSatisfy {
                Int($0) < count && parent[Int($0)] == none && flags[Int($0)].contains(.root)
            }
        guard valid else { throw .corrupt }
        index.names = names
        index.display = display
        index.displayStarts = displayStarts
        index.parent = parent
        index.order = order
        index.flags = flags
        index.roots = roots
        index.relink()
        return index
    }

    static func isRanges(_ starts: [UInt32], total: Int, count: Int) -> Bool {
        guard starts.count == count + 1, starts.first == 0, Int(starts[count]) == total else { return false }
        return zip(starts, starts.dropFirst()).allSatisfy { $0 <= $1 }
    }

    mutating func relink() {
        firstChild = Array(repeating: Self.none, count: parent.count)
        nextSibling = Array(repeating: Self.none, count: parent.count)
        for node in parent.indices where parent[node] != Self.none {
            nextSibling[node] = firstChild[Int(parent[node])]
            firstChild[Int(parent[node])] = UInt32(node)
        }
        removed = flags.lazy.filter { $0.contains(.removed) }.count
        live = flags.count - removed
    }

    func compacted() -> FileIndex {
        var copy = FileIndex(scope: scope, lastEventID: lastEventID, deviceUUID: deviceUUID)
        copy.updated = updated
        copy.changes = changes
        copy.pathsStamp = pathsStamp
        let kept = self.flags.indices.filter { !self.flags[$0].contains(.removed) }
        var moved = Array(repeating: Self.none, count: self.flags.count)
        var names = NameIndex()
        names.reserve(kept.count, bytes: kept.reduce(0) { $0 + self.names.folded($1).count })
        var display: [UInt8] = []
        var displayStarts: [UInt32] = [0]
        var parent: [UInt32] = []
        var order: [UInt64] = []
        var flags: [Flags] = []
        display.reserveCapacity(
            kept.reduce(0) { $0 + Int(self.displayStarts[$1 + 1] - self.displayStarts[$1]) })
        displayStarts.reserveCapacity(kept.count + 1)
        parent.reserveCapacity(kept.count)
        order.reserveCapacity(kept.count)
        flags.reserveCapacity(kept.count)
        for node in kept {
            moved[node] = UInt32(parent.count)
            names.append(contentsOf: self.names, at: node)
            display.append(
                contentsOf: self.display[Int(self.displayStarts[node])..<Int(self.displayStarts[node + 1])])
            displayStarts.append(UInt32(display.count))
            let owner = self.parent[node]
            parent.append(owner == Self.none ? Self.none : moved[Int(owner)])
            order.append(self.order[node])
            flags.append(self.flags[node])
        }
        copy.names = names
        copy.display = display
        copy.displayStarts = displayStarts
        copy.parent = parent
        copy.order = order
        copy.flags = flags
        copy.roots = roots.map { moved[Int($0)] }
        copy.relink()
        return copy
    }

    struct Writer {
        var data = Data()

        mutating func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }

        mutating func put<T: FixedWidthInteger>(_ values: [T]) {
            put(UInt64(values.count))
            values.withUnsafeBytes { data.append(contentsOf: $0) }
        }
    }

    struct Reader {
        let bytes: UnsafeRawBufferPointer
        var offset = 0

        mutating func take<T: FixedWidthInteger>(_ type: T.Type) throws(FileIndexError) -> T {
            let size = MemoryLayout<T>.size
            guard bytes.count - offset >= size else { throw .truncated }
            defer { offset += size }
            return T(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: T.self))
        }

        mutating func array<T: FixedWidthInteger>(_ type: T.Type) throws(FileIndexError) -> [T] {
            let count = try take(UInt64.self)
            let size = MemoryLayout<T>.size
            guard count <= UInt64((bytes.count - offset) / size) else { throw .truncated }
            let length = Int(count) * size
            defer { offset += length }
            return [T](unsafeUninitializedCapacity: Int(count)) { buffer, initialized in
                UnsafeMutableRawBufferPointer(buffer).copyMemory(
                    from: UnsafeRawBufferPointer(rebasing: bytes[offset..<offset + length]))
                initialized = Int(count)
            }
        }
    }
}
