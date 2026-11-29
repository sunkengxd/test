import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram
import os

private enum AnimationLog {
    static let logger = Logger(subsystem: "app.tributary", category: "Animation")
}

public protocol ReactionsRepository: Sendable {
    func availableReactions(chatID: Int64, messageID: Int64) async throws -> [ReactionKind]
    /// Telegram's animations for a reaction (nil for paid reactions).
    func animations(for kind: ReactionKind) async -> ReactionAnimations?
    /// Adds the reaction, or removes it when it's already chosen. `.paid` sends one Telegram Star.
    func toggle(_ kind: ReactionKind, isChosen: Bool, chatID: Int64, messageID: Int64) async throws
}

final class TDLibReactionsRepository: ReactionsRepository {
    private let client: TelegramClient
    private let customEmoji: CustomEmojiRepository
    private let cache = ReactionAnimationCache()

    init(client: TelegramClient, customEmoji: CustomEmojiRepository) {
        self.client = client
        self.customEmoji = customEmoji
    }

    func animations(for kind: ReactionKind) async -> ReactionAnimations? {
        if let cached = await cache.value(for: kind) { return cached }
        await client.waitUntilAuthorized()
        let animations: ReactionAnimations?
        switch kind {
        case .emoji(let emoji):
            let reaction: EmojiReaction
            do {
                reaction = try await client.api.getEmojiReaction(emoji: emoji)
            } catch {
                AnimationLog.logger.error("getEmojiReaction(\(emoji, privacy: .public)) failed: \(String(describing: error), privacy: .public)")
                return nil
            }
            animations = ReactionAnimations(
                staticIcon: StickerMedia(reaction.staticIcon),
                appear: Self.playable(StickerMedia(reaction.appearAnimation), role: "appear", of: kind),
                activate: Self.playable(StickerMedia(reaction.activateAnimation), role: "activate", of: kind),
                effect: Self.playable(StickerMedia(reaction.effectAnimation), role: "effect", of: kind),
                center: reaction.centerAnimation.flatMap { Self.playable(StickerMedia($0), role: "center", of: kind) },
                around: reaction.aroundAnimation.flatMap { Self.playable(StickerMedia($0), role: "around", of: kind) }
            )
        case .custom(let id, _):
            // Custom emoji play themselves, with one of Telegram's generic reaction effects.
            guard let sticker = await customEmoji.stickers(for: [id])[id] else { return nil }
            let effects = await cache.customEffects {
                ((try? await self.client.api.getCustomEmojiReactionAnimations())?.stickers ?? []).map(StickerMedia.init)
            }
            // A static custom emoji has nothing to play itself; it still gets the generic effect.
            let own = Self.playable(sticker, role: "activate", of: kind)
            animations = ReactionAnimations(staticIcon: sticker, appear: own, activate: own,
                                            effect: effects.compactMap { Self.playable($0, role: "effect", of: kind) }.randomElement())
        case .paid:
            animations = nil
        }
        if let animations { await cache.store(animations, for: kind) }
        return animations
    }

    func availableReactions(chatID: Int64, messageID: Int64) async throws -> [ReactionKind] {
        let available = try await td {
            try await client.api.getMessageAvailableReactions(chatId: chatID, messageId: messageID, rowSize: 8)
        }
        var seen = Set<ReactionKind>()
        return (available.topReactions + available.recentReactions + available.popularReactions)
            .map { ReactionKind($0.type) }
            .filter { $0 != .paid && seen.insert($0).inserted }
    }

    /// Only animated stickers can be played; a still image in an animation slot would leave the
    /// chip hiding its icon with nothing to show.
    private static func playable(_ sticker: StickerMedia, role: String, of kind: ReactionKind) -> StickerMedia? {
        guard sticker.animation == nil else { return sticker }
        AnimationLog.logger.notice("Reaction \(kind.glyph, privacy: .public): \(role, privacy: .public) is a still image, skipping it")
        return nil
    }

    func toggle(_ kind: ReactionKind, isChosen: Bool, chatID: Int64, messageID: Int64) async throws {
        if kind == .paid {
            // Paid reactions can't be taken back; each call sends one Star.
            try await td {
                _ = try await client.api.addPendingPaidMessageReaction(
                    chatId: chatID, messageId: messageID, starCount: 1, type: .paidReactionTypeRegular)
                _ = try await client.api.commitPendingPaidMessageReactions(chatId: chatID, messageId: messageID)
            }
            return
        }
        guard let type = kind.reactionType else { return }
        try await td {
            if isChosen {
                _ = try await client.api.removeMessageReaction(chatId: chatID, messageId: messageID, reactionType: type)
            } else {
                _ = try await client.api.addMessageReaction(
                    chatId: chatID, isBig: false, messageId: messageID, reactionType: type, updateRecentReactions: true
                )
            }
        }
    }
}

private actor ReactionAnimationCache {
    private var values: [ReactionKind: ReactionAnimations] = [:]
    private var effects: [StickerMedia]?

    func value(for kind: ReactionKind) -> ReactionAnimations? { values[kind] }
    func store(_ animations: ReactionAnimations, for kind: ReactionKind) { values[kind] = animations }

    func customEffects(load: () async -> [StickerMedia]) async -> [StickerMedia] {
        if let effects { return effects }
        let loaded = await load()
        effects = loaded
        return loaded
    }
}
