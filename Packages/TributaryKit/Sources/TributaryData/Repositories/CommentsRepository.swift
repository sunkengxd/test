import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram
import os

private enum CommentsLog {
    static let logger = Logger(subsystem: "app.tributary", category: "Comments")
}

public enum CommentEvent: Sendable {
    case inserted(Comment)
    /// A pending comment was confirmed by the server and got its final id.
    case sent(oldID: Int64, Comment)
    case failed(oldID: Int64, DisplayableError)
    case updated(Comment)
    case reactionsChanged(messageID: Int64, [Reaction])
    case deleted([Int64])
    case pollChanged(PollSummary)
}

public protocol CommentsRepository: Sendable {
    func thread(for post: Post) async throws -> CommentThread
    /// Comments older than `olderThan` (or the newest ones), oldest first.
    func comments(in thread: CommentThread, olderThan: Int64?) async throws -> [Comment]
    func events(in thread: CommentThread) -> AsyncStream<CommentEvent>
    /// Sends text and/or attachments (as an album when there are several). Returns the pending comments.
    func send(_ text: StyledText, attachments: [OutgoingAttachment], replyingTo replyID: Int64?, in thread: CommentThread) async throws -> [Comment]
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
        let api = client.api!
        await client.waitUntilAuthorized()
        let channel = try await td { try await api.getChat(chatId: post.id.chatID) }

        // A channel's discussion group is usually a chat the user never opened. TDLib then has no
        // chat object for it and rejects its messages ("Receive messages in an unknown chat").
        // `getChat` only returns chats TDLib already has; `createSupergroupChat` makes it create
        // one for the linked supergroup (which loading the channel's full info tells it about).
        if case .chatTypeSupergroup(let supergroup) = channel.type,
           supergroup.isChannel,
           let fullInfo = try? await api.getSupergroupFullInfo(supergroupId: supergroup.supergroupId),
           fullInfo.linkedChatId != 0 {
            try await ensureChatExists(fullInfo.linkedChatId)
        }

        let info: MessageThreadInfo
        do {
            info = try await api.getMessageThread(chatId: post.id.chatID, messageId: post.anchorMessageID)
        } catch {
            CommentsLog.logger.error("getMessageThread(chat \(post.id.chatID), message \(post.anchorMessageID)) failed: \(String(describing: error), privacy: .public)")
            throw DisplayableError.from(error)
        }
        try await ensureChatExists(info.chatId)

        return CommentThread(
            chatID: info.chatId,
            threadID: info.messageThreadId,
            postChatID: post.id.chatID,
            postMessageID: post.anchorMessageID,
            totalCount: info.replyInfo?.replyCount ?? post.interactions.replies?.count ?? 0
        )
    }

    /// Supergroup chat ids are `-1_000_000_000_000 - supergroupID`.
    private func ensureChatExists(_ chatID: Int64) async throws {
        let api = client.api!
        if (try? await api.getChat(chatId: chatID)) != nil { return }
        let supergroupID = -chatID - 1_000_000_000_000
        guard supergroupID > 0 else { return }
        do {
            _ = try await api.createSupergroupChat(force: false, supergroupId: supergroupID)
        } catch {
            // Without a network round trip; TDLib fills in the rest as the thread loads.
            _ = try await td { try await api.createSupergroupChat(force: true, supergroupId: supergroupID) }
        }
    }

    func comments(in thread: CommentThread, olderThan: Int64?) async throws -> [Comment] {
        var collected: [Message] = []
        var cursor = olderThan ?? 0
        // TDLib may return very few messages from its local cache on the first call; keep going a bit.
        for _ in 0..<4 {
            // Ask where the thread lives: the discussion chat and its root message. Asking through the
            // channel post makes TDLib fetch the messages from the discussion group and then check them
            // against the channel, which fails with "Receive messages in an unexpected chat".
            let page: Messages
            do {
                page = try await client.api.getMessageThreadHistory(
                    chatId: thread.chatID, fromMessageId: cursor, limit: 50,
                    messageId: thread.threadID, offset: 0
                )
            } catch {
                CommentsLog.logger.error("getMessageThreadHistory(chat \(thread.chatID), thread \(thread.threadID)) failed: \(String(describing: error), privacy: .public)")
                throw DisplayableError.from(error)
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
                // Keep the discussion chat open so TDLib delivers its live updates (new comments,
                // reactions, edits) while the thread is on screen.
                _ = try? await client.api.openChat(chatId: thread.chatID)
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

                    case .updatePoll(let change):
                        continuation.yield(.pollChanged(PollSummary(change.poll)))

                    default:
                        continue
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
                if FeedOpenChats.shared.contains(thread.chatID) {
                    // Suspected: TDLib's open flag isn't counted, so this also closes it for the feed.
                    AuditLog.logger.error("[comments-close] closing chat \(thread.chatID), which the feed keeps open as a source; watch for its new posts/reactions no longer arriving live")
                }
                Task { _ = try? await client.api.closeChat(chatId: thread.chatID) }
            }
        }
    }

    func send(_ text: StyledText, attachments: [OutgoingAttachment], replyingTo replyID: Int64?, in thread: CommentThread) async throws -> [Comment] {
        let caption = text.isEmpty ? nil : FormattedText(text)
        let replyTo = replyID.map {
            InputMessageReplyTo.inputMessageReplyToMessage(
                InputMessageReplyToMessage(checklistTaskId: 0, messageId: $0, pollOptionId: "", quote: nil)
            )
        }
        let topic = MessageTopic.messageTopicThread(MessageTopicThread(messageThreadId: thread.threadID))

        // Telegram albums can't mix photos/videos with files, so those go out as separate groups.
        var groups = [attachments.filter(\.isVisual), attachments.filter { !$0.isVisual }].filter { !$0.isEmpty }
        if groups.isEmpty { groups = [[]] }

        var sent: [Message] = []
        for (groupIndex, group) in groups.enumerated() {
            let groupCaption = groupIndex == 0 ? caption : nil
            let contents: [InputMessageContent] = group.isEmpty
                ? [.inputMessageText(InputMessageText(clearDraft: true, linkPreviewOptions: nil,
                                                      text: caption ?? FormattedText(entities: [], text: "")))]
                : group.enumerated().map { index, attachment in
                    Self.content(for: attachment, caption: index == 0 ? groupCaption : nil)
                }

            if contents.count == 1 {
                let message = try await td {
                    try await client.api.sendMessage(chatId: thread.chatID, inputMessageContent: contents[0], options: nil,
                                                     replyMarkup: nil, replyTo: replyTo, topicId: topic)
                }
                sent.append(message)
            } else {
                let messages = try await td {
                    try await client.api.sendMessageAlbum(chatId: thread.chatID, inputMessageContents: contents, options: nil,
                                                          replyTo: replyTo, topicId: topic)
                }
                sent += messages.messages ?? []
            }
        }

        var comments: [Comment] = []
        for message in sent { comments.append(await mapper.comment(from: message, threadID: thread.threadID)) }
        return comments
    }

    private static func content(for attachment: OutgoingAttachment, caption: FormattedText?) -> InputMessageContent {
        let file = InputFile.inputFileLocal(InputFileLocal(path: attachment.url.path(percentEncoded: false)))
        switch attachment.kind {
        case .photo:
            return .inputMessagePhoto(InputMessagePhoto(
                caption: caption, hasSpoiler: false,
                photo: InputPhoto(addedStickerFileIds: [], height: attachment.size.height, photo: file,
                                  thumbnail: nil, video: nil, width: attachment.size.width),
                selfDestructType: nil, showCaptionAboveMedia: false
            ))
        case .video(let duration):
            return .inputMessageVideo(InputMessageVideo(
                caption: caption, hasSpoiler: false, selfDestructType: nil, showCaptionAboveMedia: false,
                video: InputVideo(addedStickerFileIds: [], cover: nil, duration: duration, height: attachment.size.height,
                                  startTimestamp: 0, supportsStreaming: true, thumbnail: nil, video: file,
                                  width: attachment.size.width)
            ))
        case .file:
            return .inputMessageDocument(InputMessageDocument(
                caption: caption,
                document: InputDocument(disableContentTypeDetection: false, document: file, thumbnail: nil)
            ))
        }
    }

    func markRead(_ comments: [Comment], in thread: CommentThread) async {
        guard !comments.isEmpty else { return }
        _ = try? await client.api.viewMessages(
            chatId: thread.chatID, forceRead: true, messageIds: comments.map(\.id), source: .messageSourceMessageThreadHistory
        )
    }
}

extension FormattedText {
    /// Outgoing text: plain characters plus custom emoji entities (the only formatting the composer produces).
    init(_ text: StyledText) {
        let entities = text.spans.compactMap { span -> TextEntity? in
            guard case .customEmoji(let id) = span.style else { return nil }
            return TextEntity(length: span.length, offset: span.offset,
                              type: .textEntityTypeCustomEmoji(TextEntityTypeCustomEmoji(customEmojiId: TdInt64(id))))
        }
        self.init(entities: entities, text: text.string)
    }
}
