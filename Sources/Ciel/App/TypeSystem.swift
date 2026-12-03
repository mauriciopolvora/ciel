import AppKit
import CoreText

enum TypeRole: CaseIterable {
    case voice
    case number
    case body
    case key
    case heading
    case mono
}

struct TypeFace {
    enum Design { case standard, serif, monospaced }
    var family: String?
    var design = Design.standard
    var weight: NSFont.Weight?
    var tracking: CGFloat = 0
    var scale: CGFloat = 1
    var variable = false
    var width: CGFloat = 100
    var features: [String] = []
}

struct TypePairing {
    let name: String
    let files: [String]
    let faces: [TypeRole: TypeFace]

    static let system = TypePairing(
        name: "system", files: [],
        faces: [
            .voice: TypeFace(design: .serif),
            .number: TypeFace(design: .serif, weight: .light),
            .body: TypeFace(),
            .key: TypeFace(tracking: 0.06),
            .heading: TypeFace(weight: .medium, tracking: 0.07),
            .mono: TypeFace(design: .monospaced),
        ])

    static let didone = TypePairing(
        name: "didone", files: ["BodoniModa[opsz,wght].ttf", "BodoniModa-Italic[opsz,wght].ttf"],
        faces: [
            .voice: TypeFace(family: "Bodoni Moda", variable: true),
            .number: TypeFace(
                family: "Bodoni Moda", weight: .regular, variable: true, features: ["tnum", "lnum"]),
            .mono: TypeFace(features: ["tnum"]),
        ])

    static let grotesk = TypePairing(
        name: "grotesk", files: ["MonaSansVF[wdth,opsz,wght].ttf", "MonaSansMonoVF[wght].ttf"],
        faces: [
            .voice: TypeFace(family: "Mona Sans VF", weight: .light, variable: true, width: 125),
            .number: TypeFace(family: "Mona Sans VF", weight: .light, variable: true, width: 125),
            .body: TypeFace(family: "Mona Sans VF", variable: true),
            .key: TypeFace(family: "Mona Sans VF", tracking: 0.02, variable: true),
            .heading: TypeFace(family: "Mona Sans VF", weight: .medium, tracking: 0.07, variable: true),
            .mono: TypeFace(family: "Mona Sans Mono VF", variable: true, features: ["ss08"]),
        ])

    static let plex = TypePairing(
        name: "plex",
        files: [
            "IBMPlexSans[wdth,wght].ttf", "IBMPlexMono-ExtraLight.ttf", "IBMPlexMono-Light.ttf",
            "IBMPlexMono-Regular.ttf", "IBMPlexMono-Italic.ttf",
        ],
        faces: [
            .voice: TypeFace(family: "IBM Plex Mono", weight: .light, scale: 0.86),
            .number: TypeFace(family: "IBM Plex Mono", weight: .thin, scale: 0.86),
            .body: TypeFace(family: "IBM Plex Sans", variable: true),
            .key: TypeFace(family: "IBM Plex Sans", tracking: 0.02, variable: true),
            .heading: TypeFace(family: "IBM Plex Sans", weight: .medium, tracking: 0.07, variable: true),
            .mono: TypeFace(family: "IBM Plex Mono"),
        ])

    func face(_ role: TypeRole) -> TypeFace { faces[role] ?? Self.system.faces[role] ?? TypeFace() }
}

@MainActor enum Typography {
    static let key = "CielTypePairing"
    static let pairings = [TypePairing.system, .didone, .grotesk, .plex]
    private(set) static var current = TypePairing.system

    @discardableResult
    static func load(defaults: UserDefaults = .standard, fonts: URL? = folder) -> TypePairing {
        let name = defaults.string(forKey: key) ?? TypePairing.system.name
        if let pairing = pairings.first(where: { $0.name == name }), let fonts, register(pairing, in: fonts) {
            current = pairing
        } else {
            current = .system
        }
        NSLog("Ciel: %@", summary(asked: name))
        return current
    }

    static func summary(asked: String, in pairing: TypePairing = current) -> String {
        let roles = TypeRole.allCases.map { "\($0) \(font($0, size: 13, in: pairing).familyName ?? "none")" }
        let known = pairings.contains { $0.name == asked } ? asked : "unknown"
        return "type pairing \(pairing.name) (asked \(known)): " + roles.joined(separator: ", ")
    }

    static func describe(_ font: NSFont) -> String {
        let italic = font.fontDescriptor.symbolicTraits.contains(.italic) ? " italic" : ""
        let variation = CTFontCopyVariation(font as CTFont) as? [NSNumber: NSNumber] ?? [:]
        let axes = variation.map { key, value in
            let tag = String(
                decoding: withUnsafeBytes(of: key.uint32Value.bigEndian) { Array($0) }, as: UTF8.self)
            return " \(tag) \(Int(value.doubleValue.rounded()))"
        }
        return "\(font.familyName ?? "none")\(italic) \(Int(font.pointSize.rounded())) pt"
            + axes.sorted().joined()
    }

    static var folder: URL? { Bundle.main.resourceURL?.appendingPathComponent("Fonts") }

    static func register(_ pairing: TypePairing, in fonts: URL) -> Bool {
        let registered = pairing.files.allSatisfy { file in
            var error: Unmanaged<CFError>?
            let url = fonts.appendingPathComponent(pairing.name).appendingPathComponent(file)
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) { return true }
            let code = error.map { CFErrorGetCode($0.takeRetainedValue()) }
            return code == CTFontManagerError.alreadyRegistered.rawValue
        }
        return registered
            && pairing.faces.values.allSatisfy { face in
                face.family.map { NSFontManager.shared.availableMembers(ofFontFamily: $0) != nil } ?? true
            }
    }

    static func font(
        _ role: TypeRole, size: CGFloat, weight: NSFont.Weight = .regular, italic: Bool = false,
        in pairing: TypePairing = current
    ) -> NSFont {
        let face = pairing.face(role)
        let points = size * face.scale
        let weight = face.weight ?? weight
        guard let family = face.family else {
            return tuned(system(face.design, points: points, weight: weight, italic: italic), face, weight)
        }
        let asks = italic ? [(true, true), (true, false), (false, true)] : [(false, true)]
        let found = asks.lazy.compactMap { slanted, weighted -> NSFont? in
            var traits: [NSFontDescriptor.TraitKey: Any] = [
                .symbolic: slanted ? NSFontDescriptor.SymbolicTraits.italic.rawValue : 0
            ]
            if weighted { traits[.weight] = weight.rawValue }
            let descriptor = NSFontDescriptor(fontAttributes: [.family: family, .traits: traits])
            guard let font = NSFont(descriptor: descriptor, size: points), font.familyName == family,
                !slanted || font.fontDescriptor.symbolicTraits.contains(.italic)
            else { return nil }
            return font
        }.first
        guard let found else {
            return Self.font(role, size: size, weight: weight, italic: italic, in: .system)
        }
        return tuned(found, face, weight)
    }

    private static func system(
        _ design: TypeFace.Design, points: CGFloat, weight: NSFont.Weight, italic: Bool
    ) -> NSFont {
        let base = NSFont.systemFont(ofSize: points, weight: weight).fontDescriptor
        var descriptor =
            switch design {
            case .standard: base
            case .serif: base.withDesign(.serif) ?? base
            case .monospaced: base.withDesign(.monospaced) ?? base
            }
        if italic { descriptor = descriptor.withSymbolicTraits(.italic) }
        return NSFont(descriptor: descriptor, size: points) ?? .systemFont(ofSize: points, weight: weight)
    }

    private static func tuned(_ font: NSFont, _ face: TypeFace, _ weight: NSFont.Weight) -> NSFont {
        var attributes: [String: Any] = [:]
        if face.variable {
            attributes[kCTFontVariationAttribute as String] = [
                axis("wght"): wght(weight), axis("opsz"): font.pointSize, axis("wdth"): face.width,
            ]
        }
        if !face.features.isEmpty {
            attributes[kCTFontFeatureSettingsAttribute as String] = face.features.map {
                [kCTFontOpenTypeFeatureTag as String: $0, kCTFontOpenTypeFeatureValue as String: 1]
            }
        }
        guard !attributes.isEmpty else { return font }
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        return CTFontCreateCopyWithAttributes(font as CTFont, font.pointSize, nil, descriptor) as NSFont
    }

    private static func axis(_ tag: String) -> NSNumber {
        NSNumber(value: tag.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
    }

    private static func wght(_ weight: NSFont.Weight) -> CGFloat {
        let stops: [(NSFont.Weight, CGFloat)] = [
            (.ultraLight, 100), (.thin, 200), (.light, 300), (.regular, 400), (.medium, 500),
            (.semibold, 600), (.bold, 700), (.heavy, 800), (.black, 900),
        ]
        let nearest = stops.min {
            abs($0.0.rawValue - weight.rawValue) < abs($1.0.rawValue - weight.rawValue)
        }
        return nearest?.1 ?? 400
    }

    static func kern(_ role: TypeRole, size: CGFloat, in pairing: TypePairing = current) -> CGFloat {
        pairing.face(role).tracking * size * pairing.face(role).scale
    }

    static func attributes(
        _ role: TypeRole, size: CGFloat, weight: NSFont.Weight = .regular, italic: Bool = false,
        color: NSColor
    ) -> [NSAttributedString.Key: Any] {
        [
            .font: font(role, size: size, weight: weight, italic: italic),
            .kern: kern(role, size: size), .foregroundColor: color,
        ]
    }
}
