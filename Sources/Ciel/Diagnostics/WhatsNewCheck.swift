import AVFoundation
import AppKit
import CielCore

@MainActor enum WhatsNewCheck {
    private struct Clip {
        let video: String
        let query: String
        let folder: String
        let names: [String]
        var meanings: [String] = []
    }

    private static let clips = [
        Clip(
            video: "file-search.mp4", query: "notes", folder: "Documents",
            names: ["Meeting notes.md", "Notes for the launch.pdf", "Travel notes.txt"]),
        Clip(
            video: "meaning-search.mp4", query: "receipts", folder: "Documents/Finance",
            names: ["Receipts March.pdf"], meanings: ["Invoice 2026-031.pdf", "Expenses Q1.xlsx"]),
    ]
    private static let apps = ["Notes", "Calendar", "Reminders", "Preview"].map {
        SearchEntry(
            id: "app.whats-new.\($0)", title: $0, subtitle: "Application", kind: .application,
            path: "/System/Applications/\($0).app")
    }
    private static let pad: CGFloat = 12
    private static let fps: Int32 = 30
    private static let seconds: Int32 = 4
    private static let typingStarts = 0.25
    private static let letterTakes = 0.12
    private static let filesTake = 0.3
    private static let laptopHeight: CGFloat = 800 - 25

    static func run(_ launcher: LauncherView, output: String) async {
        guard let bundled = WhatsNewController.folder, !WhatsNew.load(from: bundled).isEmpty else {
            fail("the app bundle has no What's New list")
        }
        if let target = ProcessInfo.processInfo.environment["CIEL_RECORD_WHATS_NEW"] {
            let folder = URL(fileURLWithPath: target, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let shipped = launcher.entries
            launcher.updateEntries(apps)
            for clip in clips {
                let recorded = folder.appendingPathComponent(clip.video)
                await record(clip, in: launcher, home: output + "/whats-new-home", to: recorded)
                guard await FeatureClip.load(recorded) != nil else {
                    fail("the recorded \(clip.video) does not load")
                }
            }
            launcher.updateEntries(shipped)
        }
        await checkWindows(WhatsNew.load(from: bundled), videos: bundled, output: output)
    }

    private static func checkWindows(_ entries: [WhatsNew], videos: URL, output: String) async {
        let named = Set(entries.flatMap(\.features).compactMap(\.video?.file))
        for clip in clips where !named.contains(clip.video) { fail("no entry names \(clip.video)") }
        for entry in entries {
            let shown = entry.features.filter { $0.video != nil }.count
            let still = await WhatsNewController.make(entry, videos: videos, still: true)
            guard still.videos.count == shown, !still.videos.contains(where: { $0.isPlaying }) else {
                fail("a video of \(entry.version) did not load from \(videos.path), or a still window plays")
            }
            save(still.content, "whats-new-" + entry.version, output: output)
            await checkLaptop(entry, videos: videos, output: output)
            let live = await WhatsNewController.make(entry, videos: videos, still: false)
            guard live.videos.count == shown,
                live.videos.allSatisfy({ $0.playback == .waiting && !$0.isPlaying })
            else { fail("a video of \(entry.version) plays before its window shows") }
            live.showWindow(nil)
            fits(live, "the \(entry.version) list")
            live.close()
            guard !live.videos.contains(where: { $0.isPlaying }) else {
                fail("closing the window leaves a video playing")
            }
        }
        await checkPlayback(entries, videos: videos)
        let long = WhatsNew(
            version: "0.0.0",
            features: Array(repeating: WhatsNew.Feature(title: "Feature", detail: "A detail."), count: 40))
        let tall = await WhatsNewController.make(long, videos: videos, still: true)
        tall.showWindow(nil)
        fits(tall, "a list of 40 features")
        guard let scroll = tall.content.enclosingScrollView,
            tall.content.frame.height > scroll.contentSize.height
        else { fail("a list of 40 features does not scroll") }
        guard tall.footerRule != nil else {
            fail("a list of 40 features scrolls, but its footer has no rule")
        }
        checkKeys(tall, "a list of 40 features")
        tall.close()
        let short = await WhatsNewController.make(
            WhatsNew(version: "0.0.0", features: [WhatsNew.Feature(title: "Feature", detail: "A detail.")]),
            videos: videos, still: true)
        guard short.footerRule == nil else {
            fail("a list of one feature does not scroll, but its footer has a rule")
        }
        print(
            "PASS What's New window: every clip loads, a still frame, no playback before the window shows, players stopped on close, a long list scrolls inside the screen with a rule above its footer and a short list has none, Continue stays in view at the top and bottom of the list on a laptop screen, and the keyboard scrolls the list"
        )
    }

    private static func checkPlayback(_ entries: [WhatsNew], videos: URL) async {
        let clipped = entries.flatMap(\.features).filter { $0.video != nil }
        guard let first = clipped.first, let last = clipped.last, clipped.count > 1 else {
            fail(
                "the list has fewer than two clips, so the playback check cannot scroll from one to the other"
            )
        }
        let filler = Array(repeating: WhatsNew.Feature(title: "Feature", detail: "A detail."), count: 8)
        let entry = WhatsNew(version: "0.0.0", features: [first] + filler + [last])
        let live = await WhatsNewController.make(
            entry, videos: videos, still: false, visibleHeight: laptopHeight)
        guard let top = live.videos.first, let bottom = live.videos.last, top !== bottom,
            let scroll = live.content.enclosingScrollView
        else { fail("the playback window did not load its two clips") }
        live.showWindow(nil)
        await until("the clip in view to play") { top.isPlaying }
        guard bottom.playback == .waiting, !bottom.isPlaying else {
            fail(
                "a clip below the fold played before it scrolled into view: the clip is at \(bottom.frame), the list shows \(scroll.documentVisibleRect)"
            )
        }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: live.content.frame.height - scroll.contentSize.height))
        scroll.reflectScrolledClipView(scroll.contentView)
        await until("the clip scrolled into view to play") { bottom.playback == .playing }
        await until("both clips to end", seconds: 12) {
            live.videos.allSatisfy { $0.playback == .ended && !$0.isPlaying }
        }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        try? await Task.sleep(for: .milliseconds(500))
        guard live.videos.allSatisfy({ $0.playback == .ended && !$0.isPlaying }) else {
            fail("a clip played again after it ended")
        }
        live.close()

        let preferences = Preferences()
        let animations = preferences.animations
        let moving = await WhatsNewController.make(
            entry, videos: videos, still: false, visibleHeight: laptopHeight)
        moving.showWindow(nil)
        await until("the first clip to play") { moving.videos.first?.isPlaying == true }
        preferences.animations = false
        await until("turning off animations to stop the clips") {
            moving.videos.allSatisfy { $0.playback == .still && !$0.isPlaying }
        }
        preferences.animations = animations
        moving.close()
        print(
            "PASS What's New playback: a clip plays once when it scrolls into view, holds its last frame, never plays again, and stops when animations turn off"
        )
    }

    private static func checkLaptop(_ entry: WhatsNew, videos: URL, output: String) async {
        let laptop = await WhatsNewController.make(
            entry, videos: videos, still: true, visibleHeight: laptopHeight)
        laptop.showWindow(nil)
        guard let window = laptop.window, let root = window.contentView,
            let scroll = laptop.content.enclosingScrollView, window.frame.height <= laptopHeight
        else { fail("the \(entry.version) window does not fit a screen \(laptopHeight) pt tall") }
        guard laptop.footerRule != nil || laptop.content.frame.height <= scroll.contentSize.height else {
            fail("the \(entry.version) list scrolls on a laptop screen, but its footer has no rule")
        }
        let bottom = max(0, laptop.content.frame.height - scroll.contentSize.height)
        if bottom > 0 { checkKeys(laptop, "the \(entry.version) list on a laptop screen") }
        for (name, offset) in [("top", 0), ("bottom", bottom)] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            root.layoutSubtreeIfNeeded()
            let button = laptop.continueButton.convert(laptop.continueButton.bounds, to: root)
            guard !laptop.continueButton.isHidden, root.bounds.contains(button),
                !scroll.frame.intersects(button)
            else {
                fail("Continue is not in view at the \(name) of the \(entry.version) list on a laptop screen")
            }
            save(root, "whats-new-\(entry.version)-laptop-\(name)", output: output)
        }
        laptop.close()
    }

    private static func checkKeys(_ controller: WhatsNewController, _ what: String) {
        guard let window = controller.window, let scroll = controller.content.enclosingScrollView else {
            fail("\(what) has no window or scroll view")
        }
        let bottom = controller.content.frame.height - scroll.contentSize.height
        window.makeFirstResponder(controller.continueButton)
        let offset = { scroll.documentVisibleRect.minY }
        press(.pageDown, code: 121, in: window)
        guard offset() > 0, window.isVisible else {
            fail("Page Down does not scroll \(what), or closes its window")
        }
        press(.end, code: 119, in: window)
        guard abs(offset() - bottom) < 0.5 else {
            fail("End scrolls \(what) to \(offset()), not to its bottom at \(bottom)")
        }
        press(.home, code: 115, in: window)
        guard abs(offset()) < 0.5 else { fail("Home scrolls \(what) to \(offset()), not to its top") }
        press(.downArrow, code: 125, in: window)
        guard offset() > 0 else { fail("Down Arrow does not scroll \(what)") }
    }

    private static func press(_ key: NSEvent.SpecialKey, code: UInt16, in window: NSWindow) {
        let text = String(Character(key.unicodeScalar))
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .function, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
        else { fail("cannot make a key event for key code \(code)") }
        window.sendEvent(event)
    }

    private static func fits(_ controller: WhatsNewController, _ what: String) {
        guard let window = controller.window, let screen = window.screen ?? NSScreen.main,
            window.frame.height <= screen.visibleFrame.height
        else { fail("the window of \(what) is taller than the screen") }
    }

    private static func record(_ clip: Clip, in launcher: LauncherView, home: String, to url: URL) async {
        let folder = home + "/" + clip.folder
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for name in clip.names + clip.meanings {
            FileManager.default.createFile(atPath: folder + "/" + name, contents: Data())
        }
        let entry = { (name: String) in FileMatch.entry(path: folder + "/" + name, home: home) }
        let names = [clip.query: clip.names.map(entry)]
        let meanings: [String: [SearchEntry]] =
            clip.meanings.isEmpty ? [:] : [clip.query: clip.meanings.map(entry)]
        let rows = clip.names.count + clip.meanings.count
        let meaningWas = launcher.meaningEnabled
        launcher.fileSource = CheckFileSource(names, meanings: meanings, held: false)
        launcher.setFileSearch(enabled: true)
        launcher.setMeaning(enabled: !clip.meanings.isEmpty)
        for typed in 1...clip.query.count {
            enter(String(clip.query.prefix(typed)), in: launcher)
            await until("the icons for \(clip.query.prefix(typed))") { launcher.pendingIconCount == 0 }
        }
        await until("the file rows") {
            launcher.results.filter { $0.kind == .file }.count == rows && launcher.fileLine.isHidden
                && (clip.meanings.isEmpty
                    || (launcher.table.rowView(
                        atRow: launcher.results.count - clip.meanings.count, makeIfNecessary: false)
                        as? ResultRow)?.meaningRule.isHidden == false)
        }
        if clip.meanings.isEmpty, launcher.results.first?.kind == .file {
            fail("no app matches \(clip.query)")
        }
        await until("the icons") { launcher.pendingIconCount == 0 }
        launcher.layoutSubtreeIfNeeded()
        let tallest = launcher.bounds.height
        let canvas = CGSize(width: launcher.bounds.width + pad * 2, height: tallest + pad * 2)
        let scale = min(2, 960 / canvas.width)
        let width = Int((canvas.width * scale / 2).rounded()) * 2
        let height = Int((canvas.height * scale / 2).rounded()) * 2
        let source = CheckFileSource(names, meanings: meanings, meaningTakes: .milliseconds(500))
        launcher.fileSource = source
        launcher.searchField.stringValue = ""
        launcher.updateResults()

        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
            fail("cannot write \(url.path)")
        }
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 600_000, AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: fps * 2,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            ])
        writer.add(input)
        guard writer.startWriting() else {
            fail("cannot start the writer: \(String(describing: writer.error))")
        }
        writer.startSession(atSourceTime: .zero)

        let start = ContinuousClock.now
        var typed = 0
        var released = false
        for frame in 0..<(fps * seconds) {
            let elapsed = Double(frame) / Double(fps)
            try? await Task.sleep(until: start + .seconds(elapsed), clock: .continuous)
            while typed < clip.query.count, elapsed >= typingStarts + Double(typed) * letterTakes {
                typed += 1
                enter(String(clip.query.prefix(typed)), in: launcher)
            }
            if !released, elapsed >= typingStarts + Double(clip.query.count - 1) * letterTakes + filesTake {
                released = true
                await source.release()
            }
            await until("the writer") { input.isReadyForMoreMediaData }
            launcher.layoutSubtreeIfNeeded()
            guard launcher.bounds.height <= tallest else {
                fail(
                    "frame \(frame) of \(clip.video): the launcher is \(launcher.bounds.height) pt tall, over the \(tallest) pt that its canvas holds"
                )
            }
            guard let buffer = render(launcher, canvas: canvas, scale: scale, pool: adaptor.pixelBufferPool),
                adaptor.append(
                    buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
            else { fail("frame \(frame) did not render: \(String(describing: writer.error))") }
        }
        input.markAsFinished()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            OffMainCallbacks.finishWriting(writer) { done.resume() }
        }
        guard writer.status == .completed else {
            fail("the video did not finish: \(String(describing: writer.error))")
        }
        launcher.fileSource = CheckFileSource(held: false)
        launcher.searchField.stringValue = ""
        launcher.updateResults()
        launcher.setFileSearch(enabled: false)
        launcher.setMeaning(enabled: meaningWas)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        print("PASS What's New video \(url.path): \(width)x\(height), \(seconds) s, \(bytes) bytes")
    }

    private static func enter(_ text: String, in launcher: LauncherView) {
        launcher.searchField.stringValue = text
        launcher.updateResults()
        launcher.searchField.currentEditor()?.selectedRange = NSRange(location: text.utf16.count, length: 0)
    }

    private static func render(
        _ launcher: LauncherView, canvas: CGSize, scale: CGFloat, pool: CVPixelBufferPool?
    )
        -> CVPixelBuffer?
    {
        launcher.layoutSubtreeIfNeeded()
        let size = launcher.bounds.size
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess,
            let buffer = made,
            let snapshot = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        snapshot.size = size
        launcher.cacheDisplay(in: launcher.bounds, to: snapshot)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let image = snapshot.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer),
                height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.setFillColor(Theme.cg(Theme.surface, in: launcher))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        context.draw(
            image,
            in: CGRect(x: pad, y: canvas.height - pad - size.height, width: size.width, height: size.height))
        return buffer
    }

    private static func save(_ view: NSView, _ name: String, output: String) {
        view.layoutSubtreeIfNeeded()
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2),
                pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { fail("cannot make the \(name) bitmap") }
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]),
            (try? png.write(to: URL(fileURLWithPath: output + "/" + name + ".png"))) != nil
        else { fail("cannot write \(name).png") }
    }

    private static func until(_ what: String, seconds: Int = 5, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            guard ContinuousClock.now < deadline else { fail("waiting for \(what) timed out") }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL What's New: " + message)
        exit(1)
    }
}
