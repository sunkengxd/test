import AVFoundation
import Observation
import TributaryModel

/// Drives one inline video: a muted looping preview while it's on screen (when autoplay is
/// allowed), and normal playback with sound and controls once the reader taps it.
@MainActor
@Observable
final class InlineVideoController {
    enum Mode: Equatable {
        case idle
        case preview
        case playing
    }

    private(set) var mode: Mode = .idle
    private(set) var player: AVQueuePlayer?
    private(set) var isReady = false

    @ObservationIgnored private var looper: AVPlayerLooper?
    @ObservationIgnored private var resourceLoader: TDLibResourceLoader?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?

    /// Only one video plays with sound at a time.
    private static weak var audible: InlineVideoController?

    func startPreview(file: FileRef, mimeType: String, loader: MediaLoader) {
        guard mode == .idle else {
            if mode == .preview { player?.play() }
            return
        }
        prepare(file: file, mimeType: mimeType, loader: loader, looping: true)
        player?.isMuted = true
        player?.play()
        mode = .preview
    }

    func playWithSound(file: FileRef, mimeType: String, loader: MediaLoader) {
        if player == nil { prepare(file: file, mimeType: mimeType, loader: loader, looping: false) }
        looper?.disableLooping()
        looper = nil
        if let other = Self.audible, other !== self { other.pause() }
        Self.audible = self
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        player?.isMuted = false
        player?.play()
        mode = .playing
    }

    /// Scrolled away: previews stop, real playback pauses (keeps its position).
    func leftScreen() {
        switch mode {
        case .preview: stop()
        case .playing: player?.pause()
        case .idle: break
        }
    }

    func pause() {
        player?.pause()
    }

    func stop() {
        player?.pause()
        looper?.disableLooping()
        looper = nil
        statusObservation = nil
        player = nil
        resourceLoader = nil
        isReady = false
        mode = .idle
    }

    private func prepare(file: FileRef, mimeType: String, loader: MediaLoader, looping: Bool) {
        let (asset, resourceLoader) = StreamingAsset.make(file: file, mimeType: mimeType, loader: loader)
        self.resourceLoader = resourceLoader
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 4
        let player = AVQueuePlayer()
        player.preventsDisplaySleepDuringVideoPlayback = false
        if looping {
            looper = AVPlayerLooper(player: player, templateItem: item)
        } else {
            player.insert(item, after: nil)
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let playing = player.timeControlStatus == .playing
            Task { @MainActor in if playing { self?.isReady = true } }
        }
        self.player = player
    }
}
