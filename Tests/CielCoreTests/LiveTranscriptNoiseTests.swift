import CielCore
import Testing

@Suite struct LiveTranscriptNoiseTests {
    private static let second = 16_000

    @Test(arguments: [0.03, 0.05, 0.1], [45, 120])
    func speechInSteadyNoiseIsCutInItsPausesAndKeepsEveryWord(noise: Double, seconds: Int) {
        let script = Self.script(seconds: seconds)
        let audio = Self.addNoise(noise, to: Self.audio(script, seconds: seconds))
        let run = Self.dictate(script, audio)
        #expect(run.starts.allSatisfy { start in !script.contains { $0.start < start && start < $0.end } })
        #expect(run.longest <= 11 * Self.second)
        #expect(run.lastPass <= 11 * Self.second)
        #expect(run.text == Self.text(script))
    }

    @Test func noiseThatStartsInTheMiddleIsCutToo() {
        let script = Self.script(seconds: 90)
        let audio = Self.addNoise(0.06, to: Self.audio(script, seconds: 90), from: 40 * Self.second)
        let run = Self.dictate(script, audio)
        #expect(run.longest <= 21 * Self.second)
        #expect(run.lastPass <= 11 * Self.second)
        #expect(run.text == Self.text(script))
    }

    @Test func noiseThatHidesEveryPauseIsCutOnceTheWindowIsTwiceItsSize() {
        let script = Self.script(seconds: 90)
        let run = Self.dictate(script, Self.addNoise(0.3, to: Self.audio(script, seconds: 90)))
        #expect(!run.starts.isEmpty)
        #expect(run.longest <= 22 * Self.second)
        #expect(run.lastPass <= 22 * Self.second)
    }

    /// The model can place a word up to 300 ms before its sound. A cut between the two gives the word twice.
    @Test func aWordThatTheModelPlacesEarlyIsNotHeardTwice() {
        let script = Self.script(seconds: 90)
        let audio = Self.addNoise(0.05, to: Self.audio(script, seconds: 90))
        let run = Self.dictate(script, audio, early: 4_800)
        #expect(!run.starts.isEmpty)
        #expect(run.text == Self.text(script))
    }

    @Test func wordsThatTheLastPassPlacesLaterAreNotHeardTwice() {
        var (transcript, before) = Self.cutTranscript()
        let again = before.suffix(2).map {
            SpokenWord(
                text: $0.text, start: $0.start + 7_200 - transcript.start,
                end: $0.end + 7_200 - transcript.start)
        }
        #expect(transcript.finish(again) == Self.text(before))
    }

    /// The first passes agree on words that miss the first sentence. The later passes hear it, and can miss
    /// a word that the first ones heard.
    @Test(arguments: [nil, 9])
    func aSentenceThatEarlyPassesMissIsKeptAfterACut(missedLater: Int?) {
        let script = Self.script(seconds: 30)
        let audio = Self.addNoise(0.05, to: Self.audio(script, seconds: 30))
        var transcript = LiveTranscript()
        for (pass, end) in stride(from: Self.second, through: audio.count, by: Self.second).enumerated() {
            let start = transcript.start
            let known = script.enumerated().filter { pass < 6 ? $0.offset >= 7 : $0.offset != missedLater }
            let words = Self.heard(known.map(\.element), from: start, to: end)
            transcript.update(words, heard: Array(audio[start..<end]))
        }
        #expect(transcript.start > script[9].end)
        let rest = Self.heard(script, from: transcript.start, to: audio.count)
        #expect(transcript.finish(rest) == Self.text(script))
    }

    @Test func aWordSaidTwiceAcrossTheLastCutIsKeptTwice() {
        var (transcript, before) = Self.cutTranscript()
        let last = before.last!
        let again = SpokenWord(
            text: last.text, start: last.start + 7_201 - transcript.start, end: Self.second)
        #expect(transcript.finish([again]) == Self.text(before + [last]))
    }

    @Test func aLongWordInNoiseIsNotCutInside() {
        let word = SpokenWord(text: "aaah", start: 3 * Self.second, end: 15 * Self.second)
        let script = [SpokenWord(text: "say", start: Self.second, end: 2 * Self.second), word]
        let run = Self.dictate(script, Self.addNoise(0.05, to: Self.audio(script, seconds: 19)))
        #expect(run.starts.allSatisfy { $0 <= word.start })
        #expect(run.text == "say aaah")
    }

    @Test(arguments: [0, 0.1])
    func audioWithNoWordsIsNeverCut(noise: Double) {
        let run = Self.dictate([], Self.addNoise(noise, to: Self.audio([], seconds: 40)))
        #expect(run.starts.isEmpty)
        #expect(run.text.isEmpty)
    }

    /// The cut before noise had a rule of its own decides every cut for which it finds a pause.
    @Test(arguments: 1...10 as ClosedRange<UInt64>)
    func aPauseThatIsQuietEnoughIsStillCutAtTheSameSample(seed: UInt64) {
        var random = Random(state: seed)
        let script = Self.script(seconds: 60, random: &random)
        let noise = seed % 2 == 0 ? 0 : Double(random.next(8)) / 1_000
        let audio = Self.addNoise(noise, to: Self.audio(script, seconds: 60))
        var transcript = LiveTranscript()
        var cuts = 0
        for end in stride(from: Self.second, through: 60 * Self.second, by: Self.second) {
            let start = transcript.start
            let window = Array(audio[start..<end])
            transcript.update(Self.heard(script, from: start, to: end), heard: window)
            guard window.count > 10 * Self.second, let last = transcript.committed.last,
                let cut = Self.cutForQuietPause(window, before: last.end - start)
            else { continue }
            #expect(transcript.start == start + cut)
            cuts += 1
        }
        #expect(cuts > 2)
    }

    @Test(arguments: 1...6 as ClosedRange<UInt64>)
    func aCutNeverGoesBackOrPassesTheCommittedWordsOrTheAudio(seed: UInt64) {
        var random = Random(state: seed)
        let seconds = seed == 1 ? 600 : 90
        let script = Self.script(seconds: seconds, random: &random)
        let noise = Double(random.next(40)) / 100
        let audio = Self.addNoise(
            noise, to: Self.audio(script, seconds: seconds), from: random.next(30) * Self.second)
        var transcript = LiveTranscript()
        var end = 0
        while true {
            end += Self.second / 2 + random.next(3 * Self.second)
            guard end < audio.count else { break }
            let start = transcript.start
            #expect(end - start <= 26 * Self.second)
            transcript.update(
                Self.heard(script, from: start, to: end), heard: Array(audio[start..<end]))
            #expect(transcript.start >= start)
            #expect(transcript.start == start || transcript.start < transcript.committed.last!.end)
            #expect(transcript.start <= end)
        }
    }

    private static func dictate(_ script: [SpokenWord], _ audio: [Float], early: Int = 0) -> (
        text: String, starts: [Int], longest: Int, lastPass: Int
    ) {
        var transcript = LiveTranscript()
        var starts: [Int] = []
        var longest = 0
        for end in stride(from: second, through: audio.count, by: second) {
            let start = transcript.start
            longest = max(longest, end - start)
            transcript.update(
                heard(script, from: start, to: end, early: early), heard: Array(audio[start..<end]))
            if transcript.start != start { starts.append(transcript.start) }
        }
        let lastPass = audio.count - transcript.start
        let text = transcript.finish(heard(script, from: transcript.start, to: audio.count, early: early))
        return (text, starts, longest, lastPass)
    }

    /// A transcript that was cut, and the words before the cut.
    private static func cutTranscript() -> (LiveTranscript, [SpokenWord]) {
        let script = script(seconds: 14)
        let audio = audio(script, seconds: 14)
        var transcript = LiveTranscript()
        for end in stride(from: second, through: audio.count, by: second) {
            let start = transcript.start
            transcript.update(heard(script, from: start, to: end), heard: Array(audio[start..<end]))
        }
        return (transcript, script.filter { $0.start < transcript.start })
    }

    private static func cutForQuietPause(_ audio: [Float], before end: Int) -> Int? {
        guard end > 0 else { return nil }
        let energy = audio.reduce(into: [0.0]) { $0.append($0.last! + Double($1 * $1)) }
        let quiet = energy.last! / Double(audio.count) * 0.01
        return stride(from: end - 4_800, through: 0, by: -160).first {
            (energy[$0 + 4_800] - energy[$0]) / 4_800 <= quiet
        }.map { $0 + 2_400 }
    }

    private static func text(_ script: [SpokenWord]) -> String {
        script.map(\.text).joined(separator: " ")
    }

    private static func script(seconds: Int) -> [SpokenWord] {
        var random = Random(state: 7)
        return script(seconds: seconds, random: &random)
    }

    private static func script(seconds: Int, random: inout Random) -> [SpokenWord] {
        var words: [SpokenWord] = []
        var at = second / 5
        while at < seconds * second - second {
            let length = second / 5 + random.next(second / 3)
            words.append(SpokenWord(text: "w\(words.count)", start: at, end: at + length))
            at += length + (words.count % 7 == 0 ? second * 3 / 5 : second / 20)
        }
        return words
    }

    private static func audio(_ script: [SpokenWord], seconds: Int) -> [Float] {
        var audio = [Float](repeating: 0.001, count: seconds * second)
        for word in script { for at in word.start..<word.end { audio[at] = at % 2 == 0 ? 0.3 : -0.3 } }
        return audio
    }

    private static func addNoise(_ level: Double, to audio: [Float], from start: Int = 0) -> [Float] {
        var random = Random(state: 3)
        return audio.indices.map { at in
            audio[at] + (at < start ? 0 : Float(level) * (Float(random.next(2_001)) / 1_000 - 1))
        }
    }

    private static func heard(_ script: [SpokenWord], from start: Int, to end: Int, early: Int = 0)
        -> [SpokenWord]
    {
        script.filter { $0.start >= start && $0.end <= end }.map {
            SpokenWord(text: $0.text, start: max(0, $0.start - start - early), end: $0.end - start)
        }
    }
}

private struct Random {
    var state: UInt64

    mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(state >> 33) % bound
    }
}
