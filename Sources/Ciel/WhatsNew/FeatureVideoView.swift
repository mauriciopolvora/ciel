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
    enum Playback { case still, waiting, playing, ended }

    private let clip: FeatureClip
    private let playerLayer = AVPlayerLayer()
    private var player: AVPlayer?
    private var endObserver: Cleanup?
    private(set) var playback: Playback

    var isPlaying: Bool { (player?.rate ?? 0) > 0 }

    init(_ clip: FeatureClip, frame: NSRect, plays: Bool) {
        self.clip = clip
        playback = plays ? .waiting : .still
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        guard plays else { return }
        let item = AVPlayerItem(url: clip.url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .pause
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        playerLayer.frame = bounds
        layer?.addSublayer(playerLayer)
        self.player = player
        let ending = ObjectIdentifier(item)
        endObserver = NotificationCenter.default.observe(.AVPlayerItemDidPlayToEndTime) {
            [weak self] sender in
            guard sender == ending, let self, playback == .playing else { return }
            playback = .ended
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func playIfShown() {
        guard playback == .waiting, window?.isVisible == true, visibleRect.height * 2 >= bounds.height else {
            return
        }
        playback = .playing
        player?.play()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard player == nil else { return }
        NSImage(cgImage: clip.poster, size: bounds.size).draw(in: bounds)
    }

    func stop() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        playerLayer.player = nil
        playerLayer.removeFromSuperlayer()
        player = nil
        endObserver = nil
        playback = .still
        needsDisplay = true
    }
}
