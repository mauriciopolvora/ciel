import CielCore
import Foundation

enum MeaningBenchmark {
    struct Report: Codable {
        let schemaVersion: Int
        let kind: String
        let rows: Int
        let keptRows: Int
        let buildMilliseconds: Double
        let pruneMilliseconds: Double
        let budgetPruneMilliseconds: Double
        let nearestP50Milliseconds: Double
        let nearestP95Milliseconds: Double
        let supersededQueries: Int
        let supersededMilliseconds: Double
        let supersededCPUFactor: Double
        let passed: Bool
    }

    static func run(_ arguments: [String]) throws -> Bool {
        let options = try FileBenchmarks.Options(arguments)
        let rows = Int(try options.number("--rows", 500_000))
        let budget = try options.number("--budget-prune-ms", 3000)
        var random = Generator(seed: 0x5EED)
        let (built, buildMilliseconds) = FileBenchmarks.timed {
            var index = MeaningIndex(model: "bench")
            for row in 0..<rows { index.insert("/bench/\(row)", vector: random.vector()) }
            return index
        }
        let queries = (0..<20).map { _ in random.vector() }
        let cpu = FileBenchmarks.cpuSeconds()
        let samples = wait {
            var samples: [Double] = []
            for query in queries {
                let start = DispatchTime.now().uptimeNanoseconds
                _ = await built.nearest(to: query, limit: FileMatch.rowLimit * 2)
                samples.append(FileBenchmarks.milliseconds(since: start))
            }
            return samples.sorted()
        }
        let queryCPU = (FileBenchmarks.cpuSeconds() - cpu) / Double(queries.count)
        let p50 = percentile(0.5, sorted: samples)
        let superseded = 8
        let supersededCPU = FileBenchmarks.cpuSeconds()
        let start = DispatchTime.now().uptimeNanoseconds
        var tasks: [Task<[MeaningMatch], Never>] = []
        for query in queries.prefix(superseded) {
            if let last = tasks.last {
                usleep(UInt32(p50 * 250))
                last.cancel()
            }
            tasks.append(Task.detached { await built.nearest(to: query, limit: FileMatch.rowLimit * 2) })
        }
        let started = tasks
        let supersededMilliseconds = wait {
            for task in started { _ = await task.value }
            return FileBenchmarks.milliseconds(since: start)
        }
        let supersededFactor = (FileBenchmarks.cpuSeconds() - supersededCPU) / queryCPU
        var index = built
        let (_, pruneMilliseconds) = FileBenchmarks.timed {
            index.keep { $0.utf8.last.map { $0 % 2 == 1 } ?? false }
        }
        let passed = pruneMilliseconds <= budget
        let report = Report(
            schemaVersion: 1, kind: "meaning-index", rows: rows, keptRows: index.count,
            buildMilliseconds: buildMilliseconds, pruneMilliseconds: pruneMilliseconds,
            budgetPruneMilliseconds: budget, nearestP50Milliseconds: p50,
            nearestP95Milliseconds: percentile(0.95, sorted: samples),
            supersededQueries: superseded, supersededMilliseconds: supersededMilliseconds,
            supersededCPUFactor: supersededFactor, passed: passed)
        try FileBenchmarks.emit(report, to: options.values["--output"])
        return passed
    }

    private static func wait<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> T {
        let done = DispatchSemaphore(value: 0)
        let box = Box<T>()
        Task.detached {
            box.value = await work()
            done.signal()
        }
        done.wait()
        return box.value!
    }

    private final class Box<T>: @unchecked Sendable {
        var value: T?
    }

    struct Generator {
        var state: UInt64

        init(seed: UInt64) { state = seed }

        mutating func vector() -> [Float] {
            (0..<MeaningSearch.dimensions).map { _ in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Float(Int32(truncatingIfNeeded: state >> 32)) / Float(Int32.max)
            }
        }
    }
}
