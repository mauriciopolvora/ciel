import Foundation

typealias FileAppender = @Sendable (Data, URL, Int) throws -> Void

enum MeaningFile {
    struct Changed: Error {}

    /// Adds `data` to the end of a file that this process left at `size` bytes. A file of another size is not that
    /// file, or it ends in half a record, so this throws and the caller writes the whole file.
    static func append(_ data: Data, to file: URL, at size: Int) throws {
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        guard try handle.seekToEnd() == UInt64(size) else { throw Changed() }
        do {
            try handle.write(contentsOf: data)
        } catch {
            try? handle.truncate(atOffset: UInt64(size))
            throw error
        }
    }
}
