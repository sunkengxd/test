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
    /// A frame is on screen.
    let onReadyForDisplay: (Bool) -> Void
    /// Full screen or Picture in Picture started (true) or ended (false).
    let onExternalPresentation: (Bool) -> Void

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.allowsPictureInPicturePlayback = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = false
        controller.view.backgroundColor = .clear
        controller.delegate = context.coordinator
        context.coordinator.observe(controller)
        apply(to: controller)
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.parent = self
        apply(to: controller)
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.readyObservation = nil
    }

    private func apply(to controller: AVPlayerViewController) {
        if controller.player !== player { controller.player = player }
        controller.showsPlaybackControls = showsControls
        controller.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        controller.updatesNowPlayingInfoCenter = showsControls
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        var parent: PlayerSurface
        var readyObservation: NSKeyValueObservation?

        init(parent: PlayerSurface) { self.parent = parent }

        func observe(_ controller: AVPlayerViewController) {
            readyObservation = controller.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] controller, _ in
                let ready = controller.isReadyForDisplay
                Task { @MainActor in self?.parent.onReadyForDisplay(ready) }
            }
        }

        func playerViewController(_ playerViewController: AVPlayerViewController,
                                  willBeginFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            parent.onExternalPresentation(true)
        }

        func playerViewController(_ playerViewController: AVPlayerViewController,
                                  willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            coordinator.animate(alongsideTransition: nil) { [weak self] context in
                if !context.isCancelled { self?.parent.onExternalPresentation(false) }
            }
        }

        func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
            parent.onExternalPresentation(true)
        }

        func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
            parent.onExternalPresentation(false)
        }

        func playerViewController(_ playerViewController: AVPlayerViewController,
                                  restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
            completionHandler(true)
        }
    }
}

#elseif os(macOS)
import AppKit

struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    let showsControls: Bool
    let fills: Bool
    let onReadyForDisplay: (Bool) -> Void
    let onExternalPresentation: (Bool) -> Void

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.delegate = context.coordinator
        view.pictureInPictureDelegate = context.coordinator
        context.coordinator.observe(player)
        apply(to: view)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        context.coordinator.parent = self
        if view.player !== player { context.coordinator.observe(player) }
        apply(to: view)
    }

    private func apply(to view: AVPlayerView) {
        if view.player !== player { view.player = player }
        view.controlsStyle = showsControls ? .inline : .none
        view.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        view.updatesNowPlayingInfoCenter = showsControls
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, AVPlayerViewDelegate, AVPlayerViewPictureInPictureDelegate {
        var parent: PlayerSurface
        private var observation: NSKeyValueObservation?

        init(parent: PlayerSurface) { self.parent = parent }

        /// AVPlayerView doesn't expose display readiness; the first frame is up once time advances.
        func observe(_ player: AVPlayer) {
            observation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
                let playing = player.timeControlStatus == .playing
                Task { @MainActor in if playing { self?.parent.onReadyForDisplay(true) } }
            }
        }

        func playerViewWillEnterFullScreen(_ playerView: AVPlayerView) { parent.onExternalPresentation(true) }
        func playerViewDidExitFullScreen(_ playerView: AVPlayerView) { parent.onExternalPresentation(false) }
        func playerViewWillStartPicture(inPicture playerView: AVPlayerView) { parent.onExternalPresentation(true) }
        func playerViewDidStopPicture(inPicture playerView: AVPlayerView) { parent.onExternalPresentation(false) }
        func playerView(_ playerView: AVPlayerView,
                        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
            completionHandler(true)
        }
    }
}
#endif
