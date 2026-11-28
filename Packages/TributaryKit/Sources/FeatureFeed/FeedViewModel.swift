import Foundation
import Observation
import TributaryData
import TributaryModel

/// Feed state. The reading position is sacred: nothing here ever scrolls the reader unless they
/// asked for it. New posts are inserted *above* the post the reader is looking at (the view keeps
/// that post pinned in place) and counted in `unseenAbove` for the "new posts" pill.
@MainActor
@Observable
public final class FeedViewModel {
    public enum Phase: Equatable {
        case loading
        case loaded
        case noSources
        case failed(DisplayableError)
    }

    /// A one-shot instruction for the view to scroll (restoring a position, or an explicit jump).
    public struct ScrollRequest: Equatable {
        public let postID: Post.ID
        public let animated: Bool
        let token = UUID()
    }

    public private(set) var phase: Phase = .loading
    public private(set) var posts: [Post] = []
    public private(set) var sources: [Source] = []
    public private(set) var filter: Source.ID?
    public private(set) var isLoadingOlder = false
    public private(set) var isLoadingNewer = false
    public private(set) var hasOlder = true
    /// There are posts between the top of `posts` and the present that aren't loaded yet.
    public private(set) var hasNewer = false
    /// Loaded posts above the reader that they haven't scrolled past yet.
    public private(set) var unseenAbove: Set<Post.ID> = []
    public private(set) var scrollRequest: ScrollRequest?
    public var banner: DisplayableError?

    private let feed: any FeedRepository
    private let sourcesRepository: any SourcesRepository
    private let reactions: any ReactionsRepository
    private let polls: any PollsRepository

    private var selectedIDs: Set<Source.ID> = []
    private var timeline: (any FeedTimeline)?
    private var eventsTask: Task<Void, Never>?
    private var reloadGeneration = 0
    private var anchorID: Post.ID?
    private var viewedBuffer: [Post.ID: Post] = [:]
    private var viewedFlushTask: Task<Void, Never>?
    private var reactionCache: [Int64: [ReactionKind]] = [:]

    public init(feed: any FeedRepository, sources: any SourcesRepository, reactions: any ReactionsRepository, polls: any PollsRepository) {
        self.feed = feed
        self.sourcesRepository = sources
        self.reactions = reactions
        self.polls = polls
    }

    public var filterSource: Source? { sources.first { $0.id == filter } }

    /// Posts above the reader, newest first — for the pill's avatars.
    public var unseenPosts: [Post] { posts.filter { unseenAbove.contains($0.id) } }

    private var activeSourceIDs: Set<Source.ID> {
        if let filter, selectedIDs.contains(filter) { return [filter] }
        return selectedIDs
    }

    private var scope: String { filter.map { "source.\($0)" } ?? "all" }

    // MARK: Lifecycle

    /// Follows the user's source selection for as long as the feed is on screen.
    public func observeSelection() async {
        for await ids in sourcesRepository.selectedSourceIDs() {
            guard ids != selectedIDs || timeline == nil else { continue }
            selectedIDs = ids
            if let filter, !ids.contains(filter) { self.filter = nil }
            sources = await sourcesRepository.sources(withIDs: ids)
            await feed.setActiveSources(ids)
            await reload(from: feed.savedAnchor(scope: scope))
        }
        eventsTask?.cancel()
        await feed.setActiveSources([])
    }

    public func setFilter(_ sourceID: Source.ID?) async {
        guard sourceID != filter else { return }
        filter = sourceID
        await reload(from: feed.savedAnchor(scope: scope))
    }

    /// Pull to refresh: re-reads around the current position and fills in anything newer above it.
    public func refresh() async {
        await reload(from: anchorID.flatMap(post(withID:)).map(FeedAnchor.init) ?? feed.savedAnchor(scope: scope),
                     showsLoading: false)
    }

    /// The pill / "jump to latest": the one place that deliberately moves the reader.
    public func jumpToLatest() async {
        if hasNewer {
            await reload(from: nil)
        }
        unseenAbove = []
        if let first = posts.first { scrollRequest = ScrollRequest(postID: first.id, animated: true) }
    }

    private func reload(from anchor: FeedAnchor?, showsLoading: Bool = true) async {
        reloadGeneration += 1
        let generation = reloadGeneration
        eventsTask?.cancel()

        let ids = activeSourceIDs
        guard !ids.isEmpty else {
            posts = []
            phase = .noSources
            return
        }
        if showsLoading || posts.isEmpty { phase = .loading }

        startEvents(for: ids)
        let timeline = feed.timeline(for: ids, anchor: anchor)
        self.timeline = timeline
        do {
            let page = try await timeline.olderPage()
            guard generation == reloadGeneration else { return }
            posts = page
            unseenAbove = []
            hasOlder = await timeline.hasOlder
            hasNewer = await timeline.hasNewer
            phase = .loaded

            let target = anchor.flatMap { anchor in page.first { $0.id == anchor.postID } } ?? page.first
            anchorID = target?.id
            if let target { scrollRequest = ScrollRequest(postID: target.id, animated: false) }
            if hasNewer { await loadNewer() }
        } catch {
            guard generation == reloadGeneration else { return }
            phase = .failed(.wrap(error))
        }
    }

    // MARK: Paging

    private func loadOlderIfNeeded(near index: Int) async {
        guard hasOlder, !isLoadingOlder, let timeline, phase == .loaded, index >= posts.count - 6 else { return }
        let generation = reloadGeneration
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let page = try await timeline.olderPage()
            guard generation == reloadGeneration else { return }
            for post in page where !mergeIntoExisting(post) { posts.append(post) }
            hasOlder = await timeline.hasOlder
        } catch {
            banner = .wrap(error)
        }
    }

    /// Fills the gap between a restored position and the present, a page at a time, above the reader.
    private func loadNewer() async {
        guard hasNewer, !isLoadingNewer, let timeline else { return }
        let generation = reloadGeneration
        isLoadingNewer = true
        defer { isLoadingNewer = false }
        do {
            let page = try await timeline.newerPage()
            guard generation == reloadGeneration else { return }
            let fresh = page.filter { !mergeIntoExisting($0) }
            posts.insert(contentsOf: fresh, at: 0)
            unseenAbove.formUnion(fresh.map(\.id))
            hasNewer = await timeline.hasNewer
        } catch {
            banner = .wrap(error)
        }
    }

    // MARK: Reading position (reported by the view)

    /// Posts currently on screen, in any order.
    public func visiblePostsChanged(_ ids: [Post.ID]) {
        let indices = ids.compactMap { id in posts.firstIndex { $0.id == id } }
        guard let top = indices.min() else { return }

        let topID = posts[top].id
        if topID != anchorID {
            anchorID = topID
            feed.saveAnchor(FeedAnchor(post: posts[top]), scope: scope)
        }
        unseenAbove.subtract(ids)
        // Anything above the top visible post that the reader scrolled up through is seen too.
        if top == 0 { unseenAbove = [] }

        for index in indices { markViewed(posts[index]) }

        if top <= 3, hasNewer { Task { await loadNewer() } }
        if let bottom = indices.max() { Task { await loadOlderIfNeeded(near: bottom) } }
    }

    private func markViewed(_ post: Post) {
        viewedBuffer[post.id] = post
        guard viewedFlushTask == nil else { return }
        viewedFlushTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            let batch = Array(viewedBuffer.values)
            viewedBuffer = [:]
            viewedFlushTask = nil
            await feed.markViewed(batch)
        }
    }

    // MARK: Live updates

    private func startEvents(for ids: Set<Source.ID>) {
        let stream = feed.events(for: ids)
        eventsTask = Task { [weak self] in
            for await event in stream {
                guard !Task.isCancelled else { break }
                self?.apply(event)
            }
        }
    }

    private func apply(_ event: FeedEvent) {
        switch event {
        case .inserted(let post):
            if mergeIntoExisting(post) { return }
            // While there's a gap above, new posts arrive through `loadNewer` in order instead.
            guard phase == .loaded, !hasNewer else { return }
            let index = posts.firstIndex { Post.newestFirst(post, $0) } ?? posts.endIndex
            posts.insert(post, at: index)
            if let anchorID, let anchorIndex = posts.firstIndex(where: { $0.id == anchorID }), index < anchorIndex {
                unseenAbove.insert(post.id)
            }

        case .updated(let post):
            _ = mergeIntoExisting(post)

        case .interactionsChanged(let chatID, let messageID, let interactions):
            mutatePost(where: { $0.id.chatID == chatID && $0.anchorMessageID == messageID }) { $0.interactions = interactions }

        case .deleted(let chatID, let messageIDs):
            let deleted = Set(messageIDs)
            posts = posts.compactMap { post in
                guard post.id.chatID == chatID else { return post }
                var post = post
                post.messageIDs.removeAll { deleted.contains($0) }
                post.media.removeAll { deleted.contains($0.id) }
                return post.messageIDs.isEmpty ? nil : post
            }
            unseenAbove.formIntersection(posts.map(\.id))

        case .pollChanged(let poll):
            mutatePost(where: { $0.attachments.containsPoll(id: poll.id) }) { $0.attachments = $0.attachments.replacingPoll(poll) }
        }
    }

    private func mergeIntoExisting(_ post: Post) -> Bool {
        guard let index = posts.firstIndex(where: { $0.id == post.id }) else { return false }
        posts[index] = post.id.isAlbum ? posts[index].merging(albumItem: post) : post
        return true
    }

    func mutatePost(where predicate: (Post) -> Bool, _ change: (inout Post) -> Void) {
        if let index = posts.firstIndex(where: predicate) { change(&posts[index]) }
    }

    // MARK: Actions

    public func toggleReaction(_ kind: ReactionKind, on post: Post) {
        guard let current = posts.first(where: { $0.id == post.id }) else { return }
        let wasChosen = current.interactions.reactions.first { $0.kind == kind }?.isChosen ?? false
        let previous = current.interactions.reactions
        mutatePost(where: { $0.id == post.id }) { $0.interactions.reactions = previous.toggling(kind) }

        Task {
            do {
                try await reactions.toggle(kind, isChosen: wasChosen, chatID: post.id.chatID, messageID: post.anchorMessageID)
            } catch {
                mutatePost(where: { $0.id == post.id }) { $0.interactions.reactions = previous }
                banner = .wrap(error)
            }
        }
    }

    /// Results arrive through `.pollChanged`.
    public func vote(_ options: [Int], on post: Post) {
        Task {
            do {
                try await polls.vote(options, chatID: post.id.chatID, messageID: post.anchorMessageID)
            } catch {
                banner = .wrap(error)
            }
        }
    }

    /// Double-tap: add a heart (or the chat's first allowed reaction) unless one is already chosen.
    public func quickReact(_ post: Post) {
        Task {
            let available = await availableReactions(for: post)
            guard !post.interactions.reactions.contains(where: \.isChosen),
                  let kind = available.first(where: { $0 == .emoji("❤️") }) ?? available.first
            else { return }
            toggleReaction(kind, on: post)
        }
    }

    public func availableReactions(for post: Post) async -> [ReactionKind] {
        if let cached = reactionCache[post.id.chatID] { return cached }
        let kinds = (try? await reactions.availableReactions(chatID: post.id.chatID, messageID: post.anchorMessageID)) ?? []
        reactionCache[post.id.chatID] = kinds
        return kinds
    }

    public func link(for post: Post) async -> URL? {
        await feed.link(for: post)
    }

    /// Looks up the freshest copy of a post (reactions and counters change live).
    public func post(withID id: Post.ID) -> Post? {
        posts.first { $0.id == id }
    }
}
