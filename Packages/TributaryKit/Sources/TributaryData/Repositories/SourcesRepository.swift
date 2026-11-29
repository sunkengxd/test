import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

public protocol SourcesRepository: Sendable {
    /// Every channel and group the user is a member of, including archived ones.
    func availableSources() async throws -> [Source]
    func folders() -> [SourceFolder]
    func sourceIDs(inFolder folderID: Int) async throws -> [Source.ID]

    /// Ids the user picked for the feed. Emits the current value first.
    func selectedSourceIDs() -> AsyncStream<Set<Source.ID>>
    /// The current selection, synchronously.
    func currentSelection() -> Set<Source.ID>
    /// Last known details of the selected sources (for the first frame, before TDLib is up).
    func cachedSources() -> [Source]
    func setSelectedSourceIDs(_ ids: Set<Source.ID>)
    func sources(withIDs ids: Set<Source.ID>) async -> [Source]
}

final class TDLibSourcesRepository: SourcesRepository {
    private let client: TelegramClient
    private let peers: PeerStore
    private let selection: SelectionStore
    private let database: FeedDatabase

    init(client: TelegramClient, peers: PeerStore, selection: SelectionStore, database: FeedDatabase) {
        self.client = client
        self.peers = peers
        self.selection = selection
        self.database = database
    }

    func currentSelection() -> Set<Source.ID> {
        selection.current
    }

    func cachedSources() -> [Source] {
        let selected = selection.current
        return (database.value([Source].self, forKey: "selectedSources") ?? []).filter { selected.contains($0.id) }
    }

    func availableSources() async throws -> [Source] {
        await client.waitUntilAuthorized()
        let main = try await td { try await client.api.getChats(chatList: .chatListMain, limit: 1000) }
        let archive = (try? await client.api.getChats(chatList: .chatListArchive, limit: 500))?.chatIds ?? []

        var seen = Set<Int64>()
        var sources: [Source] = []
        for id in main.chatIds + archive where seen.insert(id).inserted {
            if let source = await peers.source(for: id) { sources.append(source) }
        }
        return sources
    }

    func folders() -> [SourceFolder] {
        client.chatFolders.map { SourceFolder(id: $0.id, title: $0.name.text.text) }
    }

    func sourceIDs(inFolder folderID: Int) async throws -> [Source.ID] {
        let list = ChatList.chatListFolder(ChatListFolder(chatFolderId: folderID))
        return try await td { try await client.api.getChats(chatList: list, limit: 1000) }.chatIds
    }

    func selectedSourceIDs() -> AsyncStream<Set<Source.ID>> {
        selection.stream()
    }

    func setSelectedSourceIDs(_ ids: Set<Source.ID>) {
        selection.save(ids)
    }

    func sources(withIDs ids: Set<Source.ID>) async -> [Source] {
        await client.waitUntilAuthorized()
        var result: [Source] = []
        for id in ids {
            if let source = await peers.source(for: id) { result.append(source) }
        }
        let sorted = result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        database.setValue(sorted, forKey: "selectedSources")
        return sorted
    }
}

/// Persists the picked sources in user defaults.
final class SelectionStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "selectedSourceIDs.v1"
    private let broadcast: AsyncBroadcast<Set<Int64>>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Int64].self, from: $0) } ?? []
        self.broadcast = AsyncBroadcast(replaysLatest: true, initial: Set(stored))
    }

    var current: Set<Int64> { broadcast.currentValue ?? [] }

    func stream() -> AsyncStream<Set<Int64>> {
        broadcast.stream(bufferingPolicy: .bufferingNewest(1))
    }

    func save(_ ids: Set<Int64>) {
        if let data = try? JSONEncoder().encode(ids.sorted()) { defaults.set(data, forKey: key) }
        broadcast.yield(ids)
    }

    func clear() {
        defaults.removeObject(forKey: key)
        broadcast.yield([])
    }
}
