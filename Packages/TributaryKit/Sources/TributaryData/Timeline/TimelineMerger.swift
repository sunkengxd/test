import Foundation

/// Total order of feed items: newest first. Larger key = newer.
public struct TimelineKey: Comparable, Hashable, Sendable {
    public let date: Int
    public let sourceID: Int64
    public let itemID: Int64

    public init(date: Int, sourceID: Int64, itemID: Int64) {
        self.date = date
        self.sourceID = sourceID
        self.itemID = itemID
    }

    public static func < (lhs: TimelineKey, rhs: TimelineKey) -> Bool {
        (lhs.date, lhs.sourceID, lhs.itemID) < (rhs.date, rhs.sourceID, rhs.itemID)
    }
}

public protocol TimelineItem: Sendable {
    var timelineKey: TimelineKey { get }
}

/// K-way merge of several reverse-chronological, paginated histories into a single one.
///
/// Correctness rule: an item may only be emitted once no unfetched item from any source can be
/// newer than it. Every source's unfetched items are older than the oldest item fetched from it,
/// so the emission threshold is the *newest* of those "oldest fetched" keys across sources that
/// still have history. Whatever is buffered at or above the threshold is safe; the source that
/// defines the threshold is then drained and fetched next.
public actor TimelineMerger<Item: TimelineItem> {
    public typealias Fetch = @Sendable (_ sourceID: Int64, _ olderThan: Item?) async throws -> [Item]

    private struct Cursor {
        var buffer: [Item] = []      // newest first, not yet emitted
        var oldest: Item?            // oldest item fetched so far
        var isExhausted = false
    }

    private var cursors: [Int64: Cursor]
    private let fetch: Fetch

    public init(sourceIDs: [Int64], fetch: @escaping Fetch) {
        self.cursors = Dictionary(uniqueKeysWithValues: Set(sourceIDs).map { ($0, Cursor()) })
        self.fetch = fetch
    }

    public var hasMore: Bool {
        cursors.values.contains { !$0.isExhausted || !$0.buffer.isEmpty }
    }

    /// Returns at least `minimumCount` items (unless history runs out), strictly older than
    /// anything returned before, newest first.
    public func nextPage(minimumCount: Int) async throws -> [Item] {
        var page: [Item] = []
        while page.count < minimumCount {
            try await refillEmptyBuffers()

            let live = cursors.values.filter { !$0.isExhausted }
            let threshold = live.compactMap { $0.oldest?.timelineKey }.max()

            var ready: [Item] = []
            for id in cursors.keys {
                while let next = cursors[id]!.buffer.first,
                      threshold.map({ next.timelineKey >= $0 }) ?? true {
                    ready.append(cursors[id]!.buffer.removeFirst())
                }
            }
            page += ready.sorted { $0.timelineKey > $1.timelineKey }

            if !hasMore { break }
        }
        return page
    }

    private func refillEmptyBuffers() async throws {
        let needy = cursors.filter { $0.value.buffer.isEmpty && !$0.value.isExhausted }
        guard !needy.isEmpty else { return }

        let fetch = self.fetch
        let results = try await withThrowingTaskGroup(of: (Int64, [Item]).self) { group in
            for (id, cursor) in needy {
                let olderThan = cursor.oldest
                group.addTask { (id, try await fetch(id, olderThan)) }
            }
            var collected: [(Int64, [Item])] = []
            for try await result in group { collected.append(result) }
            return collected
        }

        for (id, items) in results {
            guard var cursor = cursors[id] else { continue }
            let boundary = cursor.oldest?.timelineKey
            // Defensive: keep only strictly older items, deduplicated, newest first.
            var seen = Set<TimelineKey>()
            let fresh = items
                .filter { item in boundary.map { item.timelineKey < $0 } ?? true }
                .filter { seen.insert($0.timelineKey).inserted }
                .sorted { $0.timelineKey > $1.timelineKey }
            if fresh.isEmpty {
                cursor.isExhausted = true
            } else {
                cursor.buffer += fresh
                cursor.oldest = fresh.last
            }
            cursors[id] = cursor
        }
    }
}
