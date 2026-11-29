import Foundation
import TributaryModel
import TributaryTelegram

/// Composition root for the data layer: one per signed-in TDLib instance.
public final class DataContainer: Sendable {
    public let auth: any AuthRepository
    public let account: any AccountRepository
    public let sources: any SourcesRepository
    public let feed: any FeedRepository
    public let comments: any CommentsRepository
    public let reactions: any ReactionsRepository
    public let media: any MediaRepository
    public let polls: any PollsRepository
    public let emoji: any EmojiRepository

    private let selection: SelectionStore
    private let store: FeedStore

    public init(client: TelegramClient) {
        LocalFiles.root = client.filesDirectory.path(percentEncoded: false)
            .trimmingSuffix("/")

        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let database = FeedDatabase(url: support.appending(path: "Tributary/feed.sqlite"))
        let store = FeedStore(database: database)
        let peers = PeerStore(client: client)
        let mapper = MessageMapper(peers: peers)
        let selection = SelectionStore()
        let customEmoji = CustomEmojiRepository(client: client)
        let reactions = TDLibReactionsRepository(client: client, customEmoji: customEmoji)

        self.selection = selection
        self.store = store
        self.auth = TDLibAuthRepository(client: client)
        self.account = TDLibAccountRepository(client: client, peers: peers, database: database)
        self.sources = TDLibSourcesRepository(client: client, peers: peers, selection: selection, database: database)
        self.feed = TDLibFeedRepository(client: client, mapper: mapper, store: store, reactions: reactions)
        self.comments = TDLibCommentsRepository(client: client, mapper: mapper)
        self.reactions = reactions
        self.media = TDLibMediaRepository(client: client, customEmoji: customEmoji)
        self.polls = TDLibPollsRepository(client: client)
        self.emoji = TDLibEmojiRepository(client: client)
    }

    /// Forget local, per-account state (after logging out).
    public func resetLocalState() {
        selection.clear()
        store.wipe()
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
