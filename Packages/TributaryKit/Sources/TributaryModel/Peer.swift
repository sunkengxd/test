import Foundation

/// Visual identity shared by sources, users and comment authors.
public struct Avatar: Hashable, Sendable, Codable {
    /// Seed for the fallback gradient + name tint (Telegram accent color id, 0...6 for built-ins).
    public var colorSeed: Int
    public var initials: String
    public var photo: FileRef?
    /// Tiny blurred JPEG Telegram ships inline; shown while `photo` downloads.
    public var preview: Data?

    public init(colorSeed: Int, initials: String, photo: FileRef? = nil, preview: Data? = nil) {
        self.colorSeed = colorSeed
        self.initials = initials
        self.photo = photo
        self.preview = preview
    }

    public static func initials(for name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace }).prefix(2)
        let letters = words.compactMap { $0.first(where: { $0.isLetter || $0.isNumber }) }
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }
}

/// Someone who authored a comment or reacted: a user, or a chat posting on its own behalf.
public struct Peer: Identifiable, Hashable, Sendable, Codable {
    public enum ID: Hashable, Sendable, Codable {
        case user(Int64)
        case chat(Int64)
    }

    public let id: ID
    public var name: String
    public var avatar: Avatar

    public init(id: ID, name: String, avatar: Avatar) {
        self.id = id
        self.name = name
        self.avatar = avatar
    }

    public static func placeholder(_ id: ID) -> Peer {
        Peer(id: id, name: "", avatar: Avatar(colorSeed: 0, initials: ""))
    }
}
