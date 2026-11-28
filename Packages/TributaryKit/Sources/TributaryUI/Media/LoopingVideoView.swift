import AVFoundation
import SwiftUI

// SwiftUI's VideoPlayer always shows transport controls, so silent looping clips
// use an AVPlayerLayer hosted in a platform view.

#if os(iOS)
import UIKit

public struct LoopingVideoView: UIViewRepresentable {
    let url: URL
    let fills: Bool

    public init(url: URL, fills: Bool = true) {
        self.url = url
        self.fills = fills
    }

    public func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.gravity = fills ? .resizeAspectFill : .resizeAspect
        view.play(url)
        return view
    }

    public func updateUIView(_ view: PlayerLayerView, context: Context) {
        view.play(url)
    }

    public static func dismantleUIView(_ view: PlayerLayerView, coordinator: ()) {
        view.stop()
    }

    public final class PlayerLayerView: UIView {
        private let looper = ClipLooper()
        override public class var layerClass: AnyClass { AVPlayerLayer.self }
        private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var gravity: AVLayerVideoGravity = .resizeAspectFill

        func play(_ url: URL) {
            playerLayer.videoGravity = gravity
            playerLayer.player = looper.play(url)
        }

        func stop() { looper.stop() }

        override public func didMoveToWindow() {
            super.didMoveToWindow()
            window == nil ? looper.pause() : looper.resume()
        }
    }
}

#elseif os(macOS)
import AppKit

public struct LoopingVideoView: NSViewRepresentable {
    let url: URL
    let fills: Bool

    public init(url: URL, fills: Bool = true) {
        self.url = url
        self.fills = fills
    }

    public func makeNSView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.setGravity(fills ? .resizeAspectFill : .resizeAspect)
        view.play(url)
        return view
    }

    public func updateNSView(_ view: PlayerLayerView, context: Context) {
        view.play(url)
    }

    public static func dismantleNSView(_ view: PlayerLayerView, coordinator: ()) {
        view.stop()
    }

    public final class PlayerLayerView: NSView {
        private let looper = ClipLooper()
        private let playerLayer = AVPlayerLayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer = CALayer()
            playerLayer.videoGravity = .resizeAspectFill
            layer?.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override public func layout() {
            super.layout()
            playerLayer.frame = bounds
        }

        func setGravity(_ gravity: AVLayerVideoGravity) { playerLayer.videoGravity = gravity }
        func play(_ url: URL) { playerLayer.player = looper.play(url) }
        func stop() { looper.stop() }

        override public func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window == nil ? looper.pause() : looper.resume()
        }
    }
}
#endif

/// Owns an AVQueuePlayer + AVPlayerLooper pair for one URL.
@MainActor
final class ClipLooper {
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var currentURL: URL?

    func play(_ url: URL) -> AVPlayer? {
        if url == currentURL { return player }
        stop()
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: item)
        self.player = player
        currentURL = url
        player.play()
        return player
    }

    func pause() { player?.pause() }
    func resume() { player?.play() }

    func stop() {
        player?.pause()
        looper?.disableLooping()
        looper = nil
        player = nil
        currentURL = nil
    }
}
