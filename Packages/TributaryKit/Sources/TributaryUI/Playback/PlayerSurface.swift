#if os(macOS)
import AVKit
import SwiftUI
import AppKit

/// The Mac's video surface: AVPlayerView without its own controls, so the Mac shows the same
/// `VideoChrome` as iOS. (iOS uses `InlinePlayerSurface`, a bare player layer.)
struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    let fills: Bool
    /// A frame is on screen.
    let onReadyForDisplay: (Bool) -> Void

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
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
        view.videoGravity = fills ? .resizeAspectFill : .resizeAspect
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator {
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
    }
}
#endif
