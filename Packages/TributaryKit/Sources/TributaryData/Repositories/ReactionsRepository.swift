import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

public protocol ReactionsRepository: Sendable {
    func availableReactions(chatID: Int64, messageID: Int64) async throws -> [ReactionKind]
    /// Adds the reaction, or removes it when it's already chosen.
    func toggle(_ kind: ReactionKind, isChosen: Bool, chatID: Int64, messageID: Int64) async throws
}

final class TDLibReactionsRepository: ReactionsRepository {
    private let client: TelegramClient

    init(client: TelegramClient) {
        self.client = client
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

    func toggle(_ kind: ReactionKind, isChosen: Bool, chatID: Int64, messageID: Int64) async throws {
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
