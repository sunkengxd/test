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

public enum TimelineDirection: Sendable {
    /// Newest first, walking back in time (the normal feed direction).
    case older
    /// Oldest first, walking forward towards the present (filling in above a restored position).
    case newer
}

/// K-way merge of several paginated chat histories into a single one.
///
/// Correctness rule (shown for `.older`; `.newer` is the mirror image): an item may only be
/// emitted once no unfetched item from any source can be newer than it. Every source's unfetched
/// items are older than the oldest item fetched from it, so the emission threshold is the *newest*
/// of those "oldest fetched" keys across sources that still have history. Whatever is buffered at
/// or above the threshold is safe; the source that defines the threshold is then drained and
/// fetched next.
public actor TimelineMerger<Item: TimelineItem> {
    /// Fetches the next batch beyond `cursor` in the merger's direction; `cursor == nil` means
    /// "start from the beginning" (the present, or a restore anchor).
    public typealias Fetch = @Sendable (_ sourceID: Int64, _ cursor: Item?) async throws -> [Item]

    private struct Cursor {
        var buffer: [Item] = []      // in emission order, not yet emitted
        var last: Item?              // furthest item fetched so far
        var isExhausted = false
    }

    public let direction: TimelineDirection
    private var cursors: [Int64: Cursor]
    private let fetch: Fetch

    public init(sourceIDs: [Int64], direction: TimelineDirection = .older, fetch: @escaping Fetch) {
        self.direction = direction
        self.cursors = Dictionary(uniqueKeysWithValues: Set(sourceIDs).map { ($0, Cursor()) })
        self.fetch = fetch
    }

    public var hasMore: Bool {
        cursors.values.contains { !$0.isExhausted || !$0.buffer.isEmpty }
    }

    /// `true` when `a` comes before `b` in emission order.
    private func precedes(_ a: TimelineKey, _ b: TimelineKey) -> Bool {
        direction == .older ? a > b : a < b
    }

    /// Returns at least `minimumCount` items (unless history runs out), each strictly beyond
    /// anything returned before, in emission order (newest first for `.older`, oldest first for `.newer`).
    public func nextPage(minimumCount: Int) async throws -> [Item] {
        var page: [Item] = []
        while page.count < minimumCount {
            try await refillEmptyBuffers()

            let frontier = cursors.values.filter { !$0.isExhausted }.compactMap { $0.last?.timelineKey }
            // The least advanced source limits how far we may safely emit.
            let threshold = frontier.min { precedes($0, $1) }

            var ready: [Item] = []
            for id in cursors.keys {
                while let next = cursors[id]!.buffer.first,
                      threshold.map({ next.timelineKey == $0 || precedes(next.timelineKey, $0) }) ?? true {
                    ready.append(cursors[id]!.buffer.removeFirst())
                }
            }
            page += ready.sorted { precedes($0.timelineKey, $1.timelineKey) }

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
                let last = cursor.last
                group.addTask { (id, try await fetch(id, last)) }
            }
            var collected: [(Int64, [Item])] = []
            for try await result in group { collected.append(result) }
            return collected
        }

        for (id, items) in results {
            guard var cursor = cursors[id] else { continue }
            let boundary = cursor.last?.timelineKey
            // Defensive: keep only items strictly beyond the boundary, deduplicated, in emission order.
            var seen = Set<TimelineKey>()
            let fresh = items
                .filter { item in boundary.map { precedes($0, item.timelineKey) } ?? true }
                .filter { seen.insert($0.timelineKey).inserted }
                .sorted { precedes($0.timelineKey, $1.timelineKey) }
            if fresh.isEmpty {
                cursor.isExhausted = true
            } else {
                cursor.buffer += fresh
                cursor.last = fresh.last
            }
            cursors[id] = cursor
        }
    }
}
