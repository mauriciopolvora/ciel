import CTranscribe
import CielCore
import Foundation
import os

/// A loaded speech model. It frees the model when nothing holds it.
protocol SpeechSession: AnyObject {
    func run(_ samples: [Float]) throws -> Transcript
}

// WARNING: transcribe.cpp allows one thread per session (include/transcribe.h, v0.4.1), so an actor owns it.
// Each load, run and free is one step with no await, so none of them can start while another one runs.
actor TranscribeCppTranscriber: Transcriber {
    typealias Opener = @Sendable (URL, AbortFlag) throws -> any SpeechSession

    /// Outlasts the pauses between the dictations of one sitting. The next press after it loads the model again.
    static let idleLimit: Duration = .seconds(300)

    private let modelURL: URL
    private let ticker: Ticker
    private let open: Opener
    private var session: (any SpeechSession)?
    private var idle: Task<Void, Never>?
    private let abort = AbortFlag()

    init(
        modelURL: URL, ticker: Ticker = .system,
        open: @escaping Opener = { try TranscribeCppSession(modelURL: $0, abort: $1) }
    ) {
        self.modelURL = modelURL
        self.ticker = ticker
        self.open = open
    }

    func prepare() async throws {
        defer { rest() }
        _ = try loadedSession()
    }

    // WARNING: a transcribe.cpp run holds the actor until it returns, so close() sets the flag before it waits.
    nonisolated func close() async {
        abort.closed.withLock { $0 = true }
        await free()
    }

    private func free() {
        idle?.cancel()
        idle = nil
        session = nil
    }

    /// Starts the idle time from zero. It holds self weakly, so a transcriber that Ciel drops frees its model at once.
    private func rest() {
        idle?.cancel()
        guard session != nil else { return }
        idle = Task { [weak self, ticker] in
            try? await ticker.sleep(Self.idleLimit)
            await self?.freeIfIdle()
        }
    }

    // WARNING: a use can end between the end of the idle time and this call. It cancelled this task then.
    private func freeIfIdle() {
        if !Task.isCancelled { free() }
    }

    func transcribe(_ clip: AudioClip) async throws -> Transcript {
        abort.requested.withLock { $0 = false }
        return try await withTaskCancellationHandler {
            try run(clip)
        } onCancel: { [abort] in
            abort.requested.withLock { $0 = true }
        }
    }

    private func run(_ clip: AudioClip) throws -> Transcript {
        try Task.checkCancellation()
        guard !clip.samples.isEmpty else { return Transcript(words: []) }
        defer { rest() }
        return try loadedSession().run(clip.samples)
    }

    private func loadedSession() throws -> any SpeechSession {
        if abort.closed.withLock({ $0 }) { throw CancellationError() }
        if let session { return session }
        let opened = try open(modelURL, abort)
        session = opened
        return opened
    }
}

private final class TranscribeCppSession: SpeechSession {
    private let session: OpaquePointer

    init(modelURL: URL, abort: AbortFlag) throws {
        var opened: OpaquePointer?
        let status = transcribe_open(modelURL.path, nil, nil, &opened)
        guard status == TRANSCRIBE_OK, let opened else { throw TranscriptionError(status) }
        session = opened
        transcribe_set_abort_callback(opened, abortRequested, Unmanaged.passUnretained(abort).toOpaque())
    }

    deinit { transcribe_session_free(session) }

    func run(_ samples: [Float]) throws -> Transcript {
        let status = samples.withUnsafeBufferPointer {
            transcribe_run(session, $0.baseAddress, Int32($0.count), nil)
        }
        // Truncated and looping decodes still carry a readable partial transcript.
        guard
            [TRANSCRIBE_OK, TRANSCRIBE_ERR_OUTPUT_TRUNCATED, TRANSCRIBE_ERR_OUTPUT_REPETITION].contains(
                status)
        else { throw TranscriptionError(status) }
        let words = (0..<transcribe_n_words(session)).compactMap { index -> SpokenWord? in
            var word = transcribe_word()
            transcribe_word_init(&word)
            guard transcribe_get_word(session, index, &word) == TRANSCRIBE_OK, let text = word.text else {
                return nil
            }
            let spoken = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
            return spoken.isEmpty
                ? nil
                : SpokenWord(
                    text: spoken, start: Int(word.t0_ms) * Self.samplesPerMillisecond,
                    end: Int(word.t1_ms) * Self.samplesPerMillisecond)
        }
        return Transcript(words: words)
    }

    private static let samplesPerMillisecond = 16
}

/// transcribe.cpp polls this from its run thread, so cancelling the calling task stops the run at its next decode step
/// and the pass queued behind it starts sooner.
final class AbortFlag: Sendable {
    let requested = OSAllocatedUnfairLock(initialState: false)
    let closed = OSAllocatedUnfairLock(initialState: false)
}

private func abortRequested(_ flag: UnsafeMutableRawPointer?) -> Bool {
    let flag = Unmanaged<AbortFlag>.fromOpaque(flag!).takeUnretainedValue()
    return flag.closed.withLock { $0 } || flag.requested.withLock { $0 }
}

struct TranscriptionError: LocalizedError, Equatable {
    let message: String

    init(_ status: transcribe_status) {
        message = String(cString: transcribe_status_string(Int32(status.rawValue)))
    }

    var errorDescription: String? { "Speech to text failed: \(message)" }
}
