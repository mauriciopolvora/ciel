import CielCore
import CoreServices
import Foundation
import os

protocol FileSearching: Sendable {
    func files(for query: String, usage: Usage) async -> [SearchEntry]
}

struct SpotlightFileSource: FileSearching {
    typealias Run = @Sendable (_ text: String, _ home: String) -> [FileMatch.Candidate]
    private static let queue = DispatchQueue(
        label: "Ciel.FileSearch", qos: .userInitiated, attributes: .concurrent)
    private let latest = OSAllocatedUnfairLock(initialState: 0)
    private let run: Run

    init(run: @escaping Run = { SpotlightFileSource.candidates(matching: $0, home: $1) }) {
        self.run = run
    }

    func files(for query: String, usage: Usage) async -> [SearchEntry] {
        guard let text = FileMatch.spotlightQuery(for: query) else { return [] }
        let home = NSHomeDirectory()
        let ticket = latest.withLock { latest -> Int? in
            guard !Task.isCancelled else { return nil }
            latest += 1
            return latest
        }
        guard let ticket else { return [] }
        return await withCheckedContinuation { continuation in
            Self.queue.async {
                guard self.latest.withLock({ $0 }) == ticket else {
                    continuation.resume(returning: [])
                    return
                }
                let found = self.run(text, home)
                continuation.resume(returning: FileMatch.rank(found, query: query, home: home, usage: usage))
            }
        }
    }

    private static func folders(in home: String, readable: Set<String>) -> [String] {
        let children = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: home), includingPropertiesForKeys: [])
        return (children ?? []).compactMap { child in
            let name = child.lastPathComponent
            guard !FileMatch.protectedFolders.contains(name) || readable.contains(name) else { return nil }
            let isFolder = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return isFolder ? name : nil
        }
    }

    static func candidates(matching text: String, home: String) -> [FileMatch.Candidate] {
        guard Preferences().fileSearchEnabled else { return [] }
        let access = FolderAccessStore.shared.current
        let readable = access?.readable ?? []
        let listed = folders(in: home, readable: readable)
        let scopes = FileMatch.scopes(home: home, folders: listed, readable: readable)
        guard !scopes.isEmpty, let query = MDQueryCreate(kCFAllocatorDefault, text as CFString, nil, nil)
        else { return [] }
        MDQuerySetSearchScope(query, scopes as CFArray, 0)
        MDQuerySetMaxCount(query, FileMatch.fetchLimit)
        guard Preferences().fileSearchEnabled, FolderAccessStore.shared.current == access,
            MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue))
        else { return [] }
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
