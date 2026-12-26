import AppKit
import Carbon
import CielCore
import os

private let logger = Logger(subsystem: AppIdentity.bundleIdentifier, category: "HotKeys")

struct Shortcut: Codable, Equatable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32
    var modifierKey: ModifierKey? { modifiers == 0 ? ModifierKey(rawValue: keyCode) : nil }
    var display: String {
        if let modifierKey { return modifierKey.display }
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + Self.keyName(keyCode)
    }
    static let launcher = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))
    static func modifier(_ key: ModifierKey) -> Shortcut { Shortcut(keyCode: key.rawValue, modifiers: 0) }
    static func from(_ event: NSEvent) -> Shortcut? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) || flags.contains(.control) || flags.contains(.option) else {
            return nil
        }
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        return Shortcut(keyCode: UInt32(event.keyCode), modifiers: mods)
    }
    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
        kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    static func keyName(_ code: UInt32) -> String {
        let special: [UInt32: String] = [
            49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
            115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 117: "⌦",
        ]
        if let name = special[code] { return name }
        if let index = functionKeys.firstIndex(of: Int(code)) { return "F\(index + 1)" }
        if let character = KeyboardLayout.current?.character(code),
            !character.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        {
            return character.uppercased()
        }
        return "Key \(code)"
    }
}

enum HotKeyCommand: Hashable, Sendable {
    case launcher
    case window(WindowAction)
    case dictation

    static var allCases: [HotKeyCommand] {
        [.launcher] + WindowAction.allCases.map(Self.window) + [.dictation]
    }

    var storageKey: String {
        switch self {
        case .launcher: "launcher"
        case .window(let action): action.id
        case .dictation: "dictation"
        }
    }
}

@MainActor protocol HotKeyRegistrar {
    func register(_ shortcut: Shortcut, handler: @escaping @MainActor (HotKeyEvent) -> Void) throws -> Cleanup
}

@MainActor final class HotKeys {
    var recordingHandler: ((Shortcut) -> Void)?
    var claim: ((Shortcut) -> Bool)?
    private(set) var registrationErrors: [String] = []
    private var shortcuts: [String: Shortcut] = [:]
    private var registrations: [HotKeyCommand: Cleanup] = [:]
    private let defaults: SettingsStore
    private let registrar: any HotKeyRegistrar
    private let onPress: (HotKeyCommand) -> Void
    private let onRelease: (HotKeyCommand) -> Void
    private let onCancel: (HotKeyCommand) -> Void
    private let onChange: () -> Void

    init(
        defaults: SettingsStore = SettingsStore(), registrar: any HotKeyRegistrar,
        onPress: @escaping (HotKeyCommand) -> Void, onRelease: @escaping (HotKeyCommand) -> Void = { _ in },
        onCancel: @escaping (HotKeyCommand) -> Void = { _ in }, onChange: @escaping () -> Void
    ) {
        self.defaults = defaults
        self.registrar = registrar
        self.onPress = onPress
        self.onRelease = onRelease
        self.onCancel = onCancel
        self.onChange = onChange
        if let data = defaults.data(forKey: .shortcuts),
            let saved = try? JSONDecoder().decode([String: Shortcut].self, from: data)
        {
            shortcuts = saved
        }
        if shortcuts[HotKeyCommand.launcher.storageKey] == nil {
            shortcuts[HotKeyCommand.launcher.storageKey] = .launcher
        }
        for command in HotKeyCommand.allCases {
            guard let shortcut = shortcuts[command.storageKey] else { continue }
            do { try register(command, shortcut) } catch {
                registrationErrors.append("\(command.storageKey): \(error.localizedDescription)")
            }
        }
    }

    func shortcut(for command: HotKeyCommand) -> Shortcut? { shortcuts[command.storageKey] }

    func isLive(_ command: HotKeyCommand) -> Bool { registrations[command] != nil }

    func retryUnregistered() {
        for command in HotKeyCommand.allCases where registrations[command] == nil {
            guard let shortcut = shortcuts[command.storageKey] else { continue }
            logger.log("Retrying \(command.storageKey, privacy: .public)")
            try? register(command, shortcut)
        }
    }

    func assignIfUnset(_ command: HotKeyCommand, to shortcut: Shortcut) throws {
        guard shortcuts[command.storageKey] == nil, !shortcuts.values.contains(shortcut) else { return }
        do { try register(command, shortcut) } catch HotKeyError.needsAccess {}
        shortcuts[command.storageKey] = shortcut
        try save()
        onChange()
    }

    func update(_ command: HotKeyCommand, to shortcut: Shortcut?) throws {
        if let shortcut {
            if shortcuts.contains(where: { $0.key != command.storageKey && $0.value == shortcut }) {
                throw HotKeyError.duplicate
            }
            if shortcut == shortcuts[command.storageKey], registrations[command] != nil { return }
            try register(command, shortcut)
        } else {
            guard command != .launcher else { throw HotKeyError.required }
            registrations[command] = nil
        }
        shortcuts[command.storageKey] = shortcut
        try save()
        onCancel(command)
        onChange()
    }

    private func save() throws {
        defaults.set(try JSONEncoder().encode(shortcuts), forKey: .shortcuts)
    }

    private func register(_ command: HotKeyCommand, _ shortcut: Shortcut) throws {
        let press = RegistrationPress()
        do {
            registrations[command] = try registrar.register(shortcut) { [weak self] event in
                self?.handle(command, event, press)
            }
            logger.log(
                "Registered \(command.storageKey, privacy: .public) as \(shortcut.display, privacy: .public)")
        } catch {
            logger.error(
                "Could not register \(command.storageKey, privacy: .public) as \(shortcut.display, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            throw error
        }
    }

    private func handle(_ command: HotKeyCommand, _ event: HotKeyEvent, _ press: RegistrationPress) {
        logger.log("\(command.storageKey, privacy: .public) \(String(describing: event), privacy: .public)")
        let shortcut = shortcuts[command.storageKey]
        switch event {
        case .released:
            if press.claimed {
                press.claimed = false
            } else {
                onRelease(command)
            }
        case .cancelled: onCancel(command)
        case .pressed:
            if let recordingHandler {
                if let shortcut, shortcut.modifierKey == nil { recordingHandler(shortcut) }
            } else if let shortcut, claim?(shortcut) == true {
                press.claimed = true
            } else {
                onPress(command)
            }
        }
    }
}

@MainActor private final class RegistrationPress {
    var claimed = false
}

@MainActor final class SystemHotKeyRegistrar: HotKeyRegistrar {
    nonisolated static let signature: OSType = "CIEL".utf8.reduce(0) { $0 << 8 | OSType($1) }
    private var handlers: [UInt32: @MainActor (HotKeyEvent) -> Void] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: Cleanup?

    init() {
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        var handler: EventHandlerRef?
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
                guard status == noErr, identifier.signature == SystemHotKeyRegistrar.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let owner = Unmanaged<SystemHotKeyRegistrar>.fromOpaque(context).takeUnretainedValue()
                let kind: HotKeyEvent =
                    GetEventKind(event) == UInt32(kEventHotKeyReleased) ? .released : .pressed
                // Carbon sends application-target events through the main event loop.
                return MainActor.assumeIsolated {
                    owner.handlers[identifier.id]?(kind)
                    return noErr
                }
            }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if let handler { eventHandler = Cleanup { RemoveEventHandler(handler) } }
    }

    func register(_ shortcut: Shortcut, handler: @escaping @MainActor (HotKeyEvent) -> Void) throws -> Cleanup
    {
        if let key = shortcut.modifierKey {
            guard WindowController.isTrusted else { throw HotKeyError.needsAccess }
            let monitor = ModifierKeyMonitor(key: key, handler: handler)
            return Cleanup { MainActor.assumeIsolated { monitor.stop() } }
        }
        let id = nextID
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { throw HotKeyError.unavailable }
        nextID += 1
        handlers[id] = handler
        return Cleanup {
            UnregisterEventHotKey(ref)
            MainActor.assumeIsolated { self.handlers[id] = nil }
        }
    }
}

/// Global NSEvent key monitors need Accessibility access, and unlike Carbon hot keys they never swallow the key.
@MainActor private final class ModifierKeyMonitor {
    private var gesture: ModifierGesture
    private let handler: @MainActor (HotKeyEvent) -> Void
    private var monitors: [Any] = []
    private var sleep: Cleanup?

    init(key: ModifierKey, handler: @escaping @MainActor (HotKeyEvent) -> Void) {
        gesture = ModifierGesture(key: key)
        self.handler = handler
        let events: NSEvent.EventTypeMask = [
            .flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
        ]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
            },
            NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
                return event
            },
        ].compactMap { $0 }
        sleep = NSWorkspace.shared.notificationCenter.observe(NSWorkspace.willSleepNotification) {
            [weak self] in self?.send(self?.gesture.reset())
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        sleep = nil
    }

    private func handle(_ event: NSEvent) {
        send(
            event.type == .flagsChanged
                ? gesture.flagsChanged(event.modifierFlags.rawValue, othersHeld: Self.othersHeld())
                : gesture.interrupt())
    }

    private func send(_ event: HotKeyEvent?) {
        if let event { handler(event) }
    }

    private static let modifierCodes = Set<CGKeyCode>(54...63)

    private static func othersHeld() -> Bool {
        NSEvent.pressedMouseButtons != 0
            || (CGKeyCode(0)..<128).contains {
                !modifierCodes.contains($0) && CGEventSource.keyState(.combinedSessionState, key: $0)
            }
    }
}

enum HotKeyError: LocalizedError {
    case duplicate, unavailable, required, needsAccess
    var errorDescription: String? {
        switch self {
        case .duplicate: return "This shortcut is already assigned in Ciel."
        case .unavailable: return "This shortcut is used by macOS or another app. Choose another."
        case .required: return "Choose a launcher shortcut."
        case .needsAccess: return "A single key shortcut needs access. Choose Allow Access."
        }
    }
}

class ShortcutRecorder: NSButton {
    var onRecord: ((Shortcut?) -> Void)?
    var onBegin: (() -> Void)?
    var onEnd: (() -> Void)?
    var shortcut: Shortcut? { didSet { updateTitle() } }
    var acceptsModifierKey = false
    private(set) var recording = false
    private var gestures = ModifierKey.allCases.map(ModifierGesture.init)
    override var acceptsFirstResponder: Bool { true }
    required init(shortcut: Shortcut?, onRecord: @escaping (Shortcut?) -> Void) {
        self.shortcut = shortcut
        self.onRecord = onRecord
        super.init(frame: .zero)
        isBordered = false
        target = self
        action = #selector(start)
        updateTitle()
        toolTip = "Click to record. Press Escape to cancel, or Delete to clear."
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isEnabled: Bool { didSet { updateTitle() } }
    private func updateTitle() {
        let text = recording ? "Press shortcut…" : shortcut?.display ?? "Set shortcut"
        let color = recording || shortcut == nil ? Theme.secondary : Theme.text
        var attributes = Typography.attributes(
            .key, size: 13.5, color: isEnabled ? color : color.withAlphaComponent(0.5))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        attributes[.paragraphStyle] = paragraph
        attributedTitle = NSAttributedString(string: text, attributes: attributes)
    }
    @objc func start() {
        window?.makeFirstResponder(self)
        gestures = ModifierKey.allCases.map(ModifierGesture.init)
        recording = true
        updateTitle()
        onBegin?()
    }
    override func resignFirstResponder() -> Bool {
        recording = false
        updateTitle()
        onEnd?()
        return super.resignFirstResponder()
    }
    func accept(_ shortcut: Shortcut) {
        recording = false
        onEnd?()
        onRecord?(shortcut)
        updateTitle()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }
    override func flagsChanged(with event: NSEvent) {
        guard recording, acceptsModifierKey else { return super.flagsChanged(with: event) }
        for index in gestures.indices {
            if gestures[index].flagsChanged(event.modifierFlags.rawValue) == .released {
                return accept(.modifier(gestures[index].key))
            }
        }
    }
    override func keyDown(with event: NSEvent) {
        guard recording else {
            super.keyDown(with: event)
            return
        }
        for index in gestures.indices { _ = gestures[index].interrupt() }
        if let recorded = Shortcut.from(event) { return accept(recorded) }
        if event.keyCode == 53 {
            recording = false
            onEnd?()
            updateTitle()
            return
        }
        if event.keyCode == 51 {
            recording = false
            onEnd?()
            onRecord?(nil)
            updateTitle()
            return
        }
        NSSound.beep()
    }
}
