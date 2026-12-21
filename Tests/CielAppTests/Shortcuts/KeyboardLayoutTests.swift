import Carbon
import Testing

@testable import CielApp

@MainActor
struct KeyboardLayoutTests {
    @Test(arguments: [
        ("US", kVK_ANSI_V), ("French", kVK_ANSI_V), ("Dvorak", kVK_ANSI_Period),
        ("DVORAK-QWERTYCMD", kVK_ANSI_V), ("Russian", kVK_ANSI_V),
    ])
    func commandVUsesTheKeyThatTypesVWithCommandDown(name: String, key: Int) throws {
        let layout = try layout(name)
        #expect(layout.keyCode(typing: "v", holding: cmdKey) == CGKeyCode(key))
    }

    @Test func aCharacterThatNoKeyTypesHasNoKeyCode() throws {
        #expect(try layout("US").keyCode(typing: "м", holding: cmdKey) == nil)
    }

    @Test(arguments: [("US", "v"), ("Dvorak", "k"), ("Russian", "м")])
    func aKeyNamesTheCharacterOfItsLayout(name: String, character: String) throws {
        #expect(try layout(name).character(UInt32(kVK_ANSI_V)) == character)
    }

    private func layout(_ name: String) throws -> KeyboardLayout {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.\(name)"] as CFDictionary
        let sources = try #require(
            TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])
        let source = try #require(sources.first)
        return try #require(KeyboardLayout(source))
    }
}
