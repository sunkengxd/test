import Foundation

/// A post in the aggregated feed. One post may span several Telegram messages (an album).
public struct Post: Identifiable, Hashable, Sendable, Codable {
    public struct ID: Hashable, Sendable, Codable {
        public let chatID: Int64
        /// The album id, or the message id for single messages. Albums keep a stable identity
        /// while their messages arrive one by one.
        public let key: Int64
        public let isAlbum: Bool

        public init(chatID: Int64, key: Int64, isAlbum: Bool) {
            self.chatID = chatID
            self.key = key
            self.isAlbum = isAlbum
        }
    }

    public struct Interactions: Hashable, Sendable, Codable {
        public var reactions: [Reaction]
        public var viewCount: Int
        public var forwardCount: Int
        /// `nil` when comments/replies aren't available for this post.
        public var replies: Replies?

        public init(reactions: [Reaction] = [], viewCount: Int = 0, forwardCount: Int = 0, replies: Replies? = nil) {
            self.reactions = reactions
            self.viewCount = viewCount
            self.forwardCount = forwardCount
            self.replies = replies
        }

        public static let none = Interactions()
    }

    public struct Replies: Hashable, Sendable, Codable {
        public var count: Int
        public var recentRepliers: [Peer]
        public var hasUnread: Bool

        public init(count: Int, recentRepliers: [Peer], hasUnread: Bool) {
            self.count = count
            self.recentRepliers = recentRepliers
            self.hasUnread = hasUnread
        }
    }

    public let id: ID
    public var source: Source
    /// All Telegram message ids composing this post, ascending.
    public var messageIDs: [Int64]
    /// Message whose reactions/comments represent the post (caption-bearing album item, or the message itself).
    public var anchorMessageID: Int64
    public var date: Date
    public var editDate: Date?
    /// Group posts have an author; channel posts may have a signature.
    public var author: Peer?
    public var signature: String?
    public var forwardedFrom: String?
    public var text: StyledText
    public var textAboveMedia: Bool
    public var media: [VisualMedia]
    public var attachments: [Attachment]
    public var interactions: Interactions

    public init(
        id: ID, source: Source, messageIDs: [Int64], anchorMessageID: Int64, date: Date, editDate: Date?,
        author: Peer?, signature: String?, forwardedFrom: String?, text: StyledText, textAboveMedia: Bool,
        media: [VisualMedia], attachments: [Attachment], interactions: Interactions
    ) {
        self.id = id
        self.source = source
        self.messageIDs = messageIDs
        self.anchorMessageID = anchorMessageID
        self.date = date
        self.editDate = editDate
        self.author = author
        self.signature = signature
        self.forwardedFrom = forwardedFrom
        self.text = text
        self.textAboveMedia = textAboveMedia
        self.media = media
        self.attachments = attachments
        self.interactions = interactions
    }

    public func contains(messageID: Int64) -> Bool { messageIDs.contains(messageID) }

    /// Folds another album item into this post, keeping items ordered by message id.
    public func merging(albumItem other: Post) -> Post {
        precondition(other.id == id, "Only items of the same album can be merged")
        var merged = self
        merged.messageIDs = Set(messageIDs).union(other.messageIDs).sorted()
        var mediaByID = Dictionary(media.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for item in other.media { mediaByID[item.id] = item }
        merged.media = mediaByID.values.sorted { $0.id < $1.id }
        merged.attachments = attachments + other.attachments.filter { !attachments.contains($0) }
        merged.date = min(date, other.date)
        if other.anchorMessageID == anchorMessageID {
            merged.text = other.text
            merged.textAboveMedia = other.textAboveMedia
            merged.interactions = other.interactions
            merged.editDate = other.editDate ?? editDate
        } else if text.isEmpty, !other.text.isEmpty {
            merged.text = other.text
            merged.textAboveMedia = other.textAboveMedia
            merged.anchorMessageID = other.anchorMessageID
            merged.interactions = other.interactions
            merged.editDate = other.editDate ?? editDate
        }
        return merged
    }

    /// Ordering for the reverse-chronological feed: newest first, ties broken deterministically.
    public static func newestFirst(_ lhs: Post, _ rhs: Post) -> Bool {
        if lhs.date != rhs.date { return lhs.date > rhs.date }
        if lhs.id.chatID != rhs.id.chatID { return lhs.id.chatID > rhs.id.chatID }
        return lhs.anchorMessageID > rhs.anchorMessageID
    }
}

/// Where the reader was in the feed: the post at the top of the screen.
public struct FeedAnchor: Codable, Hashable, Sendable {
    public var chatID: Int64
    public var key: Int64
    public var isAlbum: Bool
    public var date: Date

    public init(post: Post) {
        self.chatID = post.id.chatID
        self.key = post.id.key
        self.isAlbum = post.id.isAlbum
        self.date = post.date
    }

    public var postID: Post.ID { Post.ID(chatID: chatID, key: key, isAlbum: isAlbum) }
}
