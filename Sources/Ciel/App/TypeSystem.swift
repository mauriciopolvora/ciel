import AppKit
import CoreText

enum TypeRole: CaseIterable {
    case voice
    case number
    case body
    case key
    case heading
    case mono

    var face: TypeFace {
        switch self {
        case .voice, .number: TypeFace(weight: .light, width: 125)
        case .body: TypeFace()
        case .key: TypeFace(tracking: 0.02)
        case .heading: TypeFace(weight: .medium, tracking: 0.07)
        case .mono: TypeFace(family: .mono)
        }
    }
}

enum TypeFamily: String, CaseIterable {
    case sans = "Mona Sans VF"
    case mono = "Mona Sans Mono VF"

    var file: String {
        switch self {
        case .sans: "MonaSansVF[wdth,opsz,wght].ttf"
        case .mono: "MonaSansMonoVF[wght].ttf"
        }
    }
}

struct TypeFace {
    var family = TypeFamily.sans
    var weight: NSFont.Weight?
    var tracking: CGFloat = 0
    var width: CGFloat = 100
}

@MainActor enum Typography {
    static let files = TypeFamily.allCases.map(\.file)
    private static var registered: Set<TypeFamily> = []

    static func load(fonts: URL? = folder) {
        registered = fonts.map { register(in: $0) } ?? []
        NSLog("Ciel: %@", summary)
    }

    static var summary: String {
        "type faces: "
            + TypeRole.allCases.map { "\($0) \(font($0, size: 13).familyName ?? "none")" }
            .joined(separator: ", ")
    }

    static func describe(_ font: NSFont) -> String {
        let variation = CTFontCopyVariation(font as CTFont) as? [NSNumber: NSNumber] ?? [:]
        let axes = variation.map { key, value in
            let tag = String(
                decoding: withUnsafeBytes(of: key.uint32Value.bigEndian) { Array($0) }, as: UTF8.self)
            return " \(tag) \(Int(value.doubleValue.rounded()))"
        }
        return "\(font.familyName ?? "none") \(Int(font.pointSize.rounded())) pt" + axes.sorted().joined()
    }

    static var folder: URL? { Bundle.main.resourceURL?.appendingPathComponent("Fonts") }

    static func register(
        in fonts: URL, resolve: (TypeFamily) -> String? = Typography.file(of:)
    ) -> Set<TypeFamily> {
        Set(
            TypeFamily.allCases.filter { family in
                var error: Unmanaged<CFError>?
                let url = fonts.appendingPathComponent(family.file)
                let added = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
                let code = error.map { CFErrorGetCode($0.takeRetainedValue()) }
                guard
                    added || code == CTFontManagerError.alreadyRegistered.rawValue
                        || code == CTFontManagerError.duplicatedName.rawValue
                else { return false }
                return resolve(family) == url.resolvingSymlinksInPath().path
            })
    }

    nonisolated static func file(of family: TypeFamily) -> String? {
        let descriptor = CTFontDescriptorCreateWithAttributes(
            [kCTFontFamilyNameAttribute as String: family.rawValue] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, 13, nil)
        return (CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL)?.resolvingSymlinksInPath().path
    }

    static func font(_ role: TypeRole, size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let face = role.face
        let weight = face.weight ?? weight
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: face.family.rawValue, .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue],
        ])
        guard registered.contains(face.family), let font = NSFont(descriptor: descriptor, size: size),
            font.familyName == face.family.rawValue
        else {
            return role == .mono
                ? .monospacedSystemFont(ofSize: size, weight: weight)
                : .systemFont(ofSize: size, weight: weight)
        }
        let attributes: [String: Any] = [
            kCTFontVariationAttribute as String: [
                axis("wght"): wght(weight), axis("opsz"): size, axis("wdth"): face.width,
            ]
        ]
        let tuned = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        return CTFontCreateCopyWithAttributes(font as CTFont, size, nil, tuned) as NSFont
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

    static func kern(_ role: TypeRole, size: CGFloat) -> CGFloat { role.face.tracking * size }

    static func attributes(_ role: TypeRole, size: CGFloat, color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: font(role, size: size), .kern: kern(role, size: size), .foregroundColor: color]
    }
}
