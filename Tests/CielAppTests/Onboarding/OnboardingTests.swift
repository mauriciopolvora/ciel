import AppKit
import Carbon
import Testing

@testable import CielApp

let optionCommandSpace = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey | optionKey))
let shiftCommandSpace = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey | shiftKey))

@MainActor @Suite
struct OnboardingTests {
    @Test func spotlightKeepsItsShippedShortcutsUntilTheyAreChanged() {
        let shipped = SpotlightShortcuts { nil }
        #expect(shipped.active.count == 2)
        #expect(shipped.owns(SpotlightShortcuts.commandSpace) && shipped.owns(optionCommandSpace))
        let changed = SpotlightShortcuts {
            [
                "64": [
                    "enabled": true,
                    "value": ["parameters": [32, 49, 1 << 20 | 1 << 17], "type": "standard"],
                ],
                "65": ["enabled": false],
            ]
        }
        #expect(changed.active.map(\.shortcut) == [shiftCommandSpace])
        #expect(!changed.owns(SpotlightShortcuts.commandSpace))
    }

    @Test func closingOnboardingClosesTheCard() {
        withOnboarding { onboarding, _, _ in
            onboarding.spotlightGuide.choose(SpotlightShortcuts.commandSpace)
            onboarding.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            #expect(onboarding.spotlightGuide.shownCard == nil)
        }
    }

    @Test func openingAccessibilitySettingsClosesTheSpotlightCardAndKeepsTheShortcutWaiting() {
        withOnboarding { onboarding, hotKeys, system in
            onboarding.spotlightGuide.choose(SpotlightShortcuts.commandSpace)
            onboarding.show(.access)
            onboarding.allowAccess()
            #expect(onboarding.spotlightGuide.shownCard == nil)
            #expect(onboarding.helper.isShown)
            system.symbolicHotKeys = ["64": ["enabled": false]]
            onboarding.tick()
            #expect(hotKeys.shortcut(for: .launcher) == SpotlightShortcuts.commandSpace)
            onboarding.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        }
    }

    @Test func grantingAccessFinishesOnboarding() {
        withOnboarding { onboarding, _, system in
            var finished = false
            onboarding.onFinish = { finished = true }
            onboarding.show(.access)
            onboarding.tick()
            #expect(!finished)
            system.trusted = true
            onboarding.tick()
            #expect(finished)
        }
    }

    @Test func theDragCardCarriesTheAppBundleAndGivesVoiceOverTheKeyboardPath() {
        let card = DragCard(frame: NSRect(origin: .zero, size: DragCard.size))
        let item = card.draggingItem()
        #expect((item.item as? NSURL) as URL? == Bundle.main.bundleURL)
        #expect(card.accessibilityRole() == .staticText)
        #expect(card.accessibilityHelp()?.contains("add button") == true)
        #expect(
            card.accessibilityHelp()?.hasSuffix(Bundle.main.bundleURL.deletingLastPathComponent().path)
                == true)
    }

    @Test func eachSubtitleShowsWholeAndTheRowsSitBelowIt() throws {
        try withOnboarding { onboarding, _, _ in
            for step in [OnboardingController.Step.shortcut, .access] {
                onboarding.show(step)
                onboarding.window?.contentView?.layoutSubtreeIfNeeded()
                let page = onboarding.content.subviews.filter { !$0.isHidden }
                let labels = page.flatMap(\.subviews).compactMap { $0 as? NSTextField }
                let subtitle = labels.first {
                    $0.stringValue.hasPrefix("Press it") || $0.stringValue.hasPrefix("Ciel needs")
                }
                let detail = try #require(subtitle, "no subtitle on \(step)")
                let needed =
                    detail.cell?.cellSize(
                        forBounds: NSRect(x: 0, y: 0, width: detail.frame.width, height: 400)
                    ).height ?? .infinity
                #expect(detail.frame.height >= needed, "\(step)")
                let rows = page.flatMap(\.subviews).filter { !($0 is NSTextField) }
                for row in rows { #expect(row.frame.minY >= detail.frame.maxY, "\(step) \(row)") }
            }
        }
    }

    @Test func theSpotlightNoteShowsWholeAndContinueSitsBelowIt() throws {
        Typography.load(fonts: TypographyTests.fonts)
        defer { Typography.load(fonts: nil) }
        try withOnboarding { onboarding, _, _ in
            onboarding.spotlightGuide.choose(SpotlightShortcuts.commandSpace)
            onboarding.window?.contentView?.layoutSubtreeIfNeeded()
            let note = onboarding.spotlightGuide.note
            #expect(!note.isHiddenOrHasHiddenAncestor && note.alphaValue == 1 && note.window != nil)
            let storage = NSTextStorage(attributedString: note.attributedStringValue)
            let layout = NSLayoutManager()
            let container = NSTextContainer(
                size: NSSize(width: note.frame.width - 4, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            storage.addLayoutManager(layout)
            layout.ensureLayout(for: container)
            let needed = ceil(layout.usedRect(for: container).height)
            #expect(needed > 2 * 12, "the note wraps to more than one line")
            #expect(note.frame.height + 1 >= needed, "note \(note.frame.height), text \(needed)")
            let page = try #require(note.superview)
            let button = page.subviews.compactMap { $0 as? TextButton }.first { $0.text == "Continue" }
            let next = try #require(button)
            #expect(next.frame.minY >= note.frame.maxY + 12)
            #expect(page.bounds.height >= next.frame.maxY)
            onboarding.spotlightGuide.dismiss()
        }
    }

    private func withOnboarding(
        _ body: (OnboardingController, HotKeys, FakeSystem) throws -> Void
    ) rethrows {
        try withEmptyDefaults { defaults in
            let system = FakeSystem()
            let hotKeys = HotKeys(
                defaults: defaults, registrar: FakeHotKeyRegistrar(), onPress: { _ in }, onChange: {})
            let onboarding = OnboardingController(
                hotKeys: hotKeys, spotlight: SpotlightShortcuts { system.symbolicHotKeys },
                isTrusted: { system.trusted }, open: { system.opened.append($0) })
            try body(onboarding, hotKeys, system)
        }
    }
}

@MainActor final class FakeSystem {
    var symbolicHotKeys: [String: Any]?
    var trusted = false
    var opened: [URL] = []
}
