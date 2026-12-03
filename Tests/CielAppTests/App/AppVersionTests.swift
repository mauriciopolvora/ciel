import Testing

@testable import CielApp

@Suite
struct AppVersionTests {
    static var release: [String: Any] { ["CFBundleShortVersionString": "0.7.0", "CFBundleVersion": "14"] }

    @Test func versionShowsTheBuildAndTheCommitItWasBuiltFrom() {
        let info = Self.release.merging([AppIdentity.commitKey: "bd381b3"]) { $1 }
        #expect(AppIdentity.version(info) == "Version 0.7.0 (14) · bd381b3")
        #expect(AppIdentity.number(info) == "0.7.0 (14) · bd381b3")
    }

    @Test func versionLeavesOutTheCommitWhenTheBuildHasNone() {
        #expect(AppIdentity.version(Self.release) == "Version 0.7.0 (14)")
    }
}
