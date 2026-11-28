import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

public enum FeedEvent: Sendable {
    /// A brand-new post (or album item) arrived.
    case inserted(Post)
    /// A message changed; fold it into the post with the same id.
    case updated(Post)
    case interactionsChanged(chatID: Int64, messageID: Int64, Post.Interactions)
    case deleted(chatID: Int64, messageIDs: [Int64])
}

/// Paginates the merged history of a fixed set of sources, newest first.
public protocol FeedTimeline: Sendable {
    var hasMore: Bool { get async }
    func nextPage() async throws -> [Post]
}

public protocol FeedRepository: Sendable {
    func timeline(for sourceIDs: Set<Source.ID>) -> any FeedTimeline
    func events(for sourceIDs: Set<Source.ID>) -> AsyncStream<FeedEvent>
    /// Keeps the given chats "open" in TDLib so view counters and reactions stay live.
    func setActiveSources(_ sourceIDs: Set<Source.ID>) async
    /// Marks posts as seen (increments views, clears unread in Telegram).
    func markViewed(_ posts: [Post]) async
    func link(for post: Post) async -> URL?
}

struct MessageEntry: TimelineItem, @unchecked Sendable {
    let message: Message
    var timelineKey: TimelineKey { TimelineKey(date: message.date, sourceID: message.chatId, itemID: message.id) }
}

final class TDLibFeedRepository: FeedRepository {
    private let client: TelegramClient
    private let mapper: MessageMapper
    private let openChats = OpenChatsTracker()

    init(client: TelegramClient, mapper: MessageMapper) {
        self.client = client
        self.mapper = mapper
    }

    func timeline(for sourceIDs: Set<Source.ID>) -> any FeedTimeline {
        let client = self.client
        let merger = TimelineMerger<MessageEntry>(sourceIDs: Array(sourceIDs)) { chatID, olderThan in
            let history = try await client.api.getChatHistory(
                chatId: chatID, fromMessageId: olderThan?.message.id ?? 0, limit: 30, offset: 0, onlyLocal: false
            )
            return (history.messages ?? []).map(MessageEntry.init)
        }
        return MergedFeedTimeline(merger: merger, mapper: mapper)
    }

    func events(for sourceIDs: Set<Source.ID>) -> AsyncStream<FeedEvent> {
        let updates = client.updates()
        let client = self.client
        let mapper = self.mapper
        return AsyncStream { continuation in
            let task = Task {
                for await update in updates {
                    switch update.value {
                    case .updateNewMessage(let new) where sourceIDs.contains(new.message.chatId):
                        if let post = await mapper.post(from: new.message) { continuation.yield(.inserted(post)) }

                    case .updateMessageContent(let change) where sourceIDs.contains(change.chatId):
                        if let message = try? await client.api.getMessage(chatId: change.chatId, messageId: change.messageId),
                           let post = await mapper.post(from: message) {
                            continuation.yield(.updated(post))
                        }

                    case .updateMessageInteractionInfo(let change) where sourceIDs.contains(change.chatId):
                        let interactions = await mapper.interactions(change.interactionInfo)
                        continuation.yield(.interactionsChanged(chatID: change.chatId, messageID: change.messageId, interactions))

                    case .updateDeleteMessages(let deletion) where sourceIDs.contains(deletion.chatId) && deletion.isPermanent:
                        continuation.yield(.deleted(chatID: deletion.chatId, messageIDs: deletion.messageIds))

                    default:
                        continue
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func setActiveSources(_ sourceIDs: Set<Source.ID>) async {
        let (toOpen, toClose) = await openChats.diff(to: sourceIDs)
        for id in toOpen { _ = try? await client.api.openChat(chatId: id) }
        for id in toClose { _ = try? await client.api.closeChat(chatId: id) }
    }

    func markViewed(_ posts: [Post]) async {
        let byChat = Dictionary(grouping: posts, by: \.id.chatID)
        for (chatID, posts) in byChat {
            _ = try? await client.api.viewMessages(
                chatId: chatID, forceRead: true, messageIds: posts.flatMap(\.messageIDs), source: .messageSourceChatHistory
            )
        }
    }

    func link(for post: Post) async -> URL? {
        let link = try? await client.api.getMessageLink(
            chatId: post.id.chatID, checklistTaskId: nil, forAlbum: post.id.isAlbum, inMessageThread: false,
            mediaTimestamp: nil, messageId: post.anchorMessageID, pollOptionId: nil
        )
        return link.flatMap { URL(string: $0.link) }
    }
}

private actor OpenChatsTracker {
    private var open: Set<Int64> = []

    func diff(to target: Set<Int64>) -> (open: Set<Int64>, close: Set<Int64>) {
        defer { open = target }
        return (target.subtracting(open), open.subtracting(target))
    }
}

private final class MergedFeedTimeline: FeedTimeline {
    private let merger: TimelineMerger<MessageEntry>
    private let mapper: MessageMapper

    init(merger: TimelineMerger<MessageEntry>, mapper: MessageMapper) {
        self.merger = merger
        self.mapper = mapper
    }

    var hasMore: Bool {
        get async { await merger.hasMore }
    }

    func nextPage() async throws -> [Post] {
        let entries = try await td { try await merger.nextPage(minimumCount: 20) }
        return await mapper.posts(from: entries.map(\.message))
    }
}
