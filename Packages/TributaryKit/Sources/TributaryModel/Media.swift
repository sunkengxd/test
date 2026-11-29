import Foundation

public struct PixelSize: Hashable, Sendable, Codable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// width / height, clamped so extreme media can't wreck the layout.
    public var aspectRatio: Double {
        guard width > 0, height > 0 else { return 4.0 / 3.0 }
        return min(max(Double(width) / Double(height), 0.56), 2.2)
    }
}

/// A visual item that can sit in a post's media mosaic.
public struct VisualMedia: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: Hashable, Sendable, Codable {
        case photo
        /// `file` is the full video; `duration` in seconds.
        case video(file: FileRef, duration: Int, supportsStreaming: Bool)
        /// Silent, looping clip (GIF).
        case animation(file: FileRef)
    }

    /// Unique within the post (the TDLib message id that carries it).
    public let id: Int64
    public var kind: Kind
    public var size: PixelSize
    /// Best still image to show in the feed (photo, or the video/animation thumbnail).
    public var still: FileRef?
    /// Full-resolution still for the viewer (photos only).
    public var fullStill: FileRef?
    public var preview: Data?
    public var hasSpoiler: Bool

    public init(id: Int64, kind: Kind, size: PixelSize, still: FileRef?, fullStill: FileRef?, preview: Data?, hasSpoiler: Bool) {
        self.id = id
        self.kind = kind
        self.size = size
        self.still = still
        self.fullStill = fullStill
        self.preview = preview
        self.hasSpoiler = hasSpoiler
    }
}

/// Non-visual attachments rendered as rows/cards.
public enum Attachment: Hashable, Sendable, Codable {
    case document(name: String, size: Int64, mimeType: String, file: FileRef)
    case audio(title: String, performer: String, duration: Int, file: FileRef)
    case voice(duration: Int, waveform: Data, file: FileRef)
    case sticker(StickerMedia)
    case poll(PollSummary)
    case link(LinkCard)
    case unsupported(label: String)
}

/// A sticker or custom emoji: a still image plus, when it's animated, the animation file.
public struct StickerMedia: Hashable, Sendable, Codable {
    public enum Animation: Hashable, Sendable, Codable {
        /// Telegram's gzipped Lottie (.tgs).
        case lottie(FileRef)
        /// WebM (VP9). AVFoundation can't decode it, so only the still is shown.
        case video(FileRef)
    }

    public var emoji: String
    public var size: PixelSize
    /// Static WebP sticker, or the thumbnail of an animated one.
    public var still: FileRef?
    public var animation: Animation?

    public init(emoji: String, size: PixelSize, still: FileRef?, animation: Animation?) {
        self.emoji = emoji
        self.size = size
        self.still = still
        self.animation = animation
    }
}

public struct PollSummary: Hashable, Sendable, Codable {
    public struct Option: Hashable, Sendable, Identifiable, Codable {
        /// TDLib's 0-based option identifier, used when voting.
        public var index: Int
        public var text: String
        public var votePercentage: Int
        public var voterCount: Int
        public var isChosen: Bool
        /// Quiz only: whether this is the right answer (known once results are visible).
        public var isCorrect: Bool
        public var id: Int { index }

        public init(index: Int, text: String, votePercentage: Int, voterCount: Int, isChosen: Bool, isCorrect: Bool) {
            self.index = index
            self.text = text
            self.votePercentage = votePercentage
            self.voterCount = voterCount
            self.isChosen = isChosen
            self.isCorrect = isCorrect
        }
    }

    public var id: Int64
    public var question: String
    /// In display order.
    public var options: [Option]
    public var totalVoters: Int
    public var isClosed: Bool
    public var isQuiz: Bool
    public var isAnonymous: Bool
    public var allowsMultipleAnswers: Bool
    public var allowsRevoting: Bool
    public var explanation: String?

    public init(
        id: Int64, question: String, options: [Option], totalVoters: Int, isClosed: Bool, isQuiz: Bool,
        isAnonymous: Bool, allowsMultipleAnswers: Bool, allowsRevoting: Bool, explanation: String?
    ) {
        self.id = id
        self.question = question
        self.options = options
        self.totalVoters = totalVoters
        self.isClosed = isClosed
        self.isQuiz = isQuiz
        self.isAnonymous = isAnonymous
        self.allowsMultipleAnswers = allowsMultipleAnswers
        self.allowsRevoting = allowsRevoting
        self.explanation = explanation
    }

    public var hasVoted: Bool { options.contains(where: \.isChosen) }
    public var showsResults: Bool { isClosed || hasVoted }
}

public extension Array where Element == Attachment {
    /// Replaces a poll's state everywhere it appears.
    func replacingPoll(_ poll: PollSummary) -> [Attachment] {
        map { attachment in
            if case .poll(let existing) = attachment, existing.id == poll.id { return .poll(poll) }
            return attachment
        }
    }

    func containsPoll(id: Int64) -> Bool {
        contains { if case .poll(let poll) = $0 { poll.id == id } else { false } }
    }
}

public struct LinkCard: Hashable, Sendable, Codable {
    public var url: URL
    public var siteName: String
    public var title: String
    public var summary: String
    public var image: FileRef?

    public init(url: URL, siteName: String, title: String, summary: String, image: FileRef?) {
        self.url = url
        self.siteName = siteName
        self.title = title
        self.summary = summary
        self.image = image
    }
}

/// One of the user's custom emoji packs.
public struct CustomEmojiSet: Identifiable, Hashable, Sendable {
    public struct Item: Identifiable, Hashable, Sendable {
        /// The custom emoji id used in text entities.
        public var id: Int64
        public var sticker: StickerMedia

        public init(id: Int64, sticker: StickerMedia) {
            self.id = id
            self.sticker = sticker
        }
    }

    public var id: Int64
    public var title: String
    public var items: [Item]

    public init(id: Int64, title: String, items: [Item]) {
        self.id = id
        self.title = title
        self.items = items
    }
}
