import Foundation
import Testing

@testable import CielCore

/// Each staged change runs a scan with the memo of the scan before it and a scan with no memo.
@Suite
struct ApplicationMemoTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(
        "ciel-memo-" + UUID().uuidString)
    private var fm: FileManager { .default }

    private func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    private func plist(_ path: String) -> URL { url(path + "/Contents/Info.plist") }

    /// Writes into the file that is there, as an update in place does.
    private func write(_ info: [String: Any], to file: URL) throws {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: file)
    }

    private func writeApp(_ path: String, id: String, name: String, extra: [String: Any] = [:]) throws {
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name]
        try write(info.merging(extra) { _, new in new }, to: plist(path))
    }

    /// Reads the clock an hour ahead, so files that this test wrote just now count as settled.
    private func settledMemo() -> ApplicationMemo { ApplicationMemo(now: { time(nil) + 3_600 }) }

    /// Scans with the memo, expects the entries of a scan without one, and gives the titles.
    private func rescan(
        _ memo: inout ApplicationMemo, reads: Int, excluding identifier: String? = nil,
        _ location: SourceLocation = #_sourceLocation
    ) -> [String] {
        let fresh = ApplicationScanner.scan(roots: [root], excluding: identifier)
        let entries = ApplicationScanner.scan(roots: [root], excluding: identifier, memo: &memo)
        #expect(entries == fresh, sourceLocation: location)
        #expect(memo.reads == reads, sourceLocation: location)
        return entries.map(\.title)
    }

    @Test
    func aSecondScanReadsNoUnchangedApp() throws {
        defer { try? fm.removeItem(at: root) }
        try writeApp("Mail.app", id: "mail", name: "Mail")
        try writeApp("Tools/Disk.app", id: "disk", name: "Disk")
        try writeApp("Agent.app", id: "agent", name: "Agent", extra: ["LSBackgroundOnly": true])
        try writeApp("Copy of Mail.app", id: "mail", name: "Mail")
        var memo = settledMemo()
        #expect(rescan(&memo, reads: 4) == ["Disk", "Mail"])
        #expect(rescan(&memo, reads: 0) == ["Disk", "Mail"])
        #expect(rescan(&memo, reads: 0, excluding: "disk") == ["Mail"])
        #expect(rescan(&memo, reads: 0) == ["Disk", "Mail"])
    }

    @Test
    func anUpdateInPlaceOfTheSameSizeAndDateIsRead() throws {
        defer { try? fm.removeItem(at: root) }
        try writeApp("Tool.app", id: "tool", name: "Old")
        let old = try fm.attributesOfItem(atPath: plist("Tool.app").path)
        var memo = settledMemo()
        #expect(rescan(&memo, reads: 1) == ["Old"])

        // Only the change time tells the two versions apart.
        try writeApp("Tool.app", id: "tool", name: "New")
        let date = try #require(old[.modificationDate] as? Date)
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: plist("Tool.app").path)
        let new = try fm.attributesOfItem(atPath: plist("Tool.app").path)
        #expect(new[.size] as? Int == old[.size] as? Int)
        #expect(new[.systemFileNumber] as? Int == old[.systemFileNumber] as? Int)
        #expect(rescan(&memo, reads: 1) == ["New"])
        #expect(rescan(&memo, reads: 0) == ["New"])
    }

    /// A volume can keep times in steps of 2 seconds, so a stamp counts from the third second after its change.
    /// A negative age is a clock that was set back.
    @Test(arguments: [(-3_600, 1), (0, 1), (2, 1), (3, 0)])
    func aPlistWrittenInTheLastSecondsIsReadAgain(age: Int, reads: Int) throws {
        defer { try? fm.removeItem(at: root) }
        try writeApp("Tool.app", id: "tool", name: "Tool")
        var info = stat()
        try #require(stat(plist("Tool.app").path, &info) == 0)
        let clock = Int(info.st_ctimespec.tv_sec) + age
        var memo = ApplicationMemo(now: { clock })
        #expect(rescan(&memo, reads: 1) == ["Tool"])
        #expect(rescan(&memo, reads: reads) == ["Tool"])
    }

    @Test
    func aReplacedOrSwappedBundleIsRead() throws {
        defer { try? fm.removeItem(at: root) }
        let aside = fm.temporaryDirectory.appendingPathComponent("ciel-memo-aside-" + UUID().uuidString)
        defer { try? fm.removeItem(at: aside) }
        try writeApp("One.app", id: "one", name: "One")
        try writeApp("Two.app", id: "two", name: "Two")
        var memo = settledMemo()
        #expect(rescan(&memo, reads: 2) == ["One", "Two"])

        // A move of a bundle changes no time of its plist.
        try fm.moveItem(at: url("One.app"), to: aside)
        try fm.moveItem(at: url("Two.app"), to: url("One.app"))
        #expect(rescan(&memo, reads: 1) == ["Two"])
        try fm.moveItem(at: aside, to: url("Two.app"))
        #expect(rescan(&memo, reads: 1) == ["One", "Two"])

        try write(["CFBundleIdentifier": "one", "CFBundleName": "Three"], to: aside)
        _ = try fm.replaceItemAt(plist("Two.app"), withItemAt: aside)
        #expect(rescan(&memo, reads: 1) == ["Three", "Two"])
    }

    @Test
    func aRenamedBundleTakesItsNewName() throws {
        defer { try? fm.removeItem(at: root) }
        try write(["CFBundleIdentifier": "tool"], to: plist("Before.app"))
        var memo = settledMemo()
        #expect(rescan(&memo, reads: 1) == ["Before"])
        try fm.moveItem(at: url("Before.app"), to: url("After.app"))
        #expect(rescan(&memo, reads: 1) == ["After"])
        try fm.createDirectory(at: url("Folder"), withIntermediateDirectories: true)
        try fm.moveItem(at: url("After.app"), to: url("Folder/After.app"))
        #expect(rescan(&memo, reads: 1) == ["After"])
    }

    @Test
    func anAppBehindALinkFollowsItsTarget() throws {
        defer { try? fm.removeItem(at: root) }
        let volumes = fm.temporaryDirectory.appendingPathComponent("ciel-memo-volumes-" + UUID().uuidString)
        defer { try? fm.removeItem(at: volumes) }
        for (folder, name) in [("A", "First"), ("B", "Other")] {
            try write(
                ["CFBundleIdentifier": "tool", "CFBundleName": name],
                to: volumes.appendingPathComponent(folder + "/Tool.app/Contents/Info.plist"))
        }
        func link(_ item: URL, to target: String) throws {
            try? fm.removeItem(at: item)
            try fm.createSymbolicLink(at: item, withDestinationURL: volumes.appendingPathComponent(target))
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try link(url("Tool.app"), to: "A/Tool.app")
        var memo = settledMemo()
        #expect(rescan(&memo, reads: 1) == ["First"])
        try link(url("Tool.app"), to: "B/Tool.app")
        #expect(rescan(&memo, reads: 1) == ["Other"])

        // The volume of the app goes away and comes back with the same file.
        let away = volumes.appendingPathComponent("Away")
        try fm.moveItem(at: volumes.appendingPathComponent("B"), to: away)
        #expect(rescan(&memo, reads: 1) == [])
        try fm.moveItem(at: away, to: volumes.appendingPathComponent("B"))
        #expect(rescan(&memo, reads: 1) == ["Other"])

        // Only the plist is a link.
        try fm.removeItem(at: url("Tool.app"))
        try fm.createDirectory(at: url("Tool.app/Contents"), withIntermediateDirectories: true)
        try link(plist("Tool.app"), to: "A/Tool.app/Contents/Info.plist")
        #expect(rescan(&memo, reads: 1) == ["First"])
        try link(plist("Tool.app"), to: "B/Tool.app/Contents/Info.plist")
        #expect(rescan(&memo, reads: 1) == ["Other"])
        #expect(rescan(&memo, reads: 0) == ["Other"])
    }

    @Test
    func aRemovedAppIsForgottenAndAnAddedAppIsRead() throws {
        defer { try? fm.removeItem(at: root) }
        try writeApp("Mail.app", id: "mail", name: "Mail")
        try writeApp("Tool.app", id: "tool", name: "Tool")
        var memo = settledMemo()
        #expect(rescan(&memo, reads: 2) == ["Mail", "Tool"])
        try fm.removeItem(at: url("Mail.app"))
        #expect(rescan(&memo, reads: 0) == ["Tool"])
        try writeApp("Disk.app", id: "disk", name: "Disk")
        #expect(rescan(&memo, reads: 1) == ["Disk", "Tool"])
        try fm.removeItem(at: plist("Disk.app"))
        #expect(rescan(&memo, reads: 1) == ["Tool"])
        try fm.removeItem(at: root)
        #expect(rescan(&memo, reads: 0) == [])
    }

    @Test
    func aPlistThatCannotBeReadIsTriedInEachScan() throws {
        defer { try? fm.removeItem(at: root) }
        try writeApp("Tool.app", id: "tool", name: "Tool")
        let file = plist("Tool.app")
        let whole = try Data(contentsOf: file)
        var memo = settledMemo()
        #expect(rescan(&memo, reads: 1) == ["Tool"])

        // An updater that is halfway through its write.
        try whole.prefix(whole.count / 2).write(to: file)
        #expect(rescan(&memo, reads: 1) == [])
        #expect(rescan(&memo, reads: 1) == [])
        try whole.write(to: file)
        #expect(rescan(&memo, reads: 1) == ["Tool"])

        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(rescan(&memo, reads: 1) == [])
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(rescan(&memo, reads: 1) == ["Tool"])
    }

    @Test
    func aChangeOfWhatSearchListsIsRead() throws {
        defer { try? fm.removeItem(at: root) }
        try writeApp("Tool.app", id: "tool", name: "Tool")
        var memo = settledMemo()
        #expect(rescan(&memo, reads: 1) == ["Tool"])
        try writeApp("Tool.app", id: "tool", name: "Tool", extra: ["LSBackgroundOnly": true])
        #expect(rescan(&memo, reads: 1) == [])
        #expect(rescan(&memo, reads: 0) == [])
        try writeApp("Tool.app", id: "tool", name: "Tool")
        #expect(rescan(&memo, reads: 1) == ["Tool"])
        try fm.moveItem(at: url("Tool.app"), to: url(".Tool.app"))
        #expect(rescan(&memo, reads: 0) == [])
    }

    @Test
    func aLocalizedNameChangesNoEntry() throws {
        defer { try? fm.removeItem(at: root) }
        try writeApp("Tool.app", id: "tool", name: "Tool")
        var memo = settledMemo()
        #expect(rescan(&memo, reads: 1) == ["Tool"])
        try write(
            ["CFBundleDisplayName": "Werkzeug"],
            to: url("Tool.app/Contents/Resources/de.lproj/InfoPlist.strings"))
        #expect(rescan(&memo, reads: 0) == ["Tool"])
    }
}
