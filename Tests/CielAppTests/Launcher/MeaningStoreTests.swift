import CielCore
import CryptoKit
import Foundation
import Testing
import os

@testable import CielApp

@Suite("Meaning store", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MeaningStoreTests {
    let folder: URL
    let file: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "ciel-meaning-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathExtension("index")
    }

    func paths(_ names: [String]) throws -> [String] {
        try names.map { name in
            let url = folder.appending(path: name)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
            return url.path
        }
    }

    func walked(excluding excluded: [String] = []) -> FileIndex {
        let scope = FileScope(home: folder.path, exclusions: excluded.map { folder.path + "/" + $0 })
        var index = FileIndex(scope: scope)
        _ = index.walk(lister: BulkLister())
        return index
    }

    func applied(_ index: FileIndex, at name: String = "") -> FileIndex {
        var index = index
        let event = FileEvent(path: folder.path + "/" + name, id: index.lastEventID + 1)
        _ = index.apply([event], lister: BulkLister())
        return index
    }

    func passes(_ store: MeaningStore, _ files: FileIndex?, pace: MeaningPace, syncs: Int) async -> Int {
        let before = await store.runs
        for _ in 0..<syncs {
            await store.sync(files, pace: pace)
            await store.worker?.value
        }
        return await store.runs - before
    }

    func saved() throws -> MeaningIndex {
        try MeaningIndex(decoding: Data(contentsOf: file), model: ModelFile.embeddingGemma2.sha256)
    }

    func quitSaves(_ store: MeaningStore) async throws {
        try await waitUntil {
            store.saveForQuit()
            return FileManager.default.fileExists(atPath: file.path)
        }
    }

    @Test func smallRunsShareOneSaveFiveMinutesAfterTheFirst() async throws {
        let clock = ManualTicker()
        let store = MeaningStore(file: file, ticker: clock.ticker)
        let files = try paths(["2024 taxes.pdf"])
        await store.start(MeaningModel(AxisEmbedder()))
        for name in ["lisbon trip.heic", "notes.txt"] {
            _ = try paths([name])
            let listed = walked()
            await store.sync(listed, pace: .full)
            try await waitUntil { store.stats.embedded == listed.count }
            await store.sync(listed, pace: .full)
            try await waitUntil { clock.deadlines == [MeaningStore.saveDelay] }
            #expect(!FileManager.default.fileExists(atPath: file.path))
            clock.advance(by: .seconds(60))
        }
        clock.advance(by: MeaningStore.saveDelay - .seconds(120))
        try await waitUntil { FileManager.default.fileExists(atPath: file.path) }
        #expect(try saved().count == 3)

        try FileManager.default.removeItem(atPath: files[0])
        await store.sync(walked(), pace: .paused(.lowPower))
        try await waitUntil { clock.deadlines == [MeaningStore.saveDelay * 2] }
        #expect(try saved().count == 3)
        clock.advance(by: MeaningStore.saveDelay)
        try await waitUntil { (try? saved().count) == 2 }
        await store.turnOff()
    }

    @Test func aQuitWaitsForTheSaveInProgress() async throws {
        let disk = SlowDisk()
        let store = MeaningStore(file: file, writer: disk.write)
        _ = try paths(["2024 taxes.pdf"])
        let listed = walked()
        await store.start(MeaningModel(AxisEmbedder()))
        await store.sync(listed, pace: .full)
        try await waitUntil { store.stats.embedded == listed.count }
        let save = Task { await SlowDisk.onThread { store.saveForQuit() } }
        try await waitUntil { disk.isWriting }
        #expect(await disk.finish { await SlowDisk.onThread { store.saveForQuit() } })
        await save.value
        #expect(try saved().count == 1)
        await store.turnOff()
    }

    @Test func closingSavesTheNamesReadAfterTheQuitSave() async throws {
        let store = MeaningStore(file: file)
        _ = try paths(["2024 taxes.pdf"])
        let listed = walked()
        await store.start(MeaningModel(AxisEmbedder()))
        store.saveForQuit()
        await store.sync(listed, pace: .full)
        try await waitUntil { store.stats.embedded == listed.count }
        await store.close()
        #expect(try saved().count == 1)
    }

    @Test func atFullPaceItEmbedsEveryFileAndFillsTheEmptyRowsBelowTheNames() async throws {
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let files = try paths(["2024 taxes.pdf", "lisbon trip.heic", "notes.txt"])
        let listed = walked()
        await store.start(MeaningModel(embedder))
        await store.sync(listed, pace: .full)
        try await quitSaves(store)
        #expect(await embedder.documents == 3)
        let names = [FileMatch.entry(path: files[2], home: folder.path)]
        let result = await store.search("tax", names: names, files: { listed }, home: folder.path)
        #expect(result.entries.map(\.path) == [files[2], files[0]])
        if case .ran(let pass) = result.meaning {
            #expect(pass.count == 1)
        } else {
            Issue.record("the meaning pass did not run: \(result.meaning)")
        }
        #expect(
            await store.search("ta", names: names, files: { listed }, home: folder.path)
                == MeaningResult(names, meaning: .skipped(.shortQuery)))
        let index = try MeaningIndex(
            decoding: Data(contentsOf: file), model: ModelFile.embeddingGemma2.sha256)
        #expect(index.count == 3)
        await store.turnOff()
    }

    @Test func inLowPowerModeItEmbedsNoFileButAQueryStillRuns() async throws {
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        _ = try paths(["2024 taxes.pdf"])
        let listed = walked()
        await store.start(MeaningModel(embedder))
        await store.sync(listed, pace: .paused(.lowPower))
        try await Task.sleep(for: .milliseconds(200))
        #expect(await embedder.documents == 0)
        #expect(
            await store.search("taxes", names: [], files: { listed }, home: folder.path)
                == MeaningResult([], meaning: .indexing))
        #expect(await embedder.queries == 0)
        await store.turnOff()
    }

    @Test func aRemovedFileLeavesTheIndexAndTurningOffDeletesIt() async throws {
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let files = try paths(["2024 taxes.pdf", "lisbon trip.heic"])
        await store.start(MeaningModel(embedder))
        await store.sync(walked(), pace: .full)
        try await quitSaves(store)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.removeItem(atPath: files[0])
        let listed = walked()
        await store.sync(listed, pace: .full)
        try await quitSaves(store)
        let index = try MeaningIndex(
            decoding: Data(contentsOf: file), model: ModelFile.embeddingGemma2.sha256)
        #expect(index.paths == [files[1]])
        #expect(await embedder.documents == 2)
        await store.turnOff()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(
            await store.search("taxes", names: [], files: { listed }, home: folder.path)
                == MeaningResult([], meaning: .off))
    }

    @Test(arguments: [false, true])
    func aQueryTheModelCannotEmbedIsUnavailable(modelFails: Bool) async throws {
        _ = try paths(["2024 taxes.pdf"])
        let store = MeaningStore(file: file)
        let listed = walked()
        await store.start(MeaningModel(BlankQueryEmbedder(fails: modelFails)))
        await store.sync(listed, pace: .full)
        try await quitSaves(store)
        #expect(
            await store.search("taxes", names: [], files: { listed }, home: folder.path)
                == MeaningResult([], meaning: .unavailable))
        await store.turnOff()
    }

    @Test func aSavedIndexComesBackWithoutEmbeddingAgain() async throws {
        let files = try paths(["2024 taxes.pdf"])
        let first = MeaningStore(file: file)
        await first.start(MeaningModel(AxisEmbedder()))
        await first.sync(walked(), pace: .full)
        try await quitSaves(first)
        let embedder = AxisEmbedder()
        let second = MeaningStore(file: file)
        let listed = walked()
        await second.start(MeaningModel(embedder))
        await second.sync(listed, pace: .full)
        let rows = await second.search("tax", names: [], files: { listed }, home: folder.path).entries
        #expect(rows.map(\.path) == files)
        #expect(await embedder.documents == 0)
        await second.turnOff()
    }

    @Test func inLowPowerModeAnExcludedOrRenamedFileLeavesTheRowsAndTheSavedIndex() async throws {
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let files = try paths(["2024 taxes.pdf", "Private/tax return.pdf", "lisbon trip.heic"])
        await store.start(MeaningModel(embedder))
        await store.sync(walked(), pace: .full)
        try await quitSaves(store)
        #expect(try Set(saved().paths).isSuperset(of: files))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(
            atPath: files[0], toPath: folder.appending(path: "2024 levies.pdf").path)
        let scoped = walked(excluding: ["Private"])
        await store.sync(scoped, pace: .paused(.lowPower))
        #expect(await store.search("tax", names: [], files: { scoped }, home: folder.path).entries.isEmpty)
        try await quitSaves(store)
        #expect(try saved().paths == [files[2]])
        #expect(await embedder.documents == 4)
        await store.turnOff()
    }

    @Test func aRelaunchInLowPowerModeWithAnOlderIndexShowsOnlyFilesInTheScope() async throws {
        let files = try paths(["2024 taxes.pdf", "Private/tax return.pdf"])
        let first = MeaningStore(file: file)
        await first.start(MeaningModel(AxisEmbedder()))
        await first.sync(walked(), pace: .full)
        try await quitSaves(first)
        let embedder = AxisEmbedder()
        let second = MeaningStore(file: file)
        await second.start(MeaningModel(embedder))
        #expect(
            await second.search("tax", names: [], files: { nil }, home: folder.path)
                == MeaningResult([], meaning: .indexing))
        let scoped = walked(excluding: ["Private"])
        await second.sync(scoped, pace: .paused(.lowPower))
        let rows = await second.search("tax", names: [], files: { scoped }, home: folder.path).entries
        #expect(rows.map(\.path) == [files[0]])
        #expect(await embedder.documents == 0)
        await second.turnOff()
    }

    @Test func aQueryListsOnlyFilesInTheLiveIndexAndShowsOnlyTheNamesWhenThatIndexChanges() async throws {
        let files = try paths(["2024 taxes.pdf", "Private/tax return.pdf"])
        let embedder = HeldEmbedder(holdsDocuments: false)
        let store = MeaningStore(file: file)
        await store.start(MeaningModel(embedder))
        await store.sync(walked(), pace: .full)
        try await quitSaves(store)
        let scoped = walked(excluding: ["Private"])
        let live = OSAllocatedUnfairLock(initialState: scoped)
        let home = folder.path
        let search = Task {
            await store.search("tax", names: [], files: { live.withLock { $0 } }, home: home)
        }
        try await waitFor { await embedder.queries == 1 }
        let full = walked()
        live.withLock { $0 = full }
        await embedder.release()
        #expect(await search.value == MeaningResult([], meaning: .indexing))
        live.withLock { $0 = scoped }
        let rows = await store.search("tax", names: [], files: { live.withLock { $0 } }, home: home).entries
        #expect(rows.map(\.path) == [files[0]])
        await store.turnOff()
    }

    @Test(arguments: [false, true])
    func aQueryThatOutlivesTurningOffShowsOnlyTheNames(turnedBackOn: Bool) async throws {
        _ = try paths(["2024 taxes.pdf"])
        let embedder = HeldEmbedder(holdsDocuments: false)
        let store = MeaningStore(file: file)
        let listed = walked()
        await store.start(MeaningModel(embedder))
        await store.sync(listed, pace: .full)
        try await quitSaves(store)
        let names = [FileMatch.entry(path: folder.path + "/notes.txt", home: folder.path)]
        let home = folder.path
        let search = Task { await store.search("tax", names: names, files: { listed }, home: home) }
        try await waitFor { await embedder.queries == 1 }
        await store.turnOff()
        if turnedBackOn {
            await store.start(MeaningModel(AxisEmbedder()))
            await store.sync(listed, pace: .full)
        }
        await embedder.release()
        #expect(await search.value == MeaningResult(names, meaning: .off))
        await store.turnOff()
    }

    @Test(arguments: [false, true])
    func lowPowerModeDuringARebuildStopsTheBatchInFlight(indexGoesFirst: Bool) async throws {
        _ = try paths((0..<24).map { "note \($0).txt" })
        let embedder = HeldEmbedder(holdsDocuments: true)
        let store = MeaningStore(file: file)
        let listed = walked()
        await store.start(MeaningModel(embedder))
        await store.sync(listed, pace: .full)
        try await waitFor { await embedder.documents == MeaningPace.fullBatch }
        if indexGoesFirst { await store.sync(nil, pace: .full) }
        await store.sync(indexGoesFirst ? nil : listed, pace: .paused(.lowPower))
        await embedder.release()
        await store.sync(listed, pace: .paused(.lowPower))
        try await Task.sleep(for: .milliseconds(200))
        #expect(await embedder.documents == MeaningPace.fullBatch)
        store.saveForQuit()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await store.turnOff()
    }

    @Test func aRelaunchKeepsTheSavedIndexWhileTheModelIsChecked() async throws {
        let files = try paths(["2024 taxes.pdf"])
        let listed = walked()
        let first = MeaningStore(file: file)
        await first.start(MeaningModel(AxisEmbedder()))
        await first.sync(listed, pace: .full)
        try await quitSaves(first)
        let models = folder.appendingPathExtension("models")
        defer { try? FileManager.default.removeItem(at: models) }
        let body = Data("embedding model".utf8)
        let digest = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        let modelFile = ModelFile(
            fileName: "model.gguf", url: URL(string: "https://example.invalid/model.gguf")!,
            byteCount: Int64(body.count), sha256: digest)
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        try body.write(to: models.appending(path: modelFile.fileName))
        let gate = VerifyGate()
        let model = ModelStore(model: modelFile, folder: models) { await gate.verify($0, $1) }
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let meaning = MeaningSetup(model: model, store: store) { _ in embedder }
        meaning.update(wanted: true, files: listed, pace: .paused(.lowPower))
        await meaning.idle()
        #expect(model.state == .verifying && !meaning.isOn)
        #expect(FileManager.default.fileExists(atPath: file.path))
        await gate.open()
        await model.idle()
        #expect(model.state == .ready)
        meaning.update(wanted: true, files: listed, pace: .paused(.lowPower))
        await meaning.idle()
        #expect(meaning.isOn)
        let rows = await store.search("tax", names: [], files: { listed }, home: folder.path).entries
        #expect(rows.map(\.path) == files)
        #expect(await embedder.documents == 0)
        await store.turnOff()
    }

    @Test func unchangedSyncsAndANewModificationTimeStartNoPass() async throws {
        let files = try paths(["2024 taxes.pdf", "lisbon trip.heic"])
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let listed = walked()
        await store.start(MeaningModel(embedder))
        #expect(await passes(store, listed, pace: .full, syncs: 1) == 1)
        #expect(store.stats.embedded == 2)
        #expect(await passes(store, listed, pace: .full, syncs: 5) == 0)
        #expect(await passes(store, listed, pace: .gentle, syncs: 1) == 0)

        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000_000_000)], ofItemAtPath: files[0])
        let edited = applied(listed)
        #expect(edited.changes != listed.changes && edited.updated != listed.updated)
        #expect(await passes(store, edited, pace: .gentle, syncs: 1) == 0)
        #expect(await embedder.documents == 2)
        await store.turnOff()

        await store.start(MeaningModel(embedder))
        #expect(await passes(store, edited, pace: .full, syncs: 2) == 1)
        #expect(await embedder.documents == 4)
        await store.turnOff()
    }

    @Test func eachChangeOfTheListedPathsStartsOnePass() async throws {
        let files = try paths(["2024 taxes.pdf", "lisbon trip.heic", "Private/notes.txt", "out/main.o"])
        let store = MeaningStore(file: file)
        await store.start(MeaningModel(AxisEmbedder()))
        func expectOnePass(_ listed: FileIndex, _ change: Comment) async throws {
            #expect(await passes(store, listed, pace: .full, syncs: 2) == 1, change)
            store.saveForQuit()
            #expect(try Set(saved().paths) == Set(listed.paths), change)
        }
        var listed = walked()
        try await expectOnePass(listed, "the first sync")
        try FileManager.default.moveItem(
            atPath: files[0], toPath: folder.appending(path: "2024 levies.pdf").path)
        listed = applied(listed)
        try await expectOnePass(listed, "a rename")
        try FileManager.default.removeItem(atPath: files[1])
        listed = applied(listed)
        try await expectOnePass(listed, "a removal")
        _ = try paths(["out/CACHEDIR.TAG"])
        listed = applied(listed, at: "out")
        #expect(!listed.lists(path: folder.path + "/out"))
        try await expectOnePass(listed, "a new cache folder")
        listed = walked(excluding: ["Private"])
        try await expectOnePass(listed, "an exclusion")
        let rebuilt = walked(excluding: ["Private"])
        #expect(rebuilt.count == listed.count && rebuilt.changes == listed.changes)
        try await expectOnePass(rebuilt, "a rebuild with an equal file count")
        await store.turnOff()
    }

    @Test func aFailedBatchResumesAtTheNextSync() async throws {
        _ = try paths(["2024 taxes.pdf", "lisbon trip.heic"])
        let store = MeaningStore(file: file)
        let listed = walked()
        await store.start(MeaningModel(FailsOnceEmbedder()))
        #expect(await passes(store, listed, pace: .full, syncs: 1) == 1)
        #expect(store.stats.embedded == 0)
        #expect(await passes(store, listed, pace: .full, syncs: 2) == 1)
        #expect(store.stats.embedded == 2)
        await store.turnOff()
    }

    @Test(arguments: [false, true])
    func aRunCancelledDuringABatchResumesTheNames(byLowPowerMode: Bool) async throws {
        _ = try paths(["2024 taxes.pdf", "lisbon trip.heic"])
        let embedder = HeldEmbedder(holdsDocuments: true)
        let store = MeaningStore(file: file)
        let listed = walked()
        await store.start(MeaningModel(embedder))
        await store.sync(listed, pace: .full)
        try await waitFor { await embedder.documents == 2 }
        let cancelled = await store.worker
        await store.sync(byLowPowerMode ? listed : nil, pace: byLowPowerMode ? .paused(.lowPower) : .full)
        await embedder.release()
        await cancelled?.value
        #expect(store.stats.embedded == 0)
        #expect(await passes(store, listed, pace: .full, syncs: 2) == 1)
        #expect(store.stats.embedded == 2)
        await store.turnOff()
    }

    @Test func theEndOfLowPowerModeResumesTheNamesAfterOnePausedPass() async throws {
        _ = try paths(["2024 taxes.pdf", "lisbon trip.heic"])
        let store = MeaningStore(file: file)
        let listed = walked()
        await store.start(MeaningModel(AxisEmbedder()))
        #expect(await passes(store, listed, pace: .paused(.lowPower), syncs: 3) == 1)
        #expect(store.stats.embedded == 0)
        #expect(await passes(store, listed, pace: .full, syncs: 2) == 1)
        #expect(store.stats.embedded == 2)
        await store.turnOff()
    }

    @Test func openingTheLauncherWakesTheModelBeforeTheFirstQuery() async throws {
        let embedder = CountingEmbedder()
        let model = MeaningModel(embedder, ticker: ManualTicker().ticker)
        let store = MeaningStore(file: file)
        await store.start(model)
        #expect(store.stats.model == ModelLife())
        #expect(await embedder.prepares == 0)
        store.wake(.launcher)
        try await waitUntil { store.stats.model.phase == .ready }
        #expect(store.stats.model == ModelLife(phase: .ready, wake: .launcher, readyIn: .zero))
        #expect(await embedder.prepares == 1)
        await store.turnOff()
        #expect(model.status.phase == .asleep)
    }

    @Test(arguments: [false, true])
    func quittingWaitsUntilTheModelIsFreeEvenWhileTurningOffFreesIt(turnedOff: Bool) async throws {
        let embedder = CountingEmbedder(holdsClose: true)
        let store = MeaningStore(file: file)
        await store.start(MeaningModel(embedder, ticker: ManualTicker().ticker))
        store.wake(.launcher)
        try await waitUntil { store.stats.model.phase == .ready }
        let turningOff: Task<Void, Never>? = turnedOff ? Task { await store.turnOff() } : nil
        if turnedOff { try await waitUntil { embedder.closes == 1 } }
        let quit = OSAllocatedUnfairLock(initialState: false)
        let quitting = Task {
            await store.close()
            quit.withLock { $0 = true }
        }
        try await waitUntil { embedder.closes == 1 }
        for _ in 0..<100 { await Task.yield() }
        #expect(!quit.withLock { $0 })
        await embedder.closing.release()
        await quitting.value
        await turningOff?.value
        #expect(quit.withLock { $0 })
        #expect(embedder.closes == 1)
        if turnedOff {
            await store.start(MeaningModel(AxisEmbedder()))
            #expect(store.liveModel == nil)
        }
    }

    @Test func onBatteryItReadsEightNamesThenRestsBeforeTheNextEight() async throws {
        _ = try paths((0..<24).map { "note \($0).txt" })
        let clock = ManualTicker()
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        await store.start(MeaningModel(embedder, ticker: clock.ticker))
        await store.sync(walked(), pace: .gentle)
        try await waitUntil { clock.deadlines.contains(MeaningPace.gentleRest) }
        #expect(await embedder.documents == MeaningPace.gentleBatch)
        #expect(store.stats.paceNote == "Slower on battery")
        clock.advance(by: MeaningPace.gentleRest)
        try await waitFor { await embedder.documents == 2 * MeaningPace.gentleBatch }
        await store.turnOff()
    }

    @Test func pluggingInEndsTheRestAndReadsTheOtherNamesAtFullSpeed() async throws {
        _ = try paths((0..<24).map { "note \($0).txt" })
        let clock = ManualTicker()
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let listed = walked()
        await store.start(MeaningModel(embedder, ticker: clock.ticker))
        await store.sync(listed, pace: .gentle)
        try await waitUntil { clock.deadlines.contains(MeaningPace.gentleRest) }
        await store.sync(listed, pace: .full)
        try await waitFor { await embedder.documents == 24 }
        #expect(clock.now == .zero)
        #expect(store.stats.paceNote == nil)
        await store.turnOff()
    }

    @Test(arguments: [MeaningPace.Pause.lowPower, .hot])
    func lowPowerModeOrHeatPausesTheNamesUntilItEnds(pause: MeaningPace.Pause) async throws {
        _ = try paths((0..<24).map { "note \($0).txt" })
        let clock = ManualTicker()
        let embedder = AxisEmbedder()
        let store = MeaningStore(file: file)
        let listed = walked()
        await store.start(MeaningModel(embedder, ticker: clock.ticker))
        await store.sync(listed, pace: .gentle)
        try await waitUntil { clock.deadlines.contains(MeaningPace.gentleRest) }
        await store.sync(listed, pace: .paused(pause))
        try await waitUntil { !clock.deadlines.contains(MeaningPace.gentleRest) }
        clock.advance(by: .seconds(60))
        #expect(await embedder.documents == MeaningPace.gentleBatch)
        #expect(store.stats.paceNote == MeaningPace.paused(pause).note)
        await store.sync(listed, pace: .full)
        try await waitFor { await embedder.documents == 24 }
        await store.turnOff()
    }

    @Test func pluggingInDuringABatchRunsAWaitingSearchBeforeAnyOtherBatch() async throws {
        _ = try paths((0..<24).map { "note \($0).txt" })
        let clock = ManualTicker()
        let embedder = SerialEmbedder(holdsRun: 2)
        let store = MeaningStore(file: file)
        let listed = walked()
        let home = folder.path
        let model = MeaningModel(embedder, ticker: clock.ticker)
        await store.start(model)
        await store.sync(listed, pace: .gentle)
        try await waitUntil { clock.deadlines.contains(MeaningPace.gentleRest) }
        clock.advance(by: MeaningPace.gentleRest)
        try await waitFor { await embedder.ran == ["8 names", "8 names"] }
        await store.sync(listed, pace: .full)
        try await waitFor { await model.waitingBatches == 1 }
        let search = Task { await store.search("tax", names: [], files: { listed }, home: home) }
        try await waitFor { await embedder.arrived.contains("query") }
        await embedder.release()
        _ = await search.value
        #expect(await embedder.ran == ["8 names", "8 names", "query"])
        try await waitUntil { clock.deadlines.contains(MeaningPace.gentleRest + MeaningModel.quiet) }
        clock.advance(by: MeaningModel.quiet)
        try await waitFor { await embedder.ran == ["8 names", "8 names", "query", "16 names"] }
        await store.turnOff()
    }
}

actor SerialEmbedder: Embedder {
    private(set) var arrived: [String] = []
    private(set) var ran: [String] = []
    private let holdsRun: Int
    private var busy = false
    private var queue: [CheckedContinuation<Void, Never>] = []
    private var held: CheckedContinuation<Void, Never>?
    private var released = false

    init(holdsRun: Int) {
        self.holdsRun = holdsRun
    }

    func prepare() {}

    nonisolated func close() async {}

    func embed(_ texts: [String]) async throws -> [[Float]] {
        let kind = texts.first?.hasPrefix("title:") == true ? "\(texts.count) names" : "query"
        arrived.append(kind)
        if busy { await withCheckedContinuation { queue.append($0) } }
        busy = true
        defer { if queue.isEmpty { busy = false } else { queue.removeFirst().resume() } }
        ran.append(kind)
        if ran.count == holdsRun, !released { await withCheckedContinuation { held = $0 } }
        return try await AxisEmbedder().embed(texts)
    }

    func release() {
        released = true
        held?.resume()
        held = nil
    }
}

actor HeldEmbedder: Embedder {
    private(set) var documents = 0
    private(set) var queries = 0
    private let holdsDocuments: Bool
    private var released = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(holdsDocuments: Bool) {
        self.holdsDocuments = holdsDocuments
    }

    func prepare() {}

    nonisolated func close() async {}

    func embed(_ texts: [String]) async throws -> [[Float]] {
        let document = texts.first?.hasPrefix("title:") == true
        if document { documents += texts.count } else { queries += texts.count }
        if document == holdsDocuments, !released { await withCheckedContinuation { waiting.append($0) } }
        return try await AxisEmbedder().embed(texts)
    }

    func release() {
        released = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

actor FailsOnceEmbedder: Embedder {
    struct Failed: Error {}
    private var failed = false

    func prepare() {}

    nonisolated func close() async {}

    func embed(_ texts: [String]) async throws -> [[Float]] {
        if !failed {
            failed = true
            throw Failed()
        }
        return try await AxisEmbedder().embed(texts)
    }
}

actor BlankQueryEmbedder: Embedder {
    struct Refused: Error {}
    let fails: Bool

    init(fails: Bool) { self.fails = fails }

    func prepare() {}

    nonisolated func close() async {}

    func embed(_ texts: [String]) async throws -> [[Float]] {
        guard texts.first?.hasPrefix("title:") != true else { return try await AxisEmbedder().embed(texts) }
        if fails { throw Refused() }
        return texts.map { _ in MeaningSearch.reduce([Float](repeating: 0, count: MeaningSearch.dimensions)) }
    }
}

actor AxisEmbedder: Embedder {
    private(set) var documents = 0
    private(set) var queries = 0

    func prepare() {}

    nonisolated func close() async {}

    func embed(_ texts: [String]) async throws -> [[Float]] {
        for text in texts {
            if text.hasPrefix("title:") { documents += 1 } else { queries += 1 }
        }
        return texts.map { text in
            let lower = text.lowercased()
            var vector = [Float](repeating: 0, count: MeaningSearch.dimensions)
            vector[lower.contains("tax") ? 0 : lower.contains("trip") ? 1 : 2] = 1
            return vector
        }
    }
}
