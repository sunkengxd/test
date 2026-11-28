import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

public enum CommentEvent: Sendable {
    case inserted(Comment)
    /// A pending comment was confirmed by the server and got its final id.
    case sent(oldID: Int64, Comment)
    case failed(oldID: Int64, DisplayableError)
    case updated(Comment)
    case reactionsChanged(messageID: Int64, [Reaction])
    case deleted([Int64])
}

public protocol CommentsRepository: Sendable {
    func thread(for post: Post) async throws -> CommentThread
    /// Comments older than `olderThan` (or the newest ones), oldest first.
    func comments(in thread: CommentThread, olderThan: Int64?) async throws -> [Comment]
    func events(in thread: CommentThread) -> AsyncStream<CommentEvent>
    func send(_ text: String, replyingTo replyID: Int64?, in thread: CommentThread) async throws -> Comment
    func markRead(_ comments: [Comment], in thread: CommentThread) async
}

final class TDLibCommentsRepository: CommentsRepository {
    private let client: TelegramClient
    private let mapper: MessageMapper

    init(client: TelegramClient, mapper: MessageMapper) {
        self.client = client
        self.mapper = mapper
    }

    func thread(for post: Post) async throws -> CommentThread {
        let info = try await td {
            try await client.api.getMessageThread(chatId: post.id.chatID, messageId: post.anchorMessageID)
        }
        return CommentThread(
            chatID: info.chatId,
            threadID: info.messageThreadId,
            postChatID: post.id.chatID,
            postMessageID: post.anchorMessageID,
            totalCount: info.replyInfo?.replyCount ?? post.interactions.replies?.count ?? 0
        )
    }

    func comments(in thread: CommentThread, olderThan: Int64?) async throws -> [Comment] {
        var collected: [Message] = []
        var cursor = olderThan ?? 0
        // TDLib may return very few messages from its local cache on the first call; keep going a bit.
        for _ in 0..<4 {
            let page = try await td {
                try await client.api.getMessageThreadHistory(
                    chatId: thread.postChatID, fromMessageId: cursor, limit: 50,
                    messageId: thread.postMessageID, offset: 0
                )
            }
            let messages = (page.messages ?? []).filter { $0.id != thread.threadID && !collected.map(\.id).contains($0.id) }
            guard let oldest = messages.last else { break }
            collected += messages
            cursor = oldest.id
            if collected.count >= 30 { break }
        }

        var comments: [Comment] = []
        for message in collected.reversed() {
            comments.append(await mapper.comment(from: message, threadID: thread.threadID))
        }
        return comments
    }

    func events(in thread: CommentThread) -> AsyncStream<CommentEvent> {
        let updates = client.updates()
        let client = self.client
        let mapper = self.mapper

        func belongs(_ message: Message) -> Bool {
            guard message.chatId == thread.chatID, message.id != thread.threadID else { return false }
            if case .messageTopicThread(let topic) = message.topicId { return topic.messageThreadId == thread.threadID }
            if case .messageReplyToMessage(let reply) = message.replyTo { return reply.messageId == thread.threadID }
            return false
        }

        return AsyncStream { continuation in
            let task = Task {
                for await update in updates {
                    switch update.value {
                    case .updateNewMessage(let new) where belongs(new.message):
                        continuation.yield(.inserted(await mapper.comment(from: new.message, threadID: thread.threadID)))

                    case .updateMessageSendSucceeded(let sent) where sent.message.chatId == thread.chatID:
                        let comment = await mapper.comment(from: sent.message, threadID: thread.threadID)
                        continuation.yield(.sent(oldID: sent.oldMessageId, comment))

                    case .updateMessageSendFailed(let failure) where failure.message.chatId == thread.chatID:
                        continuation.yield(.failed(oldID: failure.oldMessageId, DisplayableError.from(failure.error)))

                    case .updateMessageContent(let change) where change.chatId == thread.chatID:
                        if let message = try? await client.api.getMessage(chatId: change.chatId, messageId: change.messageId) {
                            continuation.yield(.updated(await mapper.comment(from: message, threadID: thread.threadID)))
                        }

                    case .updateMessageInteractionInfo(let change) where change.chatId == thread.chatID:
                        continuation.yield(.reactionsChanged(messageID: change.messageId, [Reaction](change.interactionInfo?.reactions)))

                    case .updateDeleteMessages(let deletion) where deletion.chatId == thread.chatID && deletion.isPermanent:
                        continuation.yield(.deleted(deletion.messageIds))

                    default:
                        continue
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func send(_ text: String, replyingTo replyID: Int64?, in thread: CommentThread) async throws -> Comment {
        let content = InputMessageContent.inputMessageText(InputMessageText(
            clearDraft: true, linkPreviewOptions: nil, text: FormattedText(entities: [], text: text)
        ))
        let replyTo = replyID.map {
            InputMessageReplyTo.inputMessageReplyToMessage(
                InputMessageReplyToMessage(checklistTaskId: 0, messageId: $0, pollOptionId: "", quote: nil)
            )
        }
        let message = try await td {
            try await client.api.sendMessage(
                chatId: thread.chatID,
                inputMessageContent: content,
                options: nil,
                replyMarkup: nil,
                replyTo: replyTo,
                topicId: .messageTopicThread(MessageTopicThread(messageThreadId: thread.threadID))
            )
        }
        return await mapper.comment(from: message, threadID: thread.threadID)
    }

    func markRead(_ comments: [Comment], in thread: CommentThread) async {
        guard !comments.isEmpty else { return }
        _ = try? await client.api.viewMessages(
            chatId: thread.chatID, forceRead: true, messageIds: comments.map(\.id), source: .messageSourceMessageThreadHistory
        )
    }
}
