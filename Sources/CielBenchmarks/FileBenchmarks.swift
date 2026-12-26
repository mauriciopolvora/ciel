import CielCore
import Foundation

enum FileBenchmarks {
    static let commands: [String: @Sendable ([String]) throws -> Bool] = [
        "files": files, "index": index, "watch": watch, "meaning": MeaningBenchmark.run,
    ]

    static let usage = """
        Usage: CielBenchmarks files [--sizes 100000,300000] [--budget-p95-ms 30] [--max-bytes-per-entry 120]
                                    [--max-load-ms N] [--output FILE]
               CielBenchmarks index <home> [--lister bulk|posix] [--protected] [--queries FILE]
                                    [--output FILE]
               CielBenchmarks watch <home> [--samples 50] [--idle-seconds 60] [--protected] [--output FILE]
               CielBenchmarks meaning [--rows 500000] [--budget-prune-ms 3000] [--output FILE]

        files measures a seeded synthetic index with 3000 opened files, a third of them in one large folder.
        index walks a real home folder. watch needs macOS: it measures the time from a file change under a new
        <home>/ciel-sweep-probe-<uuid> folder to a search that finds it.
        meaning drops every other row of a synthetic meaning index, as when a folder leaves the scope, then
        times nearest searches and eight queries where each new one cancels the one before, as typing does,
        with their CPU time as a multiple of one search. Each prints JSON and writes it to --output. files
        and meaning exit 1 when a case is over a budget.
        """

    static let queries = [
        "r", "re", "rea", "read", "readm", "readme", "p", "pa", "pac", "pack", "pack j", "pack js",
        "pack jso",
        "pack json", "t", "ts", "tsc", "tsco", "tscon", "tsconf", "tsconfi", "tsconfig", "i", "in", "inv",
        "invo",
        "invoi", "invoic", "invoice", "invoice 2", "invoice 20", "invoice 202", "invoice 2024", "s", "sc",
        "scr",
        "scre", "scree", "screen", "screens", "screensh", "screensho", "screenshot", "d", "do", "doc", "dock",
        "docke", "docker", "dockerf", "dockerfi", "dockerfil", "dockerfile", "m", "ma", "mai", "main",
        "main.",
        "main.s", "main.sw", "main.swi", "main.swif", "main.swift", "s", "se", "sea", "sear", "searc",
        "search",
        "search.", "search.s", "search.sw", "search.swi", "search.swif", "search.swift", "c", "ch", "cha",
        "chan",
        "chang", "change", "changel", "changelo", "changelog", "c", "ca", "car", "carg", "cargo", "cargo t",
        "cargo to", "cargo tom", "cargo toml", "readem", "pakage", "tsconfgi", "dockerfiel", "changelgo",
        "makefle", "favicon", "index.d.ts", "eslint config", "webpack config", "license", "gitignore",
        "lodash",
        "tax return", "resume maria",
    ]

    struct Options {
        var values: [String: String] = [:]
        var flags: Set<String> = []
        var positional: [String] = []

        init(_ arguments: [String], flags known: Set<String> = []) throws {
            var index = 0
            while index < arguments.count {
                let argument = arguments[index]
                index += 1
                guard argument.hasPrefix("--") else {
                    positional.append(argument)
                    continue
                }
                if known.contains(argument) {
                    flags.insert(argument)
                    continue
                }
                guard index < arguments.count else { throw BenchmarkError("Missing value for \(argument)") }
                values[argument] = arguments[index]
                index += 1
            }
        }

        func number(_ name: String, _ fallback: Double) throws -> Double {
            guard let text = values[name] else { return fallback }
            guard let value = Double(text), value.isFinite, value > 0 else {
                throw BenchmarkError("\(name) must be a finite positive number")
            }
            return value
        }
    }

    struct Timing: Codable {
        let queries: Int
        let samples: Int
        let p50Milliseconds: Double
        let p95Milliseconds: Double
        let slowest: [Slow]

        struct Slow: Codable {
            let query: String
            let p95Milliseconds: Double
            let firstResult: String?
        }
    }

    static func milliseconds(since start: UInt64) -> Double {
        Double(Now.nanoseconds - start) / 1_000_000
    }

    static func timed<T>(_ body: () throws -> T) rethrows -> (T, Double) {
        let start = Now.nanoseconds
        let value = try body()
        return (value, milliseconds(since: start))
    }

    static func median(_ runs: Int, _ body: () throws -> Void) rethrows -> Double {
        var samples: [Double] = []
        for _ in 0..<runs { samples.append(try timed(body).1) }
        return percentile(0.5, sorted: samples.sorted())
    }

    static func keystrokes(_ index: FileIndex, queries: [String], usage: Usage, iterations: Int = 10)
        -> Timing
    {
        let typed = queries.filter {
            FileMatch.runs(for: SearchEngine.queryKey($0), filter: nil, enabled: true)
        }
        var pooled: [Double] = []
        var slow: [Timing.Slow] = []
        for query in typed {
            var samples: [Double] = []
            var first: String?
            for iteration in 0..<(iterations + 2) {
                let (found, elapsed) = timed { index.search(query, usage: usage) }
                first = found.first?.title
                if iteration >= 2 { samples.append(elapsed) }
            }
            samples.sort()
            pooled += samples
            slow.append(
                .init(query: query, p95Milliseconds: percentile(0.95, sorted: samples), firstResult: first))
        }
        pooled.sort()
        return Timing(
            queries: typed.count, samples: pooled.count,
            p50Milliseconds: pooled.isEmpty ? 0 : percentile(0.5, sorted: pooled),
            p95Milliseconds: pooled.isEmpty ? 0 : percentile(0.95, sorted: pooled),
            slowest: Array(slow.sorted { $0.p95Milliseconds > $1.p95Milliseconds }.prefix(5)))
    }

    static func emit(_ value: some Encodable, to path: String?) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let output = try encoder.encode(value)
        if let path {
            let url = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try output.write(to: url, options: .atomic)
        }
        FileHandle.standardOutput.write(output + Data("\n".utf8))
    }

    static func cpuSeconds() -> Double {
        var time = timespec()
        clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)
        return Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000
    }

    static func footprintBytes() -> UInt64 {
        #if os(macOS)
            return resourceUsage().ri_phys_footprint
        #else
            let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
            let line = status.split(separator: "\n").first { $0.hasPrefix("VmRSS:") }
            let kilobytes = line?.split(separator: " ").dropFirst().first.flatMap { UInt64($0) }
            return (kilobytes ?? 0) * 1024
        #endif
    }

    #if os(macOS)
        static func resourceUsage() -> rusage_info_v4 {
            var info = rusage_info_v4()
            _ = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
                }
            }
            return info
        }
    #endif
}

extension FileBenchmarks {
    struct FilesCase: Codable {
        let requestedEntries: Int
        let entries: Int
        let walkMilliseconds: Double
        let bytesPerEntry: Double
        let decodedBytesPerEntry: Double
        let fileBytes: Int
        let encodeMilliseconds: Double
        let decodeMilliseconds: Double
        let search: Timing
        let withinBudget: Bool
    }

    struct FilesReport: Codable {
        struct Parameters: Codable {
            let sizes: [Int]
            let budgetP95Milliseconds: Double
            let maximumBytesPerEntry: Double
            let maximumLoadMilliseconds: Double?
        }
        let schemaVersion: Int
        let kind: String
        let measuredAt: String
        let runtime: Report.Runtime
        let parameters: Parameters
        let cases: [FilesCase]
        let passed: Bool
    }

    static func files(_ arguments: [String]) throws -> Bool {
        let options = try Options(arguments)
        let parts = (options.values["--sizes"] ?? "100000,300000").split(separator: ",")
        let sizes = parts.compactMap { Int($0) }
        guard sizes.count == parts.count, !sizes.isEmpty,
            sizes.allSatisfy({ (1000...2_000_000).contains($0) })
        else { throw BenchmarkError("--sizes must be integers from 1000 to 2000000") }
        let budget = try options.number("--budget-p95-ms", 30)
        let maximumBytes = try options.number("--max-bytes-per-entry", 120)
        let maximumLoad = try options.values["--max-load-ms"].map { _ in
            try options.number("--max-load-ms", 1)
        }
        var cases: [FilesCase] = []
        for size in sizes {
            let tree = SyntheticTree(entries: size, seed: UInt64(size))
            var index = FileIndex(scope: tree.scope)
            let walk = timed { index.walk(lister: tree) }.1
            let data = try index.encoded()
            let encode = try median(3) { _ = try index.encoded() }
            var decoded = index
            let decode = try median(3) { decoded = try FileIndex(decoding: data, scope: tree.scope) }
            let entries = Double(index.count)
            let bytes = Double(index.byteCount) / entries
            let decodedBytes = Double(decoded.byteCount) / entries
            let search = keystrokes(index, queries: queries, usage: tree.usage)
            let within =
                search.p95Milliseconds <= budget && max(bytes, decodedBytes) <= maximumBytes
                && maximumLoad.map { decode <= $0 } != false
            cases.append(
                FilesCase(
                    requestedEntries: size, entries: index.count, walkMilliseconds: walk,
                    bytesPerEntry: bytes,
                    decodedBytesPerEntry: decodedBytes, fileBytes: data.count, encodeMilliseconds: encode,
                    decodeMilliseconds: decode, search: search, withinBudget: within))
        }
        let report = FilesReport(
            schemaVersion: 1, kind: "file-index", measuredAt: ISO8601DateFormatter().string(from: Now.date),
            runtime: runtime(),
            parameters: .init(
                sizes: sizes, budgetP95Milliseconds: budget, maximumBytesPerEntry: maximumBytes,
                maximumLoadMilliseconds: maximumLoad),
            cases: cases, passed: cases.allSatisfy(\.withinBudget))
        try emit(report, to: options.values["--output"])
        for failed in cases where !failed.withinBudget {
            let message = String(
                format:
                    "FAIL %d entries: p95 %.2f ms (budget %.2f), "
                    + "%.1f and %.1f bytes per entry (budget %.0f), load %.1f ms\n",
                failed.entries, failed.search.p95Milliseconds, budget, failed.bytesPerEntry,
                failed.decodedBytesPerEntry, maximumBytes, failed.decodeMilliseconds)
            FileHandle.standardError.write(Data(message.utf8))
        }
        return report.passed
    }
}

extension FileBenchmarks {
    struct IndexReport: Codable {
        let schemaVersion: Int
        let kind: String
        let measuredAt: String
        let runtime: Report.Runtime
        let home: String
        let lister: String
        let protected: Bool
        let wallMilliseconds: Double
        let cpuMilliseconds: Double
        let directories: Int
        let entries: Int
        let skipped: Int
        let denied: Int
        let deniedFolders: [String]
        let footprintBytes: UInt64
        let indexBytes: Int
        let fileBytes: Int
        let decodeMilliseconds: Double
        let search: Timing
    }

    static func scope(_ options: Options) throws -> FileScope {
        guard let home = options.positional.first else {
            throw BenchmarkError("Name the home folder to index")
        }
        let protected = options.flags.contains("--protected")
        return FileScope(home: home, protected: protected ? Set(FileScope.protectedFolders(home: home)) : [])
    }

    static func lister(_ name: String) throws -> any DirectoryLister {
        switch name {
        case "posix": return POSIXLister()
        #if os(macOS)
            case "bulk": return BulkLister()
        #endif
        default: throw BenchmarkError("Unknown lister \(name)")
        }
    }

    static func index(_ arguments: [String]) throws -> Bool {
        let options = try Options(arguments, flags: ["--protected"])
        let scope = try scope(options)
        #if os(macOS)
            let name = options.values["--lister"] ?? "bulk"
        #else
            let name = options.values["--lister"] ?? "posix"
        #endif
        let lister = try lister(name)
        let typed = try options.values["--queries"].map {
            try String(contentsOfFile: $0, encoding: .utf8).split(separator: "\n").map(String.init)
        }
        var index = FileIndex(scope: scope)
        let cpu = cpuSeconds()
        let (stats, wall) = timed { index.walk(lister: lister) }
        let cpuMilliseconds = (cpuSeconds() - cpu) * 1000
        let footprint = footprintBytes()
        let data = try index.encoded()
        let decode = try median(3) { _ = try FileIndex(decoding: data, scope: scope) }
        let report = IndexReport(
            schemaVersion: 1, kind: "file-index-home",
            measuredAt: ISO8601DateFormatter().string(from: Now.date),
            runtime: runtime(), home: scope.home, lister: name, protected: !scope.protected.isEmpty,
            wallMilliseconds: wall, cpuMilliseconds: cpuMilliseconds, directories: stats.directories,
            entries: index.count, skipped: stats.skipped, denied: stats.denied,
            deniedFolders: index.deniedFolders,
            footprintBytes: footprint, indexBytes: index.byteCount, fileBytes: data.count,
            decodeMilliseconds: decode, search: keystrokes(index, queries: typed ?? queries, usage: Usage()))
        try emit(report, to: options.values["--output"])
        return true
    }
}
