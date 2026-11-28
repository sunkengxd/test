import Foundation
import Observation
import TributaryData
import TributaryModel
import TributaryTelegram
import TributaryUI

/// Owns the TDLib instance and data layer, and tracks whether the user is signed in.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case missingConfiguration
        case signedOut
        case signedIn
    }

    private(set) var phase: Phase
    private(set) var container: DataContainer?
    let playbackPolicy = PlaybackPolicy()
    let audioPlayback = AudioPlaybackController()
    private var client: TelegramClient?
    private var authTask: Task<Void, Never>?
    private let configuration: TelegramConfiguration?

    init() {
        configuration = TelegramConfiguration.fromMainBundle()
        phase = configuration == nil ? .missingConfiguration : .signedOut
        startSession()
    }

    var mediaLoader: MediaLoader {
        guard let media = container?.media else { return .unavailable }
        return MediaLoader(
            download: { file, priority in media.download(file, priority: DownloadPriority(priority)) },
            readRange: { file, offset, length in try? await media.read(file, offset: offset, length: length) },
            customEmoji: { ids in await media.customEmoji(ids) }
        )
    }

    func logOut() async {
        audioPlayback.stop()
        try? await container?.auth.logOut()
    }

    private func startSession() {
        guard let configuration else { return }
        let client = TelegramClient(configuration: configuration)
        let container = DataContainer(client: client)
        self.client = client
        self.container = container

        authTask?.cancel()
        authTask = Task { [weak self] in
            for await state in container.auth.states() {
                guard let self else { return }
                switch state {
                case .ready:
                    self.phase = .signedIn
                case .closed:
                    // TDLib instances can't be reused after closing (e.g. after logging out).
                    container.resetLocalState()
                    self.phase = .signedOut
                    self.startSession()
                    return
                case .loggingOut:
                    break
                default:
                    if self.phase == .signedIn { self.phase = .signedOut }
                }
            }
        }
    }
}

private extension DownloadPriority {
    init(_ priority: MediaLoader.Priority) {
        switch priority {
        case .avatar: self = .avatar
        case .preview: self = .preview
        case .full: self = .full
        case .playback: self = .playback
        }
    }
}
