import CielCore
import Foundation

extension FileBenchmarks {
    #if os(macOS)
        struct Load: Codable {
            let seconds: Double
            let cpuMilliseconds: Double
            let cpuPercent: Double
            let packageIdleWakeups: UInt64
            let interruptWakeups: UInt64
            let wakeupsPerSecond: Double
        }

        struct WatchReport: Codable {
            let schemaVersion: Int
            let kind: String
            let measuredAt: String
            let runtime: Report.Runtime
            let home: String
            let walkMilliseconds: Double
            let entries: Int
            let samples: Int
            let found: Int
            let p50Milliseconds: Double
            let p95Milliseconds: Double
            let maxMilliseconds: Double
            let removedAll: Bool
            let fullWalks: Int
            let idle: Load
            let churn: Load
            let storm: Storm
        }

        /// Many new folders at once, with all their events in one batch, as they wait while the index is busy.
        struct Storm: Codable {
            static let folders = 2000
            static let budget = 1.1

            let folders: Int
            let events: Int
            let listings: Int
            let applyMilliseconds: Double
            let foundAll: Bool

            var withinBudget: Bool { foundAll && Double(listings) <= Double(folders) * Self.budget }
        }

        final class Live: @unchecked Sendable {
            private let lock = NSLock()
            private var index: FileIndex
            private var walks = 0
            private var held: [FileEvent]?

            init(_ index: FileIndex) { self.index = index }

            func apply(_ events: [FileEvent]) {
                lock.withLock {
                    if held == nil { _ = update(events) } else { held? += events }
                }
            }

            private func update(_ events: [FileEvent]) -> WalkStats {
                switch index.apply(events, lister: BulkLister()) {
                case .applied(let stats): return stats
                case .fullWalk:
                    walks += 1
                    return index.walk(lister: BulkLister())
                }
            }

            func hold() { lock.withLock { held = [] } }

            func holds(_ path: String) -> Bool {
                lock.withLock { held?.contains { $0.path.hasPrefix(path) } == true }
            }

            func release() -> (events: Int, listings: Int) {
                lock.withLock {
                    let events = held ?? []
                    held = nil
                    return (events.count, update(events).directories)
                }
            }

            func contains(_ path: String) -> Bool { lock.withLock { index.contains(path: path) } }
            var fullWalks: Int { lock.withLock { walks } }
        }

        static func load(over body: () throws -> Void) rethrows -> Load {
            let cpu = cpuSeconds()
            let before = resourceUsage()
            let start = Now.nanoseconds
            try body()
            let seconds = milliseconds(since: start) / 1000
            let after = resourceUsage()
            let used = (cpuSeconds() - cpu) * 1000
            let idle = after.ri_pkg_idle_wkups - before.ri_pkg_idle_wkups
            let interrupt = after.ri_interrupt_wkups - before.ri_interrupt_wkups
            return Load(
                seconds: seconds, cpuMilliseconds: used, cpuPercent: used / 10 / seconds,
                packageIdleWakeups: idle, interruptWakeups: interrupt,
                wakeupsPerSecond: Double(idle + interrupt) / seconds)
        }

        static func wait(seconds: Double, until done: () -> Bool) -> Bool {
            let start = Now.nanoseconds
            while !done() {
                if milliseconds(since: start) > seconds * 1000 { return false }
                usleep(1000)
            }
            return true
        }

        static func storm(_ live: Live, under probe: String) throws -> Storm {
            let folders = (0..<Storm.folders).map { probe + "/storm/folder \($0)" }
            live.hold()
            for folder in folders {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: folder + "/a.txt", contents: Data("x".utf8))
            }
            _ = wait(seconds: 20) { live.holds(folders[folders.count - 1]) }
            let (applied, elapsed) = timed { live.release() }
            let found = wait(seconds: 10) { folders.allSatisfy { live.contains($0 + "/a.txt") } }
            return Storm(
                folders: folders.count, events: applied.events, listings: applied.listings,
                applyMilliseconds: elapsed, foundAll: found)
        }

        static func watch(_ arguments: [String]) throws -> Bool {
            let options = try Options(arguments, flags: ["--protected"])
            let scope = try scope(options)
            let samples = Int(try options.number("--samples", 50))
            let idleSeconds = try options.number("--idle-seconds", 60)
            let files = FileManager.default
            let probe = scope.home + "/ciel-sweep-probe-" + UUID().uuidString
            try files.createDirectory(atPath: probe, withIntermediateDirectories: false)
            defer { try? files.removeItem(atPath: probe) }
            var index = FileIndex(scope: scope)
            let walk = timed { index.walk(lister: BulkLister()) }.1
            let live = Live(index)
            let stream = FileEventStream(scope: scope, since: FileEventStream.currentEventID()) {
                live.apply($0)
            }
            guard stream.start() else { throw BenchmarkError("The file event stream did not start") }
            defer { stream.stop() }
            let idle = load { Thread.sleep(forTimeInterval: idleSeconds) }
            var latencies: [Double] = []
            let paths = (0..<samples).map { probe + "/probe \($0).txt" }
            let churn = load {
                for path in paths {
                    let start = Now.nanoseconds
                    files.createFile(atPath: path, contents: Data("x".utf8))
                    if wait(seconds: 10, until: { live.contains(path) }) {
                        latencies.append(milliseconds(since: start))
                    }
                }
            }
            for path in paths { try? files.removeItem(atPath: path) }
            let removed = wait(seconds: 10) { paths.allSatisfy { !live.contains($0) } }
            latencies.sort()
            let storm = try storm(live, under: probe)
            let report = WatchReport(
                schemaVersion: 2, kind: "file-index-watch",
                measuredAt: ISO8601DateFormatter().string(from: Now.date),
                runtime: runtime(), home: scope.home, walkMilliseconds: walk, entries: index.count,
                samples: samples, found: latencies.count,
                p50Milliseconds: latencies.isEmpty ? 0 : percentile(0.5, sorted: latencies),
                p95Milliseconds: latencies.isEmpty ? 0 : percentile(0.95, sorted: latencies),
                maxMilliseconds: latencies.last ?? 0, removedAll: removed, fullWalks: live.fullWalks,
                idle: idle,
                churn: churn, storm: storm)
            try emit(report, to: options.values["--output"])
            if !storm.withinBudget {
                let message =
                    "FAIL storm: \(storm.listings) listings for \(storm.folders) new folders "
                    + "(budget \(Storm.budget) each), all found: \(storm.foundAll). FileIndex.apply must list a folder once.\n"
                FileHandle.standardError.write(Data(message.utf8))
            }
            return latencies.count == samples && removed && storm.withinBudget
        }
    #else
        static func watch(_ arguments: [String]) throws -> Bool {
            throw BenchmarkError("watch needs macOS, because it reads FSEvents")
        }
    #endif
}
