import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

/// Resolves custom emoji ids (used in text and reactions) to stickers, with an in-memory cache.
actor CustomEmojiRepository {
    private let client: TelegramClient
    private var cache: [Int64: StickerMedia] = [:]

    init(client: TelegramClient) {
        self.client = client
    }

    func stickers(for ids: [Int64]) async -> [Int64: StickerMedia] {
        let missing = Array(Set(ids).subtracting(cache.keys))
        // TDLib accepts up to 200 ids per call.
        for start in stride(from: 0, to: missing.count, by: 200) {
            let batch = missing[start..<min(start + 200, missing.count)].map(TdInt64.init)
            guard let result = try? await client.api.getCustomEmojiStickers(customEmojiIds: batch) else { continue }
            for sticker in result.stickers {
                if case .stickerFullTypeCustomEmoji(let info) = sticker.fullType {
                    cache[info.customEmojiId.rawValue] = StickerMedia(sticker)
                }
            }
        }
        return cache.filter { ids.contains($0.key) }
    }
}
