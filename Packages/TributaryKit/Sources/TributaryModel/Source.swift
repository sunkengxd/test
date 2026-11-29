import Foundation

/// A Telegram chat the user can add to their aggregated feed.
public struct Source: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: Hashable, Sendable, Codable {
        case channel
        case group
    }

    public typealias ID = Int64

    public let id: ID
    public var title: String
    public var kind: Kind
    public var avatar: Avatar
    public var unreadCount: Int

    public init(id: ID, title: String, kind: Kind, avatar: Avatar, unreadCount: Int) {
        self.id = id
        self.title = title
        self.kind = kind
        self.avatar = avatar
        self.unreadCount = unreadCount
    }
}

/// A Telegram chat folder, used to bulk-pick sources.
public struct SourceFolder: Identifiable, Hashable, Sendable {
    public let id: Int
    public var title: String

    public init(id: Int, title: String) {
        self.id = id
        self.title = title
    }
}
