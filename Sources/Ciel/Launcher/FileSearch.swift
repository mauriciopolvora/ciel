import CielCore
import CoreServices
import Foundation
import os

protocol FileSearching: Sendable {
    func files(for query: String, usage: Usage) async -> [SearchEntry]
}

struct SpotlightFileSource: FileSearching {
    typealias Run =
        @Sendable (_ text: String, _ home: String, _ isCurrent: @Sendable () -> Bool) -> [FileMatch.Candidate]
    private static let queue = DispatchQueue(
        label: "Ciel.FileSearch", qos: .userInitiated, attributes: .concurrent)
    private let latest = OSAllocatedUnfairLock(initialState: 0)
    private let run: Run

    init(run: @escaping Run = { SpotlightFileSource.candidates(matching: $0, home: $1, isCurrent: $2) }) {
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
                let latest = self.latest
                let isCurrent: @Sendable () -> Bool = { latest.withLock { $0 } == ticket }
                guard isCurrent() else {
                    continuation.resume(returning: [])
                    return
                }
                let found = self.run(text, home, isCurrent)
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

    static func candidates(
        matching text: String, home: String, isCurrent: @Sendable () -> Bool
    ) -> [FileMatch.Candidate] {
        guard Preferences().fileSearchEnabled else { return [] }
        let access = FolderAccessStore.shared.current
        let readable = access?.readable ?? []
        let listed = folders(in: home, readable: readable)
        let scopes = FileMatch.scopes(home: home, folders: listed, readable: readable)
        let attributes = [kMDItemPath, kMDItemLastUsedDate, kMDItemContentModificationDate] as CFArray
        guard !scopes.isEmpty,
            let query = MDQueryCreate(kCFAllocatorDefault, text as CFString, attributes, nil)
        else { return [] }
        let results = DispatchQueue(label: "Ciel.FileSearch.results", qos: .userInitiated)
        MDQuerySetSearchScope(query, scopes as CFArray, 0)
        MDQuerySetDispatchQueue(query, results)
        guard Preferences().fileSearchEnabled, FolderAccessStore.shared.current == access,
            MDQueryExecute(query, 0)
        else { return [] }
        let deadline = DispatchTime.now() + FileMatch.gatherTime
        while isCurrent(), DispatchTime.now() < deadline,
            !results.sync(execute: { MDQueryIsGatheringComplete(query) })
        {
            Thread.sleep(forTimeInterval: 0.005)
        }
        return results.sync {
            MDQueryStop(query)
            guard isCurrent() else { return [] }
            let found = (0..<MDQueryGetResultCount(query)).compactMap { index in
                candidate(of: query, at: index)
            }
            return FileMatch.listed(found, home: home)
        }
    }

    private static func candidate(of query: MDQuery, at index: Int) -> FileMatch.Candidate? {
        func value(_ name: CFString) -> AnyObject? {
            MDQueryGetAttributeValueOfResultAtIndex(query, name, index).map {
                Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue()
            }
        }
        guard let path = value(kMDItemPath) as? String else { return nil }
        let used = value(kMDItemLastUsedDate) as? Date ?? value(kMDItemContentModificationDate) as? Date
        return FileMatch.Candidate(path: path, lastUsed: used?.timeIntervalSince1970 ?? 0)
    }
}
