import Foundation

public enum ReactionKind: Hashable, Sendable, Codable {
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

public struct Reaction: Hashable, Sendable, Identifiable, Codable {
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
    /// Optimistically toggles a reaction (or adds a Star for `.paid`), keeping the array ordered by count like Telegram does.
    func toggling(_ kind: ReactionKind) -> [Reaction] {
        var result = self
        if kind == .paid {
            // Paid reactions only ever add a Star.
            if let index = result.firstIndex(where: { $0.kind == .paid }) {
                result[index].count += 1
                result[index].isChosen = true
            } else {
                result.insert(Reaction(kind: .paid, count: 1, isChosen: true), at: 0)
            }
            return result
        }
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

/// Telegram's animation set for a reaction, as the official apps use it: a static icon for chips,
/// an appear animation for the picker, and, when you react, the activate animation in place of the
/// icon plus a larger effect animation bursting around it.
public struct ReactionAnimations: Hashable, Sendable {
    public var staticIcon: StickerMedia
    /// Plays when the reaction shows up in the picker; ends on the reaction's resting pose.
    public var appear: StickerMedia?
    /// Telegram's large, double-tap variant (drawn bigger than the icon).
    public var activate: StickerMedia?
    public var effect: StickerMedia?
    /// Plays in the icon's own frame when a chip is tapped, ending on the resting pose.
    public var center: StickerMedia?
    /// The burst around the icon that goes with `center`, three times the icon's size.
    public var around: StickerMedia?

    public init(staticIcon: StickerMedia, appear: StickerMedia?, activate: StickerMedia?, effect: StickerMedia?,
                center: StickerMedia? = nil, around: StickerMedia? = nil) {
        self.staticIcon = staticIcon
        self.appear = appear
        self.activate = activate
        self.effect = effect
        self.center = center
        self.around = around
    }

    /// Files worth having on disk before the reader taps the reaction.
    public var tapFiles: [FileRef] {
        [center ?? activate, around ?? effect].compactMap { sticker in
            switch sticker?.animation {
            case .lottie(let file), .video(let file): file
            case nil: nil
            }
        }
    }
}
