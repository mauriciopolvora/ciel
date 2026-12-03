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
        case .mono: TypeFace(family: "Mona Sans Mono VF", features: ["ss08"])
        }
    }
}

struct TypeFace {
    var family = "Mona Sans VF"
    var weight: NSFont.Weight?
    var tracking: CGFloat = 0
    var width: CGFloat = 100
    var features: [String] = []
}

@MainActor enum Typography {
    static let files = ["MonaSansVF[wdth,opsz,wght].ttf", "MonaSansMonoVF[wght].ttf"]
    private static var registered = false

    static func load(fonts: URL? = folder) {
        registered = fonts.map(register) ?? false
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

    static func register(in fonts: URL) -> Bool {
        files.allSatisfy { file in
            var error: Unmanaged<CFError>?
            let url = fonts.appendingPathComponent(file)
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) { return true }
            let code = error.map { CFErrorGetCode($0.takeRetainedValue()) }
            return code == CTFontManagerError.alreadyRegistered.rawValue
        }
    }

    static func font(_ role: TypeRole, size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let face = role.face
        let weight = face.weight ?? weight
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: face.family, .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue],
        ])
        guard registered, let font = NSFont(descriptor: descriptor, size: size),
            font.familyName == face.family
        else {
            return role == .mono
                ? .monospacedSystemFont(ofSize: size, weight: weight)
                : .systemFont(ofSize: size, weight: weight)
        }
        var attributes: [String: Any] = [
            kCTFontVariationAttribute as String: [
                axis("wght"): wght(weight), axis("opsz"): size, axis("wdth"): face.width,
            ]
        ]
        if !face.features.isEmpty {
            attributes[kCTFontFeatureSettingsAttribute as String] = face.features.map {
                [kCTFontOpenTypeFeatureTag as String: $0, kCTFontOpenTypeFeatureValue as String: 1]
            }
        }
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
