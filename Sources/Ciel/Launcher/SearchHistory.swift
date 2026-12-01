import CielCore

@MainActor
final class SearchHistory {
    static let shared = SearchHistory()
    private(set) var log = SearchLog()

    func record(_ entry: SearchLog.Entry) { log.record(entry) }

    func showForCheck(_ log: SearchLog) { self.log = log }
}
