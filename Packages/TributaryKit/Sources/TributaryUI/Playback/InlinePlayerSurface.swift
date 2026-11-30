#if os(iOS)
import AVKit
import SwiftUI
import UIKit

/// The video surface on iOS, in the feed and full screen: a bare `AVPlayerLayer`. Feed cells host
/// SwiftUI through `UIHostingConfiguration`, which can't contain view controllers (so no
/// `AVPlayerViewController`); the controls are `VideoChrome` everywhere, and Picture in Picture
/// goes through `ExternalPlayback`.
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

/// Picture in Picture from the video's player layer. Reports when it starts and ends, so the
/// controller keeps playing while the system owns the video.
@MainActor
final class ExternalPlayback: NSObject {
    /// True while Picture in Picture is up.
    var onPresentationChange: ((Bool) -> Void)?

    private weak var layerView: PlayerLayerView?
    private var pictureInPicture: AVPictureInPictureController?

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

#endif
