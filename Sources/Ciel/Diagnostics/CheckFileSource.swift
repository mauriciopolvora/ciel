import CielCore

actor CheckFileSource: FileSearching {
    private let answers: [String: [SearchEntry]]
    private let meanings: [String: [SearchEntry]]
    private let meaningTakes: Duration
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var released: Bool
    private(set) var queries: [String] = []

    init(
        _ answers: [String: [SearchEntry]] = [:], meanings: [String: [SearchEntry]] = [:],
        meaningTakes: Duration = .zero, held: Bool = true
    ) {
        self.answers = answers
        self.meanings = meanings
        self.meaningTakes = meaningTakes
        released = !held
    }

    func files(for query: String, usage: Usage) async -> [SearchEntry] {
        queries.append(query)
        if !released { await withCheckedContinuation { waiting.append($0) } }
        return answers[query, default: []]
    }

    func meaning(for query: String, names: [SearchEntry]) async -> MeaningResult {
        guard let found = meanings[query] else { return MeaningResult(names, meaning: .off) }
        try? await Task.sleep(for: meaningTakes)
        return MeaningResult(names: names, blended: names + found, milliseconds: 9)
    }

    func release() {
        released = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}
