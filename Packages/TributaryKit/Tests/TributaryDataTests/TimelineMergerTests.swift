import Testing
@testable import TributaryData

private struct FakeItem: TimelineItem, Equatable {
    let source: Int64
    let id: Int64
    let date: Int
    var timelineKey: TimelineKey { TimelineKey(date: date, sourceID: source, itemID: id) }
}

/// A source whose history is served in pages, newest first, like TDLib's getChatHistory.
private actor FakeHistory {
    let items: [Int64: [FakeItem]]
    let pageSize: Int
    private(set) var calls = 0

    init(_ items: [Int64: [FakeItem]], pageSize: Int) {
        self.items = items.mapValues { $0.sorted { $0.timelineKey > $1.timelineKey } }
        self.pageSize = pageSize
    }

    func page(_ source: Int64, olderThan: FakeItem?) -> [FakeItem] {
        calls += 1
        let all = items[source] ?? []
        let start = olderThan.flatMap { cursor in all.firstIndex { $0.id == cursor.id }.map { $0 + 1 } } ?? 0
        return Array(all.dropFirst(start).prefix(pageSize))
    }
}

private func history(_ spec: [Int64: [Int]]) -> [Int64: [FakeItem]] {
    Dictionary(uniqueKeysWithValues: spec.map { source, dates in
        (source, dates.enumerated().map { FakeItem(source: source, id: Int64($0.offset + 1), date: $0.element) })
    })
}

@Suite struct TimelineMergerTests {
    @Test func mergesInGlobalReverseChronologicalOrderAcrossPages() async throws {
        let data = history([
            1: [10, 20, 30, 40, 50, 60, 70, 80, 90, 100],
            2: [15, 95],
            3: [1, 2, 3, 99, 98, 97],
        ])
        let fake = FakeHistory(data, pageSize: 2)
        let merger = TimelineMerger<FakeItem>(sourceIDs: [1, 2, 3]) { await fake.page($0, olderThan: $1) }

        var all: [FakeItem] = []
        while await merger.hasMore {
            all += try await merger.nextPage(minimumCount: 3)
        }

        let expected = data.values.flatMap { $0 }.sorted { $0.timelineKey > $1.timelineKey }
        #expect(all == expected)
    }

    @Test func pageBoundariesNeverEmitAnOlderItemBeforeANewerOne() async throws {
        // Source 2 is sparse but has a very recent item deep in source 1's history window.
        let data = history([1: Array(stride(from: 1000, to: 0, by: -10)), 2: [5, 995]])
        let fake = FakeHistory(data, pageSize: 5)
        let merger = TimelineMerger<FakeItem>(sourceIDs: [1, 2]) { await fake.page($0, olderThan: $1) }

        let first = try await merger.nextPage(minimumCount: 4)
        let second = try await merger.nextPage(minimumCount: 4)

        #expect(first.map(\.date) == first.map(\.date).sorted(by: >))
        #expect(first.contains { $0.source == 2 && $0.date == 995 })
        #expect((second.first?.date ?? 0) <= (first.last?.date ?? .max))
    }

    @Test func emptySourcesAreExhaustedWithoutBlockingOthers() async throws {
        let fake = FakeHistory(history([1: [3, 2, 1], 2: []]), pageSize: 10)
        let merger = TimelineMerger<FakeItem>(sourceIDs: [1, 2]) { await fake.page($0, olderThan: $1) }

        let page = try await merger.nextPage(minimumCount: 50)

        #expect(page.map(\.date) == [3, 2, 1])
        #expect(await merger.hasMore == false)
    }

    @Test func newerDirectionWalksForwardFromAnAnchorInOrder() async throws {
        // Each source's "history after the anchor", served oldest first.
        let data = history([1: [11, 14, 30, 31], 2: [12, 13, 40]])
        let ascending = data.mapValues { $0.sorted { $0.timelineKey < $1.timelineKey } }
        let merger = TimelineMerger<FakeItem>(sourceIDs: [1, 2], direction: .newer) { source, cursor in
            let all = ascending[source] ?? []
            let start = cursor.flatMap { c in all.firstIndex { $0.id == c.id }.map { $0 + 1 } } ?? 0
            return Array(all.dropFirst(start).prefix(2))
        }

        var all: [FakeItem] = []
        while await merger.hasMore { all += try await merger.nextPage(minimumCount: 2) }

        #expect(all.map(\.date) == [11, 12, 13, 14, 30, 31, 40])
    }
}
