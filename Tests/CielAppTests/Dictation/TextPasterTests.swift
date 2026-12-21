import AppKit
import Testing

@testable import CielApp

@Suite(.timeLimit(.minutes(1)))
@MainActor
struct TextPasterTests {
    private let pasteboard = NSPasteboard.withUniqueName()
    private let clock = ManualTicker()

    @Test func aSlowAppStillReadsTheTextAndThenTheClipboardComesBack() async throws {
        defer { pasteboard.releaseGlobally() }
        copy("mine")
        let keyboard = FakeKeyboard()
        let paster = paster(pressPaste: { keyboard.presses += 1 })
        #expect(paster.paste("dictated"))
        #expect(keyboard.presses == 1)
        try await waitUntil { clock.deadlines == [.seconds(5)] }
        clock.advance(by: .seconds(4))
        #expect(text == "dictated")
        try await waitUntil { clock.deadlines == [.milliseconds(4500)] }
        #expect(text == "dictated")
        clock.advance(by: .milliseconds(500))
        try await waitUntil { text == "mine" }
        #expect(clock.deadlines.isEmpty)
    }

    @Test func theClipboardComesBackWhenNoAppReadsTheText() async throws {
        defer { pasteboard.releaseGlobally() }
        copy("mine")
        let paster = paster()
        #expect(paster.paste("dictated"))
        let offered = pasteboard.changeCount
        try await waitUntil { clock.deadlines == [.seconds(5)] }
        clock.advance(by: .seconds(5))
        try await waitUntil { pasteboard.changeCount != offered }
        #expect(text == "mine")
    }

    @Test func aQuitGivesTheClipboardBackAtOnce() async throws {
        defer { pasteboard.releaseGlobally() }
        copy("mine")
        let paster = paster()
        #expect(paster.paste("dictated"))
        try await waitUntil { clock.deadlines == [.seconds(5)] }
        paster.giveBack()
        #expect(text == "mine")
        #expect(clock.deadlines.isEmpty)
        let restored = pasteboard.changeCount
        paster.giveBack()
        #expect(pasteboard.changeCount == restored)
    }

    @Test func aSecondPasteStillGivesBackWhatTheUserCopied() async throws {
        defer { pasteboard.releaseGlobally() }
        copy("mine")
        let paster = paster()
        #expect(paster.paste("one"))
        #expect(paster.paste("two"))
        #expect(text == "two")
        try await waitUntil { clock.deadlines == [.milliseconds(500)] }
        clock.advance(by: .milliseconds(500))
        try await waitUntil { text == "mine" }
    }

    @Test func somethingTheUserCopiesDuringThePasteStays() async throws {
        defer { pasteboard.releaseGlobally() }
        copy("mine")
        let paster = paster()
        #expect(paster.paste("dictated"))
        try await waitUntil { clock.deadlines == [.seconds(5)] }
        copy("newer")
        let copied = pasteboard.changeCount
        clock.advance(by: .seconds(5))
        #expect(paster.paste("again"))
        let offered = pasteboard.changeCount
        #expect(offered > copied)
        try await waitUntil { clock.deadlines == [.seconds(10)] }
        clock.advance(by: .seconds(5))
        try await waitUntil { pasteboard.changeCount != offered }
        #expect(text == "newer")
    }

    @Test func clipboardManagersAreToldToSkipTheText() {
        defer { pasteboard.releaseGlobally() }
        let paster = paster()
        #expect(paster.paste("dictated"))
        #expect(pasteboard.types?.contains(.init("org.nspasteboard.TransientType")) == true)
    }

    @Test func withoutWindowAccessTheTextStaysOnTheClipboard() {
        defer { pasteboard.releaseGlobally() }
        copy("mine")
        let paster = paster(isTrusted: false, pressPaste: { Issue.record("Pressed Command-V") })
        #expect(!paster.paste("dictated"))
        #expect(text == "dictated")
        #expect(clock.deadlines.isEmpty)
        #expect(pasteboard.types?.contains(.init("org.nspasteboard.TransientType")) == false)
    }

    private var text: String? { pasteboard.string(forType: .string) }

    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func paster(isTrusted: Bool = true, pressPaste: @escaping @MainActor () -> Void = {})
        -> TextPaster
    {
        TextPaster(
            pasteboard: pasteboard, isTrusted: { isTrusted }, pressPaste: pressPaste, ticker: clock.ticker)
    }
}

@MainActor private final class FakeKeyboard {
    var presses = 0
}
