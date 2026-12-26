import AVFoundation
import Accelerate
import AppKit
import Carbon
import CielCore
import os

private let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "Dictation")

@MainActor protocol AudioRecorder {
    /// Calls `onLoss` when the recording cannot go on. What it heard until then stays for `stop`.
    func start(onLoss: @escaping () -> Void) throws
    func recorded(from start: Int) -> AudioClip
    func stop() -> AudioClip
}

@MainActor final class Dictation {
    enum Activity { case idle, listening, transcribing }

    private enum Phase {
        case idle
        case pressed(since: ContinuousClock.Instant)
        case holding(since: ContinuousClock.Instant)
        case toggled
        case stopping
        case transcribing

        var activity: Activity {
            switch self {
            case .idle, .pressed: .idle
            case .holding, .toggled, .stopping: .listening
            case .transcribing: .transcribing
            }
        }
    }

    private var phase = Phase.idle {
        didSet {
            guard phase.activity != oldValue.activity else { return }
            logger.log("Dictation \(String(describing: self.phase.activity), privacy: .public)")
            onActivity(phase.activity)
        }
    }
    private var transcript = LiveTranscript()
    private var live: Task<Void, Never>?
    private let recorder: any AudioRecorder
    private let tapLimit: Duration
    private let interval: Duration
    private let transcriber: () throws -> any Transcriber
    private let deliver: (String) -> Void
    private let fail: (String) -> Void
    private let onActivity: (Activity) -> Void
    private let onText: (_ committed: String, _ tentative: String) -> Void

    init(
        recorder: any AudioRecorder, tapLimit: Duration = .milliseconds(300),
        interval: Duration = .milliseconds(500), transcriber: @escaping () throws -> any Transcriber,
        deliver: @escaping (String) -> Void, fail: @escaping (String) -> Void,
        onActivity: @escaping (Activity) -> Void = { _ in },
        onText: @escaping (_ committed: String, _ tentative: String) -> Void = { _, _ in }
    ) {
        self.recorder = recorder
        self.tapLimit = tapLimit
        self.interval = interval
        self.transcriber = transcriber
        self.deliver = deliver
        self.fail = fail
        self.onActivity = onActivity
        self.onText = onText
    }

    func press() {
        switch phase {
        case .idle:
            do {
                let engine = try transcriber()
                try recorder.start { [weak self] in self?.recordingLost() }
                let since = Now.instant
                phase = .pressed(since: since)
                listen(engine)
                showHold(since: since)
            } catch {
                fail(error.localizedDescription)
            }
        case .toggled: phase = .stopping
        case .pressed, .holding, .stopping, .transcribing: break
        }
    }

    func release() {
        switch phase {
        case .pressed(let since) where Now.instant - since < tapLimit,
            .holding(let since) where Now.instant - since < tapLimit:
            phase = .toggled
        case .pressed, .holding, .stopping: finish()
        case .idle, .toggled, .transcribing: break
        }
    }

    func cancel() {
        if case .stopping = phase { phase = .toggled } else { stop() }
    }

    /// Closes the microphone and drops the recording. A transcription that already runs goes on.
    func stop() {
        switch phase {
        case .pressed, .holding, .toggled, .stopping:
            _ = recorder.stop()
            live?.cancel()
            phase = .idle
        case .idle, .transcribing: break
        }
    }

    private func recordingLost() {
        switch phase {
        case .pressed, .holding, .toggled, .stopping:
            fail(MicrophoneError.lost.localizedDescription)
            finish()
        case .idle, .transcribing: break
        }
    }

    private func showHold(since: ContinuousClock.Instant) {
        Task { [weak self] in
            try? await Task.sleep(for: Self.grace)
            guard let self, case .pressed(since) = self.phase else { return }
            self.phase = .holding(since: since)
        }
    }

    private func listen(_ engine: any Transcriber) {
        transcript = LiveTranscript()
        live = Task { [weak self, interval] in
            try? await engine.prepare()
            var pause = interval
            while !Task.isCancelled {
                try? await Task.sleep(for: pause)
                guard let self, !Task.isCancelled else { return }
                let started = Now.instant
                await self.refresh(engine)
                pause = max(interval, Now.instant - started)
            }
        }
    }

    private func refresh(_ engine: any Transcriber) async {
        let clip = recorder.recorded(from: transcript.start)
        guard clip.samples.count >= Self.shortestPass, let words = try? await engine.transcribe(clip).words,
            !Task.isCancelled
        else { return }
        transcript.update(words, heard: clip.samples)
        onText(transcript.committedText, transcript.tentativeText)
    }

    private func finish() {
        let clip = recorder.stop()
        live?.cancel()
        guard let engine = try? transcriber() else {
            phase = .idle
            return
        }
        phase = .transcribing
        let tail = AudioClip(samples: Array(clip.samples.dropFirst(transcript.start)))
        Task {
            do {
                let text = transcript.finish(try await engine.transcribe(tail).words)
                if !text.isEmpty {
                    onText(text, "")
                    deliver(text)
                }
            } catch {
                fail(error.localizedDescription)
            }
            phase = .idle
        }
    }

    private static let shortestPass = 8_000
    private static let grace = Duration.milliseconds(150)
}

enum DictationError: LocalizedError, Equatable {
    case off, notReady, checking
    case downloading(percent: Int)

    static func blocking(speechEnabled: Bool, model: ModelState) -> DictationError? {
        guard speechEnabled else { return .off }
        switch model {
        case .ready: return nil
        case .downloading(let fraction) where fraction >= 1: return .checking
        case .downloading(let fraction): return .downloading(percent: Int(fraction * 100))
        case .verifying: return .checking
        case .notDownloaded, .failed: return .notReady
        }
    }

    var errorDescription: String? {
        switch self {
        case .off: "Turn on Speech to text in Settings."
        case .notReady: "Download the speech model in Settings."
        case .checking: "The speech model is still being checked."
        case .downloading(let percent): "The speech model is still downloading (\(percent)%)."
        }
    }
}

@MainActor protocol AudioInput: AnyObject {
    /// The input calls this after its device changed, which stops it for good.
    var onChange: () -> Void { get set }
    /// Gives `tap` the sample rate, then sends each buffer to the handler that `tap` returns, on the audio thread.
    func start(_ tap: (_ rate: Double) throws -> @Sendable (UnsafeBufferPointer<Float>) -> Void) throws
    func stop()
}

@MainActor final class Microphone: AudioRecorder {
    private var input: (any AudioInput)?
    private var onLoss: (() -> Void)?
    private let samples = OSAllocatedUnfairLock<[Float]>(initialState: [])
    private let makeInput: @MainActor () -> any AudioInput
    private let onLevel: @MainActor @Sendable (_ rms: [Float], _ interval: Double) -> Void

    init(
        makeInput: @escaping @MainActor () -> any AudioInput = { EngineInput() },
        onLevel: @escaping @MainActor @Sendable (_ rms: [Float], _ interval: Double) -> Void = { _, _ in }
    ) {
        self.makeInput = makeInput
        self.onLevel = onLevel
    }

    func start(onLoss: @escaping () -> Void) throws {
        samples.withLock { $0.removeAll() }
        try listen()
        self.onLoss = onLoss
    }

    func recorded(from start: Int) -> AudioClip {
        AudioClip(samples: samples.withLock { Array($0.dropFirst(start)) })
    }

    func stop() -> AudioClip {
        onLoss = nil
        input?.stop()
        return AudioClip(
            samples: samples.withLock { buffer in
                defer { buffer = [] }
                return buffer
            })
    }

    private func listen() throws {
        let input = input ?? makeInput()
        self.input = nil
        input.onChange = { [weak self] in self?.deviceChanged() }
        try input.start { [samples, onLevel] rate in
            guard rate > 0, let resampler = Resampler(from: rate) else { throw MicrophoneError.unavailable }
            let block = 512
            let interval = Double(block) / rate
            return { @Sendable buffer in
                guard let channel = buffer.baseAddress else { return }
                let levels = stride(from: 0, to: buffer.count, by: block).map { start in
                    var level: Float = 0
                    vDSP_rmsqv(channel + start, 1, &level, vDSP_Length(min(block, buffer.count - start)))
                    return level
                }
                let chunk = resampler.convert(buffer)
                samples.withLock { $0 += chunk }
                Task { @MainActor [levels] in onLevel(levels, interval) }
            }
        }
        self.input = input
    }

    // WARNING: an engine can keep the format of the old device, and a tap with the wrong format crashes the app, so a new device gets a new input.
    private func deviceChanged() {
        input?.stop()
        input = nil
        guard let onLoss else { return }
        do {
            try listen()
            logger.log("Microphone restarted after a device change")
        } catch {
            logger.error("Microphone lost: \(error.localizedDescription, privacy: .public)")
            self.onLoss = nil
            onLoss()
        }
    }
}

@MainActor final class EngineInput: AudioInput {
    var onChange: () -> Void = {}
    let engine = AVAudioEngine()
    private var observer: Cleanup?
    private var isTapped = false

    init() {
        observer = OffMainCallbacks.observeConfiguration(of: engine) { [weak self] in
            Task { @MainActor [weak self] in self?.configurationChanged() }
        }
    }

    func start(_ tap: (_ rate: Double) throws -> @Sendable (UnsafeBufferPointer<Float>) -> Void) throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            OffMainCallbacks.requestMicrophoneAccess { @Sendable _ in }
            throw MicrophoneError.asking
        default: throw MicrophoneError.denied
        }
        // WARNING: with no input device, the input node can raise an Objective-C exception, which Swift cannot catch.
        guard AVCaptureDevice.default(for: .audio) != nil else { throw MicrophoneError.unavailable }
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.channelCount > 0 else { throw MicrophoneError.unavailable }
        let hear = try tap(format.sampleRate)
        OffMainCallbacks.tap(node, bufferSize: 4096, format: format) { @Sendable buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            hear(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
        isTapped = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        guard isTapped else { return }
        isTapped = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// The engine stops itself before it reports a change, so a running engine started after the change.
    private func configurationChanged() {
        if !engine.isRunning { onChange() }
    }
}

// WARNING: AVAudioConverter keeps resampling filter state, so one converter must serve successive buffers.
struct Resampler: Sendable {
    private let converter: OSAllocatedUnfairLock<AVAudioConverter>?
    private let ratio: Double

    init?(from rate: Double) {
        ratio = 16_000 / rate
        guard rate != 16_000 else {
            converter = nil
            return
        }
        guard let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
            let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
            let converter = AVAudioConverter(from: source, to: target)
        else { return nil }
        self.converter = OSAllocatedUnfairLock(uncheckedState: converter)
    }

    func convert(_ samples: UnsafeBufferPointer<Float>) -> [Float] {
        guard let converter else { return Array(samples) }
        return converter.withLockUnchecked { converter in
            guard
                let input = AVAudioPCMBuffer(
                    pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
                let inputChannel = input.floatChannelData?[0],
                let output = AVAudioPCMBuffer(
                    pcmFormat: converter.outputFormat,
                    frameCapacity: AVAudioFrameCount(Double(samples.count) * ratio) + 64)
            else { return [] }
            input.frameLength = input.frameCapacity
            _ = UnsafeMutableBufferPointer(start: inputChannel, count: samples.count).update(
                fromContentsOf: samples)
            let pending = OSAllocatedUnfairLock<AVAudioPCMBuffer?>(uncheckedState: input)
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                let next = pending.withLockUnchecked { buffer in
                    defer { buffer = nil }
                    return buffer
                }
                inputStatus.pointee = next == nil ? .noDataNow : .haveData
                return next
            }
            guard status != .error, let channel = output.floatChannelData?[0] else { return [] }
            return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
        }
    }
}

enum MicrophoneError: LocalizedError {
    case asking, denied, unavailable, lost

    var errorDescription: String? {
        switch self {
        case .asking: "Allow the microphone, then press the shortcut again."
        case .denied: "Allow Ciel in System Settings → Privacy & Security → Microphone."
        case .unavailable: "No microphone is available."
        case .lost: "The microphone stopped, so dictation ended early."
        }
    }
}

/// Lends the clipboard to the dictated text until the front app reads it, then gives back what was there.
@MainActor final class TextPaster {
    private struct Loan {
        let saved: [[(NSPasteboard.PasteboardType, Data)]]
        let changeCount: Int
        let offer: TextOffer
    }

    private var loan: Loan?
    private var timer: Task<Void, Never>?
    private let pasteboard: NSPasteboard
    private let isTrusted: @MainActor () -> Bool
    private let pressPaste: @MainActor () -> Void
    private let ticker: Ticker

    init(
        pasteboard: NSPasteboard = .general,
        isTrusted: @escaping @MainActor () -> Bool = { WindowController.isTrusted },
        pressPaste: @escaping @MainActor () -> Void = TextPaster.pressCommandV,
        ticker: Ticker = .system
    ) {
        self.pasteboard = pasteboard
        self.isTrusted = isTrusted
        self.pressPaste = pressPaste
        self.ticker = ticker
    }

    func paste(_ text: String) -> Bool {
        let saved = endLoan() ?? contents()
        let changeCount = pasteboard.clearContents()
        guard isTrusted() else {
            pasteboard.setString(text, forType: .string)
            return false
        }
        let offer = TextOffer(text) { [weak self] in
            Task { @MainActor [weak self] in self?.wasRead(changeCount) }
        }
        let item = NSPasteboardItem()
        item.setDataProvider(offer, forTypes: [.string])
        item.setData(Data(), forType: Self.transient)
        pasteboard.writeObjects([item])
        loan = Loan(saved: saved, changeCount: changeCount, offer: offer)
        giveBack(after: Self.unreadLimit)
        pressPaste()
        return true
    }

    /// Ciel calls this when it quits, because no timer runs after that.
    func giveBack() {
        guard let saved = endLoan() else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(
            saved.map { pairs in
                let item = NSPasteboardItem()
                for (type, data) in pairs { item.setData(data, forType: type) }
                return item
            })
    }

    private func wasRead(_ changeCount: Int) {
        guard loan?.changeCount == changeCount else { return }
        giveBack(after: Self.readGrace)
    }

    private func giveBack(after delay: Duration) {
        timer?.cancel()
        timer = Task { [weak self, ticker] in
            try? await ticker.sleep(delay)
            if !Task.isCancelled { self?.giveBack() }
        }
    }

    /// Returns what the clipboard held before the loan, or nil when no loan runs or the user copied something since.
    private func endLoan() -> [[(NSPasteboard.PasteboardType, Data)]]? {
        timer?.cancel()
        defer { loan = nil }
        guard let loan, loan.changeCount == pasteboard.changeCount else { return nil }
        return loan.saved
    }

    private func contents() -> [[(NSPasteboard.PasteboardType, Data)]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    private static func pressCommandV() {
        let key = KeyboardLayout.current?.keyCode(typing: "v", holding: cmdKey) ?? CGKeyCode(kVK_ANSI_V)
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    // WARNING: a clipboard manager that reads the text first would end the loan before a slow app reads it. Managers skip a clipboard with this type (nspasteboard.org).
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    /// An app can read the clipboard more than once for one paste.
    private static let readGrace = Duration.milliseconds(500)
    private static let unreadLimit = Duration.seconds(5)
}

private final class TextOffer: NSObject, NSPasteboardItemDataProvider {
    private let text: String
    private let onRead: @Sendable () -> Void

    init(_ text: String, onRead: @escaping @Sendable () -> Void) {
        self.text = text
        self.onRead = onRead
    }

    func pasteboard(
        _ pasteboard: NSPasteboard?, item: NSPasteboardItem,
        provideDataForType type: NSPasteboard.PasteboardType
    ) {
        item.setString(text, forType: type)
        onRead()
    }
}
