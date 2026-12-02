import AppKit
import Carbon
import CielCore
import Foundation
import Testing

@testable import CielApp

@MainActor @Suite
struct HotKeysTests {
    private let f13 = Shortcut(keyCode: UInt32(kVK_F13), modifiers: UInt32(controlKey))
    private let f14 = Shortcut(keyCode: UInt32(kVK_F14), modifiers: UInt32(controlKey))

    @Test(arguments: HotKeyCommand.allCases)
    func anUpdatedShortcutIsLiveAndSaved(command: HotKeyCommand) throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) }, onChange: {})
            try hotKeys.update(command, to: f13)
            registrar.press(f13)
            #expect(pressed == [command])
            let reloaded = HotKeys(
                defaults: defaults, registrar: FakeHotKeyRegistrar(), onPress: { _ in }, onChange: {})
            #expect(reloaded.shortcut(for: command) == f13)
        }
    }

    @Test func aRejectedShortcutKeepsThePreviousOneLive() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) }, onChange: {})
            try hotKeys.update(.window(.maximize), to: f13)
            let saved = defaults.data(forKey: "shortcuts")
            registrar.refused = [f14]
            #expect(throws: HotKeyError.unavailable) { try hotKeys.update(.window(.maximize), to: f14) }
            registrar.press(f13)
            #expect(pressed == [.window(.maximize)])
            #expect(hotKeys.shortcut(for: .window(.maximize)) == f13)
            #expect(defaults.data(forKey: "shortcuts") == saved)
        }
    }

    @Test func theLauncherShortcutCannotBeCleared() {
        withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) }, onChange: {})
            #expect(throws: HotKeyError.required) { try hotKeys.update(.launcher, to: nil) }
            registrar.press(Shortcut.launcher)
            #expect(pressed == [.launcher])
        }
    }

    @Test func aClearedShortcutStopsFiring() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) }, onChange: {})
            try hotKeys.update(.window(.center), to: f13)
            try hotKeys.update(.window(.center), to: nil)
            registrar.press(f13)
            #expect(pressed.isEmpty)
            #expect(hotKeys.shortcut(for: .window(.center)) == nil)
        }
    }

    @Test func whileRecordingAPressGoesToTheRecorder() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            var recorded: [Shortcut] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) }, onChange: {})
            try hotKeys.update(.window(.leftHalf), to: f13)
            hotKeys.recordingHandler = { recorded.append($0) }
            registrar.press(f13)
            #expect(recorded == [f13])
            #expect(pressed.isEmpty)
        }
    }

    @Test func aReleaseReachesTheReleaseHandlerEvenWhileRecording() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            var released: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) },
                onRelease: { released.append($0) }, onChange: {})
            try hotKeys.update(.dictation, to: f13)
            registrar.press(f13)
            registrar.release(f13)
            #expect(pressed == [.dictation])
            #expect(released == [.dictation])
            registrar.press(f13)
            hotKeys.recordingHandler = { _ in }
            registrar.release(f13)
            #expect(pressed == [.dictation, .dictation])
            #expect(released == [.dictation, .dictation])
        }
    }

    @Test func aClaimedPressAndItsReleaseSkipTheCommand() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            var released: [HotKeyCommand] = []
            var claimed: [Shortcut] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) },
                onRelease: { released.append($0) }, onChange: {})
            try hotKeys.update(.window(.leftHalf), to: f13)
            hotKeys.claim = { shortcut in
                claimed.append(shortcut)
                return true
            }
            registrar.press(f13)
            registrar.release(f13)
            #expect(claimed == [f13])
            #expect(pressed.isEmpty && released.isEmpty)
            hotKeys.claim = { _ in false }
            registrar.press(f13)
            registrar.release(f13)
            #expect(pressed == [.window(.leftHalf)])
            #expect(released == [.window(.leftHalf)])
        }
    }

    @Test(arguments: [Shortcut?.none, Shortcut(keyCode: UInt32(kVK_F14), modifiers: UInt32(controlKey))])
    func aClaimEndsWhenItsShortcutChangesBeforeTheRelease(to replacement: Shortcut?) throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            var released: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) },
                onRelease: { released.append($0) }, onChange: {})
            try hotKeys.update(.dictation, to: f13)
            hotKeys.claim = { _ in true }
            registrar.press(f13)
            try hotKeys.update(.dictation, to: replacement)
            hotKeys.claim = { _ in false }
            let next = replacement ?? f13
            if replacement == nil { try hotKeys.update(.dictation, to: f13) }
            registrar.press(next)
            registrar.release(next)
            #expect(pressed == [.dictation])
            #expect(released == [.dictation])
        }
    }

    @Test func aCancelReachesTheCancelHandler() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var cancelled: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { _ in },
                onCancel: { cancelled.append($0) }, onChange: {})
            try hotKeys.update(.dictation, to: .modifier(.rightCommand))
            cancelled = []
            registrar.press(.modifier(.rightCommand))
            registrar.cancel(.modifier(.rightCommand))
            #expect(cancelled == [.dictation])
        }
    }

    @Test(arguments: [Shortcut?.none, .modifier(.rightOption)])
    func changingAShortcutCancelsItsGesture(to replacement: Shortcut?) throws {
        try withEmptyDefaults { defaults in
            var cancelled: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: FakeHotKeyRegistrar(), onPress: { _ in },
                onCancel: { cancelled.append($0) }, onChange: {})
            try hotKeys.update(.dictation, to: .modifier(.rightCommand))
            cancelled = []
            try hotKeys.update(.dictation, to: replacement)
            #expect(cancelled == [.dictation])
        }
    }

    @Test func whileRecordingASingleKeyIsLeftToTheRecorder() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            var recorded: [Shortcut] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) }, onChange: {})
            try hotKeys.update(.dictation, to: .modifier(.rightOption))
            hotKeys.recordingHandler = { recorded.append($0) }
            registrar.press(.modifier(.rightOption))
            #expect(recorded.isEmpty)
            #expect(pressed.isEmpty)
        }
    }

    @Test func aSavedShortcutGoesLiveOnceItCanRegister() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            try HotKeys(defaults: defaults, registrar: registrar, onPress: { _ in }, onChange: {})
                .update(.dictation, to: .modifier(.function))
            registrar.refused = [.modifier(.function)]
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) }, onChange: {})
            #expect(!hotKeys.isLive(.dictation))
            #expect(hotKeys.shortcut(for: .dictation) == .modifier(.function))
            registrar.refused = []
            hotKeys.retryUnregistered()
            registrar.press(.modifier(.function))
            #expect(pressed == [.dictation])
        }
    }

    @Test func turningOnSpeechSavesRightCommandToWaitForAccess() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            registrar.refused = [.modifier(.rightCommand)]
            registrar.refusal = .needsAccess
            var pressed: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) }, onChange: {})
            try hotKeys.assignIfUnset(.dictation, to: .modifier(.rightCommand))
            #expect(hotKeys.shortcut(for: .dictation) == .modifier(.rightCommand))
            #expect(!hotKeys.isLive(.dictation))
            let reloaded = HotKeys(defaults: defaults, registrar: registrar, onPress: { _ in }, onChange: {})
            #expect(reloaded.shortcut(for: .dictation) == .modifier(.rightCommand))
            registrar.refused = []
            hotKeys.retryUnregistered()
            registrar.press(.modifier(.rightCommand))
            #expect(pressed == [.dictation])
        }
    }

    @Test func theDefaultDictationKeyNeverReplacesOrDuplicatesAShortcut() throws {
        try withEmptyDefaults { defaults in
            let hotKeys = HotKeys(
                defaults: defaults, registrar: FakeHotKeyRegistrar(), onPress: { _ in }, onChange: {})
            try hotKeys.update(.window(.center), to: .modifier(.rightCommand))
            try hotKeys.assignIfUnset(.dictation, to: .modifier(.rightCommand))
            #expect(hotKeys.shortcut(for: .dictation) == nil)
            try hotKeys.update(.window(.center), to: nil)
            try hotKeys.update(.dictation, to: .modifier(.rightOption))
            try hotKeys.assignIfUnset(.dictation, to: .modifier(.rightCommand))
            #expect(hotKeys.shortcut(for: .dictation) == .modifier(.rightOption))
        }
    }

    @Test func dictationHasNoDefaultShortcut() {
        withEmptyDefaults { defaults in
            let hotKeys = HotKeys(
                defaults: defaults, registrar: FakeHotKeyRegistrar(), onPress: { _ in }, onChange: {})
            #expect(hotKeys.shortcut(for: .dictation) == nil)
        }
    }

    @Test func releasingHotKeysUnregistersEveryShortcut() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var hotKeys: HotKeys? = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { _ in }, onChange: {})
            try hotKeys?.update(.window(.maximize), to: f13)
            #expect(registrar.liveShortcuts.count == 2)
            hotKeys = nil
            #expect(registrar.liveShortcuts.isEmpty)
        }
    }

    @Test func aShortcutThatAnotherCommandUsesIsRefused() throws {
        try withEmptyDefaults { defaults in
            let registrar = FakeHotKeyRegistrar()
            var pressed: [HotKeyCommand] = []
            let hotKeys = HotKeys(
                defaults: defaults, registrar: registrar, onPress: { pressed.append($0) }, onChange: {})
            try hotKeys.update(.window(.maximize), to: f13)
            let saved = defaults.data(forKey: "shortcuts")
            #expect(throws: HotKeyError.duplicate) { try hotKeys.update(.window(.center), to: f13) }
            registrar.press(f13)
            #expect(pressed == [.window(.maximize)])
            #expect(hotKeys.shortcut(for: .window(.center)) == nil)
            #expect(defaults.data(forKey: "shortcuts") == saved)
        }
    }

    private nonisolated static let recordedKeyPresses: [(NSEvent.ModifierFlags, Int, Int)] = [
        ([.control, .option], kVK_Space, controlKey | optionKey),
        ([.command, .shift], kVK_ANSI_A, cmdKey | shiftKey),
        ([.command], kVK_ANSI_A, cmdKey),
        ([.option], kVK_ANSI_A, optionKey),
        ([.control, .capsLock, .function], kVK_F13, controlKey),
    ]

    @Test(arguments: recordedKeyPresses)
    func aKeyPressWithCommandControlOrOptionRecordsItsKeyAndModifiers(
        flags: NSEvent.ModifierFlags, keyCode: Int, modifiers: Int
    ) throws {
        let expected = Shortcut(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers))
        #expect(Shortcut.from(try keyDown(keyCode, flags)) == expected)
    }

    @Test(arguments: [[], [.shift], [.shift, .capsLock]] as [NSEvent.ModifierFlags])
    func aKeyPressWithoutCommandControlOrOptionRecordsNothing(flags: NSEvent.ModifierFlags) throws {
        #expect(Shortcut.from(try keyDown(kVK_ANSI_A, flags)) == nil)
    }

    private func keyDown(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
            keyCode: UInt16(keyCode))
        return try #require(event)
    }
}

@MainActor final class FakeHotKeyRegistrar: HotKeyRegistrar {
    var refused: [Shortcut] = []
    var refusal = HotKeyError.unavailable
    private var live: [Int: (shortcut: Shortcut, handler: @MainActor (HotKeyEvent) -> Void)] = [:]
    private var nextID = 0

    var liveShortcuts: [Shortcut] { live.values.map(\.shortcut) }

    func register(_ shortcut: Shortcut, handler: @escaping @MainActor (HotKeyEvent) -> Void) throws -> Cleanup
    {
        if refused.contains(shortcut) { throw refusal }
        let id = nextID
        nextID += 1
        live[id] = (shortcut, handler)
        return Cleanup { [weak self] in MainActor.assumeIsolated { _ = self?.live.removeValue(forKey: id) } }
    }

    func press(_ shortcut: Shortcut) { send(.pressed, to: shortcut) }

    func release(_ shortcut: Shortcut) { send(.released, to: shortcut) }

    func cancel(_ shortcut: Shortcut) { send(.cancelled, to: shortcut) }

    private func send(_ event: HotKeyEvent, to shortcut: Shortcut) {
        for registration in live.values where registration.shortcut == shortcut {
            registration.handler(event)
        }
    }
}

func withEmptyDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let suite = "ciel.saved-data.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(defaults)
}
