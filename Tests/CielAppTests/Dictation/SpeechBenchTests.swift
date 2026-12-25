import AVFoundation
import AppKit
import CielCore
import Foundation
import Testing

@testable import CielApp

@Suite(.enabled(if: SpeechBench.model != nil && SpeechBench.fixtures != nil), .timeLimit(.minutes(10)))
@MainActor
struct SpeechBenchTests {
    @Test func releaseToPaste() async throws {
        let model = try #require(SpeechBench.model)
        let fixtures = try #require(SpeechBench.fixtures)
        let engine: any Transcriber = TranscribeCppTranscriber(modelURL: model)
        let load = try await SpeechBench.time { try await engine.prepare() }
        var lines = ["load \(SpeechBench.ms(load)) ms"]
        var report: [[String: Any]] = []
        for (seconds, noisy) in [(3, false), (10, false), (30, false), (60, false), (60, true)] {
            let spoken = try SpeechBench.read(fixtures.appending(path: "\(seconds).wav"))
            let samples = noisy ? SpeechBench.addNoise(to: spoken, below: 15) : spoken
            let reference = try String(
                contentsOf: fixtures.appending(path: "\(seconds).txt"), encoding: .utf8)
            let clip = AudioClip(samples: samples)
            let first = try await SpeechBench.time { _ = try await engine.transcribe(clip) }
            var whole = ""
            let wholeTime = try await SpeechBench.time { whole = try await engine.transcribe(clip).text }
            let paste = try await SpeechBench.time {
                _ = SpeechBench.paster.paste(whole)
            }
            let ear = Ear(engine)
            let (live, liveTime) = try await SpeechBench.dictate(samples, with: ear)
            let left = await ear.lastClip
            let row: [String: Any] = [
                "seconds": seconds, "noisy": noisy, "audioLeftMs": left / 16,
                "firstPassMs": SpeechBench.ms(first),
                "wholeClipMs": SpeechBench.ms(wholeTime),
                "liveReleaseToPasteMs": SpeechBench.ms(liveTime), "pasteMs": SpeechBench.ms(paste),
                "wholeClipWordErrorRate": SpeechBench.errorRate(whole, reference),
                "liveWordErrorRate": SpeechBench.errorRate(live, reference), "whole": whole, "live": live,
            ]
            report.append(row)
            lines.append(
                "\(seconds) s\(noisy ? " in noise" : ""): first pass \(row["firstPassMs"]!) ms, whole clip \(row["wholeClipMs"]!) ms,"
                    + " live \(row["liveReleaseToPasteMs"]!) ms with \(left / 16) ms of audio left, paste \(row["pasteMs"]!) ms,"
                    + " WER whole \(row["wholeClipWordErrorRate"]!) live \(row["liveWordErrorRate"]!)")
            #expect(!live.isEmpty)
            if noisy { #expect(left < samples.count) }
        }
        for line in lines { print("SPEECH BENCH \(line)") }
        let json = try JSONSerialization.data(
            withJSONObject: ["loadMs": SpeechBench.ms(load), "clips": report],
            options: [.prettyPrinted, .sortedKeys])
        let output = URL(fileURLWithPath: ".build/performance/speech-bench.json")
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try json.write(to: output)
    }
}

enum SpeechBench {
    static let model = ProcessInfo.processInfo.environment["CIEL_SPEECH_MODEL"].map(
        URL.init(fileURLWithPath:))
    static let fixtures = ProcessInfo.processInfo.environment["CIEL_SPEECH_FIXTURES"].map(
        URL.init(fileURLWithPath:))
    @MainActor static let paster = TextPaster(
        pasteboard: NSPasteboard(name: NSPasteboard.Name("ciel-speech-bench")))

    @MainActor static func dictate(_ samples: [Float], with engine: any Transcriber) async throws -> (
        String, Duration
    ) {
        let recorder = RealTimeRecorder(samples: samples)
        var pasted: (String, ContinuousClock.Instant)?
        let dictation = Dictation(
            recorder: recorder, tapLimit: .zero, transcriber: { engine },
            deliver: { text in
                _ = paster.paste(text)
                pasted = (text, .now)
            }, fail: { Issue.record("Unexpected failure: \($0)") })
        dictation.press()
        try await Task.sleep(for: .milliseconds(samples.count / 16))
        let released = ContinuousClock.now
        dictation.release()
        while pasted == nil { try await Task.sleep(for: .milliseconds(5)) }
        return (pasted!.0, pasted!.1 - released)
    }

    @MainActor static func time(_ work: () async throws -> Void) async throws -> Duration {
        let start = ContinuousClock.now
        try await work()
        return ContinuousClock.now - start
    }

    static func ms(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1_000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?[0])
        try #require(file.processingFormat.sampleRate == 16_000)
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    /// White noise at `decibels` below the mean power of the speech, the same on each run.
    static func addNoise(to speech: [Float], below decibels: Double) -> [Float] {
        let power = speech.reduce(0) { $0 + Double($1 * $1) } / Double(speech.count)
        let range = Float((3 * power / pow(10, decibels / 10)).squareRoot())
        var state: UInt64 = 1
        return speech.map { sample in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return sample + (Float(state >> 40) / Float(1 << 23) - 1) * range
        }
    }

    static func errorRate(_ text: String, _ reference: String) -> Double {
        let words = normalized(text)
        let expected = normalized(reference)
        var row = Array(0...words.count)
        for (index, word) in expected.enumerated() {
            var next = [index + 1]
            for (column, heard) in words.enumerated() {
                next.append(min(row[column] + (word == heard ? 0 : 1), row[column + 1] + 1, next[column] + 1))
            }
            row = next
        }
        return (Double(row[words.count]) / Double(max(expected.count, 1)) * 1_000).rounded() / 1_000
    }

    private static func normalized(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: \.isWhitespace).map {
            String($0.filter { $0.isLetter || $0.isNumber })
        }
        .filter { !$0.isEmpty }
    }
}

/// Passes each clip on and keeps the length of the last one, which is the audio that was left at release.
private actor Ear: Transcriber {
    private(set) var lastClip = 0
    private let engine: any Transcriber

    init(_ engine: any Transcriber) { self.engine = engine }

    func transcribe(_ clip: AudioClip) async throws -> Transcript {
        lastClip = clip.samples.count
        return try await engine.transcribe(clip)
    }
}

@MainActor private final class RealTimeRecorder: AudioRecorder {
    private let samples: [Float]
    private var started = ContinuousClock.now

    init(samples: [Float]) { self.samples = samples }

    func start(onLoss: @escaping () -> Void) throws { started = .now }

    func recorded(from start: Int) -> AudioClip {
        let elapsed = ContinuousClock.now - started
        let available = min(SpeechBench.ms(elapsed) * 16, samples.count)
        return AudioClip(samples: Array(samples[min(start, available)..<available]))
    }

    func stop() -> AudioClip { AudioClip(samples: samples) }
}
