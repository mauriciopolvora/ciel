import CielCore
import CryptoKit
import Foundation
import os

private let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "Models")

@MainActor final class ModelStore {
    let model: ModelFile
    let fileURL: URL
    var onChange: () -> Void = {}
    private(set) var state: ModelState {
        didSet { if state != oldValue { onChange() } }
    }
    private let configuration: URLSessionConfiguration
    private let verify: @Sendable (URL, ModelFile) async -> Bool
    private let recheckPriority: TaskPriority
    private var work: Task<Void, Never>?
    private var attempt = 0
    private var loadFailure: Cleanup?
    private static var rechecking: Task<Bool, Never>?
    static let recheckDelay = Duration.seconds(60)

    static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(
            path: Bundle.main.bundleIdentifier ?? AppIdentity.bundleIdentifier
        )
        .appending(path: "Models")
    }

    init(
        model: ModelFile = .parakeetUltra, folder: URL = defaultFolder,
        configuration: URLSessionConfiguration = .default,
        verify: @escaping @Sendable (URL, ModelFile) async -> Bool = ModelDownload.matches,
        now: Date = Now.date, ticker: Ticker = .system, recheckPriority: TaskPriority = .background
    ) {
        self.model = model
        self.configuration = configuration
        self.verify = verify
        self.recheckPriority = recheckPriority
        fileURL = folder.appending(path: model.fileName)
        let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let installed = size.map(Int64.init) == model.byteCount
        if installed, ModelStamp.matches(fileURL, model) {
            state = .ready
            loadFailure = NotificationCenter.default.observe(Self.failure(of: model.fileName)) {
                [weak self] in self?.checkAgain()
            }
            if ModelStamp.isOld(fileURL, at: now) { recheck(after: ticker) }
            return
        }
        state = installed ? .verifying : .notDownloaded
        if installed { check() }
    }

    /// Loads the model into its engine, and hashes a file that only its stamp vouched for when the engine cannot open it.
    func load(_ engine: any Transcriber) async {
        do { try await engine.prepare() } catch is CancellationError {} catch { checkAgain() }
    }

    /// The same for an engine that Ciel loads far from this store.
    nonisolated static func loadFailed(_ fileName: String) {
        let name = failure(of: fileName)
        DispatchQueue.main.async { NotificationCenter.default.post(name: name, object: nil) }
    }

    private nonisolated static func failure(of fileName: String) -> Notification.Name {
        Notification.Name("CielModelLoadFailed.\(fileName)")
    }

    var partialURL: URL { ModelDownload.partialURL(for: fileURL) }

    func download() {
        guard state.applying(.start) != state else { return }
        apply(.start)
        attempt += 1
        let attempt = attempt
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiated, reason: "Downloading \(model.fileName)")
        let (chunks, continuation) = AsyncThrowingStream.makeStream(of: ModelDownload.Chunk.self)
        let session = URLSession(
            configuration: configuration, delegate: ModelDownload.Delegate(continuation), delegateQueue: nil)
        let previous = work
        work = Task { [model, fileURL, partialURL, verify] in
            defer { ProcessInfo.processInfo.endActivity(activity) }
            await previous?.value
            do {
                try await ModelDownload.fetch(model, to: fileURL, session: session, chunks: chunks) {
                    fraction in
                    await self.apply(.progress(fraction), attempt: attempt)
                }
                apply(.progress(1), attempt: attempt)
                let hashed = ModelStamp(of: partialURL, model)
                let matches = await verify(partialURL, model)
                try promote(matches, hashed, attempt: attempt)
            } catch is CancellationError {} catch {
                apply(.failed(error.localizedDescription), attempt: attempt)
            }
        }
    }

    func cancel() {
        guard case .downloading = state else { return }
        attempt += 1
        work?.cancel()
        apply(.cancelled)
    }

    func remove() {
        attempt += 1
        work?.cancel()
        apply(.removed)
        let previous = work
        work = Task { [fileURL, partialURL] in
            await previous?.value
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(at: partialURL)
            try? FileManager.default.removeItem(at: ModelStamp.url(for: fileURL))
        }
    }

    func idle() async {
        while let current = work {
            await current.value
            if work == current { return }
        }
    }

    func showForCheck(_ state: ModelState) { self.state = state }

    private func check() {
        attempt += 1
        let attempt = attempt
        work = Task(priority: .utility) { [model, fileURL, verify] in
            // The stamp comes from before the hash, so a file that changes meanwhile does not match it.
            let hashed = ModelStamp(of: fileURL, model)
            let matches = await verify(fileURL, model)
            if matches { hashed?.save(for: fileURL) }
            let failed = ModelState.Event.failed(ModelDownloadError.mismatch.localizedDescription)
            apply(matches ? .verified : failed, attempt: attempt)
        }
    }

    /// Damage on the disk changes no date of the file, so an old stamp is not enough. The model stays in use meanwhile:
    /// the hash runs at background priority, and one model at a time. A test asks for a higher priority, because a
    /// busy machine can give background work no time for minutes.
    private func recheck(after ticker: Ticker) {
        let attempt = attempt
        work = Task(priority: recheckPriority) { [weak self, model, fileURL, verify, recheckPriority] in
            guard (try? await ticker.sleep(Self.recheckDelay)) != nil else { return }
            let hashed = ModelStamp(of: fileURL, model)
            let previous = Self.rechecking
            let hash = Task(priority: recheckPriority) {
                _ = await previous?.value
                return await verify(fileURL, model)
            }
            Self.rechecking = hash
            let matches = await withTaskCancellationHandler {
                await hash.value
            } onCancel: {
                hash.cancel()
            }
            guard !Task.isCancelled else { return }
            self?.rechecked(matches, hashed, attempt: attempt)
        }
    }

    private func rechecked(_ matches: Bool, _ hashed: ModelStamp?, attempt: Int) {
        guard attempt == self.attempt else { return }
        if matches {
            hashed?.save(for: fileURL)
        } else {
            try? FileManager.default.removeItem(at: ModelStamp.url(for: fileURL))
            state = .verifying
            apply(.failed(ModelDownloadError.mismatch.localizedDescription))
        }
    }

    /// Runs once per launch, so a sound file that the engine still refuses is not hashed in a loop.
    private func checkAgain() {
        guard loadFailure != nil, state == .ready else { return }
        loadFailure = nil
        work?.cancel()
        try? FileManager.default.removeItem(at: ModelStamp.url(for: fileURL))
        state = .verifying
        check()
    }

    private func promote(_ matches: Bool, _ hashed: ModelStamp?, attempt: Int) throws {
        let manager = FileManager.default
        guard attempt == self.attempt else {
            try? manager.removeItem(at: partialURL)
            return
        }
        guard matches else {
            try? manager.removeItem(at: partialURL)
            throw ModelDownloadError.mismatch
        }
        try? manager.removeItem(at: fileURL)
        try manager.moveItem(at: partialURL, to: fileURL)
        hashed?.renamed(to: fileURL, model)?.save(for: fileURL)
        apply(.verified)
    }

    private func apply(_ event: ModelState.Event, attempt: Int) {
        guard attempt == self.attempt else { return }
        apply(event)
    }

    private func apply(_ event: ModelState.Event) {
        let name = model.fileName
        let previous = state
        state = state.applying(event)
        guard state != previous else { return }
        switch event {
        case .start: logger.log("\(name, privacy: .public) download started")
        case .progress(let fraction):
            guard case .downloading(let before) = previous, Int(before * 10) != Int(fraction * 10) else {
                return
            }
            logger.log("\(name, privacy: .public) downloading \(Int(fraction * 100), privacy: .public)%")
        case .verified: logger.log("\(name, privacy: .public) ready")
        case .failed(let message):
            logger.error("\(name, privacy: .public) download failed: \(message, privacy: .public)")
        case .cancelled: logger.log("\(name, privacy: .public) download cancelled")
        case .removed: logger.log("\(name, privacy: .public) removed")
        }
    }
}

/// Names the exact file that passed the SHA-256 check, so the next launch can trust it without a hash. Every write,
/// copy or restore gives a file a new change time, and an app cannot set that time back.
// WARNING: the stamp has no device number, because macOS can give a volume another one after a restart.
struct ModelStamp: Codable, Equatable {
    static let limit: TimeInterval = 30 * 24 * 60 * 60

    let sha256: String
    let inode: UInt64
    let size: Int64
    let modified: [Int]
    private(set) var changed: [Int]

    init?(of file: URL, _ model: ModelFile) {
        var info = stat()
        guard stat(file.path, &info) == 0 else { return nil }
        sha256 = model.sha256
        inode = info.st_ino
        size = info.st_size
        modified = [info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec]
        changed = [info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec]
    }

    static func url(for file: URL) -> URL { file.appendingPathExtension("verified") }

    /// Also true for a stamp from the future, which a wrong clock can leave.
    static func isOld(_ file: URL, at now: Date) -> Bool {
        let saved = try? url(for: file).resourceValues(forKeys: [.contentModificationDateKey])
        return !(0..<limit).contains(now.timeIntervalSince(saved?.contentModificationDate ?? .distantPast))
    }

    static func matches(_ file: URL, _ model: ModelFile) -> Bool {
        guard let data = try? Data(contentsOf: url(for: file)),
            let saved = try? JSONDecoder().decode(Self.self, from: data)
        else { return false }
        return saved == Self(of: file, model)
    }

    func save(for file: URL) {
        try? JSONEncoder().encode(self).write(to: Self.url(for: file), options: .atomic)
    }

    /// A rename changes only the change time, so any other difference means other bytes than the hashed ones.
    func renamed(to file: URL, _ model: ModelFile) -> ModelStamp? {
        guard let moved = ModelStamp(of: file, model) else { return nil }
        var expected = self
        expected.changed = moved.changed
        return expected == moved ? moved : nil
    }
}

enum ModelDownload {
    struct Chunk: Sendable {
        let data: Data
        let status: Int?
    }

    final class Delegate: NSObject, URLSessionDataDelegate, Sendable {
        private let continuation: AsyncThrowingStream<Chunk, any Error>.Continuation

        init(_ continuation: AsyncThrowingStream<Chunk, any Error>.Continuation) {
            self.continuation = continuation
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            continuation.yield(Chunk(data: data, status: (dataTask.response as? HTTPURLResponse)?.statusCode))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?)
        {
            if error == nil, let status = (task.response as? HTTPURLResponse)?.statusCode,
                !(200..<300).contains(status)
            {
                continuation.finish(throwing: ModelDownloadError.status(status))
            } else {
                continuation.finish(throwing: error)
            }
        }
    }

    /// The first bytes of every GGUF file, the format of both models.
    private static let magic = Data("GGUF".utf8)

    static func partialURL(for file: URL) -> URL { file.appendingPathExtension("partial") }

    static func fetch(
        _ model: ModelFile, to file: URL, session: URLSession,
        chunks: AsyncThrowingStream<Chunk, any Error>,
        progress: @escaping @Sendable (Double) async -> Void
    ) async throws {
        defer { session.finishTasksAndInvalidate() }
        let manager = FileManager.default
        let partial = partialURL(for: file)
        do {
            try Task.checkCancellation()
            try manager.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !manager.fileExists(atPath: partial.path) {
                manager.createFile(atPath: partial.path, contents: nil)
            }
            let handle = try FileHandle(forUpdating: partial)
            defer { try? handle.close() }
            var received = try Int64(handle.seekToEnd())
            if received > model.byteCount {
                try handle.truncate(atOffset: 0)
                received = 0
            }
            if received < model.byteCount {
                var request = URLRequest(url: model.url)
                if received > 0 { request.setValue("bytes=\(received)-", forHTTPHeaderField: "Range") }
                let task = OffMainCallbacks.delegateTask(session, with: request)
                defer { task.cancel() }
                try await withTaskCancellationHandler {
                    task.resume()
                    var first = true
                    var shown = percent(received, of: model.byteCount)
                    for try await chunk in chunks {
                        if first {
                            first = false
                            // A server that ignores the range sends the whole file again. A sign-in page also has
                            // status 200, but only a model file starts with these bytes.
                            if chunk.status == 200 {
                                guard chunk.data.starts(with: magic) else {
                                    throw ModelDownloadError.incomplete
                                }
                                try handle.truncate(atOffset: 0)
                                received = 0
                            } else if chunk.status != 206 {
                                throw ModelDownloadError.status(chunk.status ?? 0)
                            }
                        }
                        try handle.write(contentsOf: chunk.data)
                        received += Int64(chunk.data.count)
                        guard received <= model.byteCount else { throw ModelDownloadError.mismatch }
                        let now = percent(received, of: model.byteCount)
                        if now != shown {
                            shown = now
                            await progress(Double(now) / 100)
                        }
                    }
                } onCancel: {
                    task.cancel()
                }
            }
            try Task.checkCancellation()
            guard received == model.byteCount else { throw ModelDownloadError.incomplete }
            // WARNING: fsync leaves bytes in the cache of the drive, so a power loss could drop bytes that were hashed.
            if fcntl(handle.fileDescriptor, F_FULLFSYNC) == -1 { try handle.synchronize() }
        } catch {
            guard Task.isCancelled else { throw error }
            try? manager.removeItem(at: partial)
            throw CancellationError()
        }
    }

    static func percent(_ received: Int64, of total: Int64) -> Int {
        min(Int(received * 100 / total), 99)
    }

    static func matches(_ file: URL, _ model: ModelFile) async -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        var hasher = SHA256()
        var count: Int64 = 0
        // WARNING: each read is autoreleased, and with no pool here the blocks of the whole file stay in memory.
        var more = true
        while more, !Task.isCancelled {
            more = autoreleasepool {
                guard let data = try? handle.read(upToCount: 1 << 20), !data.isEmpty else { return false }
                hasher.update(data: data)
                count += Int64(data.count)
                return true
            }
        }
        guard !Task.isCancelled, count == model.byteCount else { return false }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return digest == model.sha256
    }
}

enum ModelDownloadError: LocalizedError, Equatable {
    case status(Int)
    case incomplete, mismatch

    var errorDescription: String? {
        switch self {
        case .status(let code): "Download failed (HTTP \(code))"
        case .incomplete: "Download interrupted"
        case .mismatch: "Download corrupted"
        }
    }
}
