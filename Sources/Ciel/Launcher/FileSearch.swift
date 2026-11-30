import CielCore
import CoreServices
import Foundation

protocol FileSearching: Sendable {
    func files(for query: String, usage: Usage) async -> [SearchEntry]
}

struct SpotlightFileSource: FileSearching {
    func files(for query: String, usage: Usage) async -> [SearchEntry] {
        guard let text = FileMatch.spotlightQuery(for: query) else { return [] }
        let home = NSHomeDirectory()
        return await Task.detached(priority: .userInitiated) {
            FileMatch.rank(Self.candidates(matching: text), query: query, home: home, usage: usage)
        }.value
    }

    private static func candidates(matching text: String) -> [FileMatch.Candidate] {
        guard let query = MDQueryCreate(kCFAllocatorDefault, text as CFString, nil, nil) else { return [] }
        let scope: [CFString] = [kMDQueryScopeHome]
        MDQuerySetSearchScope(query, scope as CFArray, 0)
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
