import AVFoundation
import Observation
import SwiftUI
import TributaryModel

/// App-wide audio player for voice messages and music files: one item plays at a time.
@MainActor
@Observable
public final class AudioPlaybackController {
    public enum State: Equatable {
        case idle
        case loading
        case playing
        case paused
    }

    public private(set) var currentID: Int?
    public private(set) var state: State = .idle
    public private(set) var progress: Double = 0
    public private(set) var elapsed: TimeInterval = 0

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var delegate: FinishDelegate?

    public init() {}

    public func state(for file: FileRef) -> State {
        currentID == file.id ? state : .idle
    }

    public func progress(for file: FileRef) -> Double {
        currentID == file.id ? progress : 0
    }

    /// Plays, pauses or resumes the given file.
    public func toggle(_ file: FileRef, isVoice: Bool, loader: MediaLoader) {
        if currentID == file.id, let player {
            if player.isPlaying { player.pause(); state = .paused } else { player.play(); state = .playing }
            return
        }
        stop()
        currentID = file.id
        state = .loading
        Task {
            guard let url = await loader.url(for: file, priority: .playback), currentID == file.id else {
                if currentID == file.id { stop() }
                return
            }
            do {
                let playable = isVoice ? try await OggOpusDecoder.decodedFile(for: url, cacheKey: "\(file.id)") : url
                guard currentID == file.id else { return }
                try start(playable)
            } catch {
                stop()
            }
        }
    }

    /// Seek within the current item (0...1).
    public func seek(to fraction: Double) {
        guard let player else { return }
        player.currentTime = player.duration * fraction
        tick()
    }

    public func stop() {
        player?.stop()
        player = nil
        ticker?.invalidate()
        ticker = nil
        currentID = nil
        state = .idle
        progress = 0
        elapsed = 0
    }

    private func start(_ url: URL) throws {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let player = try AVAudioPlayer(contentsOf: url)
        let delegate = FinishDelegate { [weak self] in Task { @MainActor in self?.stop() } }
        player.delegate = delegate
        self.delegate = delegate
        self.player = player
        player.play()
        state = .playing
        ticker = Timer.scheduledTimer(withTimeInterval: 1 / 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let player, player.duration > 0 else { return }
        elapsed = player.currentTime
        progress = player.currentTime / player.duration
    }

    private final class FinishDelegate: NSObject, AVAudioPlayerDelegate {
        let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }
        func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { onFinish() }
    }
}

public extension EnvironmentValues {
    @Entry var audioPlayback: AudioPlaybackController? = nil
}
