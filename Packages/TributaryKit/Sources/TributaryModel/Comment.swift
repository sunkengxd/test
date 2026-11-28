import Foundation

public struct Comment: Identifiable, Hashable, Sendable {
    public let id: Int64
    public var chatID: Int64
    public var author: Peer
    public var date: Date
    public var editDate: Date?
    public var text: StyledText
    public var media: [VisualMedia]
    public var attachments: [Attachment]
    public var reactions: [Reaction]
    public var isOutgoing: Bool
    public var isPending: Bool
    /// Id of the comment this one replies to (nil when replying to the post itself).
    public var replyToID: Int64?

    public init(
        id: Int64, chatID: Int64, author: Peer, date: Date, editDate: Date?, text: StyledText,
        media: [VisualMedia], attachments: [Attachment], reactions: [Reaction], isOutgoing: Bool,
        isPending: Bool, replyToID: Int64?
    ) {
        self.id = id
        self.chatID = chatID
        self.author = author
        self.date = date
        self.editDate = editDate
        self.text = text
        self.media = media
        self.attachments = attachments
        self.reactions = reactions
        self.isOutgoing = isOutgoing
        self.isPending = isPending
        self.replyToID = replyToID
    }
}

public struct ReplyPreview: Hashable, Sendable {
    public var messageID: Int64
    public var authorName: String
    public var snippet: String

    public init(messageID: Int64, authorName: String, snippet: String) {
        self.messageID = messageID
        self.authorName = authorName
        self.snippet = snippet
    }
}

/// The discussion thread attached to a post.
public struct CommentThread: Hashable, Sendable {
    /// The discussion chat (linked supergroup for channels, the group itself otherwise).
    public let chatID: Int64
    public let threadID: Int64
    public let postChatID: Int64
    public let postMessageID: Int64
    public var totalCount: Int

    public init(chatID: Int64, threadID: Int64, postChatID: Int64, postMessageID: Int64, totalCount: Int) {
        self.chatID = chatID
        self.threadID = threadID
        self.postChatID = postChatID
        self.postMessageID = postMessageID
        self.totalCount = totalCount
    }
}

/// A local file the user picked to send with a comment.
public struct OutgoingAttachment: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case photo
        case video(duration: Int)
        case file(name: String)
    }

    public let id: UUID
    /// A copy inside the app's temporary directory (TDLib uploads it from there).
    public var url: URL
    public var kind: Kind
    public var size: PixelSize

    public init(id: UUID = UUID(), url: URL, kind: Kind, size: PixelSize) {
        self.id = id
        self.url = url
        self.kind = kind
        self.size = size
    }

    public var isVisual: Bool {
        if case .file = kind { false } else { true }
    }
}
