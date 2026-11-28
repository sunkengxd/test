import Foundation
import Observation
import TributaryData
import TributaryModel

@MainActor
@Observable
public final class FeedViewModel {
    public enum Phase: Equatable {
        case loading
        case loaded
        case noSources
        case failed(DisplayableError)
    }

    public private(set) var phase: Phase = .loading
    public private(set) var posts: [Post] = []
    /// Posts that arrived while the reader was scrolled down; revealed via the "new posts" pill.
    public private(set) var pendingPosts: [Post] = []
    public private(set) var sources: [Source] = []
    public private(set) var filter: Source.ID?
    public private(set) var isLoadingMore = false
    public private(set) var hasMore = true
    public var banner: DisplayableError?

    /// Set by the view from scroll geometry.
    public var isAtTop = true

    private let feed: any FeedRepository
    private let sourcesRepository: any SourcesRepository
    private let reactions: any ReactionsRepository

    private var selectedIDs: Set<Source.ID> = []
    private var timeline: (any FeedTimeline)?
    private var eventsTask: Task<Void, Never>?
    private var reloadGeneration = 0
    private var viewedBuffer: [Post.ID: Post] = [:]
    private var viewedFlushTask: Task<Void, Never>?
    private var reactionCache: [Int64: [ReactionKind]] = [:]

    public init(feed: any FeedRepository, sources: any SourcesRepository, reactions: any ReactionsRepository) {
        self.feed = feed
        self.sourcesRepository = sources
        self.reactions = reactions
    }

    public var filterSource: Source? { sources.first { $0.id == filter } }

    private var activeSourceIDs: Set<Source.ID> {
        if let filter, selectedIDs.contains(filter) { return [filter] }
        return selectedIDs
    }

    // MARK: Lifecycle

    /// Follows the user's source selection for as long as the feed is on screen.
    public func observeSelection() async {
        for await ids in sourcesRepository.selectedSourceIDs() {
            guard ids != selectedIDs || timeline == nil else { continue }
            selectedIDs = ids
            if let filter, !ids.contains(filter) { self.filter = nil }
            sources = await sourcesRepository.sources(withIDs: ids)
            await feed.setActiveSources(ids)
            await reload()
        }
        eventsTask?.cancel()
        await feed.setActiveSources([])
    }

    public func setFilter(_ sourceID: Source.ID?) async {
        guard sourceID != filter else { return }
        filter = sourceID
        await reload()
    }

    public func refresh() async {
        await reload(showsLoading: false)
    }

    private func reload(showsLoading: Bool = true) async {
        reloadGeneration += 1
        let generation = reloadGeneration
        eventsTask?.cancel()
        pendingPosts = []

        let ids = activeSourceIDs
        guard !ids.isEmpty else {
            posts = []
            phase = .noSources
            return
        }
        if showsLoading || posts.isEmpty { phase = .loading }

        startEvents(for: ids)
        let timeline = feed.timeline(for: ids)
        self.timeline = timeline
        do {
            let page = try await timeline.nextPage()
            guard generation == reloadGeneration else { return }
            posts = page
            hasMore = await timeline.hasMore
            phase = .loaded
        } catch {
            guard generation == reloadGeneration else { return }
            phase = .failed(.wrap(error))
        }
    }

    public func loadMoreIfNeeded(after post: Post) async {
        guard hasMore, !isLoadingMore, let timeline, phase == .loaded,
              let index = posts.firstIndex(where: { $0.id == post.id }), index >= posts.count - 6
        else { return }
        let generation = reloadGeneration
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await timeline.nextPage()
            guard generation == reloadGeneration else { return }
            append(page)
            hasMore = await timeline.hasMore
        } catch {
            banner = .wrap(error)
        }
    }

    public func revealPendingPosts() {
        guard !pendingPosts.isEmpty else { return }
        posts.insert(contentsOf: pendingPosts.sorted(by: Post.newestFirst), at: 0)
        pendingPosts = []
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
            guard phase == .loaded else { return }
            if isAtTop {
                posts.insert(post, at: 0)
            } else {
                pendingPosts.append(post)
            }

        case .updated(let post):
            _ = mergeIntoExisting(post)

        case .interactionsChanged(let chatID, let messageID, let interactions):
            mutatePost(where: { $0.id.chatID == chatID && $0.anchorMessageID == messageID }) { $0.interactions = interactions }

        case .deleted(let chatID, let messageIDs):
            let deleted = Set(messageIDs)
            func prune(_ list: [Post]) -> [Post] {
                list.compactMap { post in
                    guard post.id.chatID == chatID else { return post }
                    var post = post
                    post.messageIDs.removeAll { deleted.contains($0) }
                    post.media.removeAll { deleted.contains($0.id) }
                    return post.messageIDs.isEmpty ? nil : post
                }
            }
            posts = prune(posts)
            pendingPosts = prune(pendingPosts)
        }
    }

    private func mergeIntoExisting(_ post: Post) -> Bool {
        if let index = posts.firstIndex(where: { $0.id == post.id }) {
            posts[index] = post.id.isAlbum ? posts[index].merging(albumItem: post) : post
            return true
        }
        if let index = pendingPosts.firstIndex(where: { $0.id == post.id }) {
            pendingPosts[index] = post.id.isAlbum ? pendingPosts[index].merging(albumItem: post) : post
            return true
        }
        return false
    }

    private func append(_ page: [Post]) {
        for post in page where !mergeIntoExisting(post) {
            posts.append(post)
        }
    }

    private func mutatePost(where predicate: (Post) -> Bool, _ change: (inout Post) -> Void) {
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

    /// Called as cards scroll into view; batches "viewed" reports to TDLib.
    public func postAppeared(_ post: Post) {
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
}
