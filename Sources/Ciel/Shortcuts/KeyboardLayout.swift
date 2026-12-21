import Carbon

struct KeyboardLayout {
    private let data: CFData

    static var current: KeyboardLayout? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return KeyboardLayout(source)
    }

    init?(_ source: TISInputSource) {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
    }

    func character(_ code: UInt32, holding modifiers: Int = 0) -> String? {
        let layout = UnsafeRawPointer(CFDataGetBytePtr(data)).assumingMemoryBound(to: UCKeyboardLayout.self)
        var dead: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(
            layout, UInt16(code), UInt16(kUCKeyActionDisplay), UInt32(modifiers >> 8), UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }

    // WARNING: a layout can type other characters while Command is down. Dvorak - QWERTY ⌘ goes back to QWERTY, and Russian types Latin letters.
    func keyCode(typing character: String, holding modifiers: Int) -> CGKeyCode? {
        (0..<128).first { self.character($0, holding: modifiers) == character }.map { CGKeyCode($0) }
    }
}
