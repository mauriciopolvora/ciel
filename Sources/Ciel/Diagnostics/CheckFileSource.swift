import CielCore

actor CheckFileSource: FileSearching {
    private let answers: [String: [SearchEntry]]
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var released: Bool
    private(set) var queries: [String] = []

    init(_ answers: [String: [SearchEntry]] = [:], held: Bool = true) {
        self.answers = answers
        released = !held
    }

    func files(for query: String, usage: Usage) async -> [SearchEntry] {
        queries.append(query)
        if !released { await withCheckedContinuation { waiting.append($0) } }
        return answers[query, default: []]
    }

    func release() {
        released = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}
