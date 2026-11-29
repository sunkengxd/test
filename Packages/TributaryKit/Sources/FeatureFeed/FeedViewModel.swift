import Foundation
import Observation
import TributaryData
import TributaryModel

/// Feed state, unidirectional: `posts` is whatever the feed store has committed, and every user
/// action is an intent sent to the repository, which writes the result back to the store.
///
/// The reading position is sacred: nothing scrolls the reader unless they asked. The first frame
/// is last session's feed, already at the saved post; newer posts are inserted *above* the post on
/// screen (the view keeps it pinned) and counted for the "new posts" pill.
@MainActor
@Observable
public final class FeedViewModel {
    public enum Phase: Equatable {
        case loading
        case loaded
        case noSources
        case failed(DisplayableError)
    }

    /// A one-shot instruction for the view to scroll (switching sources, or an explicit jump).
    public struct ScrollRequest: Equatable {
        public enum Target: Equatable {
            /// The very top of the list, source strip included.
            case top
            case post(Post.ID)
        }
        public let target: Target
        public let animated: Bool
        let token = UUID()
    }

    public private(set) var phase: Phase
    public private(set) var posts: [Post]
    public private(set) var sources: [Source]
    public private(set) var filter: Source.ID?
    public private(set) var isLoadingOlder = false
    public private(set) var isLoadingNewer = false
    public private(set) var hasOlder: Bool
    /// There are posts between the top of `posts` and the present that aren't loaded yet.
    public private(set) var hasNewer: Bool
    /// Loaded posts above the reader that they haven't scrolled past yet.
    public private(set) var unseenAbove: Set<Post.ID> = []
    public private(set) var scrollRequest: ScrollRequest?
    public var banner: DisplayableError?

    private let feed: any FeedRepository
    private let sourcesRepository: any SourcesRepository
    private let reactions: any ReactionsRepository
    private let polls: any PollsRepository

    private var selectedIDs: Set<Source.ID>
    private var newestSeen: Date?
    private var anchorID: Post.ID?
    private var observation: Task<Void, Never>?
    private var reactionCache: [Int64: [ReactionKind]] = [:]

    public init(feed: any FeedRepository, sources: any SourcesRepository, reactions: any ReactionsRepository, polls: any PollsRepository) {
        self.feed = feed
        self.sourcesRepository = sources
        self.reactions = reactions
        self.polls = polls

        // The first frame comes straight from disk.
        let selection = sources.currentSelection()
        let snapshot = feed.snapshot(of: .all)
        self.selectedIDs = selection
        self.sources = sources.cachedSources()
        self.posts = snapshot.posts
        self.hasOlder = snapshot.hasOlder
        self.hasNewer = snapshot.hasNewer
        self.newestSeen = snapshot.newestSeen
        self.anchorID = snapshot.posts.first?.id
        self.phase = selection.isEmpty ? .noSources : (snapshot.posts.isEmpty ? .loading : .loaded)
    }

    public var filterSource: Source? { sources.first { $0.id == filter } }

    /// Posts above the reader, newest first, for the pill's avatars.
    public var unseenPosts: [Post] { posts.filter { unseenAbove.contains($0.id) } }

    private var scope: FeedScope { filter.map(FeedScope.source) ?? .all }

    // MARK: Lifecycle

    /// Runs for as long as the feed is on screen: follows the selection and keeps the scope in sync.
    /// Audit: feeds running at once (one per window); they share one repository.
    private static var running = 0

    public func run() async {
        Self.running += 1
        if Self.running > 1 {
            AuditLog.logger.error("[multi-window] \(Self.running) feeds running at once against one repository; closing one window deactivates the shared feed")
        }
        defer { Self.running -= 1 }
        observe(scope)
        for await ids in sourcesRepository.selectedSourceIDs() {
            let changed = ids != selectedIDs
            selectedIDs = ids
            if let filter, !ids.contains(filter) { await setFilter(nil) }
            if ids.isEmpty {
                phase = .noSources
                await feed.deactivate()
                continue
            }
            if phase == .noSources { phase = posts.isEmpty ? .loading : .loaded }
            await activate()
            let resolved = await sourcesRepository.sources(withIDs: ids)
            if changed || resolved != sources { sources = resolved }
        }
        observation?.cancel()
        await feed.deactivate()
    }

    private func activate() async {
        do {
            try await feed.activate(scope, sources: selectedIDs)
            if phase != .noSources { phase = .loaded }
        } catch {
            if posts.isEmpty { phase = .failed(.wrap(error)) } else { banner = .wrap(error) }
        }
    }

    private func observe(_ scope: FeedScope) {
        observation?.cancel()
        let stream = feed.observe(scope)
        observation = Task { [weak self] in
            for await snapshot in stream {
                guard !Task.isCancelled else { break }
                self?.apply(snapshot)
            }
        }
    }

    /// Takes a committed snapshot. New posts that land above the reader count as unseen, unless
    /// they're older than what the reader already scrolled past.
    private func apply(_ snapshot: FeedSnapshot) {
        let known = Set(posts.map(\.id))
        var unseen = unseenAbove
        let anchorIndex = anchorID.flatMap { id in snapshot.posts.firstIndex { $0.id == id } }
        if let anchorIndex, !known.isEmpty {
            for post in snapshot.posts[..<anchorIndex] where !known.contains(post.id) && post.date > (newestSeen ?? .distantPast) {
                unseen.insert(post.id)
            }
        }
        unseen.formIntersection(snapshot.posts.map(\.id))
        // Observed properties are written only when they change (each write re-renders the feed).
        if snapshot.posts != posts { posts = snapshot.posts }
        if snapshot.hasNewer != hasNewer { hasNewer = snapshot.hasNewer }
        if snapshot.hasOlder != hasOlder { hasOlder = snapshot.hasOlder }
        if unseen != unseenAbove { unseenAbove = unseen }
        newestSeen = max(newestSeen ?? .distantPast, snapshot.newestSeen ?? .distantPast)
        if phase == .loading, !posts.isEmpty { phase = .loaded }
    }

    public func setFilter(_ sourceID: Source.ID?) async {
        guard sourceID != filter else { return }
        filter = sourceID
        unseenAbove = []
        let snapshot = feed.snapshot(of: scope)
        posts = snapshot.posts
        hasNewer = snapshot.hasNewer
        hasOlder = snapshot.hasOlder
        newestSeen = snapshot.newestSeen
        anchorID = posts.first?.id
        phase = posts.isEmpty ? .loading : .loaded
        // The source's saved post is the first one in its snapshot: show it right under the strip
        // the reader just tapped, which stays where it is.
        scrollRequest = ScrollRequest(target: .top, animated: true)
        observe(scope)
        await activate()
    }

    /// Pull to refresh: re-reads around the reading position; anything newer appears above it.
    public func refresh() async {
        let anchor = anchorID.flatMap(post(withID:)).map(FeedAnchor.init) ?? feed.savedAnchor(scope)
        do {
            try await feed.reload(scope, around: anchor)
            try await feed.loadNewer(scope)
        } catch {
            banner = .wrap(error)
        }
    }

    /// The pill: the one place that deliberately moves the reader.
    public func jumpToLatest() async {
        unseenAbove = []
        if hasNewer {
            do {
                try await feed.reload(scope, around: nil)
                // Take the reloaded posts now: scrolling first would pin the old top post, and the
                // newest posts would then land above the reader again.
                apply(feed.snapshot(of: scope))
            } catch {
                banner = .wrap(error)
            }
        }
        unseenAbove = []
        scrollRequest = ScrollRequest(target: .top, animated: true)
    }

    // MARK: Reading position (reported by the view)

    /// Posts currently on screen, in any order.
    public func visiblePostsChanged(_ ids: [Post.ID]) {
        let indices = ids.compactMap { id in posts.firstIndex { $0.id == id } }.sorted()
        guard let top = indices.first, let bottom = indices.last else { return }

        let topPost = posts[top]
        if topPost.id != anchorID {
            anchorID = topPost.id
            feed.saveAnchor(FeedAnchor(post: topPost), for: scope)
        }
        // Only write when something changes: every write to an observed property re-renders the
        // feed, which rebuilds the collection view's snapshot, on every scroll step otherwise.
        let unseen = top == 0 ? [] : unseenAbove.subtracting(ids)
        if unseen != unseenAbove { unseenAbove = unseen }

        let visible = indices.map { posts[$0] }
        let scope = self.scope
        Task { await feed.postsBecameVisible(visible, in: scope) }

        if top <= 3 { Task { await loadNewer() } }
        if bottom >= posts.count - 6 { Task { await loadOlder() } }
    }

    private func loadNewer() async {
        guard hasNewer, !isLoadingNewer else { return }
        isLoadingNewer = true
        defer { isLoadingNewer = false }
        do { try await feed.loadNewer(scope) } catch { banner = .wrap(error) }
    }

    private func loadOlder() async {
        guard hasOlder, !isLoadingOlder, phase == .loaded else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do { try await feed.loadOlder(scope) } catch { banner = .wrap(error) }
    }

    // MARK: Actions (intents)

    public func toggleReaction(_ kind: ReactionKind, on post: Post) {
        guard let current = self.post(withID: post.id) else { return }
        Task {
            do { try await feed.toggleReaction(kind, on: current) } catch { banner = .wrap(error) }
        }
    }

    /// Double-tap: add a heart (or the chat's first allowed reaction) unless one is already chosen.
    public func quickReact(_ post: Post) {
        Task {
            let available = await availableReactions(for: post)
            guard let current = self.post(withID: post.id),
                  !current.interactions.reactions.contains(where: \.isChosen),
                  let kind = available.first(where: { $0 == .emoji("❤️") }) ?? available.first
            else { return }
            toggleReaction(kind, on: current)
        }
    }

    /// Results arrive through the store (poll updates).
    public func vote(_ options: [Int], on post: Post) {
        Task {
            do { try await polls.vote(options, chatID: post.id.chatID, messageID: post.anchorMessageID) } catch { banner = .wrap(error) }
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

    /// The freshest copy of a post (reactions and counters change live).
    public func post(withID id: Post.ID) -> Post? {
        posts.first { $0.id == id }
    }
}
