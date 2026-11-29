import AVFoundation
import Observation
import TributaryModel

/// Drives one inline video: a muted looping preview while it's on screen (when autoplay is
/// allowed), and normal playback with sound and controls once the reader taps it.
///
/// A single player item is used for both modes, so switching from preview to playback just
/// unmutes and carries on from the current frame.
@MainActor
@Observable
final class InlineVideoController {
    enum Mode: Equatable {
        case idle
        case preview
        case playing
    }

    private(set) var mode: Mode = .idle
    private(set) var player: AVPlayer?
    /// The first frame has rendered; until then the still image stays visible.
    private(set) var isReady = false

    @ObservationIgnored private var resourceLoader: TDLibResourceLoader?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    /// Only one video plays with sound at a time.
    private static weak var audible: InlineVideoController?

    func startPreview(file: FileRef, mimeType: String, loader: MediaLoader) {
        switch mode {
        case .preview: player?.play()
        case .playing: break
        case .idle:
            AudioSessionCoordinator.prepareForSilentPreviews()
            prepare(file: file, mimeType: mimeType, loader: loader)
            player?.isMuted = true
            player?.play()
            mode = .preview
        }
    }

    func playWithSound(file: FileRef, mimeType: String, loader: MediaLoader) {
        if player == nil { prepare(file: file, mimeType: mimeType, loader: loader) }
        if let other = Self.audible, other !== self { other.pause() }
        Self.audible = self
        AudioSessionCoordinator.activateForSound()
        player?.isMuted = false
        player?.play()
        mode = .playing
    }

    /// Scrolled away: previews stop, real playback pauses (keeping its position).
    func leftScreen() {
        switch mode {
        case .preview: stop()
        case .playing: pause()
        case .idle: break
        }
    }

    func pause() {
        player?.pause()
        if Self.audible === self {
            Self.audible = nil
            AudioSessionCoordinator.deactivate()
        }
    }

    func stop() {
        pause()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        observations = []
        player?.replaceCurrentItem(with: nil)
        player = nil
        resourceLoader = nil
        isReady = false
        mode = .idle
    }

    private func prepare(file: FileRef, mimeType: String, loader: MediaLoader) {
        let (asset, resourceLoader) = StreamingAsset.make(file: file, mimeType: mimeType, loader: loader)
        self.resourceLoader = resourceLoader
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 3
        let player = AVPlayer(playerItem: item)
        player.preventsDisplaySleepDuringVideoPlayback = true
        player.actionAtItemEnd = .pause

        observations = [
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
                guard player.timeControlStatus == .playing else { return }
                Task { @MainActor in self?.isReady = true }
            },
        ]
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.itemDidEnd() }
        }
        self.player = player
    }

    private func itemDidEnd() {
        switch mode {
        case .preview:
            // Loop previews in place.
            player?.seek(to: .zero) { [weak self] _ in Task { @MainActor in self?.player?.play() } }
        case .playing:
            // Leave the last frame up with controls; the system replay button takes it from here.
            if Self.audible === self {
                Self.audible = nil
                AudioSessionCoordinator.deactivate()
            }
        case .idle:
            break
        }
    }
}
