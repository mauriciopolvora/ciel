import CielCore
import CryptoKit
import Foundation
import Testing
import os

@testable import CielApp

@Suite(.timeLimit(.minutes(1)))
@MainActor
struct ModelStoreTests {
    /// URLSession holds back the first 512 bytes of a reply to sniff its type, so every reply that
    /// breaks off sends more than that.
    private let body = Data("GGUF".utf8) + Data((4..<4000).map { UInt8($0 % 251) })
    private let page = StubURLProtocol.Reply(status: 200, body: Data(repeating: 60, count: 2048))

    @Test func theFetchStopsShortOf100SoOnlyTheChecksumStepSaysChecking() {
        #expect(ModelDownload.percent(0, of: 200) == 0)
        #expect(ModelDownload.percent(100, of: 200) == 50)
        #expect(ModelDownload.percent(199, of: 200) == 99)
        #expect(ModelDownload.percent(200, of: 200) == 99)
    }

    @Test func aVerifiedDownloadIsReady() async throws {
        try await withStore(replies: [.init(status: 200, body: body)]) { store in
            store.download()
            #expect(store.state == .downloading(fraction: 0))
            await store.idle()
            #expect(store.state == .ready)
            let saved = try Data(contentsOf: store.fileURL)
            #expect(saved == body)
            #expect(!FileManager.default.fileExists(atPath: store.partialURL.path))
            let gate = VerifyGate()
            #expect(reopen(store, gate).state == .ready)
            #expect(await gate.entered == 0)
        }
    }

    enum Stale: CaseIterable {
        case noStamp, unreadableStamp, touched, replacedByACopy, rewrittenWithItsOldDate
    }

    @Test(arguments: Stale.allCases)
    func aFileThatItsStampDoesNotNameIsHashedOnLaunch(_ stale: Stale) async throws {
        try await withStore(replies: [.init(status: 200, body: body)]) { store in
            store.download()
            await store.idle()
            let stamp = ModelStamp.url(for: store.fileURL)
            switch stale {
            case .noStamp: try FileManager.default.removeItem(at: stamp)
            case .unreadableStamp: try Data("{".utf8).write(to: stamp)
            case .touched:
                try FileManager.default.setAttributes(
                    [.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: store.fileURL.path)
            case .replacedByACopy:
                let copy = store.fileURL.appendingPathExtension("copy")
                try FileManager.default.copyItem(at: store.fileURL, to: copy)
                try FileManager.default.removeItem(at: store.fileURL)
                try FileManager.default.moveItem(at: copy, to: store.fileURL)
            case .rewrittenWithItsOldDate: try rewriteWithItsOldDate(store.fileURL)
            }
            let reopened = reopen(store)
            #expect(reopened.state == .verifying)
            await reopened.idle()
            let sound = stale != .rewrittenWithItsOldDate
            #expect(
                reopened.state
                    == (sound ? .ready : .failed(ModelDownloadError.mismatch.localizedDescription)))
            #expect(reopen(store).state == (sound ? .ready : .verifying))
        }
    }

    @Test func aNewPinnedDigestIsHashedOnLaunch() async throws {
        try await withStore(replies: [.init(status: 200, body: body)]) { store in
            store.download()
            await store.idle()
            let next = ModelFile(
                fileName: store.model.fileName, url: store.model.url, byteCount: store.model.byteCount,
                sha256: hex(Data("next version".utf8)))
            let updated = ModelStore(model: next, folder: store.fileURL.deletingLastPathComponent())
            #expect(updated.state == .verifying)
            await updated.idle()
            #expect(updated.state == .failed(ModelDownloadError.mismatch.localizedDescription))
        }
    }

    @Test(arguments: [false, true])
    func aFileThatChangesWhileItIsHashedGetsNoStamp(download: Bool) async throws {
        let verify: @Sendable (URL, ModelFile) async -> Bool = { file, model in
            let matches = await ModelDownload.matches(file, model)
            try? Data(repeating: 0, count: Int(model.byteCount)).write(to: file)
            return matches
        }
        try await withStore(replies: [.init(status: 200, body: body)], verify: verify) { store in
            if download {
                store.download()
                await store.idle()
            } else {
                try FileManager.default.createDirectory(
                    at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try body.write(to: store.fileURL)
                await ModelStore(
                    model: store.model, folder: store.fileURL.deletingLastPathComponent(), verify: verify
                ).idle()
            }
            let reopened = reopen(store)
            #expect(reopened.state == .verifying)
            await reopened.idle()
            #expect(reopened.state == .failed(ModelDownloadError.mismatch.localizedDescription))
        }
    }

    enum Engine: CaseIterable { case speech, meaning }

    @Test(arguments: Engine.allCases)
    func aStampedModelThatTheEngineCannotOpenIsHashed(_ engine: Engine) async throws {
        let name = engine == .meaning ? ModelFile.embeddingGemma2.fileName : nil
        try await withStore(replies: [.init(status: 200, body: body)], fileName: name) { store in
            store.download()
            await store.idle()
            try rewriteWithItsOldDate(store.fileURL)
            try #require(ModelStamp(of: store.fileURL, store.model)).save(for: store.fileURL)
            let reopened = reopen(store)
            #expect(reopened.state == .ready)
            switch engine {
            case .speech: await reopened.load(TranscribeCppTranscriber(modelURL: reopened.fileURL))
            case .meaning:
                await #expect(throws: EmbedderError.load) {
                    try await MeaningModel(UnloadableEmbedder()).query("tax")
                }
            }
            try await waitUntil { reopened.state != .ready }
            await reopened.idle()
            #expect(reopened.state == .failed(ModelDownloadError.mismatch.localizedDescription))
            #expect(reopen(store).state == .verifying)
        }
    }

    @Test(arguments: [false, true])
    func aLoadThatSaysNothingNewAboutTheFileHashesNothing(quitting: Bool) async throws {
        try await withStore(replies: [.init(status: 200, body: body)]) { store in
            store.download()
            await store.idle()
            if !quitting { try FileManager.default.removeItem(at: ModelStamp.url(for: store.fileURL)) }
            let gate = VerifyGate()
            await gate.open()
            let reopened = reopen(store, gate)
            await reopened.idle()
            let hashes = await gate.entered
            #expect(hashes == (quitting ? 0 : 1))
            let engine = TranscribeCppTranscriber(modelURL: reopened.fileURL)
            if quitting { await engine.close() }
            await reopened.load(engine)
            #expect(reopened.state == .ready)
            await reopened.idle()
            #expect(await gate.entered == hashes)
        }
    }

    @Test func aSoundModelThatTheEngineCannotOpenIsHashedOnce() async throws {
        try await withStore(replies: [.init(status: 200, body: body)]) { store in
            store.download()
            await store.idle()
            let gate = VerifyGate()
            await gate.open()
            let reopened = reopen(store, gate)
            for _ in 0..<2 {
                ModelStore.loadFailed(store.model.fileName)
                await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
                await reopened.idle()
                #expect(reopened.state == .ready)
                #expect(await gate.entered == 1)
            }
        }
    }

    @Test func aFileOfTheRightSizeWithTheWrongDigestFailsOnLaunch() async throws {
        try await withStore(replies: []) { store in
            let folder = store.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 0, count: body.count).write(to: store.fileURL)
            let reopened = ModelStore(model: store.model, folder: folder)
            #expect(reopened.state != .ready)
            await reopened.idle()
            #expect(reopened.state == .failed(ModelDownloadError.mismatch.localizedDescription))
            #expect(reopened.state.status(for: reopened.model).action == .download)
        }
    }

    @Test func anInstalledModelIsCheckedBeforeItIsReadyAndCannotBeRemovedMeanwhile() async throws {
        let gate = VerifyGate()
        let verify: @Sendable (URL, ModelFile) async -> Bool = { await gate.verify($0, $1) }
        try await withStore(replies: [], verify: verify) { store in
            let folder = store.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try body.write(to: store.fileURL)
            let reopened = ModelStore(model: store.model, folder: folder, verify: verify)
            try await waitFor { await gate.entered == 1 }
            #expect(reopened.state == .verifying)
            #expect(reopened.state.status(for: reopened.model).text == "Checking…")
            #expect(!reopened.state.status(for: reopened.model).actionEnabled)
            reopened.download()
            reopened.cancel()
            #expect(reopened.state == .verifying)
            await gate.open()
            await reopened.idle()
            #expect(reopened.state == .ready)
            #expect(FileManager.default.fileExists(atPath: reopened.fileURL.path))
        }
    }

    @Test(arguments: [false, true])
    func cancelWhileTheDownloadIsVerifiedKeepsItOut(downloadAgain: Bool) async throws {
        let gate = VerifyGate()
        let replies = [StubURLProtocol.Reply](repeating: .init(status: 200, body: body), count: 2)
        let verify: @Sendable (URL, ModelFile) async -> Bool = { await gate.verify($0, $1) }
        try await withStore(replies: replies, verify: verify) { store in
            store.download()
            try await waitFor { await gate.entered == 1 }
            #expect(store.state == .downloading(fraction: 1))
            #expect(store.state.status(for: store.model).text == "Checking…")
            store.cancel()
            #expect(store.state == .notDownloaded)
            if downloadAgain { store.download() }
            await gate.open()
            await store.idle()
            #expect(store.state == (downloadAgain ? .ready : .notDownloaded))
            #expect(FileManager.default.fileExists(atPath: store.fileURL.path) == downloadAgain)
            #expect(!FileManager.default.fileExists(atPath: store.partialURL.path))
        }
    }

    @Test func aChecksumMismatchFailsAndKeepsNoFiles() async throws {
        try await withStore(replies: [.init(status: 200, body: body)], sha256: hex(Data("other".utf8))) {
            store in
            store.download()
            await store.idle()
            #expect(store.state == .failed(ModelDownloadError.mismatch.localizedDescription))
            #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
            #expect(!FileManager.default.fileExists(atPath: store.partialURL.path))
        }
    }

    @Test func aRetryResumesAnInterruptedDownload() async throws {
        let replies: [StubURLProtocol.Reply] = [
            .init(status: 200, body: body.prefix(1600), ending: .drop),
            .init(status: 206, body: body.suffix(2400)),
        ]
        try await withStore(replies: replies) { store in
            store.download()
            await store.idle()
            guard case .failed = store.state else {
                Issue.record("Expected a failure, got \(store.state)")
                return
            }
            let partial = try Data(contentsOf: store.partialURL)
            #expect(partial.count == 1600)
            store.download()
            await store.idle()
            #expect(store.state == .ready)
            let saved = try Data(contentsOf: store.fileURL)
            #expect(saved == body)
            let ranges = StubURLProtocol.requests(for: store.model.url).map {
                $0.value(forHTTPHeaderField: "Range")
            }
            #expect(ranges == [nil, "bytes=1600-"])
        }
    }

    @Test func aServerThatIgnoresTheRangeStartsOver() async throws {
        let replies: [StubURLProtocol.Reply] = [
            .init(status: 200, body: body.prefix(1600), ending: .drop), .init(status: 200, body: body),
        ]
        try await withStore(replies: replies) { store in
            store.download()
            await store.idle()
            store.download()
            await store.idle()
            #expect(store.state == .ready)
            let saved = try Data(contentsOf: store.fileURL)
            #expect(saved == body)
            let ranges = StubURLProtocol.requests(for: store.model.url).map {
                $0.value(forHTTPHeaderField: "Range")
            }
            #expect(ranges == [nil, "bytes=1600-"])
        }
    }

    @Test(arguments: [false, true])
    func aPageInPlaceOfTheModelKeepsTheDownloadedPart(ignoresTheRange: Bool) async throws {
        let good = StubURLProtocol.Reply(
            status: ignoresTheRange ? 200 : 206, body: ignoresTheRange ? body : body.suffix(2400))
        let dropped = StubURLProtocol.Reply(status: 200, body: body.prefix(1600), ending: .drop)
        try await withStore(replies: [dropped, page, page, page, good]) { store in
            for _ in 0..<4 {
                store.download()
                await store.idle()
                guard case .failed = store.state else {
                    Issue.record("Expected a failure, got \(store.state)")
                    return
                }
                let partial = try Data(contentsOf: store.partialURL)
                #expect(partial == body.prefix(1600))
            }
            store.download()
            await store.idle()
            #expect(store.state == .ready)
            let saved = try Data(contentsOf: store.fileURL)
            #expect(saved == body)
            let ranges = StubURLProtocol.requests(for: store.model.url).map {
                $0.value(forHTTPHeaderField: "Range")
            }
            #expect(ranges == [nil, "bytes=1600-", "bytes=1600-", "bytes=1600-", "bytes=1600-"])
        }
    }

    @Test func aPageInPlaceOfANewDownloadIsNotSaved() async throws {
        try await withStore(replies: [page, page, page, .init(status: 200, body: body)]) { store in
            for _ in 0..<3 {
                store.download()
                await store.idle()
                #expect(store.state == .failed(ModelDownloadError.incomplete.localizedDescription))
            }
            store.download()
            await store.idle()
            #expect(store.state == .ready)
            let ranges = StubURLProtocol.requests(for: store.model.url).map {
                $0.value(forHTTPHeaderField: "Range")
            }
            #expect(ranges == [nil, nil, nil, nil])
        }
    }

    @Test func aModelWithAYoungStampIsNotHashedAgain() async throws {
        try await withStore(replies: [.init(status: 200, body: body)]) { store in
            let clock = ManualTicker()
            let gate = VerifyGate()
            let reopened = try await reopenLater(store, days: 29, gate, clock)
            await reopened.idle()
            #expect(reopened.state == .ready)
            #expect(clock.deadlines == [])
            #expect(await gate.entered == 0)
        }
    }

    @Test(arguments: [-1, 31])
    func aModelWithAnOldStampIsHashedOnceWhileItIsReady(days: Int) async throws {
        try await withStore(replies: [.init(status: 200, body: body)]) { store in
            let clock = ManualTicker()
            let gate = VerifyGate()
            let reopened = try await reopenLater(store, days: days, gate, clock)
            try await waitUntil { clock.deadlines == [ModelStore.recheckDelay] }
            #expect(await gate.entered == 0)
            clock.advance(by: ModelStore.recheckDelay)
            try await waitFor { await gate.entered == 1 }
            #expect(reopened.state == .ready)
            #expect(try stampDate(store) == stamped)
            await gate.open()
            await reopened.idle()
            #expect(reopened.state == .ready)
            #expect(try stampDate(store) != stamped)
            #expect(await gate.entered == 1)
            #expect(reopen(store).state == .ready)
        }
    }

    @Test func damageUnderAnOldStampIsShownLikeAtLaunch() async throws {
        try await withStore(replies: [.init(status: 200, body: body), .init(status: 200, body: body)]) {
            store in
            let clock = ManualTicker()
            let gate = VerifyGate()
            await gate.open()
            let reopened = try await reopenLater(store, days: 31, gate, clock, damaged: true)
            #expect(reopened.state == .ready)
            try await waitUntil { clock.deadlines == [ModelStore.recheckDelay] }
            clock.advance(by: ModelStore.recheckDelay)
            await reopened.idle()
            #expect(reopened.state == .failed(ModelDownloadError.mismatch.localizedDescription))
            #expect(reopened.state.status(for: reopened.model).action == .download)
            #expect(reopen(store).state == .verifying)
            store.remove()
            await store.idle()
            store.download()
            await store.idle()
            #expect(store.state == .ready)
        }
    }

    @Test func aQuitDuringTheBackgroundHashLeavesTheStampOld() async throws {
        try await withStore(replies: [.init(status: 200, body: body)]) { store in
            let clock = ManualTicker()
            let gate = VerifyGate()
            let reopened = try await reopenLater(store, days: 31, gate, clock)
            try await waitUntil { clock.deadlines == [ModelStore.recheckDelay] }
            clock.advance(by: ModelStore.recheckDelay)
            try await waitFor { await gate.entered == 1 }
            #expect(try stampDate(store) == stamped)
            #expect(ModelStamp.matches(store.fileURL, store.model))
            reopened.remove()
            #expect(reopened.state == .notDownloaded)
            await gate.open()
            await reopened.idle()
            #expect(reopened.state == .notDownloaded)
            #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
            #expect(!FileManager.default.fileExists(atPath: ModelStamp.url(for: store.fileURL).path))
        }
    }

    @Test func oldStampsOfTwoModelsAreHashedOneAfterTheOther() async throws {
        let good = StubURLProtocol.Reply(status: 200, body: body)
        try await withStore(replies: [good]) { first in
            try await withStore(replies: [good]) { second in
                let clock = ManualTicker()
                let gate = VerifyGate()
                let stores = [
                    try await reopenLater(first, days: 31, gate, clock),
                    try await reopenLater(second, days: 31, gate, clock),
                ]
                try await waitUntil { clock.deadlines.count == 2 }
                clock.advance(by: ModelStore.recheckDelay)
                try await waitFor { await gate.entered == 1 }
                try? await waitUntil(polls: 50) { false }
                #expect(await gate.entered == 1)
                await gate.open()
                for store in stores { await store.idle() }
                #expect(await gate.entered == 2)
                #expect(stores.map(\.state) == [.ready, .ready])
            }
        }
    }

    @Test func removeDeletesAReadyModel() async throws {
        try await withStore(replies: [.init(status: 200, body: body)]) { store in
            store.download()
            await store.idle()
            store.remove()
            #expect(store.state == .notDownloaded)
            await store.idle()
            #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
            #expect(!FileManager.default.fileExists(atPath: ModelStamp.url(for: store.fileURL).path))
        }
    }

    @Test func removeDuringADownloadStopsItAndKeepsNoFiles() async throws {
        try await withStore(replies: [.init(status: 200, body: body.prefix(2000), ending: .hang)]) { store in
            store.download()
            try await waitUntil { store.state == .downloading(fraction: 0.5) }
            store.remove()
            #expect(store.state == .notDownloaded)
            await store.idle()
            #expect(store.state == .notDownloaded)
            #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
            #expect(!FileManager.default.fileExists(atPath: store.partialURL.path))
        }
    }

    @Test func cancelStopsADownloadAndDeletesThePartialFile() async throws {
        try await withStore(replies: [.init(status: 200, body: body.prefix(2000), ending: .hang)]) { store in
            store.download()
            try await waitUntil { store.state == .downloading(fraction: 0.5) }
            store.cancel()
            #expect(store.state == .notDownloaded)
            await store.idle()
            #expect(!FileManager.default.fileExists(atPath: store.partialURL.path))
        }
    }

    @Test func aPartialOrWrongSizeFileIsNotReady() throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "ciel-speech-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = ModelFile(
            fileName: "model.gguf", url: URL(string: "https://example.invalid/model.gguf")!,
            byteCount: Int64(body.count), sha256: hex(body))
        try body.write(to: ModelDownload.partialURL(for: folder.appending(path: model.fileName)))
        #expect(ModelStore(model: model, folder: folder).state == .notDownloaded)
        try body.prefix(10).write(to: folder.appending(path: model.fileName))
        #expect(ModelStore(model: model, folder: folder).state == .notDownloaded)
    }

    private func waitFor(_ condition: () async -> Bool) async throws {
        for _ in 0..<3000 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        throw WaitTimedOut()
    }

    private func reopen(_ store: ModelStore, _ gate: VerifyGate? = nil) -> ModelStore {
        let folder = store.fileURL.deletingLastPathComponent()
        guard let gate else { return ModelStore(model: store.model, folder: folder) }
        return ModelStore(model: store.model, folder: folder) { await gate.verify($0, $1) }
    }

    private let stamped = Date(timeIntervalSince1970: 1_000_000)

    private func stampDate(_ store: ModelStore) throws -> Date? {
        let stamp = ModelStamp.url(for: store.fileURL).path
        return try FileManager.default.attributesOfItem(atPath: stamp)[.modificationDate] as? Date
    }

    /// Downloads the model, and starts a store on it `days` after the date of its stamp. The store hashes at the
    /// priority of the first check, because a busy runner gave background work no time before the waits ran out.
    private func reopenLater(
        _ store: ModelStore, days: Int, _ gate: VerifyGate, _ clock: ManualTicker, damaged: Bool = false
    ) async throws -> ModelStore {
        store.download()
        await store.idle()
        if damaged {
            try rewriteWithItsOldDate(store.fileURL)
            try #require(ModelStamp(of: store.fileURL, store.model)).save(for: store.fileURL)
        }
        try FileManager.default.setAttributes(
            [.modificationDate: stamped], ofItemAtPath: ModelStamp.url(for: store.fileURL).path)
        return ModelStore(
            model: store.model, folder: store.fileURL.deletingLastPathComponent(),
            verify: { await gate.verify($0, $1) }, now: stamped.addingTimeInterval(Double(days) * 86_400),
            ticker: clock.ticker, recheckPriority: .utility)
    }

    /// Only the change time tells this file from the one before.
    private func rewriteWithItsOldDate(_ file: URL) throws {
        var info = stat()
        let read = stat(file.path, &info)
        try #require(read == 0)
        let handle = try FileHandle(forUpdating: file)
        try handle.write(contentsOf: Data(repeating: 0, count: body.count))
        try handle.close()
        let times = [info.st_atimespec, info.st_mtimespec]
        #expect(utimensat(AT_FDCWD, file.path, times, 0) == 0)
    }

    private func withStore(
        replies: [StubURLProtocol.Reply], sha256: String? = nil, fileName: String? = nil,
        verify: @escaping @Sendable (URL, ModelFile) async -> Bool = ModelDownload.matches,
        _ run: (ModelStore) async throws -> Void
    ) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "ciel-speech-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        // A load failure names its file, so each store has its own name and hears only its own failure.
        let name = fileName ?? "\(UUID().uuidString).gguf"
        let url = URL(string: "https://example.invalid/\(UUID().uuidString)/model.gguf")!
        StubURLProtocol.queue(replies, for: url)
        let model = ModelFile(
            fileName: name, url: url, byteCount: Int64(body.count), sha256: sha256 ?? hex(body))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let store = ModelStore(model: model, folder: folder, configuration: configuration, verify: verify)
        StubURLProtocol.drop(url, onceSavedIn: store.partialURL)
        try await run(store)
    }

    private func hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

private struct UnloadableEmbedder: Embedder {
    func prepare() async throws { throw EmbedderError.load }
    func embed(_ texts: [String]) async throws -> [[Float]] { [] }
    func close() async {}
}

actor VerifyGate {
    private(set) var entered = 0
    private let latch = Latch(open: false)

    nonisolated func verify(_ file: URL, _ model: ModelFile) async -> Bool {
        let matches = await ModelDownload.matches(file, model)
        await pass()
        return matches
    }

    func open() async { await latch.release() }

    private func pass() async {
        entered += 1
        await latch.pass()
    }
}

final class StubURLProtocol: URLProtocol {
    struct Reply: Sendable {
        enum Ending: Sendable { case finish, drop, hang }

        let status: Int
        let body: Data
        var ending = Ending.finish
    }

    private static let replies = OSAllocatedUnfairLock<[URL: [Reply]]>(initialState: [:])
    private static let received = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])
    private static let partials = OSAllocatedUnfairLock<[URL: URL]>(initialState: [:])

    /// The file that has to hold `byteCount` bytes before the reply drops, and the polls that are left.
    private var awaited: (file: URL, byteCount: Int, polls: Int)?

    static func queue(_ queued: [Reply], for url: URL) { replies.withLock { $0[url] = queued } }

    static func drop(_ url: URL, onceSavedIn partial: URL) { partials.withLock { $0[url] = partial } }

    static func requests(for url: URL) -> [URLRequest] { received.withLock { $0.filter { $0.url == url } } }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let request = request
        Self.received.withLock { $0.append(request) }
        let reply = Self.replies.withLock { $0[url]?.isEmpty == false ? $0[url]?.removeFirst() : nil }
        guard let reply,
            let response = HTTPURLResponse(
                url: url, statusCode: reply.status, httpVersion: nil,
                headerFields: ["Content-Type": "application/octet-stream"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        switch reply.ending {
        case .finish: client?.urlProtocolDidFinishLoading(self)
        // A real connection drops after the bytes before it were delivered, so the failure waits for a
        // later turn of the loading thread's run loop.
        case .drop:
            if let partial = Self.partials.withLock({ $0[url] }) {
                awaited = (file: partial, byteCount: reply.body.count, polls: 1200)
            }
            dropSoon()
        case .hang: break
        }
    }

    override func stopLoading() { NSObject.cancelPreviousPerformRequests(withTarget: self) }

    private func dropSoon() {
        perform(
            #selector(dropConnection), with: nil, afterDelay: 0.05,
            inModes: [RunLoop.current.currentMode ?? .default])
    }

    /// A fixed delay is not enough on a busy runner: the failure can pass the bytes on their way to the
    /// store, and the store then keeps none. So the drop waits until the store has saved them, for at
    /// most one minute.
    @objc private func dropConnection() {
        if let waiting = awaited, waiting.polls > 0, Self.byteCount(of: waiting.file) < waiting.byteCount {
            awaited?.polls -= 1
            dropSoon()
            return
        }
        client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
    }

    private static func byteCount(of file: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }
}
