import CielCore
import Testing

@testable import CielApp

/// Ciel stops a dictation when the user turns off Speech to text or removes the model.
@MainActor @Suite("Dictation stop", .timeLimit(.minutes(1)))
struct DictationStopTests {
    enum Step: CaseIterable { case pressed, tapped, tappedAgain }

    @Test(arguments: Step.allCases)
    func aStopClosesTheMicrophoneAndDropsTheRecording(step: Step) {
        let recorder = CountingRecorder()
        var activity = Dictation.Activity.idle
        var isOn = true
        var failures: [String] = []
        let dictation = Dictation(
            recorder: recorder, tapLimit: .seconds(10),
            transcriber: {
                guard isOn else { throw DictationError.off }
                return EchoTranscriber()
            }, deliver: { Issue.record("Unexpected paste: \($0)") }, fail: { failures.append($0) },
            onActivity: { activity = $0 })
        dictation.press()
        switch step {
        case .pressed: break
        case .tapped: dictation.release()
        case .tappedAgain:
            dictation.release()
            dictation.press()
        }
        #expect(recorder.isRecording)
        isOn = false
        dictation.stop()
        #expect(!recorder.isRecording)
        #expect(activity == .idle)
        dictation.release()
        #expect(recorder.stops == 1)
        #expect(failures.isEmpty)
        dictation.press()
        #expect(!recorder.isRecording)
        #expect(failures == [DictationError.off.localizedDescription])
    }

    @Test func aStopLetsARunningTranscriptionPaste() async throws {
        var delivered: [String] = []
        let recorder = CountingRecorder()
        let dictation = Dictation(
            recorder: recorder, tapLimit: .zero, transcriber: { EchoTranscriber() },
            deliver: { delivered.append($0) }, fail: { Issue.record("Unexpected failure: \($0)") })
        dictation.press()
        dictation.release()
        dictation.stop()
        try await waitUntil { delivered == ["hello"] }
        #expect(recorder.stops == 1)
    }
}

@MainActor private final class CountingRecorder: AudioRecorder {
    private(set) var isRecording = false
    private(set) var stops = 0

    func start(onLoss: @escaping () -> Void) throws { isRecording = true }

    func recorded(from start: Int) -> AudioClip { AudioClip(samples: []) }

    func stop() -> AudioClip {
        isRecording = false
        stops += 1
        return AudioClip(samples: [0.1, 0.2])
    }
}

private struct EchoTranscriber: Transcriber {
    func transcribe(_ clip: AudioClip) async throws -> Transcript {
        Transcript(words: [SpokenWord(text: "hello", start: 0, end: 6_400)])
    }
}
