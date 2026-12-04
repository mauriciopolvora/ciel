import Foundation
import WrapperLint

func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data("lint-wrappers: \(message)\n".utf8))
    exit(status)
}

guard CommandLine.arguments.count == 1 else {
    fail(
        "Usage: lint-wrappers\nRun it from the repo root. It fails on each Swift line under Sources that calls a wrapped API outside its wrapper file.",
        status: 64)
}

let git = Process()
git.executableURL = URL(fileURLWithPath: "/usr/bin/env")
git.arguments = ["git", "ls-files", "-z", "--", "Sources/*.swift"]
let pipe = Pipe()
git.standardOutput = pipe
do { try git.run() } catch { fail("cannot run git ls-files: \(error)", status: 2) }
let listing = pipe.fileHandleForReading.readDataToEndOfFile()
git.waitUntilExit()
guard git.terminationStatus == 0 else { fail("git ls-files failed", status: 2) }

let paths = listing.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    .filter { FileManager.default.fileExists(atPath: $0) }
guard !paths.isEmpty else { fail("found no Swift files under Sources", status: 2) }
let files = paths.map { path in
    guard let data = FileManager.default.contents(atPath: path),
        let text = String(data: data, encoding: .utf8)
    else {
        fail("cannot read \(path) as UTF-8", status: 2)
    }
    return SourceFile(path: path, text: text)
}

let report = lint(files)
for path in report.unparsable {
    FileHandle.standardError.write(Data("lint-wrappers: cannot parse \(path). Fix its syntax error.\n".utf8))
}
for finding in report.findings {
    FileHandle.standardError.write(
        Data("lint-wrappers: \(finding.path):\(finding.line):\(finding.column): \(finding.code)\n".utf8))
}
for wrapper in Wrapper.allCases where report.findings.contains(where: { $0.wrapper == wrapper }) {
    FileHandle.standardError.write(
        Data("lint-wrappers: \(wrapper.message) Only \(wrapper.path) calls this API.\n".utf8))
}
exit(report.unparsable.isEmpty ? (report.findings.isEmpty ? 0 : 1) : 2)
