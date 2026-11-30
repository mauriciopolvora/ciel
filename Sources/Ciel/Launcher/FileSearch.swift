import CielCore
import CoreServices
import Foundation
import os

protocol FileSearching: Sendable {
    func files(for query: String, usage: Usage) async -> [SearchEntry]
}

struct SpotlightFileSource: FileSearching {
    private static let queue = DispatchQueue(label: "Ciel.FileSearch", qos: .userInitiated)
    private static let latest = OSAllocatedUnfairLock(initialState: 0)

    func files(for query: String, usage: Usage) async -> [SearchEntry] {
        guard let text = FileMatch.spotlightQuery(for: query) else { return [] }
        let home = NSHomeDirectory()
        let ticket = Self.latest.withLock { latest in
            latest += 1
            return latest
        }
        return await withCheckedContinuation { continuation in
            Self.queue.async {
                guard Self.latest.withLock({ $0 }) == ticket else {
                    continuation.resume(returning: [])
                    return
                }
                let found = Self.candidates(matching: text, home: home)
                continuation.resume(returning: FileMatch.rank(found, query: query, home: home, usage: usage))
            }
        }
    }

    private static func folders(in home: String) -> [String] {
        let children = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: home), includingPropertiesForKeys: [.isDirectoryKey])
        return (children ?? []).compactMap { child in
            let isFolder = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return isFolder ? child.lastPathComponent : nil
        }
    }

    private static func candidates(matching text: String, home: String) -> [FileMatch.Candidate] {
        let scopes = FileMatch.scopes(home: home, folders: folders(in: home))
        guard !scopes.isEmpty, let query = MDQueryCreate(kCFAllocatorDefault, text as CFString, nil, nil)
        else { return [] }
        MDQuerySetSearchScope(query, scopes as CFArray, 0)
        MDQuerySetMaxCount(query, FileMatch.fetchLimit)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            guard let raw = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { return nil }
            let used =
                MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
                ?? MDItemCopyAttribute(item, kMDItemContentModificationDate) as? Date
            return FileMatch.Candidate(path: path, lastUsed: used?.timeIntervalSince1970 ?? 0)
        }
    }
}
