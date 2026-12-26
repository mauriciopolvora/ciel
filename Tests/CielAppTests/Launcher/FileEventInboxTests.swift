import CielCore
import Foundation
import Testing
import os

@testable import CielApp

@Suite("File event inbox", .timeLimit(.minutes(1)))
struct FileEventInboxTests {
    private static func event(_ id: UInt64, _ flags: FileEvent.Flags = []) -> FileEvent {
        FileEvent(path: "/Users/ana/a", flags: flags, id: id)
    }

    @Test func batchesThatWaitBecomeOneInOrderWithTheirFlags() async {
        let inbox = FileEventInbox()
        let events = [Self.event(1), Self.event(2, .kernelDropped), Self.event(3), Self.event(4)]
        inbox.put(Array(events[0..<1]))
        inbox.put(Array(events[1..<3]))
        inbox.put(Array(events[3...]))
        var arrivals = inbox.arrivals.makeAsyncIterator()
        await arrivals.next()
        #expect(inbox.take() == events)
        #expect(inbox.take().isEmpty)
    }

    @Test func anEventAfterATakeArrivesToo() async {
        let inbox = FileEventInbox()
        var arrivals = inbox.arrivals.makeAsyncIterator()
        for id: UInt64 in 1...3 {
            inbox.put([Self.event(id)])
            await arrivals.next()
            #expect(inbox.take() == [Self.event(id)])
        }
    }

    @MainActor @Test func eventsThatArriveDuringAListingAreAppliedTogether() async throws {
        let temporary = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(temporary) }
        let home = String(cString: temporary) + "/ciel-storm-\(UUID().uuidString)"
        let folder = home + "/Code"
        let last = home + "/Other/last.txt"
        for path in [folder, home + "/Other"] {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(atPath: home) }
        let lister = HoldingLister(folder: folder)
        defer { lister.release() }
        let store = FileIndexStore(file: nil, lister: lister)
        let settings = FileSettings.standard(home: home)
        await store.configure(settings, fullDiskAllowed: true, home: home)
        try await waitUntil { store.status.phase == .ready }
        let batches = OSAllocatedUnfairLock(initialState: 0)
        let watch = FileEventStream(
            scope: FileScope(home: home), since: FileEventStream.currentEventID()
        ) { _ in batches.withLock { $0 += 1 } }
        #expect(watch.start())
        defer { watch.stop() }
        lister.hold()
        for number in 0..<5 {
            let before = batches.withLock { $0 }
            try Data("x".utf8).write(to: URL(fileURLWithPath: folder + "/f\(number).txt"))
            try await waitUntil(polls: 10000) { batches.withLock { $0 } > before }
            try await waitUntil(polls: 10000) { lister.listings > 0 }
        }
        lister.release()
        try Data("x".utf8).write(to: URL(fileURLWithPath: last))
        try await waitUntil(polls: 10000) { store.readyIndex?.contains(path: last) == true }
        // The held listing, one for all that waited, and one for a batch that this store got after the release.
        #expect(lister.listings <= 3)
        var fresh = FileIndex(scope: settings.scope(home: home, fullDiskAllowed: true))
        _ = fresh.walk(lister: POSIXLister())
        #expect(store.readyIndex?.paths.sorted() == fresh.paths.sorted())
        await store.configure(nil, fullDiskAllowed: true, home: home)
    }
}

private final class HoldingLister: DirectoryLister {
    private struct State {
        var holds = false
        var listings = 0
    }

    private let folder: String
    private let gate = DispatchSemaphore(value: 0)
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(folder: String) { self.folder = folder }

    var listings: Int { state.withLock { $0.listings } }

    func hold() { state.withLock { $0 = State(holds: true) } }

    func release() { gate.signal() }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        if path == folder {
            let holds = state.withLock { state in
                defer { state.holds = false }
                state.listings += 1
                return state.holds
            }
            if holds {
                let early = try POSIXLister().list(path)
                gate.wait()
                return early
            }
        }
        return try POSIXLister().list(path)
    }
}
