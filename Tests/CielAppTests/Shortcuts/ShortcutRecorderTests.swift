import AppKit
import Carbon
import Testing

@testable import CielApp

@MainActor @Suite("Shortcut recorder")
struct ShortcutRecorderTests {
    private func keyDown(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
            keyCode: UInt16(keyCode))
        return try #require(event)
    }

    /// Returns each value that the recorder saved. Nil is a cleared shortcut.
    private func record(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws -> [Shortcut?] {
        var recorded: [Shortcut?] = []
        let recorder = ShortcutRecorder(shortcut: .launcher, onRecord: { recorded.append($0) })
        recorder.start()
        recorder.keyDown(with: try keyDown(keyCode, flags))
        #expect(!recorder.recording)
        return recorded
    }

    @Test(arguments: [kVK_Delete, kVK_Escape])
    func deleteAndEscapeWithAModifierAreShortcuts(keyCode: Int) throws {
        let code = UInt32(keyCode)
        #expect(
            try record(keyCode, [.control, .option])
                == [Shortcut(keyCode: code, modifiers: UInt32(controlKey | optionKey))])
        #expect(try record(keyCode, .command) == [Shortcut(keyCode: code, modifiers: UInt32(cmdKey))])
    }

    @Test(arguments: [[], .shift, .capsLock] as [NSEvent.ModifierFlags])
    func deleteClearsAndEscapeCancels(flags: NSEvent.ModifierFlags) throws {
        #expect(try record(kVK_Delete, flags) == [nil])
        #expect(try record(kVK_Escape, flags).isEmpty)
    }
}

@MainActor @Suite("Key names")
struct KeyNameTests {
    @Test func functionKeysShowTheirNumber() {
        let keys = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
            kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]
        #expect(keys.map { Shortcut.keyName(UInt32($0)) } == (1...20).map { "F\($0)" })
    }

    @Test(arguments: [
        (kVK_Home, "↖"), (kVK_End, "↘"), (kVK_PageUp, "⇞"), (kVK_PageDown, "⇟"), (kVK_ForwardDelete, "⌦"),
    ])
    func navigationKeysShowTheirMenuSymbol(keyCode: Int, name: String) {
        #expect(Shortcut.keyName(UInt32(keyCode)) == name)
    }

    @Test func noKeyShowsAsAControlCharacter() {
        for code in UInt32(0)..<128 {
            let name = Shortcut.keyName(code)
            #expect(!name.isEmpty)
            #expect(
                !name.unicodeScalars.contains { $0.properties.generalCategory == .control }, "key \(code)")
        }
    }
}
