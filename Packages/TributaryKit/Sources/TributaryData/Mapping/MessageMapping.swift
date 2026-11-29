import Foundation
@preconcurrency import TDLibKit
// TDLibKit declares its own `Date` (TDLib's day/month/year type), so Foundation's is spelled out here.
import TributaryModel

extension ReactionKind {
    init(_ type: ReactionType) {
        switch type {
        case .reactionTypeEmoji(let emoji): self = .emoji(emoji.emoji)
        case .reactionTypeCustomEmoji(let custom): self = .custom(id: custom.customEmojiId.rawValue, fallback: "✨")
        case .reactionTypePaid: self = .paid
        }
    }

    var reactionType: ReactionType? {
        switch self {
        case .emoji(let emoji): .reactionTypeEmoji(ReactionTypeEmoji(emoji: emoji))
        case .custom(let id, _): .reactionTypeCustomEmoji(ReactionTypeCustomEmoji(customEmojiId: TdInt64(id)))
        case .paid: nil
        }
    }
}

extension Array where Element == Reaction {
    init(_ reactions: MessageReactions?) {
        self = (reactions?.reactions ?? []).map {
            Reaction(kind: ReactionKind($0.type), count: $0.totalCount, isChosen: $0.isChosen,
                     recentReactors: $0.recentSenderIds.map(Peer.ID.init))
        }
    }
}

/// Builds domain values from TDLib messages, resolving names and avatars through the peer store.
struct MessageMapper: Sendable {
    let peers: PeerStore

    func interactions(_ info: MessageInteractionInfo?) async -> Post.Interactions {
        guard let info else { return .none }
        var replies: Post.Replies?
        if let replyInfo = info.replyInfo {
            replies = Post.Replies(
                count: replyInfo.replyCount,
                recentRepliers: await peers.peers(for: Array(replyInfo.recentReplierIds.prefix(3))),
                hasUnread: replyInfo.lastMessageId > replyInfo.lastReadInboxMessageId && replyInfo.lastReadInboxMessageId != 0
            )
        }
        return Post.Interactions(
            reactions: [Reaction](info.reactions),
            viewCount: info.viewCount,
            forwardCount: info.forwardCount,
            replies: replies
        )
    }

    func post(from message: Message) async -> Post? {
        guard message.schedulingState == nil, let source = await peers.source(for: message.chatId) else { return nil }

        let content = ContentMapping.map(message.content, messageID: message.id)
        let albumID = message.mediaAlbumId.rawValue
        var author: Peer?
        if !message.isChannelPost { author = await peers.peer(for: message.senderId) }
        var forwardedFrom: String?
        if let origin = message.forwardInfo?.origin { forwardedFrom = await peers.name(for: origin) }

        return Post(
            id: Post.ID(chatID: message.chatId, key: albumID != 0 ? albumID : message.id, isAlbum: albumID != 0),
            source: source,
            messageIDs: [message.id],
            anchorMessageID: message.id,
            date: Foundation.Date(timeIntervalSince1970: TimeInterval(message.date)),
            editDate: message.editDate > 0 ? Foundation.Date(timeIntervalSince1970: TimeInterval(message.editDate)) : nil,
            author: author,
            signature: message.authorSignature.isEmpty ? nil : message.authorSignature,
            forwardedFrom: forwardedFrom,
            text: message.content.formattedText.map(StyledText.init) ?? .empty,
            textAboveMedia: message.content.showsCaptionAboveMedia,
            media: content.media,
            attachments: content.attachments,
            interactions: await interactions(message.interactionInfo)
        )
    }

    /// Maps a newest-first batch and folds album items into single posts.
    func posts(from messages: [Message]) async -> [Post] {
        var result: [Post] = []
        var indexByID: [Post.ID: Int] = [:]
        for message in messages {
            guard let post = await post(from: message) else { continue }
            if let index = indexByID[post.id] {
                result[index] = result[index].merging(albumItem: post)
            } else {
                indexByID[post.id] = result.count
                result.append(post)
            }
        }
        return result
    }

    func comment(from message: Message, threadID: Int64) async -> Comment {
        let content = ContentMapping.map(message.content, messageID: message.id)
        var replyToID: Int64?
        if case .messageReplyToMessage(let reply) = message.replyTo, reply.messageId != threadID, reply.chatId == message.chatId {
            replyToID = reply.messageId
        }
        return Comment(
            id: message.id,
            chatID: message.chatId,
            author: await peers.peer(for: message.senderId),
            date: Foundation.Date(timeIntervalSince1970: TimeInterval(message.date)),
            editDate: message.editDate > 0 ? Foundation.Date(timeIntervalSince1970: TimeInterval(message.editDate)) : nil,
            text: message.content.formattedText.map(StyledText.init) ?? .empty,
            media: content.media,
            attachments: content.attachments.filter { if case .link = $0 { false } else { true } },
            reactions: [Reaction](message.interactionInfo?.reactions),
            isOutgoing: message.isOutgoing,
            isPending: message.sendingState != nil,
            replyToID: replyToID
        )
    }
}
