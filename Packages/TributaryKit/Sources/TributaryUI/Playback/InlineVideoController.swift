import AVFoundation
import Observation
import TributaryModel

/// Drives one inline video: a looping preview while it's the feed's active video (when autoplay
/// is allowed), and normal playback with controls once the reader taps it.
///
/// A single player item is used for both modes, so switching from preview to playback carries on
/// from the current frame. While the player is shown full screen or in Picture in Picture it's
/// owned by the system UI: the feed scrolling away or the tile disappearing doesn't stop it.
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
    /// The player has a frame on screen; until then the still image stays visible (no black flash).
    var isReadyForDisplay = false
    /// Full screen or Picture in Picture.
    private(set) var isPresentedExternally = false

    /// Called when the user changes mute through the system controls.
    @ObservationIgnored var onMuteChanged: ((Bool) -> Void)?

    @ObservationIgnored private var resourceLoader: TDLibResourceLoader?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    /// The last mute state we set ourselves, so only the user's own changes reach `onMuteChanged`.
    @ObservationIgnored private var programmaticMute: Bool?

    /// Controllers playing full screen / in PiP stay alive even if their tile is torn down.
    private static var retained: [ObjectIdentifier: InlineVideoController] = [:]
    /// Only one video plays with sound at a time.
    private static weak var audible: InlineVideoController?

    func startPreview(file: FileRef, mimeType: String, loader: MediaLoader, muted: Bool) {
        switch mode {
        case .preview:
            player?.isMuted = muted
            player?.play()
        case .playing:
            break
        case .idle:
            prepare(file: file, mimeType: mimeType, loader: loader)
            setMuted(muted)
            player?.play()
            mode = .preview
        }
    }

    /// The reader tapped the video: controls appear and it plays with sound.
    func play(file: FileRef, mimeType: String, loader: MediaLoader) {
        if player == nil { prepare(file: file, mimeType: mimeType, loader: loader) }
        setMuted(false)
        player?.play()
        mode = .playing
    }

    func setMuted(_ muted: Bool) {
        guard let player else { return }
        programmaticMute = muted
        player.isMuted = muted
        if muted {
            if Self.audible === self { Self.audible = nil; AudioSessionCoordinator.deactivate() }
        } else {
            if let other = Self.audible, other !== self { other.pause() }
            Self.audible = self
            AudioSessionCoordinator.activateForSound()
        }
    }

    /// The tile scrolled away or lost the feed's focus: previews stop, playback pauses.
    func leftScreen() {
        guard !isPresentedExternally else { return }
        switch mode {
        case .preview: stop()
        case .playing: pause()
        case .idle: break
        }
    }

    func pause() {
        guard !isPresentedExternally else { return }
        player?.pause()
        if Self.audible === self { Self.audible = nil; AudioSessionCoordinator.deactivate() }
    }

    func stop() {
        guard !isPresentedExternally else { return }
        player?.pause()
        if Self.audible === self { Self.audible = nil; AudioSessionCoordinator.deactivate() }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        observations = []
        player?.replaceCurrentItem(with: nil)
        player = nil
        resourceLoader = nil
        isReadyForDisplay = false
        mode = .idle
    }

    /// Reported by the player surface when full screen or Picture in Picture starts or ends.
    func setPresentedExternally(_ presented: Bool) {
        isPresentedExternally = presented
        let id = ObjectIdentifier(self)
        if presented {
            Self.retained[id] = self
            mode = .playing
        } else {
            Self.retained[id] = nil
        }
    }

    private func prepare(file: FileRef, mimeType: String, loader: MediaLoader) {
        let (asset, resourceLoader) = StreamingAsset.make(file: file, mimeType: mimeType, loader: loader)
        self.resourceLoader = resourceLoader
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 3
        let player = AVPlayer(playerItem: item)
        player.preventsDisplaySleepDuringVideoPlayback = true
        player.actionAtItemEnd = .pause
        isReadyForDisplay = false

        observations = [
            // The system controls' mute button changes the shared preference too.
            player.observe(\.isMuted, options: [.new]) { [weak self] player, _ in
                let muted = player.isMuted
                Task { @MainActor in
                    guard let self, muted != self.programmaticMute else { return }
                    self.programmaticMute = nil
                    self.onMuteChanged?(muted)
                }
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
            if Self.audible === self, !isPresentedExternally {
                Self.audible = nil
                AudioSessionCoordinator.deactivate()
            }
        case .idle:
            break
        }
    }
}

/// Like the official apps, only one feed video autoplays at a time: the first one to become
/// visible keeps playing until it leaves the screen, then the next visible one takes over.
@MainActor
final class InlineVideoFocus {
    static let shared = InlineVideoFocus()

    private struct Entry {
        let id: ObjectIdentifier
        let activate: () -> Void
        let deactivate: () -> Void
    }

    private var visible: [Entry] = []
    private var activeID: ObjectIdentifier?

    func becameVisible(_ id: ObjectIdentifier, activate: @escaping () -> Void, deactivate: @escaping () -> Void) {
        visible.removeAll { $0.id == id }
        visible.append(Entry(id: id, activate: activate, deactivate: deactivate))
        if activeID == nil { promote() }
    }

    func becameHidden(_ id: ObjectIdentifier) {
        let wasActive = activeID == id
        visible.first { $0.id == id }?.deactivate()
        visible.removeAll { $0.id == id }
        if wasActive {
            activeID = nil
            promote()
        }
    }

    /// A tapped video becomes the active one.
    func take(_ id: ObjectIdentifier) {
        guard activeID != id else { return }
        if let current = visible.first(where: { $0.id == activeID }) { current.deactivate() }
        activeID = id
    }

    func isActive(_ id: ObjectIdentifier) -> Bool { activeID == id }

    private func promote() {
        guard let next = visible.first else { return }
        activeID = next.id
        next.activate()
    }
}
