import CielCore
import CoreServices
import Foundation
import Testing

@testable import CielApp

@Suite("Application catalog")
struct CatalogTests {
    @Test @MainActor
    func initialEmptyScanFinishesWithoutPublishing() async throws {
        let fixture = try CatalogFixture()
        defer { fixture.remove() }
        let catalog = AppCatalog(roots: [fixture.root], cacheURL: nil, watchChanges: false)
        let update = await refresh(catalog)
        #expect(catalog.entries.isEmpty)
        #expect(update == CatalogUpdate(invalidatedIconPaths: [], entriesChanged: false))
    }

    @Test @MainActor
    func unchangedSnapshotDoesNotRewriteCacheOrPublish() async throws {
        let fixture = try CatalogFixture()
        defer { fixture.remove() }
        try fixture.writeApp(name: "Tool")
        let cache = fixture.root.appendingPathComponent("cache/catalog.json")
        let catalog = AppCatalog(roots: [fixture.root], cacheURL: cache, watchChanges: false)
        #expect(await refresh(catalog).entriesChanged)
        let firstData = try Data(contentsOf: cache)
        let oldDate = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: cache.path)
        #expect(await !refresh(catalog).entriesChanged)
        #expect(try Data(contentsOf: cache) == firstData)
        let attributes = try FileManager.default.attributesOfItem(atPath: cache.path)
        #expect(attributes[.modificationDate] as? Date == oldDate)

        try fixture.writeApp(name: "New Tool")
        #expect(await refresh(catalog).entriesChanged)
        #expect(catalog.entries.first?.title == "New Tool")
        #expect(try Data(contentsOf: cache) != firstData)
    }

    @Test @MainActor
    func cachedSnapshotStillFinishesItsFirstScan() async throws {
        let fixture = try CatalogFixture()
        defer { fixture.remove() }
        try fixture.writeApp(name: "Tool")
        let cache = fixture.root.appendingPathComponent("catalog.json")
        let expected = ApplicationScanner.scan(roots: [fixture.root])
        try JSONEncoder().encode(expected).write(to: cache)
        let catalog = AppCatalog(roots: [fixture.root], cacheURL: cache, watchChanges: false)
        #expect(await !refresh(catalog).entriesChanged)
        #expect(catalog.entries == expected)
    }

    @Test @MainActor
    func anIconOnlyChangeInvalidatesTheAppWithoutAnEntryChange() async throws {
        let fixture = try CatalogFixture()
        defer { fixture.remove() }
        try fixture.writeApp(name: "Tool")
        let catalog = AppCatalog(roots: [fixture.root], cacheURL: nil, watchChanges: false)
        #expect(await refresh(catalog).entriesChanged)
        var received: CatalogUpdate?
        catalog.onUpdate = { received = $0 }
        catalog.changed([
            CatalogEvent(
                path: CatalogPaths.canonical(fixture.app.path) + "/Contents/Resources/Tool.icns", flags: 0)
        ])
        try await waitUntil { received != nil }
        let update = try #require(received)
        #expect(!update.entriesChanged)
        #expect(update.invalidatedIconPaths.contains(try #require(catalog.entries.first?.path)))
    }

    @Test @MainActor
    func refreshRequestsDuringScanCoalesceIntoOneFollowUp() async throws {
        let fixture = try CatalogFixture()
        defer { fixture.remove() }
        let catalog = AppCatalog(roots: [fixture.root], cacheURL: nil, watchChanges: false)
        var completions = 0
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            catalog.onUpdate = { _ in
                completions += 1
                if completions == 2 { continuation.resume() }
            }
            catalog.refresh()
            catalog.refresh()
            catalog.refresh()
        }
        #expect(completions == 2)
        catalog.onUpdate = nil
    }

    @Test @MainActor
    func eventsAtTheRealPathRefreshASymlinkedRoot() async throws {
        let fixture = try CatalogFixture()
        defer { fixture.remove() }
        let link = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ciel-link-" + UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.root)
        defer { try? FileManager.default.removeItem(at: link) }
        let catalog = AppCatalog(
            roots: [link.appendingPathComponent("Nested")], cacheURL: nil, watchChanges: false)
        await refresh(catalog)
        try fixture.writeApp(name: "Tool")
        var refreshed = false
        catalog.onUpdate = { _ in refreshed = true }
        catalog.changed([
            CatalogEvent(path: CatalogPaths.canonical(fixture.app.path) + "/Contents/Info.plist", flags: 0)
        ])
        try await waitUntil { refreshed }
        #expect(catalog.entries.map(\.title) == ["Tool"])
    }

    @Test
    func appResourceChangesInvalidateTheBundle() {
        let impact = CatalogEventImpact.classify(
            [CatalogEvent(path: "/Applications/Nested/Tool.app/Contents/Resources/Icon.icns", flags: 0)],
            roots: ["/Applications"])
        #expect(impact.requiresRefresh)
        #expect(impact.appBundles == ["/Applications/Nested/Tool.app"])
        #expect(!impact.invalidateAllIcons)
        #expect(!impact.rebuildWatcher)
    }

    @Test
    func directoryEventsInvalidateAffectedAppsOnly() {
        let impact = CatalogEventImpact.classify(
            [
                CatalogEvent(
                    path: "/Applications/Nested",
                    flags: FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir))
            ],
            roots: ["/Applications"])
        let nested = entry(path: "/Applications/Nested/Tool.app")
        let separate = entry(path: "/Applications/Other.app")
        #expect(impact.requiresRefresh)
        #expect(impact.iconPaths(in: [nested, separate]) == [nested.path!])
        let unrelated = CatalogEventImpact.classify(
            [CatalogEvent(path: "/Applications-Else/Tool.app", flags: 0)], roots: ["/Applications"])
        #expect(!unrelated.requiresRefresh)
    }

    @Test(arguments: [
        kFSEventStreamEventFlagMustScanSubDirs,
        kFSEventStreamEventFlagUserDropped,
        kFSEventStreamEventFlagKernelDropped,
        kFSEventStreamEventFlagEventIdsWrapped,
    ])
    func lostEventsRequireFullRefreshAndInvalidation(flag: Int) {
        let impact = CatalogEventImpact.classify(
            [CatalogEvent(path: "/unrelated", flags: FSEventStreamEventFlags(flag))], roots: ["/Applications"]
        )
        #expect(impact.requiresRefresh)
        #expect(impact.invalidateAllIcons)
        #expect(!impact.rebuildWatcher)
        #expect(impact.iconPaths(in: [entry(path: "/Applications/Tool.app")]) == ["/Applications/Tool.app"])
    }

    @Test
    func rootChangeRebuildsWatcherAndAncestorsRemainRelevant() {
        let movedRoot = CatalogEventImpact.classify(
            [
                CatalogEvent(
                    path: "/old/root", flags: FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged))
            ],
            roots: ["/Applications"])
        #expect(movedRoot.requiresRefresh)
        #expect(movedRoot.invalidateAllIcons)
        #expect(movedRoot.rebuildWatcher)
        let ancestor = CatalogEventImpact.classify(
            [CatalogEvent(path: "/Users/example", flags: 0)], roots: ["/Users/example/Applications"])
        #expect(ancestor.requiresRefresh)
    }

    @Test
    func missingRootsWatchTheirNearestExistingAncestorOnce() throws {
        let fixture = try CatalogFixture()
        defer { fixture.remove() }
        let nested = fixture.root.appendingPathComponent("Nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let paths = CatalogPaths.watchPaths(for: [
            fixture.root.appendingPathComponent("Missing/Applications"),
            fixture.root.appendingPathComponent("Other"),
            nested.appendingPathComponent("Absent.app"),
        ])
        let root = try #require(realpath(fixture.root.path, nil))
        defer { free(root) }
        #expect(paths.sorted() == [String(cString: root), String(cString: root) + "/Nested"])
    }

    @Test(arguments: ["Library", "Nested"]) @MainActor
    func aMissingRootThatAppearsLaterIsFound(library: String) async throws {
        let fixture = try CatalogFixture()
        defer { fixture.remove() }
        let catalog = AppCatalog(
            roots: [fixture.root.appendingPathComponent("Nested")], cacheURL: nil, watchChanges: true,
            library: fixture.root.appendingPathComponent(library).path)
        try fixture.writeApp(name: "Tool")
        try await waitUntil(polls: 10000) { catalog.entries.map(\.title) == ["Tool"] }
    }

    @Test @MainActor
    func writesInTheExcludedFolderDeliverNothing() async throws {
        let fixture = try CatalogFixture()
        defer { fixture.remove() }
        let library = fixture.root.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let paths = CatalogPaths.watchPaths(for: [fixture.root.appendingPathComponent("Applications")])
        let excluded = CatalogPaths.canonical(library.path)
        let before = EventLog()
        let after = EventLog()
        let watchers = [
            try #require(CatalogWatcher.start(paths: paths, excluding: []) { before.add($0) }),
            try #require(CatalogWatcher.start(paths: paths, excluding: [excluded]) { after.add($0) }),
        ]
        defer { withExtendedLifetime(watchers) {} }
        try await Task.detached {
            for index in 0..<1000 {
                try Data().write(to: library.appendingPathComponent("\(index)"))
            }
        }.value
        let sibling = fixture.root.appendingPathComponent("Sibling")
        try Data().write(to: sibling)
        let arrived = CatalogPaths.canonical(sibling.path)
        try await waitUntil(polls: 10000) {
            before.paths.contains(arrived) && after.paths.contains(arrived)
        }
        let events = [before, after].map { log in
            log.paths.count { $0.hasPrefix(excluded + "/") }
        }
        print("CATALOG WATCH 1000 excluded files: \(events[0]) events before, \(events[1]) after")
        #expect(events[0] > 0)
        #expect(events[1] == 0)
    }

    @Test
    func realPathsInvalidateSymbolicAppPaths() throws {
        let fixture = try CatalogFixture()
        defer { fixture.remove() }
        try fixture.writeApp(name: "Tool")
        let alias = fixture.root.appendingPathComponent("Alias.app")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: fixture.app)
        let canonical = CatalogPaths.canonical(fixture.app.path)
        let impact = CatalogEventImpact.classify(
            [CatalogEvent(path: canonical + "/Contents/Info.plist", flags: 0)],
            roots: [CatalogPaths.canonical(fixture.root.path)])
        #expect(impact.iconPaths(in: [entry(path: alias.path)]).contains(alias.path))
    }

    @Test
    func sustainedEventsHaveABoundedDebounce() {
        var debounce = CatalogDebounce()
        #expect(debounce.deadline(afterEventAt: 0) == 0.6)
        #expect(debounce.deadline(afterEventAt: 0.5) == 1.1)
        #expect(debounce.deadline(afterEventAt: 1.5) == 2)
        #expect(debounce.deadline(afterEventAt: 2.5) == 2)
        debounce.reset()
        #expect(debounce.deadline(afterEventAt: 5) == 5.6)
    }

    @MainActor @discardableResult
    private func refresh(_ catalog: AppCatalog) async -> CatalogUpdate {
        let update = await withCheckedContinuation { continuation in
            catalog.onUpdate = { continuation.resume(returning: $0) }
            catalog.refresh()
        }
        catalog.onUpdate = nil
        return update
    }

    private func entry(path: String) -> SearchEntry {
        SearchEntry(id: path, title: "Tool", subtitle: "Application", kind: .application, path: path)
    }
}

@MainActor
private final class EventLog {
    private(set) var paths: [String] = []

    func add(_ events: [CatalogEvent]) { paths += events.map(\.path) }
}

private struct CatalogFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
        "ciel-catalog-" + UUID().uuidString)
    var app: URL { root.appendingPathComponent("Nested/Tool.app") }

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func writeApp(name: String) throws {
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "ciel.fixture.catalog", "CFBundleName": name]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"), options: .atomic)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
