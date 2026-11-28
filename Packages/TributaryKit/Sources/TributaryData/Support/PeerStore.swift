import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

/// In-memory cache of chats and users, kept fresh from TDLib updates.
actor PeerStore {
    private let client: TelegramClient
    private var chats: [Int64: TDValue<Chat>] = [:]
    private var users: [Int64: TDValue<User>] = [:]
    private var unreadCounts: [Int64: Int] = [:]
    private var listener: Task<Void, Never>?

    init(client: TelegramClient) {
        self.client = client
        // Subscribe synchronously so chats/users TDLib announces at startup aren't missed.
        let updates = client.updates()
        listener = Task { [weak self] in
            for await update in updates {
                await self?.apply(update.value)
            }
        }
    }

    deinit {
        listener?.cancel()
    }

    private func apply(_ update: Update) async {
        switch update {
        case .updateNewChat(let new):
            chats[new.chat.id] = TDValue(new.chat)
        case .updateUser(let change):
            users[change.user.id] = TDValue(change.user)
        case .updateChatTitle(let change):
            await refreshChat(change.chatId)
        case .updateChatPhoto(let change):
            await refreshChat(change.chatId)
        case .updateChatReadInbox(let change):
            unreadCounts[change.chatId] = change.unreadCount
        default:
            break
        }
    }

    private func refreshChat(_ id: Int64) async {
        if let chat = try? await client.api.getChat(chatId: id) {
            chats[id] = TDValue(chat)
        }
    }

    func chat(_ id: Int64) async -> Chat? {
        if let cached = chats[id] { return cached.value }
        guard let chat = try? await client.api.getChat(chatId: id) else { return nil }
        chats[id] = TDValue(chat)
        return chat
    }

    func user(_ id: Int64) async -> User? {
        if let cached = users[id] { return cached.value }
        guard let user = try? await client.api.getUser(userId: id) else { return nil }
        users[id] = TDValue(user)
        return user
    }

    /// Non-nil for channels and groups; private chats can't be feed sources.
    func source(for chatID: Int64) async -> Source? {
        guard let chat = await chat(chatID) else { return nil }
        let kind: Source.Kind
        switch chat.type {
        case .chatTypeSupergroup(let supergroup): kind = supergroup.isChannel ? .channel : .group
        case .chatTypeBasicGroup: kind = .group
        case .chatTypePrivate, .chatTypeSecret: return nil
        }
        return Source(
            id: chat.id,
            title: chat.title,
            kind: kind,
            avatar: Avatar(chat),
            unreadCount: unreadCounts[chat.id] ?? chat.unreadCount
        )
    }

    func peer(for sender: MessageSender) async -> Peer {
        switch sender {
        case .messageSenderUser(let ref):
            guard let user = await user(ref.userId) else { return .placeholder(.user(ref.userId)) }
            let name = [user.firstName, user.lastName].filter { !$0.isEmpty }.joined(separator: " ")
            return Peer(
                id: .user(user.id),
                name: name.isEmpty ? "Deleted Account" : name,
                avatar: Avatar(
                    colorSeed: user.accentColorId,
                    initials: Avatar.initials(for: name),
                    photo: user.profilePhoto.map { FileRef($0.small) },
                    preview: user.profilePhoto?.minithumbnail?.data
                )
            )
        case .messageSenderChat(let ref):
            guard let chat = await chat(ref.chatId) else { return .placeholder(.chat(ref.chatId)) }
            return Peer(id: .chat(chat.id), name: chat.title, avatar: Avatar(chat))
        }
    }

    func peers(for senders: [MessageSender]) async -> [Peer] {
        var result: [Peer] = []
        for sender in senders { result.append(await peer(for: sender)) }
        return result
    }

    func name(for origin: MessageOrigin) async -> String {
        switch origin {
        case .messageOriginUser(let user):
            return await peer(for: .messageSenderUser(MessageSenderUser(userId: user.senderUserId))).name
        case .messageOriginHiddenUser(let hidden):
            return hidden.senderName
        case .messageOriginChat(let chat):
            return await self.chat(chat.senderChatId)?.title ?? "Group"
        case .messageOriginChannel(let channel):
            return await self.chat(channel.chatId)?.title ?? "Channel"
        }
    }
}

extension Avatar {
    init(_ chat: Chat) {
        self.init(
            colorSeed: chat.accentColorId,
            initials: Avatar.initials(for: chat.title),
            photo: chat.photo.map { FileRef($0.small) },
            preview: chat.photo?.minithumbnail?.data
        )
    }
}

extension Peer.ID {
    init(_ sender: MessageSender) {
        switch sender {
        case .messageSenderUser(let user): self = .user(user.userId)
        case .messageSenderChat(let chat): self = .chat(chat.chatId)
        }
    }
}
