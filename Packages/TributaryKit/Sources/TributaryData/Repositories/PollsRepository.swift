import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

public protocol PollsRepository: Sendable {
    /// Votes for the given options (0-based TDLib option ids). An empty list retracts the vote.
    func vote(_ optionIndices: [Int], chatID: Int64, messageID: Int64) async throws
}

final class TDLibPollsRepository: PollsRepository {
    private let client: TelegramClient

    init(client: TelegramClient) {
        self.client = client
    }

    func vote(_ optionIndices: [Int], chatID: Int64, messageID: Int64) async throws {
        try await td { _ = try await client.api.setPollAnswer(chatId: chatID, messageId: messageID, optionIds: optionIndices) }
    }
}
