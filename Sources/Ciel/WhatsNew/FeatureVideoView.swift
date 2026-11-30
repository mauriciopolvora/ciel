import AVFoundation
import AppKit

struct FeatureClip: Sendable {
    let url: URL
    let size: CGSize
    let poster: CGImage

    static func load(_ url: URL) async -> FeatureClip? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
            let size = try? await track.load(.naturalSize), size.width > 0, size.height > 0,
            let duration = try? await asset.load(.duration)
        else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
        generator.requestedTimeToleranceAfter = .zero
        let last = CMTimeSubtract(duration, CMTime(value: 1, timescale: 5))
        guard let frame = try? await generator.image(at: CMTimeMaximum(last, .zero)).image else { return nil }
        return FeatureClip(url: url, size: size, poster: frame)
    }
}

final class FeatureVideoView: NSView {
    private let clip: FeatureClip
    private let playerLayer = AVPlayerLayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?

    var isPlaying: Bool { (player?.rate ?? 0) > 0 }

    init(_ clip: FeatureClip, frame: NSRect, plays: Bool) {
        self.clip = clip
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        guard plays else { return }
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: clip.url))
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        playerLayer.frame = bounds.insetBy(dx: 1, dy: 1)
        playerLayer.cornerRadius = Theme.groupRadius - 1
        playerLayer.masksToBounds = true
        layer?.addSublayer(playerLayer)
        self.player = player
        player.play()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Theme.groupRadius,
            yRadius: Theme.groupRadius)
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        Theme.group.setFill()
        bounds.fill()
        NSImage(cgImage: clip.poster, size: bounds.size).draw(in: bounds)
        NSGraphicsContext.restoreGraphicsState()
        Theme.hairline.setStroke()
        outline.lineWidth = 1
        outline.stroke()
    }

    func stop() {
        looper?.disableLooping()
        player?.pause()
        player?.removeAllItems()
        playerLayer.player = nil
        playerLayer.removeFromSuperlayer()
        looper = nil
        player = nil
    }
}
