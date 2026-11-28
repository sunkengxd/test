import Foundation

public enum ReactionKind: Hashable, Sendable {
    case emoji(String)
    /// Custom emoji reactions; we render the fallback glyph.
    case custom(id: Int64, fallback: String)
    case paid

    public var glyph: String {
        switch self {
        case .emoji(let emoji): emoji
        case .custom(_, let fallback): fallback
        case .paid: "⭐️"
        }
    }
}

public struct Reaction: Hashable, Sendable, Identifiable {
    public var kind: ReactionKind
    public var count: Int
    public var isChosen: Bool
    public var recentReactors: [Peer.ID]

    public var id: ReactionKind { kind }

    public init(kind: ReactionKind, count: Int, isChosen: Bool, recentReactors: [Peer.ID] = []) {
        self.kind = kind
        self.count = count
        self.isChosen = isChosen
        self.recentReactors = recentReactors
    }
}

public extension Array where Element == Reaction {
    /// Optimistically toggles a reaction, keeping the array ordered by count like Telegram does.
    func toggling(_ kind: ReactionKind) -> [Reaction] {
        var result = self
        if let index = result.firstIndex(where: { $0.kind == kind }) {
            var reaction = result[index]
            reaction.isChosen.toggle()
            reaction.count += reaction.isChosen ? 1 : -1
            if reaction.count <= 0 { result.remove(at: index) } else { result[index] = reaction }
        } else {
            result.append(Reaction(kind: kind, count: 1, isChosen: true))
        }
        return result
    }
}
