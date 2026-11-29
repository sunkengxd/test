import Foundation

/// Which timeline: everything selected, or a single source.
public enum FeedScope: Hashable, Sendable {
    case all
    case source(Source.ID)

    /// Stable key for persistence.
    public var key: String {
        switch self {
        case .all: "all"
        case .source(let id): "source.\(id)"
        }
    }

    public func includes(chatID: Int64, selected: Set<Source.ID>) -> Bool {
        switch self {
        case .all: selected.contains(chatID)
        case .source(let id): id == chatID
        }
    }
}

/// A committed state of one feed window, as stored on disk.
public struct FeedSnapshot: Equatable, Sendable {
    /// Newest first.
    public var posts: [Post]
    /// There may be posts between the newest stored post and the present.
    public var hasNewer: Bool
    /// There may be posts older than the oldest stored post.
    public var hasOlder: Bool
    /// Newest post date the reader has scrolled past.
    public var newestSeen: Date?

    public init(posts: [Post], hasNewer: Bool, hasOlder: Bool, newestSeen: Date?) {
        self.posts = posts
        self.hasNewer = hasNewer
        self.hasOlder = hasOlder
        self.newestSeen = newestSeen
    }

    public static let empty = FeedSnapshot(posts: [], hasNewer: false, hasOlder: true, newestSeen: nil)
}
