import Foundation

public struct PixelSize: Hashable, Sendable {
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
public struct VisualMedia: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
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
public enum Attachment: Hashable, Sendable {
    case document(name: String, size: Int64, mimeType: String, file: FileRef)
    case audio(title: String, performer: String, duration: Int, file: FileRef)
    case voice(duration: Int, waveform: Data, file: FileRef)
    case sticker(emoji: String, file: FileRef, size: PixelSize)
    case poll(PollSummary)
    case link(LinkCard)
    case unsupported(label: String)
}

public struct PollSummary: Hashable, Sendable {
    public struct Option: Hashable, Sendable {
        public var text: String
        public var votePercentage: Int
        public var isChosen: Bool

        public init(text: String, votePercentage: Int, isChosen: Bool) {
            self.text = text
            self.votePercentage = votePercentage
            self.isChosen = isChosen
        }
    }

    public var question: String
    public var options: [Option]
    public var totalVoters: Int
    public var isClosed: Bool
    public var isQuiz: Bool

    public init(question: String, options: [Option], totalVoters: Int, isClosed: Bool, isQuiz: Bool) {
        self.question = question
        self.options = options
        self.totalVoters = totalVoters
        self.isClosed = isClosed
        self.isQuiz = isQuiz
    }
}

public struct LinkCard: Hashable, Sendable {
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
