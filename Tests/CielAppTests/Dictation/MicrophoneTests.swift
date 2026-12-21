import AVFoundation
import CielCore
import Foundation
import Testing

@testable import CielApp

@Suite(.timeLimit(.minutes(1)))
@MainActor
struct MicrophoneTests {
    @Test func aDeviceChangeKeepsWhatWasHeardAndListensAtTheNewRate() throws {
        let wired = FakeInput(rate: 48_000)
        let wireless = FakeInput(rate: 16_000)
        let microphone = Self.microphone(wired, wireless)
        try microphone.start { Issue.record("The recording was lost") }
        wired.hear([Float](repeating: 0.5, count: 48_000))
        let before = microphone.recorded(from: 0).samples
        #expect(abs(before.count - 16_000) <= 800)

        wired.onChange()
        #expect(!wired.isRunning)
        #expect(wireless.isRunning)
        wireless.hear([0.1, 0.2, 0.3])
        #expect(microphone.recorded(from: before.count).samples == [0.1, 0.2, 0.3])
        #expect(microphone.stop().samples == before + [0.1, 0.2, 0.3])
        #expect(!wireless.isRunning)
    }

    @Test(arguments: [FakeInput.Fault.refusesToStart, .hasNoDevice])
    func aFailedRestartReportsTheLossOnceAndKeepsWhatWasHeard(fault: FakeInput.Fault) throws {
        let first = FakeInput(rate: 16_000)
        let microphone = Self.microphone(first, FakeInput(rate: 16_000, fault: fault))
        var losses = 0
        try microphone.start { losses += 1 }
        first.hear([0.1, 0.2])
        first.onChange()
        #expect(losses == 1)
        #expect(!first.isRunning)
        #expect(microphone.stop().samples == [0.1, 0.2])
        #expect(losses == 1)
    }

    @Test func aDeviceChangeBetweenRecordingsWaitsForTheNextOne() throws {
        let old = FakeInput(rate: 16_000)
        let new = FakeInput(rate: 16_000)
        let microphone = Self.microphone(old, new)
        try microphone.start {}
        _ = microphone.stop()
        old.onChange()
        #expect(!new.isRunning)
        try microphone.start {}
        #expect(!old.isRunning)
        #expect(new.isRunning)
    }

    @Test(arguments: [Duration.zero, .seconds(10)])
    func aLostMicrophonePastesWhatWasHeardAndSaysWhy(tapLimit: Duration) async throws {
        let first = FakeInput(rate: 16_000)
        var delivered: [String] = []
        var failures: [String] = []
        var activities: [Dictation.Activity] = []
        let dictation = Dictation(
            recorder: Self.microphone(first, FakeInput(rate: 16_000, fault: .refusesToStart)),
            tapLimit: tapLimit, transcriber: { CountingTranscriber() }, deliver: { delivered.append($0) },
            fail: { failures.append($0) }, onActivity: { activities.append($0) })
        dictation.press()
        if tapLimit > .zero { dictation.release() }
        first.hear([0.1, 0.2, 0.3])
        first.onChange()
        #expect(failures == ["The microphone stopped, so dictation ended early."])
        dictation.release()
        try await waitUntil { activities.last == .idle }
        #expect(delivered == ["3"])
        #expect(failures.count == 1)
    }

    @Test func aConfigurationChangeOfItsOwnEngineReachesTheInput() async throws {
        let input = EngineInput()
        var changes = 0
        input.onChange = { changes += 1 }
        let center = NotificationCenter.default
        center.post(name: .AVAudioEngineConfigurationChange, object: AVAudioEngine())
        center.post(name: .AVAudioEngineConfigurationChange, object: input.engine)
        try await waitUntil { changes > 0 }
        #expect(changes == 1)
    }

    private static func microphone(_ inputs: FakeInput...) -> Microphone {
        let queue = InputQueue(inputs)
        return Microphone(makeInput: { queue.next() })
    }
}

@MainActor private final class InputQueue {
    private var inputs: [FakeInput]

    init(_ inputs: [FakeInput]) { self.inputs = inputs }

    func next() -> FakeInput { inputs.removeFirst() }
}

@MainActor final class FakeInput: AudioInput {
    enum Fault: Sendable { case refusesToStart, hasNoDevice }

    var onChange: () -> Void = {}
    private(set) var isRunning = false
    private var tap: (@Sendable (UnsafeBufferPointer<Float>) -> Void)?
    private let rate: Double
    private let fault: Fault?

    init(rate: Double, fault: Fault? = nil) {
        self.rate = rate
        self.fault = fault
    }

    func start(_ tap: (_ rate: Double) throws -> @Sendable (UnsafeBufferPointer<Float>) -> Void) throws {
        self.tap = try tap(fault == .hasNoDevice ? 0 : rate)
        if fault == .refusesToStart { throw CocoaError(.featureUnsupported) }
        isRunning = true
    }

    func stop() { isRunning = false }

    func hear(_ samples: [Float]) { samples.withUnsafeBufferPointer { tap?($0) } }
}

private struct CountingTranscriber: Transcriber {
    func transcribe(_ clip: AudioClip) async throws -> Transcript {
        Transcript(words: [SpokenWord(text: "\(clip.samples.count)", start: 0, end: clip.samples.count)])
    }
}
