import AppKit
import Foundation
import Testing

@testable import CielApp

@Suite(.timeLimit(.minutes(1)))
@MainActor
struct TypographyTests {
    static let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Fonts")

    @Test func theTypeSystemRegistersEveryBundledFontFile() throws {
        let bundled = try FileManager.default.contentsOfDirectory(atPath: Self.fonts.path).filter {
            !$0.hasPrefix(".")
        }
        #expect(Set(bundled) == Set(Typography.files + ["LICENSE.txt"]))
        #expect(Set(Typography.register(in: Self.fonts).keys) == Set(TypeFamily.allCases))
    }

    @Test func eachRoleDrawsItsMonaSansFace() {
        Typography.load(fonts: Self.fonts)
        defer { Typography.load(fonts: nil) }
        for role in TypeRole.allCases {
            #expect(Typography.font(role, size: 20).familyName == role.face.family.rawValue, "\(role)")
        }
        #expect(
            Typography.summary
                == "type faces: voice Mona Sans VF, number Mona Sans VF, body Mona Sans VF, key Mona Sans VF, heading Mona Sans VF, mono Mona Sans Mono VF"
        )
        let readout = Typography.font(.mono, size: 12)
        let digits = ["0", "1", "7"].map {
            NSAttributedString(string: $0, attributes: [.font: readout]).size().width
        }
        #expect(Set(digits.map { ($0 * 100).rounded() }).count == 1)
        #expect(Typography.kern(.key, size: 13.5) == 0.02 * 13.5)
        #expect(Typography.kern(.body, size: 14) == 0)
    }

    @Test func theVoiceSetsItsWidthWeightAndOpticalSize() throws {
        Typography.load(fonts: Self.fonts)
        defer { Typography.load(fonts: nil) }
        let voice = Typography.font(.voice, size: 36)
        let axes = try #require(CTFontCopyVariation(voice as CTFont) as? [NSNumber: NSNumber])
        let value = { (tag: String) in
            axes[NSNumber(value: tag.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })]
        }
        #expect(value("wdth")?.doubleValue == 125)
        #expect(value("wght")?.doubleValue == 300)
        #expect(value("opsz")?.doubleValue == 36)
        #expect(Typography.describe(voice) == "Mona Sans VF 36 pt opsz 36 wdth 125 wght 300")
    }

    @Test func fontsThatDidNotLoadFallBackToTheSystemFontAndTheLaunchLineSaysSo() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(Typography.register(in: missing).isEmpty)
        Typography.load(fonts: missing)
        #expect(Typography.font(.voice, size: 20).familyName == NSFont.systemFont(ofSize: 20).familyName)
        #expect(Typography.font(.mono, size: 12).isFixedPitch)
        #expect(!Typography.summary.contains("Mona Sans"))
    }

    @Test func eachRoleDrawsFromTheBundledFileWhenAnotherCopyOfTheFamilyIsInstalled() throws {
        let elsewhere = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let bundledSans = Self.fonts.appendingPathComponent(TypeFamily.sans.file)
        let copy = elsewhere.appendingPathComponent(TypeFamily.sans.file)
        try FileManager.default.copyItem(at: bundledSans, to: copy)
        CTFontManagerUnregisterFontsForURL(bundledSans as CFURL, .process, nil)
        _ = CTFontManagerRegisterFontsForURL(copy as CFURL, .process, nil)
        defer {
            CTFontManagerUnregisterFontsForURL(copy as CFURL, .process, nil)
            try? FileManager.default.removeItem(at: elsewhere)
        }
        Typography.load(fonts: Self.fonts)
        defer { Typography.load(fonts: nil) }
        for role in TypeRole.allCases {
            let bundled = Self.fonts.appendingPathComponent(role.face.family.file).resolvingSymlinksInPath()
                .path
            for weight in [NSFont.Weight.light, .regular, .medium, .semibold] {
                let font = Typography.font(role, size: 20, weight: weight)
                let drawn = (CTFontCopyAttribute(font as CTFont, kCTFontURLAttribute) as? URL)?
                    .resolvingSymlinksInPath().path
                #expect(drawn == bundled, "\(role) \(weight.rawValue)")
            }
        }
    }

    @Test func aMissingMonoFileFallsBackOnlyForTheMonoRole() throws {
        let partial = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        let link = partial.appendingPathComponent(TypeFamily.sans.file)
        defer {
            CTFontManagerUnregisterFontsForURL(link as CFURL, .process, nil)
            try? FileManager.default.removeItem(at: partial)
        }
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: Self.fonts.appendingPathComponent(TypeFamily.sans.file))
        #expect(Set(Typography.register(in: partial).keys) == [.sans])
        Typography.load(fonts: partial)
        defer { Typography.load(fonts: nil) }
        for role in TypeRole.allCases where role != .mono {
            #expect(Typography.font(role, size: 20).familyName == TypeFamily.sans.rawValue, "\(role)")
        }
        let mono = Typography.font(.mono, size: 12)
        #expect(mono.familyName == NSFont.monospacedSystemFont(ofSize: 12, weight: .regular).familyName)
        #expect(mono.isFixedPitch)
        #expect(
            Typography.summary
                == "type faces: voice Mona Sans VF, number Mona Sans VF, body Mona Sans VF, key Mona Sans VF, heading Mona Sans VF, mono \(mono.familyName ?? "none")"
        )
    }
}
