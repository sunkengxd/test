import Foundation
import Observation
import TributaryData
import TributaryModel
import TributaryTelegram
import TributaryUI

/// Owns the TDLib instance and data layer, and decides what the window shows.
///
/// Launch is optimistic: if the last session was signed in, the feed (from the local store) is
/// shown right away while TDLib starts in the background. The sign-in flow only appears if
/// Telegram reports the session is actually gone.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case missingConfiguration
        /// Plain background (matches the launch screen) while the first frame is prepared.
        case launching
        case signedOut
        case signedIn
    }

    private(set) var phase: Phase
    private(set) var container: DataContainer?
    /// The signed-in user, for the profile button (cached, then refreshed).
    private(set) var me: Peer?
    let playbackPolicy = PlaybackPolicy()
    let audioPlayback = AudioPlaybackController()

    private var client: TelegramClient?
    private var authTask: Task<Void, Never>?
    private let configuration: TelegramConfiguration?
    private static let signedInKey = "session.wasSignedIn"

    init() {
        configuration = TelegramConfiguration.fromMainBundle()
        phase = configuration == nil ? .missingConfiguration : .launching
        startSession()
    }

    var mediaLoader: MediaLoader {
        guard let media = container?.media, let reactions = container?.reactions else { return .unavailable }
        return MediaLoader(
            download: { file, priority in media.download(file, priority: DownloadPriority(priority)) },
            readRange: { file, offset, length in try? await media.read(file, offset: offset, length: length) },
            customEmoji: { ids in await media.customEmoji(ids) },
            cachedURL: { file in media.cachedURL(for: file) },
            prefetch: { files in media.prefetch(files) },
            reactionAnimations: { kind in await reactions.animations(for: kind) }
        )
    }

    func logOut() async {
        audioPlayback.stop()
        do {
            try await container?.auth.logOut()
        } catch {
            AuditLog.logger.error("[logout-error] logOut failed silently: \(String(describing: error), privacy: .public)")
        }
    }

    private func startSession() {
        guard let configuration else { return }
        let client = TelegramClient(configuration: configuration)
        let container = DataContainer(client: client)
        self.client = client
        self.container = container
        me = container.account.cachedUser()

        if UserDefaults.standard.bool(forKey: Self.signedInKey) {
            Task { await showFeed(container) }
        }

        authTask?.cancel()
        authTask = Task { [weak self] in
            for await state in container.auth.states() {
                guard let self else { return }
                switch state {
                case .ready:
                    UserDefaults.standard.set(true, forKey: Self.signedInKey)
                    if self.phase != .signedIn { await self.showFeed(container) }
                    self.me = await container.account.refreshUser() ?? self.me
                case .closed:
                    // TDLib instances can't be reused after closing (e.g. after logging out).
                    AuditLog.logger.notice("[logout-restart] session closing/closed: starting a new TDLib session now")
                    UserDefaults.standard.set(false, forKey: Self.signedInKey)
                    container.resetLocalState()
                    self.me = nil
                    self.phase = .signedOut
                    self.startSession()
                    return
                case .starting, .loggingOut:
                    break
                default:
                    // Waiting for a phone number, code, etc.: the session is gone.
                    if UserDefaults.standard.bool(forKey: Self.signedInKey) {
                        UserDefaults.standard.set(false, forKey: Self.signedInKey)
                        container.resetLocalState()
                        if let me = self.me {
                            // Suspected: the previous account's avatar survives the reset.
                            AuditLog.logger.error("[stale-account] session gone but user \(String(describing: me.id)) is still kept for the account button")
                        }
                    }
                    self.phase = .signedOut
                }
            }
        }
    }

    /// Decodes the first screen's images (briefly) so the feed appears finished, not loading.
    private func showFeed(_ container: DataContainer) async {
        showFeedCalls += 1
        if showFeedCalls > 1 {
            AuditLog.logger.notice("[launch-race] showFeed running \(self.showFeedCalls) times at once")
        }
        defer { showFeedCalls -= 1 }
        let firstScreen = Array(container.feed.snapshot(of: .all).posts.prefix(4))
        if let anchor = container.feed.savedAnchor(.all), !firstScreen.contains(where: { $0.id == anchor.postID }) {
            AuditLog.logger.notice("[launch-warmup] warming the newest posts, but the saved position is elsewhere")
        }
        let started = ContinuousClock.now
        await MediaPrefetcher.warm(firstScreen, loader: mediaLoader, timeout: .milliseconds(300))
        AuditLog.logger.notice("[launch-warmup] first-frame warm-up took \(String(describing: ContinuousClock.now - started), privacy: .public) (limit 300 ms)")
        if phase == .signedOut {
            // Suspected: the optimistic launch shows the feed over a session that's gone.
            AuditLog.logger.error("[launch-race] showing the feed although the session was found signed out meanwhile")
        }
        phase = .signedIn
    }

    private var showFeedCalls = 0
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
