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

    func face(_ role: TypeRole) -> TypeFace { faces[role] ?? Self.system.faces[role] ?? TypeFace() }
}

@MainActor enum Typography {
    static let key = "CielTypePairing"
    static let pairings = [TypePairing.system]
    private(set) static var current = TypePairing.system

    @discardableResult
    static func load(defaults: UserDefaults = .standard, fonts: URL? = folder) -> TypePairing {
        let name = defaults.string(forKey: key) ?? TypePairing.system.name
        guard let pairing = pairings.first(where: { $0.name == name }), let fonts,
            register(pairing, in: fonts)
        else {
            current = .system
            return current
        }
        current = pairing
        return current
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
        if let family = face.family {
            var descriptor = NSFontDescriptor(fontAttributes: [
                .family: family, .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue],
            ])
            if italic { descriptor = descriptor.withSymbolicTraits(.italic) }
            if let font = NSFont(descriptor: descriptor, size: points), font.familyName == family {
                return font
            }
            return Self.font(role, size: size, weight: weight, italic: italic, in: .system)
        }
        let base = NSFont.systemFont(ofSize: points, weight: weight).fontDescriptor
        var descriptor =
            switch face.design {
            case .standard: base
            case .serif: base.withDesign(.serif) ?? base
            case .monospaced: base.withDesign(.monospaced) ?? base
            }
        if italic { descriptor = descriptor.withSymbolicTraits(.italic) }
        return NSFont(descriptor: descriptor, size: points) ?? .systemFont(ofSize: points, weight: weight)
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
