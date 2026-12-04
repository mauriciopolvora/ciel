import AppKit
import CielCore
import Testing

@testable import CielApp

@Suite(.timeLimit(.minutes(1)))
@MainActor
struct LauncherCellTests {
    @Test func theDrawnFontNamesTheFaceOfAnAppRowTitle() {
        Typography.load(fonts: TypographyTests.fonts)
        defer { Typography.load(fonts: nil) }
        let cell = ResultCell()
        let app = SearchEntry(
            id: "app", title: "TextEdit", subtitle: "Applications", kind: .application, path: "/TextEdit.app")
        cell.configure(app, index: 0, icons: IconCache(loader: { _ in nil }), selected: true, showKeys: false)
        #expect(cell.drawnFont.hasPrefix("Mona Sans VF 16 pt"), "\(cell.drawnFont)")
    }

    @Test func lateApplicationIconDoesNotReplaceUtilitySymbolInReusedCell() async throws {
        let loader = CellIconLoader()
        let icons = IconCache(loader: { await loader.load($0) })
        let cell = ResultCell()
        let app = SearchEntry(
            id: "app", title: "Application", subtitle: "Applications", kind: .application,
            path: "/Application.app")
        let settings = SearchEntry(id: "settings", title: "Settings", subtitle: "Ciel", kind: .utility)
        cell.configure(app, index: 0, icons: icons, selected: false, showKeys: false)
        await loader.waitForStarts(1)
        cell.configure(settings, index: 0, icons: icons, selected: true, showKeys: false)
        let symbol = try #require(cell.appIcon.image)
        #expect(await loader.finish("/Application.app", pixels: cellIconPixels(width: 3)))
        try await waitForIdle(icons)
        #expect(cell.appIcon.image === symbol)
        #expect(cell.titleLabel.stringValue == "Settings")
        #expect(cell.hintLabel.stringValue == "↵")
    }

    @Test func lateIconForOldPathDoesNotReplaceCurrentApplicationIcon() async throws {
        let loader = CellIconLoader()
        let icons = IconCache(loader: { await loader.load($0) })
        let cell = ResultCell()
        let first = SearchEntry(
            id: "first", title: "First", subtitle: "Applications", kind: .application, path: "/First.app")
        let second = SearchEntry(
            id: "second", title: "Second", subtitle: "Applications", kind: .application, path: "/Second.app")
        cell.configure(first, index: 0, icons: icons, selected: false, showKeys: false)
        cell.configure(second, index: 1, icons: icons, selected: false, showKeys: true)
        await loader.waitForStarts(2)
        var loadedSecond: NSImage?
        var secondFinished = false
        _ = icons.icon(for: "/Second.app") { _, image in
            loadedSecond = image
            secondFinished = true
        }
        #expect(await loader.finish("/Second.app", pixels: cellIconPixels(width: 7)))
        try await waitUntil { secondFinished }
        let current = try #require(loadedSecond)
        #expect(cell.appIcon.image === current)
        #expect(await loader.finish("/First.app", pixels: cellIconPixels(width: 3)))
        try await waitForIdle(icons)
        #expect(cell.appIcon.image === current)
        #expect(cell.titleLabel.stringValue == "Second")
        #expect(cell.hintLabel.stringValue == "⌘2")
    }

    @Test(arguments: [
        ("ci", ["Ciel Settings", "Rescan Applications"]),
        ("display", ["Move to Next Display", "Move to Previous Display"]),
        ("left", ["Left Half"]),
    ])
    func resultIconsDrawInTheirRowColorsSelectedOrNot(query: String, titles: [String]) throws {
        let view = LauncherView(
            frame: NSRect(x: 0, y: 0, width: LauncherView.width, height: LauncherView.initialHeight))
        let window = NSWindow(
            contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.onHeightChange = { [weak window] in
            window?.setContentSize(NSSize(width: LauncherView.width, height: $0))
        }
        view.update(entries: SearchEntry.utilities + SearchEntry.commands, usage: Usage())
        view.searchField.stringValue = query
        view.updateResults()
        #expect(Array(view.results.map(\.title).prefix(titles.count)) == titles)
        let bright = (gray(Theme.idle) + gray(Theme.text) * 0.8) / 2
        let visible = (gray(Theme.surface) + gray(Theme.faint)) / 2
        for selected in 0..<2 {
            if selected > 0 {
                _ = view.control(
                    view.searchField, textView: NSTextView(),
                    doCommandBy: #selector(NSResponder.moveDown(_:)))
            }
            #expect(view.table.selectedRow == selected)
            let ink = try iconInk(in: view, rows: 2)
            for (row, (darkest, brightest)) in ink.enumerated() {
                let title = view.results[row].title
                #expect(darkest < visible, "\(title) sits on a fill, darkest \(darkest)")
                if row == selected {
                    #expect(brightest > bright, "selected \(title) is not bright, \(brightest)")
                    #expect(
                        brightest < (gray(Theme.text) + 1) / 2,
                        "selected \(title) is recolored past its ink, \(brightest)")
                } else {
                    #expect(brightest > visible, "unselected \(title) has no ink, \(brightest)")
                    #expect(
                        brightest < bright, "unselected \(title) is as bright as the selection, \(brightest)")
                }
            }
        }
    }

    @Test func aHoveredRowSelectedFromTheKeyboardKeepsItsMarginRule() throws {
        let view = LauncherView(
            frame: NSRect(x: 0, y: 0, width: LauncherView.width, height: LauncherView.initialHeight))
        let window = NSWindow(
            contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.onHeightChange = { [weak window] in
            window?.setContentSize(NSSize(width: LauncherView.width, height: $0))
        }
        view.update(entries: SearchEntry.utilities, usage: Usage())
        view.searchField.stringValue = "ci"
        view.updateResults()
        view.layoutSubtreeIfNeeded()
        let row = try #require(view.table.rowView(atRow: 1, makeIfNecessary: false))
        let entered = try #require(
            NSEvent.enterExitEvent(
                with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0,
                userData: nil))
        let plain = try rowFill(of: row, in: view)
        row.mouseEntered(with: entered)
        #expect(try rowFill(of: row, in: view) > plain + 0.15, "the hover rule did not draw")
        _ = view.control(
            view.searchField, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        #expect(row.isSelected)
        let rule = try rowFill(of: row, in: view)
        #expect(rule > (gray(Theme.accent) + gray(Theme.faint)) / 2, "the selected rule is \(rule)")
        let middle = try rowFill(of: row, in: view, inMargin: false)
        #expect(middle < gray(Theme.selection), "the selected row draws a fill, \(middle)")
    }

    @Test func aShortFolderOrAShortNameLeavesItsSpareWidthToTheOther() {
        let icons = IconCache(loader: { _ in nil })
        let name = String(repeating: "quarterly report draft ", count: 6) + ".txt"
        let cell = ResultCell(frame: NSRect(x: 0, y: 0, width: 600, height: 44))
        cell.configure(
            FileMatch.entry(path: "/Users/ana/" + name, home: "/Users/ana"), index: 0, icons: icons,
            selected: false, showKeys: false)
        cell.layoutSubtreeIfNeeded()
        let room = ResultCell.room(in: cell.bounds.width)
        #expect(cell.titleLabel.frame.width > room - ResultCell.folderWidth - 8)
        #expect(cell.folderLabel.frame.width >= cell.folderLabel.intrinsicContentSize.width)
        let deep = "/Users/ana/Documents/Clients/Northwind/Quarterly Reports/2026/"
        cell.configure(
            FileMatch.entry(path: deep + name, home: "/Users/ana"), index: 0, icons: icons, selected: false,
            showKeys: false)
        cell.layoutSubtreeIfNeeded()
        #expect(cell.folderLabel.frame.width == ResultCell.folderWidth)
        #expect(cell.titleLabel.frame.width == room - ResultCell.folderWidth - 8)
        #expect(cell.folderLabel.frame.maxX == ResultCell.textEdge + room)
        #expect(cell.folderLabel.alignment == .right)
        let finance = "/Users/ana/Documents/Finance/Statements/2026/"
        cell.configure(
            FileMatch.entry(path: finance + "march.pdf", home: "/Users/ana"), index: 0, icons: icons,
            selected: false, showKeys: false)
        cell.layoutSubtreeIfNeeded()
        #expect(cell.folderLabel.intrinsicContentSize.width > ResultCell.folderWidth)
        #expect(cell.folderLabel.frame.width >= cell.folderLabel.intrinsicContentSize.width)
        #expect(cell.titleLabel.frame.width >= cell.titleLabel.intrinsicContentSize.width)
        #expect(cell.folderLabel.frame.maxX == ResultCell.textEdge + room)
        let deeper = finance + String(repeating: "Archive/", count: 12)
        cell.configure(
            FileMatch.entry(path: deeper + "march.pdf", home: "/Users/ana"), index: 0, icons: icons,
            selected: false, showKeys: false)
        cell.layoutSubtreeIfNeeded()
        #expect(cell.titleLabel.frame.width >= cell.titleLabel.intrinsicContentSize.width)
        #expect(cell.folderLabel.frame.width < cell.folderLabel.intrinsicContentSize.width)
        #expect(cell.folderLabel.lineBreakMode == .byTruncatingHead)
        #expect(cell.toolTip == deeper + "march.pdf")
    }

    @Test func eachLabelOfAFileRowDrawsWholeWhenTheRowHasRoomForIt() throws {
        let icons = IconCache(loader: { _ in nil })
        let cell = ResultCell(frame: NSRect(x: 0, y: 0, width: LauncherView.width, height: Theme.rowHeight))
        let tools = "/Users/runner/hostedtoolcache/go/1.27.4/arm64/"
        let rows = [
            ("/Users/runner/Documents/Finance/Calc budget 2026.csv", true),
            (tools + "test/codegen/README", true),
            (tools + "src/internal/zstd/testdata/README", false),
            (tools + "src/image/png/testdata/pngsuite/README", false),
        ]
        for (path, folderFits) in rows {
            cell.configure(
                FileMatch.entry(path: path, home: "/Users/runner"), index: 0, icons: icons, selected: false,
                showKeys: false)
            cell.layoutSubtreeIfNeeded()
            #expect(try drawsWhole(cell.titleLabel), "\(path)")
            if folderFits { #expect(try drawsWhole(cell.folderLabel), "\(path)") }
        }
        let fitted = cell.titleLabel.frame
        cell.titleLabel.setFrameSize(NSSize(width: fitted.width - 20, height: fitted.height))
        #expect(try !drawsWhole(cell.titleLabel))
    }

    @Test func anIdleRowGraysOnlyAFileIconAndAnAppKeepsItsColors() {
        let icons = IconCache(loader: { _ in nil })
        let cell = ResultCell(frame: NSRect(x: 0, y: 0, width: 600, height: 44))
        let app = SearchEntry(
            id: "app", title: "Calculator", subtitle: "Applications", kind: .application,
            path: "/System/Applications/Calculator.app")
        cell.configure(app, index: 0, icons: icons, selected: false, showKeys: false)
        #expect(cell.appIcon.contentFilters.isEmpty)
        #expect(cell.appIcon.alphaValue == 1)
        cell.configure(
            FileMatch.entry(path: "/Users/ana/notes.txt", home: "/Users/ana"), index: 1, icons: icons,
            selected: false, showKeys: false)
        #expect(!cell.appIcon.contentFilters.isEmpty)
        #expect(cell.appIcon.alphaValue < 1)
        cell.mark(index: 1, selected: true, showKeys: false)
        #expect(cell.appIcon.contentFilters.isEmpty)
        #expect(cell.appIcon.alphaValue == 1)
    }

    @Test func aNoticeShowsNoReturnOrCommandHintAndAReusedCellShowsThemAgain() {
        let icons = IconCache(loader: { _ in nil })
        let cell = ResultCell(frame: NSRect(x: 0, y: 0, width: 600, height: 44))
        cell.configure(
            LauncherNotice.whatsNew.entry(version: "0.8.0"), index: 0, icons: icons, selected: true,
            showKeys: false)
        #expect(cell.hintLabel.stringValue == "")
        cell.mark(index: 0, selected: true, showKeys: true)
        #expect(cell.hintLabel.stringValue == "")
        let settings = SearchEntry(id: "settings", title: "Settings", subtitle: "Ciel", kind: .utility)
        cell.configure(settings, index: 0, icons: icons, selected: true, showKeys: false)
        #expect(cell.hintLabel.stringValue == "↵")
        cell.mark(index: 0, selected: true, showKeys: true)
        #expect(cell.hintLabel.stringValue == "⌘1")
    }

    @Test func aSelectedNoticeThatGoesAwayLeavesNoRowSelectedAndReturnRunsNothing() throws {
        let view = LauncherView(
            frame: NSRect(x: 0, y: 0, width: LauncherView.width, height: LauncherView.initialHeight))
        let checker = SearchEntry(
            id: "updatechecker", title: "Update Checker", subtitle: "Applications", kind: .application)
        view.update(entries: [checker], usage: Usage())
        let update = LauncherNotice.update.entry(version: "0.8.1")
        view.setNotice(update)
        var ran: [SearchEntry] = []
        view.onExecute = { entry, _ in ran.append(entry) }
        view.searchField.stringValue = "update"
        view.updateResults()
        let row = try #require(view.results.firstIndex(of: update))
        let down = #selector(NSResponder.moveDown(_:))
        for _ in 0..<row {
            #expect(view.control(view.searchField, textView: NSTextView(), doCommandBy: down))
        }
        #expect(view.table.selectedRow == row)
        view.setNotice(nil)
        #expect(view.results == [checker])
        #expect(view.table.selectedRow == -1)
        view.executeSelected()
        #expect(ran.isEmpty)
    }

    @Test func aRowReadsItsNameOnceThroughItsCell() throws {
        let view = LauncherView(
            frame: NSRect(x: 0, y: 0, width: LauncherView.width, height: LauncherView.initialHeight))
        view.update(entries: SearchEntry.utilities, usage: Usage())
        view.setNotice(LauncherNotice.whatsNew.entry(version: "0.8.0"))
        view.layoutSubtreeIfNeeded()
        let row = try #require(view.table.rowView(atRow: 0, makeIfNecessary: true))
        let cell = try #require(row.view(atColumn: 0) as? ResultCell)
        #expect(!cell.isAccessibilityElement())
        #expect(cell.accessibilityLabel() == "What's New in Ciel 0.8.0")
        #expect(cell.appIcon.image != nil)
        view.searchField.stringValue = "ciel settings"
        view.updateResults()
        view.layoutSubtreeIfNeeded()
        let settings = try #require(view.table.rowView(atRow: 0, makeIfNecessary: true))
        #expect(
            (settings.view(atColumn: 0) as? ResultCell)?.accessibilityLabel() == "Ciel Settings, Preferences")
        for view in cell.subviews {
            #expect(!view.isAccessibilityElement(), "\(type(of: view)) reads apart from its row")
            #expect((view as? NSControl)?.cell?.isAccessibilityElement() != true)
        }
    }
}

@MainActor
private func rowFill(of row: NSView, in view: LauncherView, inMargin: Bool = true) throws -> CGFloat {
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
    let rect = row.convert(row.bounds, to: view)
    let x = inMargin ? rect.minX + Theme.rule / 2 : rect.midX
    return gray(try #require(bitmap.colorAt(x: Int(x * scale), y: Int(rect.midY * scale))))
}

@MainActor
private func iconInk(in view: LauncherView, rows: Int) throws -> [(CGFloat, CGFloat)] {
    view.layoutSubtreeIfNeeded()
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
    return try (0..<rows).map { row in
        let cell = try #require(view.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultCell)
        let icon: NSView = cell.appIcon.isHidden ? cell.commandIcon : cell.appIcon
        let rect = icon.convert(icon.bounds, to: view)
        var darkest: CGFloat = 1
        var brightest: CGFloat = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                guard let color = bitmap.colorAt(x: x, y: y) else { continue }
                let value = gray(color) * color.alphaComponent
                darkest = min(darkest, value)
                brightest = max(brightest, value)
            }
        }
        return (darkest, brightest)
    }
}

@MainActor
private func drawsWhole(_ label: NSTextField) throws -> Bool {
    let shown = try inkWidth(of: label)
    let frame = label.frame
    defer { label.frame = frame }
    label.setFrameSize(NSSize(width: frame.width + 200, height: frame.height))
    return try abs(inkWidth(of: label) - shown) <= 1
}

@MainActor
private func inkWidth(of label: NSTextField) throws -> Int {
    let bitmap = try #require(label.bitmapImageRepForCachingDisplay(in: label.bounds))
    label.cacheDisplay(in: label.bounds, to: bitmap)
    let inked = (0..<bitmap.pixelsWide).filter { x in
        (0..<bitmap.pixelsHigh).contains { y in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 }
    }
    return (inked.last ?? 0) - (inked.first ?? 0)
}

private func gray(_ color: NSColor) -> CGFloat {
    color.usingColorSpace(.genericGray)?.whiteComponent ?? 0
}

private actor CellIconLoader {
    private var starts = 0
    private var pending: [String: CheckedContinuation<CGImage?, Never>] = [:]
    private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

    func load(_ path: String) async -> CGImage? {
        await withCheckedContinuation { continuation in
            starts += 1
            pending[path] = continuation
            let ready = waiters.filter { starts >= $0.0 }
            waiters.removeAll { starts >= $0.0 }
            for (_, waiter) in ready { waiter.resume() }
        }
    }

    func waitForStarts(_ count: Int) async {
        guard starts < count else { return }
        await withCheckedContinuation { continuation in waiters.append((count, continuation)) }
    }

    func finish(_ path: String, pixels: CGImage?) -> Bool {
        guard let continuation = pending.removeValue(forKey: path) else { return false }
        continuation.resume(returning: pixels)
        return true
    }
}

private func cellIconPixels(width: Int) -> CGImage? {
    CGContext(
        data: nil, width: width, height: 2, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
        .makeImage()
}
