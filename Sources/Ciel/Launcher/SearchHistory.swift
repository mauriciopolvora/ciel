import CielCore

@MainActor
final class SearchHistory {
    static let shared = SearchHistory()
    private(set) var log = SearchLog()

    @discardableResult
    func record(_ entry: SearchLog.Entry) -> Int? { log.record(entry) }

    func finish(_ ticket: Int?, meaning: SearchLog.Meaning) { log.finish(ticket, meaning: meaning) }

    func showForCheck(_ log: SearchLog) { self.log = log }
}
