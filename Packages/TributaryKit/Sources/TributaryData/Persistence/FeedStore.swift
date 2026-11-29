import Foundation
import TributaryModel

/// The feed's single source of truth: SQLite, plus a mirror of the committed rows of the windows in
/// use (so a reaction change doesn't re-decode a few hundred posts). Every change is written to the
/// database *before* observers see it; repositories are the only writers, view models only observe.
final class FeedStore: @unchecked Sendable {
    struct Window: Equatable {
        var posts: [Post]
        var state: FeedDatabase.WindowState

        var snapshot: FeedSnapshot {
            FeedSnapshot(posts: posts, hasNewer: state.hasNewer, hasOlder: state.hasOlder, newestSeen: state.newestSeen)
        }

        /// Inserts in timeline order, or updates in place (folding album items together).
        mutating func upsert(_ post: Post) {
            if let index = posts.firstIndex(where: { $0.id == post.id }) {
                posts[index] = post.id.isAlbum ? posts[index].merging(albumItem: post) : post
            } else {
                let index = posts.firstIndex { Post.newestFirst(post, $0) } ?? posts.endIndex
                posts.insert(post, at: index)
            }
        }

        mutating func update(messageID: Int64, chatID: Int64, _ change: (inout Post) -> Void) {
            guard let index = posts.firstIndex(where: { $0.id.chatID == chatID && $0.contains(messageID: messageID) }) else { return }
            change(&posts[index])
        }

        mutating func remove(messageIDs: Set<Int64>, chatID: Int64) {
            posts = posts.compactMap { post in
                guard post.id.chatID == chatID else { return post }
                var post = post
                post.messageIDs.removeAll { messageIDs.contains($0) }
                post.media.removeAll { messageIDs.contains($0.id) }
                return post.messageIDs.isEmpty ? nil : post
            }
        }
    }

    let database: FeedDatabase
    private let lock = NSLock()
    private var windows: [String: Window] = [:]
    private var broadcasts: [String: AsyncBroadcast<FeedSnapshot>] = [:]

    init(database: FeedDatabase) {
        self.database = database
    }

    func snapshot(_ scope: String) -> FeedSnapshot {
        lock.withLock { loadedWindow(scope).snapshot }
    }

    /// Current snapshot first, then every committed change.
    func observe(_ scope: String) -> AsyncStream<FeedSnapshot> {
        let broadcast: AsyncBroadcast<FeedSnapshot> = lock.withLock {
            let current = loadedWindow(scope).snapshot
            if let existing = broadcasts[scope] { return existing }
            let created = AsyncBroadcast<FeedSnapshot>(replaysLatest: true, initial: current)
            broadcasts[scope] = created
            return created
        }
        return broadcast.stream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Changes one window. Returns the committed snapshot.
    ///
    /// Observers are told inside the lock: writers on different threads (live updates, paging,
    /// visibility refreshes) then publish in the order they committed, so the newest committed
    /// state is always the last one observers see. Yielding never runs observer code inline.
    @discardableResult
    func update(_ scope: String, _ change: (inout Window) -> Void) -> FeedSnapshot {
        lock.withLock {
            let before = loadedWindow(scope)
            var after = before
            change(&after)
            guard after != before else { return before.snapshot }
            commit(scope, from: before, to: after)
            let snapshot = after.snapshot
            broadcasts[scope]?.yield(snapshot)
            return snapshot
        }
    }

    /// Applies a change to every window currently in use (live updates touch all of them).
    func updateLoadedWindows(_ change: (String, inout Window) -> Void) {
        let scopes = lock.withLock { Array(windows.keys) }
        for scope in scopes { update(scope) { change(scope, &$0) } }
    }

    /// Replaces a window wholesale (an explicit reload).
    func replace(_ scope: String, posts: [Post], state: FeedDatabase.WindowState) {
        lock.withLock {
            let window = Window(posts: posts, state: state)
            database.commit(scope: scope, upserting: posts, deleting: [], state: state, replacingAll: true)
            windows[scope] = window
            broadcasts[scope]?.yield(window.snapshot)
        }
    }

    func wipe() {
        lock.withLock {
            database.wipe()
            windows = [:]
            for broadcast in broadcasts.values { broadcast.yield(.empty) }
        }
    }

    // MARK: Private (lock held)

    private func loadedWindow(_ scope: String) -> Window {
        if let window = windows[scope] { return window }
        let state = database.windowState(scope: scope) ?? FeedDatabase.WindowState(hasNewer: false, hasOlder: true, newestSeen: nil)
        let window = Window(posts: database.posts(scope: scope), state: state)
        windows[scope] = window
        return window
    }

    private func commit(_ scope: String, from before: Window, to after: Window) {
        let previous = Dictionary(before.posts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remaining = Set(after.posts.map(\.id))
        let changed = after.posts.filter { previous[$0.id] != $0 }
        let removed = before.posts.map(\.id).filter { !remaining.contains($0) }
        database.commit(scope: scope, upserting: changed, deleting: removed,
                        state: after.state != before.state ? after.state : nil)
        windows[scope] = after
    }
}
