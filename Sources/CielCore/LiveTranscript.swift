/// Builds a transcript while someone is still speaking, from repeated passes over the newest audio.
public struct LiveTranscript: Sendable, Equatable {
    public private(set) var committed: [SpokenWord] = []
    public private(set) var tentative: [SpokenWord] = []
    /// The first sample the next pass needs.
    public private(set) var start = 0
    private var uncut: Int?
    private let settle: Int
    private let window: Int

    public init(settle: Int = 8_000, window: Int = 160_000) {
        self.settle = settle
        self.window = window
    }

    public var committedText: String { Transcript(words: committed).text }
    public var tentativeText: String { Transcript(words: tentative).text }

    /// Takes the words a pass heard in `audio`, recorded from `start`.
    public mutating func update(_ words: [SpokenWord], heard audio: [Float]) {
        guard !words.isEmpty else {
            start = uncut ?? start
            uncut = nil
            return
        }
        uncut = nil
        let end = start + audio.count
        let fresh = unseen(words)
        let agreed = zip(fresh, tentative).prefix { $0.key == $1.key && $0.end <= end - settle }.count
        committed += fresh.prefix(agreed)
        tentative = Array(fresh.dropFirst(agreed))
        if end - start > 2 * window {
            let settled = tentative.prefix { $0.end <= end - settle }.count
            committed += tentative.prefix(settled)
            tentative.removeFirst(settled)
        }
        if end - start > window { cut(audio, heard: words.dropLast(tentative.count)) }
    }

    /// Takes the words of the last pass, over the rest of the audio from `start`, and returns the whole
    /// transcript, with the last pass in place of every word it heard again. That includes the words that
    /// an earlier pass placed just before `start`.
    public mutating func finish(_ words: [SpokenWord]) -> String {
        if words.isEmpty {
            committed += tentative
        } else {
            let heard = words.map { $0.shifted(by: start) }
            committed = committed.filter { $0.start < start }
            let repeated = (1...3).last { count in
                let pairs = zip(committed.suffix(count), heard)
                return min(committed.count, heard.count) >= count
                    && pairs.allSatisfy { $0.key == $1.key && $1.start - $0.start <= Self.replaced }
            }
            committed.removeLast(repeated ?? 0)
            committed += heard
        }
        tentative = []
        return committedText
    }

    /// Two passes can agree on words and both miss a sentence between them. No pass hears it again after a cut,
    /// so the cut first takes each run of words that only the newest pass heard.
    private mutating func fillGaps(from heard: [SpokenWord]) {
        let first = committed.firstIndex { $0.start >= start } ?? committed.count
        var next = max(0, first - 3)
        var run: [SpokenWord] = []
        for word in heard {
            let match = committed[next...].firstIndex {
                $0.key == word.key && abs($0.start - word.start) <= Self.replaced
            }
            guard let match else {
                run.append(word)
                continue
            }
            let gap = min(max(next, first), match)..<match
            next = match + 1
            if match >= first, run.count >= gap.count + Self.sentence {
                committed.replaceSubrange(gap, with: run)
                next += run.count - gap.count
            }
            run = []
        }
    }

    private func unseen(_ words: [SpokenWord]) -> [SpokenWord] {
        var fresh = words.map { $0.shifted(by: start) }
        guard let last = committed.last else { return fresh }
        let distance = { (word: SpokenWord) in abs(word.start - last.start) }
        if let again = fresh.indices.filter({ fresh[$0].key == last.key && distance(fresh[$0]) <= Self.drift }
        )
        .min(by: { distance(fresh[$0]) < distance(fresh[$1]) }) {
            return Array(fresh[(again + 1)...])
        }
        fresh.removeFirst(fresh.prefix { $0.start + $0.end <= 2 * last.end }.count)
        if let first = fresh.first, first.start < last.end + Self.repeatGap {
            let repeated = (1...min(3, committed.count, fresh.count)).last {
                committed.suffix($0).map(\.key) == fresh.prefix($0).map(\.key)
            }
            fresh.removeFirst(repeated ?? 0)
        }
        return fresh
    }

    /// The model hears little or nothing in a pass that starts inside speech, so the cut point comes
    /// from a pause in the audio, not from the word times.
    private mutating func cut(_ audio: [Float], heard words: ArraySlice<SpokenWord>) {
        guard let last = committed.last, last.end > start else { return }
        let energy = audio.reduce(into: [0.0]) { $0.append($0.last! + Double($1 * $1)) }
        let mean = energy.last! / Double(audio.count)
        let level = { (at: Int) in (energy[at + Self.pause] - energy[at]) / Double(Self.pause) }
        let spots = Array(stride(from: last.end - start - Self.pause, through: 0, by: -Self.hop))
        let pause =
            spots.first { level($0) <= mean * Self.pauseLevel }
            ?? pauseInNoise(spots, level: level, mean: mean, isLate: audio.count > 2 * window)
        guard let pause else { return }
        fillGaps(from: words.map { $0.shifted(by: start) })
        uncut = start
        start += pause + Self.pause / 2
    }

    /// Noise fills the pauses, so no spot is quiet. The quietest spots are the pauses.
    private func pauseInNoise(_ spots: [Int], level: (Int) -> Double, mean: Double, isLate: Bool) -> Int? {
        guard let floor = spots.map(level).min(), isLate || floor <= mean * Self.noiseLevel else {
            return nil
        }
        return spots.first { level($0) <= floor * Self.nearFloor }
    }

    private static let drift = 4_800
    private static let repeatGap = 4_800
    private static let pause = 4_800
    /// A word that is said twice across a pause starts later than this, by the pause and its own length.
    private static let replaced = 7_200
    private static let hop = 160
    /// The model often hears a word or two more or fewer. A run this much longer is a sentence.
    private static let sentence = 3
    private static let pauseLevel = 0.01
    private static let noiseLevel = 0.25
    private static let nearFloor = 1.5
}

/// `start` and `end` are sample offsets at 16 kHz.
public struct SpokenWord: Sendable, Equatable {
    public let text: String
    public let start: Int
    public let end: Int

    public init(text: String, start: Int, end: Int) {
        self.text = text
        self.start = start
        self.end = end
    }

    var key: String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }

    func shifted(by offset: Int) -> SpokenWord {
        SpokenWord(text: text, start: start + offset, end: end + offset)
    }
}
