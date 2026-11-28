import AVKit
import SwiftUI

// SwiftUI's VideoPlayer has no full-screen or PiP button and can't hide its controls on demand,
// so inline playback hosts the platform player controllers directly.

#if os(iOS)
import UIKit

struct PlayerSurface: UIViewControllerRepresentable {
    let player: AVPlayer
    let showsControls: Bool
    let fills: Bool

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.allowsPictureInPicturePlayback = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = true
        controller.view.backgroundColor = .clear
        apply(to: controller)
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        apply(to: controller)
    }

    private func apply(to controller: AVPlayerViewController) {
        if controller.player !== player { controller.player = player }
        controller.showsPlaybackControls = showsControls
        controller.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        controller.updatesNowPlayingInfoCenter = showsControls
    }
}

#elseif os(macOS)
import AppKit

struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    let showsControls: Bool
    let fills: Bool

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        apply(to: view)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: AVPlayerView) {
        if view.player !== player { view.player = player }
        view.controlsStyle = showsControls ? .inline : .none
        view.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        view.updatesNowPlayingInfoCenter = showsControls
    }
}
#endif
