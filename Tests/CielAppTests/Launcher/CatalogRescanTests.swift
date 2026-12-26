import CoreServices
import Foundation
import Testing

@testable import CielApp
@testable import CielCore

@Suite("Catalog rescan")
struct CatalogRescanTests {
    /// The events of one batch depend on nothing before them, so a batch gives the union of its events.
    @Test
    func aBatchGivesTheImpactOfEachOfItsEvents() {
        let roots = ["/Applications", "/Users/example/Applications", "/System/Finder.app"]
        let lost = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
        let moved = FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)
        let paths = [
            "/Applications/Tool.app/Contents/Info.plist", "/Applications/Tool.app/Contents/Resources/a",
            "/Applications/Tool.app/Contents/Library/Helper.app/Contents/Info.plist",
            "/Applications/Tool.app", "/Applications/Tool.apple/file", "/Applications/Tool.app.zip",
            "/Applications/Tool.app/Contents/Resources/b", "/Applications/Other.app/Contents/Info.plist",
            "/Applications/Tool.app/Contents/Resources/c", "/Applications/Nested",
            "/Applications/Nested/Tool.app/Contents/Info.plist", "/Applications/Caf\u{E9}.app/Contents/a",
            "/Applications/Cafe\u{301}.app/Contents/b", "/System/Finder.app/Contents/Info.plist",
            "/System/Finder.app/Contents/Resources/a", "/elsewhere/Tool.app/Contents/a", "/Users/example",
        ]
        var events = paths.map { CatalogEvent(path: $0, flags: 0) }
        events.append(CatalogEvent(path: paths[1], flags: 0))
        for flags in [0, lost, moved] {
            // The last bundle that the batch found holds this path, and its flags still count.
            let batch = events + [CatalogEvent(path: paths[2], flags: flags)]
            var expected = CatalogEventImpact()
            for event in batch { expected.merge(.classify([event], roots: roots)) }
            #expect(CatalogEventImpact.classify(batch, roots: roots) == expected)
            #expect(expected.appBundles.count == 5)
            #expect(expected.invalidateAllIcons == (flags != 0))
            #expect(expected.rebuildWatcher == (flags == moved))
        }
    }

    @Test
    func theWorkerReadsOnlyAnUpdatedAppAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ciel-rescan-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func plist(_ app: String) -> URL { root.appendingPathComponent(app + ".app/Contents/Info.plist") }
        func write(_ app: String, name: String) throws {
            let info = ["CFBundleIdentifier": "ciel.fixture." + app, "CFBundleName": name]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: plist(app))
            // The size and the date stay the same in each version.
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: plist(app).path)
        }
        for app in ["Mail", "Tool"] {
            try FileManager.default.createDirectory(
                at: plist(app).deletingLastPathComponent(), withIntermediateDirectories: true)
            try write(app, name: app)
        }
        // Reads the clock an hour ahead, so files that this test wrote just now count as settled.
        let worker = CatalogScanWorker(memo: ApplicationMemo(now: { time(nil) + 3_600 }))
        struct Scan: Equatable {
            let titles: [String]
            let reads: Int
        }
        func rescan() async -> Scan {
            let result = await worker.scan(
                CatalogScanRequest(
                    roots: [root], excluding: nil, previousEntries: [], cachedEntries: nil, cacheURL: nil,
                    iconImpact: CatalogEventImpact()))
            return Scan(titles: result.entries.map(\.title), reads: worker.memo.withLock { $0.reads })
        }
        #expect(await rescan() == Scan(titles: ["Mail", "Tool"], reads: 2))
        #expect(await rescan() == Scan(titles: ["Mail", "Tool"], reads: 0))
        try write("Tool", name: "Zoom")
        #expect(await rescan() == Scan(titles: ["Mail", "Zoom"], reads: 1))
        try FileManager.default.removeItem(at: root.appendingPathComponent("Tool.app"))
        #expect(await rescan() == Scan(titles: ["Mail"], reads: 0))
    }
}
