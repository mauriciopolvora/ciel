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

    @Test(arguments: [TypePairing.didone, .grotesk, .plex])
    func eachBundledPairingRegistersItsFilesAndSetsItsAxes(_ pairing: TypePairing) throws {
        let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Fonts")
        #expect(Typography.register(pairing, in: fonts))
        for role in TypeRole.allCases {
            guard let family = pairing.face(role).family else { continue }
            #expect(Typography.font(role, size: 20, in: pairing).familyName == family, "\(role)")
        }
        let readout = Typography.font(.mono, size: 12, in: pairing)
        let digits = ["0", "1", "7"].map {
            NSAttributedString(string: $0, attributes: [.font: readout]).size().width
        }
        #expect(Set(digits.map { ($0 * 100).rounded() }).count == 1)
        let licence = try FileManager.default.contentsOfDirectory(
            atPath: fonts.appendingPathComponent(pairing.name).path)
        #expect(licence.contains { $0 == "OFL.txt" || $0 == "LICENSE.txt" })
    }

    @Test(arguments: [
        (TypePairing.didone, "voice Bodoni Moda, number Bodoni Moda, body "),
        (
            .grotesk,
            "voice Mona Sans VF, number Mona Sans VF, body Mona Sans VF, key Mona Sans VF, heading Mona Sans VF, mono Mona Sans Mono VF"
        ),
        (
            .plex,
            "voice IBM Plex Mono, number IBM Plex Mono, body IBM Plex Sans, key IBM Plex Sans, heading IBM Plex Sans, mono IBM Plex Mono"
        ),
    ])
    func theLaunchLineNamesThePairingAndTheFamilyOfEachRole(_ pairing: TypePairing, _ families: String) throws
    {
        let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Fonts")
        try #require(Typography.register(pairing, in: fonts))
        let line = Typography.summary(asked: pairing.name, in: pairing)
        #expect(line.hasPrefix("type pairing \(pairing.name) (asked \(pairing.name)): \(families)"))
        let fallback = Typography.summary(asked: "nope", in: .system)
        #expect(fallback.hasPrefix("type pairing system (asked unknown): voice "))
        #expect(
            Typography.summary(asked: "didone): voice Bodoni Moda\nCiel: forged", in: .system)
                .hasPrefix("type pairing system (asked unknown): voice "))
        #expect(!fallback.contains(families))
    }

    @Test func theDidoneHeroCountUsesTabularFigures() throws {
        let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Fonts")
        try #require(Typography.register(.didone, in: fonts))
        let count = Typography.font(.number, size: 84, in: .didone)
        #expect(count.familyName == "Bodoni Moda")
        let digits = ["0", "1", "4", "7"].map {
            NSAttributedString(string: $0, attributes: [.font: count]).size().width
        }
        #expect(Set(digits.map { ($0 * 100).rounded() }).count == 1)
        #expect(TypePairing.didone.face(.number).features == ["tnum", "lnum"])
    }

    @Test func aVariableFaceSetsItsWidthWeightAndOpticalSize() throws {
        let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Fonts")
        try #require(Typography.register(.grotesk, in: fonts))
        let voice = Typography.font(.voice, size: 36, in: .grotesk)
        let axes = try #require(CTFontCopyVariation(voice as CTFont) as? [NSNumber: NSNumber])
        let value = { (tag: String) in
            axes[NSNumber(value: tag.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })]
        }
        #expect(value("wdth")?.doubleValue == 125)
        #expect(value("wght")?.doubleValue == 300)
        #expect(value("opsz")?.doubleValue == 36)
        #expect(Typography.describe(voice) == "Mona Sans VF 36 pt opsz 36 wdth 125 wght 300")
        try #require(Typography.register(.didone, in: fonts))
        let note = Typography.describe(Typography.font(.voice, size: 15, italic: true, in: .didone))
        #expect(note.hasPrefix("Bodoni Moda italic 15 pt"), "\(note)")
        #expect(!Typography.describe(Typography.font(.voice, size: 15, in: .didone)).contains("italic"))
    }

    @Test func anItalicVoiceDrawsTheItalicMemberOfItsFamilyOrStaysUpright() throws {
        let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Fonts")
        try #require(Typography.register(.plex, in: fonts))
        let plex = Typography.font(.voice, size: 15, italic: true, in: .plex)
        #expect(plex.familyName == "IBM Plex Mono")
        #expect(plex.fontDescriptor.symbolicTraits.contains(.italic), "\(Typography.describe(plex))")
        try #require(Typography.register(.grotesk, in: fonts))
        let grotesk = Typography.font(.voice, size: 15, italic: true, in: .grotesk)
        #expect(grotesk.familyName == "Mona Sans VF")
        #expect(!grotesk.fontDescriptor.symbolicTraits.contains(.italic), "\(Typography.describe(grotesk))")
    }
}
