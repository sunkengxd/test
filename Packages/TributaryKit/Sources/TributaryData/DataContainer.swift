import Foundation
import TributaryModel
import TributaryTelegram

/// Composition root for the data layer: one per signed-in TDLib instance.
public final class DataContainer: Sendable {
    public let auth: any AuthRepository
    public let sources: any SourcesRepository
    public let feed: any FeedRepository
    public let comments: any CommentsRepository
    public let reactions: any ReactionsRepository
    public let media: any MediaRepository
    public let polls: any PollsRepository
    public let emoji: any EmojiRepository

    private let selection: SelectionStore

    public init(client: TelegramClient) {
        let peers = PeerStore(client: client)
        let mapper = MessageMapper(peers: peers)
        let selection = SelectionStore()

        self.selection = selection
        self.auth = TDLibAuthRepository(client: client)
        self.sources = TDLibSourcesRepository(client: client, peers: peers, selection: selection)
        self.feed = TDLibFeedRepository(client: client, mapper: mapper)
        self.comments = TDLibCommentsRepository(client: client, mapper: mapper)
        self.reactions = TDLibReactionsRepository(client: client)
        self.media = TDLibMediaRepository(client: client, customEmoji: CustomEmojiRepository(client: client))
        self.polls = TDLibPollsRepository(client: client)
        self.emoji = TDLibEmojiRepository(client: client)
    }

    /// Forget local, per-account state (call after logging out).
    public func resetLocalState() {
        selection.clear()
    }
}
