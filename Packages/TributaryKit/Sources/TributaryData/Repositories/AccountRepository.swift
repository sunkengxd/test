import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

public protocol AccountRepository: Sendable {
    /// Last known signed-in user (instant, for the toolbar's profile button).
    func cachedUser() -> Peer?
    /// Fetches the signed-in user and updates the cache.
    func refreshUser() async -> Peer?
}

final class TDLibAccountRepository: AccountRepository {
    private let client: TelegramClient
    private let peers: PeerStore
    private let database: FeedDatabase

    init(client: TelegramClient, peers: PeerStore, database: FeedDatabase) {
        self.client = client
        self.peers = peers
        self.database = database
    }

    func cachedUser() -> Peer? {
        database.value(Peer.self, forKey: "me")
    }

    func refreshUser() async -> Peer? {
        await client.waitUntilAuthorized()
        guard let me = try? await client.api.getMe() else { return cachedUser() }
        let peer = await peers.peer(for: .messageSenderUser(MessageSenderUser(userId: me.id)))
        database.setValue(peer, forKey: "me")
        return peer
    }
}
