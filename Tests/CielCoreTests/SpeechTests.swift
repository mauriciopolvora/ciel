import CielCore
import Testing

@Suite struct ModelStateTests {
    @Test func aDownloadRunsFromStartToReady() {
        let state = ModelState.notDownloaded.applying(.start).applying(.progress(0.37)).applying(.verified)
        #expect(state == .ready)
    }

    @Test func progressStaysWithinBounds() {
        let downloading = ModelState.notDownloaded.applying(.start)
        #expect(downloading.applying(.progress(1.4)) == .downloading(fraction: 1))
        #expect(downloading.applying(.progress(-1)) == .downloading(fraction: 0))
    }

    @Test func aFullDownloadIsCheckedAndCanStillBeCancelled() {
        #expect(ModelState.downloading(fraction: 0.99).status.text == "Downloading 99%")
        let checking = ModelState.downloading(fraction: 1).status
        #expect(checking.text == "Checking…")
        #expect(checking.action == .cancel && checking.actionEnabled)
    }

    @Test func aFailedDownloadCanStartAgain() {
        let failed = ModelState.downloading(fraction: 0.5).applying(.failed("Offline"))
        #expect(failed == .failed("Offline"))
        #expect(failed.applying(.start) == .downloading(fraction: 0))
    }

    @Test func aCheckedInstallIsReadyOrFailedAndOnlyRemoveLeavesIt() {
        #expect(ModelState.verifying.applying(.verified) == .ready)
        #expect(ModelState.verifying.applying(.failed("Download corrupted")) == .failed("Download corrupted"))
        #expect(ModelState.verifying.applying(.removed) == .notDownloaded)
        for event in [ModelState.Event.start, .progress(0.5), .cancelled] {
            #expect(ModelState.verifying.applying(event) == .verifying)
        }
    }

    @Test func cancellingOrRemovingLeavesNothingDownloaded() {
        #expect(ModelState.downloading(fraction: 0.5).applying(.cancelled) == .notDownloaded)
        for state in [ModelState.ready, .failed("Offline"), .downloading(fraction: 0.2), .notDownloaded] {
            #expect(state.applying(.removed) == .notDownloaded)
        }
    }

    @Test(arguments: [
        (ModelState.ready, ModelState.Event.start), (.ready, .verified), (.ready, .progress(0.5)),
        (.notDownloaded, .verified), (.notDownloaded, .progress(0.5)), (.notDownloaded, .failed("x")),
        (.notDownloaded, .cancelled), (.failed("x"), .verified), (.failed("x"), .cancelled),
        (.downloading(fraction: 0.5), .start),
    ])
    func illegalEventsChangeNothing(state: ModelState, event: ModelState.Event) {
        #expect(state.applying(event) == state)
    }

    @Test(arguments: [
        (ModelState.notDownloaded, "Not downloaded", ModelStatus.Action.download),
        (.downloading(fraction: 0.37), "Downloading 37%", .cancel), (.verifying, "Checking…", .remove),
        (.ready, "Ready", .remove),
        (.failed("Offline"), "Offline", .download),
    ])
    func eachModelStateShowsItsStatusAndTheActionThatLeavesIt(
        state: ModelState, text: String, action: ModelStatus.Action
    ) {
        #expect(state.status.text == text)
        #expect(state.status.action == action)
        #expect(state.status.actionEnabled == (state != .verifying))
    }

    @Test func onlyAFailedDownloadReadsAsAnError() {
        #expect(ModelState.failed("Offline").status.tone == .error)
        for state in [ModelState.notDownloaded, .downloading(fraction: 0.5), .verifying, .ready] {
            #expect(state.status.tone != .error)
        }
    }

    @Test func parakeetUltraIsPinned() {
        let model = ModelFile.parakeetUltra
        #expect(model.url.absoluteString.contains("/resolve/a1539be1b849ea7463b88343e5277b373d0c4ea9/"))
        #expect(model.url.lastPathComponent == model.fileName)
        #expect(model.byteCount == 549_800_864)
        #expect(model.size == "549.8\u{202F}MB")
        #expect(model.sha256.count == 64)
    }

    @Test func embeddingGemma2IsPinned() {
        let model = ModelFile.embeddingGemma2
        #expect(model.url.absoluteString.contains("/resolve/6ea3e3a309d12a4779cfda98b8c19800d2d5da71/"))
        #expect(model.url.lastPathComponent == model.fileName)
        #expect(model.byteCount == 309_855_456)
        #expect(model.size == "309.9\u{202F}MB")
    }

    @Test func aModelNotYetDownloadedShowsItsSize() {
        let model = ModelFile.embeddingGemma2
        let status = ModelState.notDownloaded.status(for: model)
        #expect(status.text == "309.9\u{202F}MB" && status.tone == .quiet && status.action == .download)
        for state in [ModelState.downloading(fraction: 0.5), .verifying, .ready, .failed("Offline")] {
            #expect(state.status(for: model) == state.status)
        }
    }
}
