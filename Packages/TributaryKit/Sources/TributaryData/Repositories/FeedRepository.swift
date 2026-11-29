import Foundation
@preconcurrency import TDLibKit
// TDLibKit declares its own `Date` (TDLib's day/month/year type), so Foundation's is spelled out here.
import TributaryModel
import TributaryTelegram

/// The feed, unidirectionally: Telegram (pages, live updates, your own actions) is written into the
/// feed store, and the UI renders whatever the store has committed. Nothing reaches the screen
/// that isn't on disk, so a relaunch starts exactly where the last session left off.
public protocol FeedRepository: Sendable {
    /// The stored feed for a scope, synchronously, for the first frame.
    func snapshot(of scope: FeedScope) -> FeedSnapshot
    /// The stored feed: the current value first, then every committed change.
    func observe(_ scope: FeedScope) -> AsyncStream<FeedSnapshot>

    /// Starts keeping a scope in sync: live updates, open chats, and the first page if the store is empty.
    func activate(_ scope: FeedScope, sources: Set<Source.ID>) async throws
    func deactivate() async
    /// The next page below the stored window.
    func loadOlder(_ scope: FeedScope) async throws
    /// The next page between the stored window and the present.
    func loadNewer(_ scope: FeedScope) async throws
    /// Replaces the window with a fresh read around `anchor` (or the present). Explicit actions only.
    func reload(_ scope: FeedScope, around anchor: FeedAnchor?) async throws

    /// Optimistic: the store changes immediately and is rolled back if Telegram refuses.
    func toggleReaction(_ kind: ReactionKind, on post: Post) async throws
    /// Marks posts as seen in Telegram, refreshes them once per session, and records reading progress.
    func postsBecameVisible(_ posts: [Post], in scope: FeedScope) async
    func link(for post: Post) async -> URL?

    /// Reading position per scope, persisted across launches.
    func savedAnchor(_ scope: FeedScope) -> FeedAnchor?
    func saveAnchor(_ anchor: FeedAnchor?, for scope: FeedScope)
}

struct MessageEntry: TimelineItem, @unchecked Sendable {
    let message: Message
    var timelineKey: TimelineKey { TimelineKey(date: message.date, sourceID: message.chatId, itemID: message.id) }
}

final class TDLibFeedRepository: FeedRepository, @unchecked Sendable {
    private let client: TelegramClient
    private let mapper: MessageMapper
    private let store: FeedStore
    private let reactions: any ReactionsRepository
    private let paging = PagingRegistry()
    private let openChats = OpenChatsTracker()
    private let lock = NSLock()
    private var selected: Set<Source.ID> = []
    private var activeScope: FeedScope?
    private var listener: Task<Void, Never>?
    private var trimmedScopes: Set<String> = []
    private var refreshedThisSession: Set<Post.ID> = []
    /// Audit: reaction toggles currently waiting for the server, per message and reaction.
    private var togglesInFlight: [String: Int] = [:]

    /// A restored window keeps at most this many posts below the reading position.
    private static let restoredWindowLimit = 150

    init(client: TelegramClient, mapper: MessageMapper, store: FeedStore, reactions: any ReactionsRepository) {
        self.client = client
        self.mapper = mapper
        self.store = store
        self.reactions = reactions
    }

    // MARK: Reading the store

    func snapshot(of scope: FeedScope) -> FeedSnapshot {
        trimForLaunchIfNeeded(scope)
        return store.snapshot(scope.key)
    }

    func observe(_ scope: FeedScope) -> AsyncStream<FeedSnapshot> {
        trimForLaunchIfNeeded(scope)
        return store.observe(scope.key)
    }

    /// The first time a scope is read in a session, the stored window is cut to start exactly at
    /// the saved reading position: the feed then opens there with no scrolling at all, and the
    /// posts above it are fetched fresh and inserted above, out of sight.
    private func trimForLaunchIfNeeded(_ scope: FeedScope) {
        let first = lock.withLock { trimmedScopes.insert(scope.key).inserted }
        guard first else { return }
        let anchor = savedAnchor(scope)
        store.update(scope.key) { window in
            guard !window.posts.isEmpty else { return }
            if let anchor, let index = window.posts.firstIndex(where: { $0.id == anchor.postID }) {
                window.posts.removeFirst(index)
            }
            if window.posts.count > Self.restoredWindowLimit {
                window.posts.removeLast(window.posts.count - Self.restoredWindowLimit)
                window.state.hasOlder = true
            }
            // Whatever was posted while the app was closed sits above the window.
            window.state.hasNewer = true
        }
    }

    // MARK: Syncing

    func activate(_ scope: FeedScope, sources: Set<Source.ID>) async throws {
        let (previous, previousScope) = lock.withLock { () -> (Set<Source.ID>, FeedScope?) in
            defer { selected = sources; activeScope = scope }
            return (selected, activeScope)
        }
        if let previousScope, previousScope != scope {
            AuditLog.logger.notice("[multi-window] feed activated for \(scope.key, privacy: .public), replacing \(previousScope.key, privacy: .public)")
        }
        startListening()
        await client.waitUntilAuthorized()
        await setOpenChats(sources)

        // The stored "All" window only stays valid if it was built from the same sources.
        let sourcesKey = "window.sources.\(scope.key)"
        let storedSources = store.database.value([Int64].self, forKey: sourcesKey).map(Set.init)
        store.database.setValue(sources.sorted(), forKey: sourcesKey)
        let sourcesChanged = storedSources != nil && storedSources != sources && scope == .all

        if sourcesChanged {
            // Removing sources just drops their posts; adding some invalidates the window's gaps.
            let added = !sources.subtracting(storedSources ?? []).isEmpty
            store.update(scope.key) { window in
                window.posts.removeAll { !sources.contains($0.id.chatID) }
            }
            await paging.reset(scope.key)
            if added {
                do {
                    try await reload(scope, around: savedAnchor(scope))
                } catch {
                    // Suspected: the new source set is already stored, so no later activate reloads.
                    AuditLog.logger.error("[source-added] reload after adding sources failed: \(String(describing: error), privacy: .public); stored sources already updated")
                    throw error
                }
                return
            }
        } else if previous != sources {
            await paging.reset(scope.key)
        }

        if store.snapshot(scope.key).posts.isEmpty {
            try await reload(scope, around: nil)
        }
        if scope == .all {
            let posts = store.snapshot(scope.key).posts
            let missing = sources.filter { id in !posts.contains { $0.id.chatID == id } }
            if !missing.isEmpty, !posts.isEmpty {
                // Expected for quiet sources; suspicious right after adding a source.
                AuditLog.logger.notice("[source-added] All window (\(posts.count) posts) has none from sources \(missing.sorted().map(String.init).joined(separator: ","), privacy: .public)")
            }
        }
    }

    func deactivate() async {
        let scope = lock.withLock { () -> FeedScope? in defer { activeScope = nil }; return activeScope }
        AuditLog.logger.notice("[multi-window] feed deactivated (was \(scope?.key ?? "none", privacy: .public)); live updates stop")
        await setOpenChats([])
    }

    func loadOlder(_ scope: FeedScope) async throws {
        let snapshot = store.snapshot(scope.key)
        guard snapshot.hasOlder else { return }
        let sources = sourceIDs(for: scope)
        let merger = await paging.older(scope.key) {
            self.makeOlderMerger(sources, startingAt: snapshot.posts.last?.date)
        }
        let entries = try await td { try await merger.nextPage(minimumCount: 20) }
        let posts = await mapper.posts(from: entries.map(\.message))
        let hasMore = await merger.hasMore
        store.update(scope.key) { window in
            for post in posts { window.upsert(post) }
            window.state.hasOlder = hasMore
        }
    }

    func loadNewer(_ scope: FeedScope) async throws {
        let snapshot = store.snapshot(scope.key)
        guard snapshot.hasNewer else { return }
        guard let top = snapshot.posts.first?.date else {
            try await reload(scope, around: nil)
            return
        }
        let sources = sourceIDs(for: scope)
        let merger = await paging.newer(scope.key) { self.makeNewerMerger(sources, after: top) }
        let entries = try await td { try await merger.nextPage(minimumCount: 15) }
        // The merger walks oldest → newest; the store orders posts itself.
        let posts = await mapper.posts(from: entries.reversed().map(\.message))
        let hasMore = await merger.hasMore
        store.update(scope.key) { window in
            for post in posts { window.upsert(post) }
            window.state.hasNewer = hasMore
        }
    }

    func reload(_ scope: FeedScope, around anchor: FeedAnchor?) async throws {
        await client.waitUntilAuthorized()
        let sources = sourceIDs(for: scope)
        await paging.reset(scope.key)
        let older = makeOlderMerger(sources, startingAt: anchor?.date)
        await paging.setOlder(scope.key, older)
        let entries = try await td { try await older.nextPage(minimumCount: 20) }
        let posts = await mapper.posts(from: entries.map(\.message))
        let hasOlder = await older.hasMore
        let newestSeen = store.snapshot(scope.key).newestSeen
        store.replace(scope.key, posts: posts,
                      state: .init(hasNewer: anchor != nil, hasOlder: hasOlder, newestSeen: newestSeen))
    }

    private func sourceIDs(for scope: FeedScope) -> Set<Source.ID> {
        switch scope {
        case .all: lock.withLock { selected }
        case .source(let id): [id]
        }
    }

    // MARK: Timelines

    /// Newest first from the present, or from the last message at/before `date` (inclusive; the
    /// store folds duplicates).
    private func makeOlderMerger(_ sources: Set<Source.ID>, startingAt date: Foundation.Date?) -> TimelineMerger<MessageEntry> {
        let client = self.client
        let pageSize = 30
        let pivots = PivotCache(client: client, date: date)
        return TimelineMerger<MessageEntry>(sourceIDs: Array(sources), direction: .older) { chatID, cursor in
            if let cursor {
                let page = try await client.api.getChatHistory(
                    chatId: chatID, fromMessageId: cursor.message.id, limit: pageSize, offset: 0, onlyLocal: false)
                return (page.messages ?? []).map(MessageEntry.init)
            }
            guard date != nil else {
                let page = try await client.api.getChatHistory(
                    chatId: chatID, fromMessageId: 0, limit: pageSize, offset: 0, onlyLocal: false)
                return (page.messages ?? []).map(MessageEntry.init)
            }
            guard let pivot = await pivots.pivot(for: chatID) else { return [] }
            // offset -1 includes from_message_id itself.
            let page = try await client.api.getChatHistory(
                chatId: chatID, fromMessageId: pivot.id, limit: pageSize, offset: -1, onlyLocal: false)
            return (page.messages ?? []).filter { $0.id <= pivot.id }.map(MessageEntry.init)
        }
    }

    /// Oldest first, from just after `date` up to the present.
    private func makeNewerMerger(_ sources: Set<Source.ID>, after date: Foundation.Date) -> TimelineMerger<MessageEntry> {
        let client = self.client
        let pageSize = 30
        let pivots = PivotCache(client: client, date: date)
        return TimelineMerger<MessageEntry>(sourceIDs: Array(sources), direction: .newer) { chatID, cursor in
            let pivotID = await pivots.pivot(for: chatID)?.id
            // A chat with nothing before the date: walk forward from its very first message.
            let from = cursor?.message.id ?? pivotID ?? 1
            let includeFrom = cursor == nil && pivotID == nil
            let page = try await client.api.getChatHistory(
                chatId: chatID, fromMessageId: from, limit: pageSize, offset: -pageSize, onlyLocal: false)
            return (page.messages ?? [])
                .filter { $0.id > from || (includeFrom && $0.id == from) }
                .map(MessageEntry.init)
        }
    }

    // MARK: Live updates → store

    private func startListening() {
        lock.withLock {
            guard listener == nil else { return }
            let updates = client.updates()
            listener = Task { [weak self] in
                for await update in updates {
                    await self?.apply(update.value)
                }
            }
        }
    }

    private func scopeIncludes(_ scopeKey: String, chatID: Int64) -> Bool {
        let selected = lock.withLock { self.selected }
        return scopeKey == FeedScope.all.key ? selected.contains(chatID) : scopeKey == FeedScope.source(chatID).key
    }

    private func apply(_ update: Update) async {
        switch update {
        case .updateNewMessage(let new):
            guard let post = await mapper.post(from: new.message) else { return }
            store.updateLoadedWindows { scope, window in
                guard self.scopeIncludes(scope, chatID: post.id.chatID) else { return }
                // While there's a gap above, new posts arrive in order through `loadNewer` instead.
                if window.posts.contains(where: { $0.id == post.id }) || !window.state.hasNewer {
                    window.upsert(post)
                }
            }

        case .updateMessageContent(let change):
            guard let message = try? await client.api.getMessage(chatId: change.chatId, messageId: change.messageId),
                  let post = await mapper.post(from: message) else { return }
            store.updateLoadedWindows { _, window in
                if window.posts.contains(where: { $0.id == post.id }) { window.upsert(post) }
            }

        case .updateMessageInteractionInfo(let change):
            let interactions = await mapper.interactions(change.interactionInfo)
            store.updateLoadedWindows { _, window in
                window.update(messageID: change.messageId, chatID: change.chatId) { post in
                    if post.anchorMessageID == change.messageId { post.interactions = interactions }
                }
            }

        case .updateDeleteMessages(let deletion) where deletion.isPermanent:
            let ids = Set(deletion.messageIds)
            store.updateLoadedWindows { _, window in window.remove(messageIDs: ids, chatID: deletion.chatId) }

        case .updatePoll(let change):
            let poll = PollSummary(change.poll)
            store.updateLoadedWindows { _, window in
                for index in window.posts.indices where window.posts[index].attachments.containsPoll(id: poll.id) {
                    window.posts[index].attachments = window.posts[index].attachments.replacingPoll(poll)
                }
            }

        default:
            break
        }
    }

    // MARK: Actions

    func toggleReaction(_ kind: ReactionKind, on post: Post) async throws {
        let wasChosen = post.interactions.reactions.first { $0.kind == kind }?.isChosen ?? false
        let before = post.interactions.reactions
        let auditKey = "\(post.id.chatID):\(post.anchorMessageID):\(kind.glyph)"
        let overlapping = lock.withLock { () -> Int in
            togglesInFlight[auditKey, default: 0] += 1
            return togglesInFlight[auditKey]! - 1
        }
        defer { _ = lock.withLock { togglesInFlight[auditKey]? -= 1 } }
        if overlapping > 0 {
            // Suspected: both toggles read the same stale `isChosen` and send the same request.
            AuditLog.logger.error("[reaction-double-toggle] \(auditKey, privacy: .public): toggle while \(overlapping) earlier one(s) in flight; this one sends isChosen=\(wasChosen)")
        }
        setReactions(before.toggling(kind), on: post)
        do {
            try await reactions.toggle(kind, isChosen: wasChosen, chatID: post.id.chatID, messageID: post.anchorMessageID)
        } catch {
            let current = store.snapshot(activeScopeKey).posts.first { $0.id == post.id }?.interactions.reactions
            if let current, current != before.toggling(kind) {
                // Suspected: the rollback overwrites changes made since the toggle started.
                AuditLog.logger.error("[reaction-rollback] \(auditKey, privacy: .public): toggle failed after reactions changed meanwhile; rolling back to a stale state")
            }
            setReactions(before, on: post)
            throw error
        }
    }

    private var activeScopeKey: String { lock.withLock { activeScope?.key ?? FeedScope.all.key } }

    private func setReactions(_ reactions: [Reaction], on post: Post) {
        store.updateLoadedWindows { _, window in
            window.update(messageID: post.anchorMessageID, chatID: post.id.chatID) { $0.interactions.reactions = reactions }
        }
    }

    func postsBecameVisible(_ posts: [Post], in scope: FeedScope) async {
        guard !posts.isEmpty else { return }
        if let newest = posts.map(\.date).max() {
            store.update(scope.key) { window in
                if newest > (window.state.newestSeen ?? .distantPast) { window.state.newestSeen = newest }
            }
        }
        await client.waitUntilAuthorized()
        for (chatID, chatPosts) in Dictionary(grouping: posts, by: \.id.chatID) {
            _ = try? await client.api.viewMessages(
                chatId: chatID, forceRead: true, messageIds: chatPosts.flatMap(\.messageIDs), source: .messageSourceChatHistory)
        }
        // Stored posts can be stale (edits, counters); refresh each once per session from TDLib.
        let stale = lock.withLock { posts.filter { refreshedThisSession.insert($0.id).inserted } }
        for post in stale {
            var fresh: [Message] = []
            var gone: Set<Int64> = []
            var failed = 0
            for id in post.messageIDs {
                do {
                    fresh.append(try await client.api.getMessage(chatId: post.id.chatID, messageId: id))
                } catch let error as TDLibKit.Error where error.code == 404 {
                    gone.insert(id) // deleted while the app was closed
                } catch {
                    failed += 1
                    AuditLog.logger.notice("[album-refresh] getMessage \(id) of post \(post.id.chatID):\(post.id.key) failed: \(String(describing: error), privacy: .public)")
                    continue // offline or similar: keep what's stored
                }
            }
            if !gone.isEmpty {
                store.updateLoadedWindows { _, window in window.remove(messageIDs: gone, chatID: post.id.chatID) }
            }
            guard !fresh.isEmpty else { continue }
            let mapped = await mapper.posts(from: fresh)
            store.updateLoadedWindows { _, window in
                for refreshed in mapped where window.posts.contains(where: { $0.id == refreshed.id }) {
                    if let index = window.posts.firstIndex(where: { $0.id == refreshed.id }) {
                        let before = window.posts[index]
                        if failed > 0, refreshed.media.count < before.media.count {
                            // Suspected: a partial fetch replaces the stored album, losing items for good.
                            AuditLog.logger.error("[album-refresh] post \(post.id.chatID):\(post.id.key) refreshed with \(failed) failed fetches: media \(before.media.count) -> \(refreshed.media.count), messages \(before.messageIDs.count) -> \(refreshed.messageIDs.count)")
                        }
                        window.posts[index] = refreshed
                    }
                }
            }
        }
    }

    func link(for post: Post) async -> URL? {
        await client.waitUntilAuthorized()
        let link = try? await client.api.getMessageLink(
            chatId: post.id.chatID, checklistTaskId: nil, forAlbum: post.id.isAlbum, inMessageThread: false,
            mediaTimestamp: nil, messageId: post.anchorMessageID, pollOptionId: nil
        )
        return link.flatMap { URL(string: $0.link) }
    }

    private func setOpenChats(_ sources: Set<Source.ID>) async {
        FeedOpenChats.shared.set(sources)
        let (toOpen, toClose) = await openChats.diff(to: sources)
        for id in toOpen { _ = try? await client.api.openChat(chatId: id) }
        for id in toClose { _ = try? await client.api.closeChat(chatId: id) }
    }

    // MARK: Reading position

    func savedAnchor(_ scope: FeedScope) -> FeedAnchor? {
        store.database.value(FeedAnchor.self, forKey: "anchor.\(scope.key)")
    }

    func saveAnchor(_ anchor: FeedAnchor?, for scope: FeedScope) {
        store.database.setValue(anchor, forKey: "anchor.\(scope.key)")
    }
}

/// The open-ended paging state per scope (kept in memory; the window itself is in the store).
private actor PagingRegistry {
    private var olderMergers: [String: TimelineMerger<MessageEntry>] = [:]
    private var newerMergers: [String: TimelineMerger<MessageEntry>] = [:]

    func older(_ scope: String, make: () -> TimelineMerger<MessageEntry>) -> TimelineMerger<MessageEntry> {
        if let existing = olderMergers[scope] { return existing }
        let merger = make()
        olderMergers[scope] = merger
        return merger
    }

    func newer(_ scope: String, make: () -> TimelineMerger<MessageEntry>) -> TimelineMerger<MessageEntry> {
        if let existing = newerMergers[scope] { return existing }
        let merger = make()
        newerMergers[scope] = merger
        return merger
    }

    func setOlder(_ scope: String, _ merger: TimelineMerger<MessageEntry>) {
        olderMergers[scope] = merger
    }

    func reset(_ scope: String) {
        olderMergers[scope] = nil
        newerMergers[scope] = nil
    }
}

/// The last message at or before a date, per chat (cached so repeated pages agree).
private actor PivotCache {
    private let client: TelegramClient
    private let date: Int?
    private var resolved: [Int64: TDValue<Message>?] = [:]

    init(client: TelegramClient, date: Foundation.Date?) {
        self.client = client
        self.date = date.map { Int($0.timeIntervalSince1970) }
    }

    func pivot(for chatID: Int64) async -> Message? {
        if let cached = resolved[chatID] { return cached?.value }
        guard let date else { return nil }
        let message = try? await client.api.getChatMessageByDate(chatId: chatID, date: date)
        resolved[chatID] = .some(message.map(TDValue.init))
        return message
    }
}

/// Audit: the chats the feed keeps open, so other repositories can tell when they'd close one.
final class FeedOpenChats: @unchecked Sendable {
    static let shared = FeedOpenChats()
    private let lock = NSLock()
    private var ids: Set<Int64> = []
    func set(_ ids: Set<Int64>) { lock.withLock { self.ids = ids } }
    func contains(_ id: Int64) -> Bool { lock.withLock { ids.contains(id) } }
}

private actor OpenChatsTracker {
    private var open: Set<Int64> = []

    func diff(to target: Set<Int64>) -> (open: Set<Int64>, close: Set<Int64>) {
        defer { open = target }
        return (target.subtracting(open), open.subtracting(target))
    }
}
