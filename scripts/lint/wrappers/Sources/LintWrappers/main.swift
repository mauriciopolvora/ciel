import Foundation
import WrapperLint

let baseline = "scripts/lint/wrappers/test-clock-baseline.txt"

func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data("lint-wrappers: \(message)\n".utf8))
    exit(status)
}

guard CommandLine.arguments.count == 1 else {
    fail(
        "Usage: lint-wrappers\nRun it from the repo root. It fails on each Swift line under Sources that calls a wrapped API outside its wrapper file, and when a Swift test file has a different count of real clock reads than \(baseline).",
        status: 64)
}

let git = Process()
git.executableURL = URL(fileURLWithPath: "/usr/bin/env")
git.arguments = ["git", "ls-files", "-z", "--", "Sources/*.swift", "Tests/*.swift"]
let pipe = Pipe()
git.standardOutput = pipe
do { try git.run() } catch { fail("cannot run git ls-files: \(error)", status: 2) }
let listing = pipe.fileHandleForReading.readDataToEndOfFile()
git.waitUntilExit()
guard git.terminationStatus == 0 else { fail("git ls-files failed", status: 2) }

let paths = listing.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    .filter { FileManager.default.fileExists(atPath: $0) }
guard paths.contains(where: { $0.hasPrefix("Sources/") }) else {
    fail("found no Swift files under Sources", status: 2)
}
let files = paths.map { path in
    guard let data = FileManager.default.contents(atPath: path),
        let text = String(data: data, encoding: .utf8)
    else {
        fail("cannot read \(path) as UTF-8", status: 2)
    }
    return SourceFile(path: path, text: text)
}

guard let baselineText = try? String(contentsOfFile: baseline, encoding: .utf8) else {
    fail("cannot read \(baseline)", status: 2)
}
let want = baselineText.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map(String.init)
    .sorted()
for row in want where row.wholeMatch(of: /[1-9][0-9]*\|Tests\/.+\.swift/) == nil {
    fail(
        "\(baseline) has the row \"\(row)\". Write each row as count|Tests/<path>.swift with a count of 1 or more, and delete the row of a file that has no real clock reads left.",
        status: 2)
}

let report = lint(files)
for path in report.unparsable {
    FileHandle.standardError.write(Data("lint-wrappers: cannot parse \(path). Fix its syntax error.\n".utf8))
}
let banned = report.findings.filter { $0.wrapper != .testClock }
for finding in banned {
    FileHandle.standardError.write(
        Data("lint-wrappers: \(finding.path):\(finding.line):\(finding.column): \(finding.code)\n".utf8))
}
for wrapper in Wrapper.allCases where banned.contains(where: { $0.wrapper == wrapper }) {
    FileHandle.standardError.write(
        Data("lint-wrappers: \(wrapper.message) Only \(wrapper.path) calls this API.\n".utf8))
}
let reads = Dictionary(grouping: report.findings.filter { $0.wrapper == .testClock }, by: \.path)
let have = reads.map { "\($0.value.count)|\($0.key)" }.sorted()
if have != want {
    var lines = ["lint-wrappers: the real clock reads in the tests differ from \(baseline):"]
    lines += want.filter { !have.contains($0) }.map { "  baseline: \($0)" }
    lines += have.filter { !want.contains($0) }.map { "  now:      \($0)" }
    for line in have.filter({ !want.contains($0) }) {
        let path = String(line.drop { $0 != "|" }.dropFirst())
        lines += (reads[path] ?? []).map { "  \($0.path):\($0.line):\($0.column): \($0.code)" }
    }
    lines.append(
        "lint-wrappers: \(Wrapper.testClock.message) When you removed a clock read, lower its count in \(baseline)."
    )
    FileHandle.standardError.write(Data((lines.joined(separator: "\n") + "\n").utf8))
}
exit(report.unparsable.isEmpty ? (banned.isEmpty && have == want ? 0 : 1) : 2)
