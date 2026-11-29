import Foundation
import Observation
import TributaryData
import TributaryModel

@MainActor
@Observable
public final class CommentsViewModel {
    public enum Phase: Equatable {
        case loading
        case loaded
        case failed(DisplayableError)
    }

    public let postID: Post.ID
    public private(set) var phase: Phase = .loading
    public private(set) var thread: CommentThread?
    public private(set) var comments: [Comment] = []
    public private(set) var hasOlder = false
    public private(set) var isLoadingOlder = false
    public private(set) var replyingTo: Comment?
    /// Bumped whenever the user sends, so the view can scroll to the bottom.
    public private(set) var sentCount = 0
    /// Plain text plus custom emoji, as edited in the composer.
    public var draft = StyledText.empty
    public private(set) var emojiSets: [CustomEmojiSet]?
    public private(set) var isPremium = false
    public private(set) var attachments: [OutgoingAttachment] = []
    public private(set) var isPreparingAttachments = false
    public var banner: DisplayableError?

    private let repository: any CommentsRepository
    private let reactions: any ReactionsRepository
    private let polls: any PollsRepository
    private let emoji: any EmojiRepository
    private var eventsTask: Task<Void, Never>?
    private var availableReactionsCache: [ReactionKind]?
    /// Temporary ids of pending comments the server already confirmed.
    private var confirmedPendingIDs: Set<Int64> = []

    public init(postID: Post.ID, comments: any CommentsRepository, reactions: any ReactionsRepository,
                polls: any PollsRepository, emoji: any EmojiRepository) {
        self.postID = postID
        self.repository = comments
        self.reactions = reactions
        self.polls = polls
        self.emoji = emoji
    }

    var canSend: Bool {
        thread != nil && !isPreparingAttachments
            && (!draft.isBlank || !attachments.isEmpty)
    }

    func load(post: Post) async {
        guard thread == nil else {
            if eventsTask == nil {
                // Suspected: after leaving and returning, live updates are never restarted.
                AuditLog.logger.error("[comments-events] screen reappeared with live updates stopped; new comments won't show")
            }
            if case .failed = phase {
                AuditLog.logger.error("[comments-retry] load skipped after an earlier failure; the screen stays failed")
            }
            return
        }
        phase = .loading
        do {
            let thread = try await repository.thread(for: post)
            self.thread = thread
            startEvents(thread)
            let page = try await repository.comments(in: thread, olderThan: nil)
            let dropped = Set(comments.map(\.id)).subtracting(page.map(\.id))
            if !dropped.isEmpty {
                // Suspected: live comments that arrived before the first page are overwritten.
                AuditLog.logger.error("[comments-first-page] first page replaced \(dropped.count) live comment(s) that arrived while it loaded")
            }
            comments = page
            hasOlder = !page.isEmpty
            phase = .loaded
            await repository.markRead(page, in: thread)
        } catch {
            phase = .failed(.wrap(error))
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    func loadOlderIfNeeded(_ comment: Comment) async {
        guard hasOlder, !isLoadingOlder, let thread, comment.id == comments.first?.id else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let older = try await repository.comments(in: thread, olderThan: comment.id)
            let known = Set(comments.map(\.id))
            comments.insert(contentsOf: older.filter { !known.contains($0.id) }, at: 0)
            hasOlder = !older.isEmpty
        } catch {
            banner = .wrap(error)
        }
    }

    // MARK: Composing

    func reply(to comment: Comment) { replyingTo = comment }
    func cancelReply() { replyingTo = nil }

    func send() {
        guard canSend, let thread else { return }
        let text = draft.trimmed()
        let replyID = replyingTo?.id
        let outgoing = attachments
        draft = .empty
        replyingTo = nil
        attachments = []
        Task {
            do {
                let pending = try await repository.send(text, attachments: outgoing, replyingTo: replyID, in: thread)
                for comment in pending where !confirmedPendingIDs.contains(comment.id) { upsert(comment) }
                sentCount += 1
            } catch {
                draft = text
                attachments = outgoing
                banner = .wrap(error)
            }
        }
    }

    // MARK: Custom emoji

    func loadEmojiSets() async {
        guard emojiSets == nil else { return }
        isPremium = await emoji.isPremium()
        emojiSets = (try? await emoji.customEmojiSets()) ?? []
    }

    // MARK: Attachments

    func addAttachments(_ loader: @escaping @Sendable () async throws -> [OutgoingAttachment]) {
        isPreparingAttachments = true
        Task {
            defer { isPreparingAttachments = false }
            do {
                attachments += try await loader()
                // Telegram albums hold at most 10 items.
                if attachments.count > 10 { attachments = Array(attachments.prefix(10)) }
            } catch {
                banner = .wrap(error)
            }
        }
    }

    func removeAttachment(_ attachment: OutgoingAttachment) {
        attachments.removeAll { $0.id == attachment.id }
    }

    // MARK: Polls

    func vote(_ options: [Int], in comment: Comment) {
        Task {
            do { try await polls.vote(options, chatID: comment.chatID, messageID: comment.id) } catch { banner = .wrap(error) }
        }
    }

    // MARK: Reactions

    func toggleReaction(_ kind: ReactionKind, on comment: Comment) {
        guard let index = comments.firstIndex(where: { $0.id == comment.id }) else { return }
        let previous = comments[index].reactions
        let wasChosen = previous.first { $0.kind == kind }?.isChosen ?? false
        comments[index].reactions = previous.toggling(kind)
        Task {
            do {
                try await reactions.toggle(kind, isChosen: wasChosen, chatID: comment.chatID, messageID: comment.id)
            } catch {
                if let index = comments.firstIndex(where: { $0.id == comment.id }) { comments[index].reactions = previous }
                banner = .wrap(error)
            }
        }
    }

    func availableReactions(for comment: Comment) async -> [ReactionKind] {
        if let availableReactionsCache { return availableReactionsCache }
        let kinds = (try? await reactions.availableReactions(chatID: comment.chatID, messageID: comment.id)) ?? []
        availableReactionsCache = kinds
        return kinds
    }

    // MARK: Presentation helpers

    func replyPreview(for comment: Comment) -> ReplyPreview? {
        guard let id = comment.replyToID else { return nil }
        guard let target = comments.first(where: { $0.id == id }) else {
            return ReplyPreview(messageID: id, authorName: String(localized: "Reply"), snippet: String(localized: "Earlier comment"))
        }
        return ReplyPreview(messageID: id, authorName: target.author.name, snippet: target.snippet)
    }

    func grouping(at index: Int) -> (isFirst: Bool, isLast: Bool) {
        func sameRun(_ a: Comment, _ b: Comment) -> Bool {
            a.author.id == b.author.id && abs(a.date.timeIntervalSince(b.date)) < 300
        }
        let comment = comments[index]
        let isFirst = index == 0 || !sameRun(comments[index - 1], comment)
        let isLast = index == comments.count - 1 || !sameRun(comments[index + 1], comment)
        return (isFirst, isLast)
    }

    // MARK: Live updates

    private func startEvents(_ thread: CommentThread) {
        let stream = repository.events(in: thread)
        eventsTask = Task { [weak self] in
            for await event in stream {
                guard !Task.isCancelled else { break }
                self?.apply(event)
            }
        }
    }

    private func apply(_ event: CommentEvent) {
        switch event {
        case .inserted(let comment):
            upsert(comment)
            if let thread, !comment.isOutgoing { Task { await repository.markRead([comment], in: thread) } }
        case .sent(let oldID, let comment):
            confirmedPendingIDs.insert(oldID)
            if let index = comments.firstIndex(where: { $0.id == oldID }) {
                comments[index] = comment
            } else {
                upsert(comment)
            }
        case .failed(let oldID, let error):
            comments.removeAll { $0.id == oldID }
            banner = error
        case .updated(let comment):
            if let index = comments.firstIndex(where: { $0.id == comment.id }) { comments[index] = comment }
        case .reactionsChanged(let messageID, let reactions):
            if let index = comments.firstIndex(where: { $0.id == messageID }) { comments[index].reactions = reactions }
        case .deleted(let ids):
            let deleted = Set(ids)
            comments.removeAll { deleted.contains($0.id) }
        case .pollChanged(let poll):
            for index in comments.indices where comments[index].attachments.containsPoll(id: poll.id) {
                comments[index].attachments = comments[index].attachments.replacingPoll(poll)
            }
        }
    }

    private func upsert(_ comment: Comment) {
        if let index = comments.firstIndex(where: { $0.id == comment.id }) {
            comments[index] = comment
        } else {
            comments.append(comment)
        }
    }
}

private extension Comment {
    var snippet: String {
        if !text.isEmpty { return text.string }
        if let first = media.first {
            switch first.kind {
            case .photo: return String(localized: "Photo")
            case .video: return String(localized: "Video")
            case .animation: return String(localized: "GIF")
            }
        }
        return String(localized: "Attachment")
    }
}
