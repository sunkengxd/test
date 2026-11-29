import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

public protocol EmojiRepository: Sendable {
    /// Sending custom emoji requires Telegram Premium.
    func isPremium() async -> Bool
    /// The user's installed custom emoji packs, in their order.
    func customEmojiSets() async throws -> [CustomEmojiSet]
}

actor TDLibEmojiRepository: EmojiRepository {
    private let client: TelegramClient
    private var cachedSets: [CustomEmojiSet]?

    init(client: TelegramClient) {
        self.client = client
    }

    func isPremium() async -> Bool {
        (try? await client.api.getMe())?.isPremium ?? false
    }

    func customEmojiSets() async throws -> [CustomEmojiSet] {
        if let cachedSets { return cachedSets }
        let api = client.api!
        let installed = try await td { try await api.getInstalledStickerSets(stickerType: .stickerTypeCustomEmoji) }
        var sets: [CustomEmojiSet] = []
        for info in installed.sets {
            guard let set = try? await api.getStickerSet(setId: info.id) else { continue }
            let items = set.stickers.compactMap { sticker -> CustomEmojiSet.Item? in
                guard case .stickerFullTypeCustomEmoji(let emoji) = sticker.fullType else { return nil }
                return CustomEmojiSet.Item(id: emoji.customEmojiId.rawValue, sticker: StickerMedia(sticker))
            }
            sets.append(CustomEmojiSet(id: set.id.rawValue, title: set.title, items: items))
        }
        cachedSets = sets
        return sets
    }
}
