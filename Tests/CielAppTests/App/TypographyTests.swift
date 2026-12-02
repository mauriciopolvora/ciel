import AppKit
import Foundation
import Testing

@testable import CielApp

@Suite(.timeLimit(.minutes(1)))
@MainActor
struct TypographyTests {
    @Test func theSystemPairingSetsSerifVoiceSansBodyAndMonoReadouts() {
        let voice = Typography.font(.voice, size: 36, in: .system)
        let body = Typography.font(.body, size: 14, in: .system)
        let mono = Typography.font(.mono, size: 12, in: .system)
        #expect(voice.familyName != body.familyName)
        #expect(!body.isFixedPitch && mono.isFixedPitch)
        #expect(Typography.font(.number, size: 84, in: .system).pointSize == 84)
        #expect(Typography.kern(.key, size: 13.5, in: .system) == 0.06 * 13.5)
        #expect(Typography.kern(.body, size: 14, in: .system) == 0)
    }

    @Test func anUnknownOrMissingPairingFallsBackToTheSystemPairing() throws {
        let suite = "TypographyTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("nope", forKey: Typography.key)
        #expect(Typography.load(defaults: defaults, fonts: nil).name == "system")
        let missing = TypePairing(name: "missing", files: ["Missing.ttf"], faces: [:])
        #expect(!Typography.register(missing, in: FileManager.default.temporaryDirectory))
        let absent = TypePairing(
            name: "absent", files: [], faces: [.voice: TypeFace(family: "No Such Family Ciel")])
        #expect(!Typography.register(absent, in: FileManager.default.temporaryDirectory))
        #expect(
            Typography.font(.voice, size: 20, in: absent).fontName
                == Typography.font(.voice, size: 20, in: .system).fontName)
    }

    @Test func aBundledFontFileRegistersForTheProcessAndDrawsItsRole() throws {
        let source = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Georgia.ttf")
        try #require(FileManager.default.fileExists(atPath: source.path))
        let fonts = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fonts) }
        try FileManager.default.createDirectory(
            at: fonts.appendingPathComponent("georgia"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: source, to: fonts.appendingPathComponent("georgia/Georgia.ttf"))
        let georgia = TypePairing(
            name: "georgia", files: ["Georgia.ttf"],
            faces: [.voice: TypeFace(family: "Georgia", tracking: 0.01, scale: 1.1)])
        #expect(Typography.register(georgia, in: fonts))
        let voice = Typography.font(.voice, size: 20, in: georgia)
        #expect(voice.familyName == "Georgia")
        #expect(abs(voice.pointSize - 22) < 0.01)
        #expect(
            Typography.font(.body, size: 14, in: georgia) == Typography.font(.body, size: 14, in: .system))
    }
}
