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
    case pollChanged(PollSummary)
}

/// Paginates the merged history of a fixed set of sources around an optional anchor.
public protocol FeedTimeline: Sendable {
    var hasOlder: Bool { get async }
    /// `false` once the timeline has caught up with the present.
    var hasNewer: Bool { get async }
    /// The next page below what's loaded, newest first.
    func olderPage() async throws -> [Post]
    /// The next page above what's loaded, newest first (ready to insert on top).
    func newerPage() async throws -> [Post]
}

public protocol FeedRepository: Sendable {
    /// Starts at `anchor` (inclusive, going down) when given; otherwise at the newest post.
    func timeline(for sourceIDs: Set<Source.ID>, anchor: FeedAnchor?) -> any FeedTimeline
    func events(for sourceIDs: Set<Source.ID>) -> AsyncStream<FeedEvent>
    /// Keeps the given chats "open" in TDLib so view counters and reactions stay live.
    func setActiveSources(_ sourceIDs: Set<Source.ID>) async
    /// Marks posts as seen (increments views, clears unread in Telegram).
    func markViewed(_ posts: [Post]) async
    func link(for post: Post) async -> URL?

    /// Reading position per feed scope ("all", or a single source), persisted across launches.
    func savedAnchor(scope: String) -> FeedAnchor?
    func saveAnchor(_ anchor: FeedAnchor?, scope: String)
}

struct MessageEntry: TimelineItem, @unchecked Sendable {
    let message: Message
    var timelineKey: TimelineKey { TimelineKey(date: message.date, sourceID: message.chatId, itemID: message.id) }
}

final class TDLibFeedRepository: FeedRepository {
    private let client: TelegramClient
    private let mapper: MessageMapper
    private let openChats = OpenChatsTracker()
    private let defaults = UserDefaults.standard

    init(client: TelegramClient, mapper: MessageMapper) {
        self.client = client
        self.mapper = mapper
    }

    func timeline(for sourceIDs: Set<Source.ID>, anchor: FeedAnchor?) -> any FeedTimeline {
        let client = self.client
        let pageSize = 30
        let anchorDate = anchor.map { Int($0.date.timeIntervalSince1970) }

        // The last message posted at or before the anchor, per chat (cached so both directions agree).
        let pivots = PivotCache { chatID in
            guard let anchorDate else { return nil }
            return try? await client.api.getChatMessageByDate(chatId: chatID, date: anchorDate)
        }

        let older = TimelineMerger<MessageEntry>(sourceIDs: Array(sourceIDs), direction: .older) { chatID, cursor in
            if let cursor {
                let page = try await client.api.getChatHistory(
                    chatId: chatID, fromMessageId: cursor.message.id, limit: pageSize, offset: 0, onlyLocal: false)
                return (page.messages ?? []).map(MessageEntry.init)
            }
            guard anchorDate != nil else {
                let page = try await client.api.getChatHistory(
                    chatId: chatID, fromMessageId: 0, limit: pageSize, offset: 0, onlyLocal: false)
                return (page.messages ?? []).map(MessageEntry.init)
            }
            // Restoring: start with the pivot itself (offset -1 includes from_message_id).
            guard let pivot = await pivots.pivot(for: chatID) else { return [] }
            let page = try await client.api.getChatHistory(
                chatId: chatID, fromMessageId: pivot.id, limit: pageSize, offset: -1, onlyLocal: false)
            return (page.messages ?? []).filter { $0.id <= pivot.id }.map(MessageEntry.init)
        }

        var newer: TimelineMerger<MessageEntry>?
        if anchorDate != nil {
            newer = TimelineMerger(sourceIDs: Array(sourceIDs), direction: .newer) { chatID, cursor in
                let pivotID = await pivots.pivot(for: chatID)?.id
                // A chat with nothing before the anchor: walk forward from its very first message.
                let from = cursor?.message.id ?? pivotID ?? 1
                let includeFrom = cursor == nil && pivotID == nil
                let page = try await client.api.getChatHistory(
                    chatId: chatID, fromMessageId: from, limit: pageSize, offset: -pageSize, onlyLocal: false)
                return (page.messages ?? [])
                    .filter { $0.id > from || (includeFrom && $0.id == from) }
                    .map(MessageEntry.init)
            }
        }
        return MergedFeedTimeline(older: older, newer: newer, mapper: mapper)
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

                    case .updatePoll(let change):
                        continuation.yield(.pollChanged(PollSummary(change.poll)))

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

extension TDLibFeedRepository {
    private func anchorKey(_ scope: String) -> String { "feedAnchor.v1.\(scope)" }

    func savedAnchor(scope: String) -> FeedAnchor? {
        defaults.data(forKey: anchorKey(scope)).flatMap { try? JSONDecoder().decode(FeedAnchor.self, from: $0) }
    }

    func saveAnchor(_ anchor: FeedAnchor?, scope: String) {
        if let anchor, let data = try? JSONEncoder().encode(anchor) {
            defaults.set(data, forKey: anchorKey(scope))
        } else {
            defaults.removeObject(forKey: anchorKey(scope))
        }
    }
}

private actor OpenChatsTracker {
    private var open: Set<Int64> = []

    func diff(to target: Set<Int64>) -> (open: Set<Int64>, close: Set<Int64>) {
        defer { open = target }
        return (target.subtracting(open), open.subtracting(target))
    }
}

private actor PivotCache {
    private var resolved: [Int64: TDValue<Message>?] = [:]
    private let resolve: @Sendable (Int64) async -> Message?

    init(resolve: @escaping @Sendable (Int64) async -> Message?) {
        self.resolve = resolve
    }

    func pivot(for chatID: Int64) async -> Message? {
        if let cached = resolved[chatID] { return cached?.value }
        let message = await resolve(chatID)
        resolved[chatID] = .some(message.map(TDValue.init))
        return message
    }
}

private final class MergedFeedTimeline: FeedTimeline {
    private let older: TimelineMerger<MessageEntry>
    private let newer: TimelineMerger<MessageEntry>?
    private let mapper: MessageMapper

    init(older: TimelineMerger<MessageEntry>, newer: TimelineMerger<MessageEntry>?, mapper: MessageMapper) {
        self.older = older
        self.newer = newer
        self.mapper = mapper
    }

    var hasOlder: Bool {
        get async { await older.hasMore }
    }

    var hasNewer: Bool {
        get async { await newer?.hasMore ?? false }
    }

    func olderPage() async throws -> [Post] {
        let entries = try await td { try await older.nextPage(minimumCount: 20) }
        return await mapper.posts(from: entries.map(\.message))
    }

    func newerPage() async throws -> [Post] {
        guard let newer else { return [] }
        let entries = try await td { try await newer.nextPage(minimumCount: 15) }
        // The merger walks oldest → newest; the feed wants newest first.
        return await mapper.posts(from: entries.reversed().map(\.message))
    }
}
