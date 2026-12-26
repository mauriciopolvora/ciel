import AppKit
import Carbon
import CielCore
import Testing

@testable import CielApp

@MainActor @Suite("Launcher Command keys")
struct LauncherCommandKeysTests {
    private func press(_ typed: String, plain: String, key: Int, in panel: LauncherPanel) throws -> Bool {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
            context: nil, characters: typed, charactersIgnoringModifiers: plain, isARepeat: false,
            keyCode: UInt16(key))
        return panel.performKeyEquivalent(with: try #require(event))
    }

    @Test(arguments: [
        ["1", "2", "3", "4", "5", "6", "7", "8", "9"], ["&", "é", "\"", "'", "(", "§", "è", "!", "ç"],
    ])
    func commandAndAKeyOfTheNumberRowRunsItsRow(typed: [String]) throws {
        let keys = [
            kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8,
            kVK_ANSI_9,
        ]
        let panel = LauncherPanel()
        var ran: [String] = []
        panel.launcher.onExecute = { entry, _ in ran.append(entry.id) }
        panel.launcher.update(
            entries: keys.indices.map {
                SearchEntry(
                    id: "note\($0)", title: "Note \($0)", subtitle: "Applications", kind: .application)
            }, usage: Usage())
        panel.launcher.searchField.stringValue = "note"
        panel.launcher.updateResults()
        for (character, key) in zip(typed, keys) {
            #expect(try press(character, plain: character, key: key, in: panel), "\(character)")
        }
        #expect(ran.count == 9)
        #expect(ran == panel.launcher.results.map(\.id))
    }

    @Test(
        arguments: [
            ("9", kVK_ANSI_Keypad9, false, 8), ("1", kVK_ANSI_1, true, 0), ("!", kVK_ANSI_1, true, nil),
            ("0", kVK_ANSI_0, false, nil), ("0", kVK_ANSI_Keypad0, false, nil), ("b", kVK_ANSI_B, false, nil),
        ] as [(String, Int, Bool, Int?)])
    func aKeyMapsToARowByItsDigitOrItsPosition(typed: String, key: Int, shift: Bool, row: Int?) {
        #expect(LauncherPanel.row(typing: typed, key: key, shift: shift) == row)
    }

    @Test(arguments: ["a", "ф"])
    func commandASelectsTheQuery(plain: String) throws {
        let panel = LauncherPanel()
        panel.launcher.searchField.stringValue = "safari"
        panel.makeFirstResponder(panel.launcher.searchField)
        let editor = try #require(panel.firstResponder as? NSTextView)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(try press("a", plain: plain, key: kVK_ANSI_A, in: panel))
        #expect(editor.selectedRange().length == 6)
    }

    @Test(
        arguments: [
            ("US", "v", "v", .command, "v"), ("Russian", "v", "м", .command, "v"),
            ("Dvorak - QWERTY ⌘", "v", "k", .command, "v"), ("Dvorak - QWERTY ⌘", "b", "x", .command, "b"),
            ("US with Option", "√", "v", [.command, .option], "v"),
            ("US with Shift", "v", "V", [.command, .shift], "V"),
        ] as [(String, String, String, NSEvent.ModifierFlags, String)])
    func aCommandKeyMeansWhatItsLayoutTypesWithCommandDown(
        layout: String, typed: String, plain: String, flags: NSEvent.ModifierFlags, expected: String
    ) {
        #expect(
            LauncherPanel.commandCharacter(typed: typed, plain: plain, flags: flags) == expected, "\(layout)")
    }
}
