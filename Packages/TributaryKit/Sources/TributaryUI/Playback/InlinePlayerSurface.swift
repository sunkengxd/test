#if os(iOS)
import AVKit
import SwiftUI
import UIKit

/// The feed's video surface: a bare `AVPlayerLayer`. Feed cells host SwiftUI through
/// `UIHostingConfiguration`, which can't contain view controllers, so `AVPlayerViewController`
/// (and its controls) can't live there. The controls are SwiftUI (`InlineVideoControls`); full
/// screen and Picture in Picture go through `ExternalPlayback`.
struct InlinePlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    let fills: Bool
    let external: ExternalPlayback
    /// A frame is on screen.
    let onReadyForDisplay: (Bool) -> Void

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        context.coordinator.observe(view.playerLayer)
        apply(to: view)
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        context.coordinator.parent = self
        apply(to: view)
    }

    static func dismantleUIView(_ view: PlayerLayerView, coordinator: Coordinator) {
        coordinator.readyObservation = nil
    }

    private func apply(to view: PlayerLayerView) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        let gravity: AVLayerVideoGravity = fills ? .resizeAspectFill : .resizeAspect
        if view.playerLayer.videoGravity != gravity { view.playerLayer.videoGravity = gravity }
        external.attach(view)
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator {
        var parent: InlinePlayerSurface
        var readyObservation: NSKeyValueObservation?

        init(parent: InlinePlayerSurface) { self.parent = parent }

        func observe(_ layer: AVPlayerLayer) {
            readyObservation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
                let ready = layer.isReadyForDisplay
                Task { @MainActor in self?.parent.onReadyForDisplay(ready) }
            }
        }
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// Full screen (the system player, presented from the window) and Picture in Picture (from the
/// inline layer) for an inline video. Reports when either starts and ends, so the inline
/// controller keeps playing while the system UI owns the video.
@MainActor
final class ExternalPlayback: NSObject {
    /// True while full screen or Picture in Picture is up.
    var onPresentationChange: ((Bool) -> Void)?

    private weak var layerView: PlayerLayerView?
    private var pictureInPicture: AVPictureInPictureController?
    private weak var fullScreen: FullScreenPlayerController?

    static var supportsPictureInPicture: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func attach(_ view: PlayerLayerView) {
        guard layerView !== view else { return }
        layerView = view
        guard Self.supportsPictureInPicture, pictureInPicture?.isPictureInPictureActive != true else { return }
        let controller = AVPictureInPictureController(playerLayer: view.playerLayer)
        controller?.delegate = self
        pictureInPicture = controller
    }

    func startPictureInPicture() {
        pictureInPicture?.startPictureInPicture()
    }

    func presentFullScreen(_ player: AVPlayer) {
        guard fullScreen == nil, let presenter = layerView?.window?.rootViewController?.topmostPresented else { return }
        let controller = FullScreenPlayerController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.modalPresentationStyle = .fullScreen
        controller.delegate = self
        controller.onDismiss = { [weak self, weak controller] in
            // Dismissed into Picture in Picture: that reports its own end.
            guard controller?.isInPictureInPicture != true else { return }
            self?.onPresentationChange?(false)
        }
        fullScreen = controller
        onPresentationChange?(true)
        presenter.present(controller, animated: true)
    }
}

extension ExternalPlayback: @preconcurrency AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        onPresentationChange?(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        onPresentationChange?(false)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}

extension ExternalPlayback: @preconcurrency AVPlayerViewControllerDelegate {
    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        (playerViewController as? FullScreenPlayerController)?.isInPictureInPicture = true
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        (playerViewController as? FullScreenPlayerController)?.isInPictureInPicture = false
        if playerViewController.presentingViewController == nil { onPresentationChange?(false) }
    }

    func playerViewController(_ playerViewController: AVPlayerViewController,
                              restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}

/// The system player, presented modally for full screen; tells its owner when it goes away.
final class FullScreenPlayerController: AVPlayerViewController {
    var onDismiss: (() -> Void)?
    var isInPictureInPicture = false

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil { onDismiss?() }
    }
}

private extension UIViewController {
    var topmostPresented: UIViewController {
        var current = self
        while let presented = current.presentedViewController, !presented.isBeingDismissed { current = presented }
        return current
    }
}
#endif
