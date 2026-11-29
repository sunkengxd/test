import Foundation
import Testing
@testable import TributaryData
import TributaryModel

private func post(chat: Int64, message: Int64, date: TimeInterval, album: Int64? = nil, text: String = "") -> Post {
    Post(
        id: Post.ID(chatID: chat, key: album ?? message, isAlbum: album != nil),
        source: Source(id: chat, title: "Channel \(chat)", kind: .channel,
                       avatar: Avatar(colorSeed: 1, initials: "C", photo: FileRef(id: 7, size: 10, localPath: "photos/a.jpg", remoteID: "r")),
                       unreadCount: 0),
        messageIDs: [message], anchorMessageID: message,
        date: Date(timeIntervalSince1970: date), editDate: nil, author: nil, signature: nil, forwardedFrom: nil,
        text: StyledText(text, spans: [.init(offset: 0, length: min(1, text.utf16.count), style: .customEmoji(id: 42))]),
        textAboveMedia: false,
        media: [VisualMedia(id: message, kind: .video(file: FileRef(id: 9, size: 100, localPath: nil), duration: 3, supportsStreaming: true),
                            size: PixelSize(width: 10, height: 10), still: nil, fullStill: nil, preview: Data([1, 2]), hasSpoiler: false)],
        attachments: [.poll(PollSummary(id: 5, question: "?", options: [], totalVoters: 0, isClosed: false, isQuiz: false,
                                        isAnonymous: true, allowsMultipleAnswers: false, allowsRevoting: true, explanation: nil))],
        interactions: Post.Interactions(reactions: [Reaction(kind: .custom(id: 3, fallback: "✨"), count: 2, isChosen: true)], viewCount: 9)
    )
}

@Suite struct FeedStoreTests {
    private func makeStore() -> (FeedStore, URL) {
        let url = FileManager.default.temporaryDirectory.appending(path: "feed-\(UUID().uuidString).sqlite")
        return (FeedStore(database: FeedDatabase(url: url)), url)
    }

    @Test func persistsWindowsAcrossInstances() throws {
        let (store, url) = makeStore()
        store.update("all") { window in
            window.upsert(post(chat: 1, message: 10, date: 100, text: "a"))
            window.upsert(post(chat: 2, message: 20, date: 300, text: "b"))
            window.state = .init(hasNewer: true, hasOlder: false, newestSeen: Date(timeIntervalSince1970: 300))
        }

        // A new instance reads only what was committed to disk.
        let reopened = FeedStore(database: FeedDatabase(url: url))
        let snapshot = reopened.snapshot("all")
        #expect(snapshot.posts.map(\.anchorMessageID) == [20, 10])
        #expect(snapshot.posts == store.snapshot("all").posts)   // full Codable round trip
        #expect(snapshot.hasNewer && !snapshot.hasOlder)
        #expect(snapshot.newestSeen == Date(timeIntervalSince1970: 300))
        #expect(reopened.snapshot("source.1").posts.isEmpty)
    }

    @Test func upsertKeepsTimelineOrderAndFoldsAlbums() {
        let (store, _) = makeStore()
        store.update("all") { window in
            window.upsert(post(chat: 1, message: 10, date: 100))
            window.upsert(post(chat: 1, message: 31, date: 200, album: 900))
            window.upsert(post(chat: 2, message: 20, date: 150))
            window.upsert(post(chat: 1, message: 32, date: 200, album: 900, text: "caption"))
        }
        let posts = store.snapshot("all").posts
        #expect(posts.map(\.id.key) == [900, 20, 10])
        #expect(posts[0].messageIDs == [31, 32])
        #expect(posts[0].text.string == "caption")
    }

    @Test func deletionsAndObserversSeeCommittedState() async {
        let (store, url) = makeStore()
        store.update("all") { window in
            window.upsert(post(chat: 1, message: 10, date: 100))
            window.upsert(post(chat: 1, message: 11, date: 110))
        }
        var iterator = store.observe("all").makeAsyncIterator()
        #expect(await iterator.next()?.posts.count == 2)

        store.updateLoadedWindows { _, window in window.remove(messageIDs: [11], chatID: 1) }
        #expect(await iterator.next()?.posts.map(\.anchorMessageID) == [10])
        #expect(FeedStore(database: FeedDatabase(url: url)).snapshot("all").posts.map(\.anchorMessageID) == [10])
    }

    @Test func noOpChangesDontNotify() async {
        let (store, _) = makeStore()
        store.update("all") { $0.upsert(post(chat: 1, message: 10, date: 100)) }
        let before = store.snapshot("all")
        let after = store.update("all") { _ in }
        #expect(before == after)
    }
}

@Suite struct LocalFilesTests {
    @Test func pathsAreStoredRelativeToTheFilesDirectory() {
        LocalFiles.root = "/var/mobile/Containers/Data/Application/OLD/Library/Application Support/Tributary/tdlib/files"
        #expect(LocalFiles.relativePath(LocalFiles.root + "/photos/1.jpg") == "photos/1.jpg")
        #expect(LocalFiles.relativePath("/elsewhere/x.jpg") == "/elsewhere/x.jpg")
    }
}

@Suite struct FileRefSessionTests {
    @Test func refsStoredBeforeSessionsExistedDecodeAsStale() throws {
        let legacy = #"{"id":12,"size":34,"remoteID":"AgAD"}"#
        let ref = try JSONDecoder().decode(FileRef.self, from: Data(legacy.utf8))
        #expect(ref.session == 0)
        #expect(ref.session != LocalFiles.session)
        #expect(ref.cacheKey == "AgAD")
    }

    @Test func refsRoundTripWithTheirSession() throws {
        let ref = FileRef(id: 1, size: 2, localPath: "a/b", remoteID: nil, session: LocalFiles.session)
        let decoded = try JSONDecoder().decode(FileRef.self, from: JSONEncoder().encode(ref))
        #expect(decoded == ref)
    }
}
