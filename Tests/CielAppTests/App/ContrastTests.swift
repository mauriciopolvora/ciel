import AppKit
import CielCore
import Testing

@testable import CielApp

@MainActor @Suite
struct ContrastTests {
    @Test(arguments: ["text", "secondary", "idle", "note"])
    func eachTextGrayReadsAtLeastFourAndAHalfToOneOnTheSurface(name: String) throws {
        let grays = [
            "text": Theme.text, "secondary": Theme.secondary, "idle": Theme.idle, "note": Theme.note,
        ]
        let ratio = contrast(try #require(grays[name]), Theme.surface)
        #expect(ratio >= 4.5, "\(name) is \(ratio):1")
    }

    @Test func anIdleFilePathReadsOnTheLauncher() {
        let cell = ResultCell(frame: NSRect(x: 0, y: 0, width: 600, height: 44))
        cell.configure(
            FileMatch.entry(path: "/Users/ana/Documents/notes.txt", home: "/Users/ana"), index: 1,
            icons: IconCache(loader: { _ in nil }), selected: false, showKeys: false)
        let ink = cell.folderLabel.textColor ?? .clear
        #expect(contrast(ink, Theme.surface) >= 4.5)
        #expect(contrast(cell.titleLabel.textColor ?? .clear, Theme.surface) >= 4.5)
    }

    @Test func theFilesCountReadsOnTheSurfaceWithSearchFilesOff() throws {
        try withEmptyDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            preferences.fileSearchEnabled = false
            let files = FilesPane(
                store: FileIndexStore(file: nil),
                meaning: ModelStore(
                    model: .embeddingGemma2,
                    folder: FileManager.default.temporaryDirectory.appending(
                        path: "ciel-" + UUID().uuidString)),
                preferences: preferences, home: "/Users/ana", history: SearchHistory(),
                meaningStats: { MeaningStats() }, open: { _ in })
            files.refresh()
            let ink = try #require(files.fileCount.textColor)
            #expect(contrast(ink, Theme.surface) >= 4.5, "the count is \(contrast(ink, Theme.surface)):1")
        }
    }

    @Test func aPaneHeadingReadsOnTheSurface() throws {
        let heading = Theme.heading("Last searches")
        let ink = try #require(
            heading.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        #expect(contrast(ink, Theme.surface) >= 4.5)
    }
}

private func luminance(_ color: NSColor) -> CGFloat {
    guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
    let linear = { (value: CGFloat) -> CGFloat in
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
        + 0.0722 * linear(rgb.blueComponent)
}

private func contrast(_ ink: NSColor, _ paper: NSColor) -> CGFloat {
    let a = luminance(ink)
    let b = luminance(paper)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}
