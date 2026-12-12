// PostVideoPlayer.swift

import AVFoundation
import UIKit

/// The usual AVFoundation recipe for a muted looping clip: AVQueuePlayer + AVPlayerLooper.
/// Shared by the SwiftUI and UIKit post cells; Texture and VelocityUI bring their own players.
@MainActor
final class PostLoopingPlayer {
    let player = AVQueuePlayer()
    private let looper: AVPlayerLooper

    init(url: URL) {
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        player.play()
    }

    func stop() {
        player.pause()
        looper.disableLooping()
        player.removeAllItems()
    }
}

/// A view backed by AVPlayerLayer. The layer is transparent until the first frame, so a poster
/// placed under it stays visible while the clip starts.
final class PostPlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        playerLayer.videoGravity = .resizeAspectFill
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
