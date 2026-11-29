import SwiftUI
import TributaryModel

/// How UI components fetch TDLib files. Injected by the app so this module stays data-agnostic.
public struct MediaLoader: Sendable {
    public enum Priority: Sendable {
        case avatar, preview, full, playback
    }

    public var download: @Sendable (FileRef, Priority) -> AsyncStream<DownloadProgress>
    /// Returns `length` bytes at `offset`, downloading just that range. Powers video streaming.
    public var readRange: @Sendable (FileRef, _ offset: Int64, _ length: Int64) async -> Data?
    /// Resolves custom emoji ids to stickers.
    public var customEmoji: @Sendable ([Int64]) async -> [Int64: StickerMedia]
    /// The file's URL if it's already on disk (synchronous; works before TDLib has started).
    public var cachedURL: @Sendable (FileRef) -> URL?
    /// Starts low-priority downloads for files the reader is about to reach.
    public var prefetch: @Sendable ([FileRef]) -> Void
    /// Telegram's animation set for a reaction.
    public var reactionAnimations: @Sendable (ReactionKind) async -> ReactionAnimations?

    public init(
        download: @escaping @Sendable (FileRef, Priority) -> AsyncStream<DownloadProgress>,
        readRange: @escaping @Sendable (FileRef, Int64, Int64) async -> Data? = { _, _, _ in nil },
        customEmoji: @escaping @Sendable ([Int64]) async -> [Int64: StickerMedia] = { _ in [:] },
        cachedURL: @escaping @Sendable (FileRef) -> URL? = { _ in nil },
        prefetch: @escaping @Sendable ([FileRef]) -> Void = { _ in },
        reactionAnimations: @escaping @Sendable (ReactionKind) async -> ReactionAnimations? = { _ in nil }
    ) {
        self.download = download
        self.readRange = readRange
        self.customEmoji = customEmoji
        self.cachedURL = cachedURL
        self.prefetch = prefetch
        self.reactionAnimations = reactionAnimations
    }

    public func url(for file: FileRef, priority: Priority) async -> URL? {
        for await progress in download(file, priority) {
            if case .completed(let url) = progress { return url }
        }
        return nil
    }

    public static let unavailable = MediaLoader(download: { _, _ in AsyncStream { $0.finish() } })
}

public extension EnvironmentValues {
    @Entry var mediaLoader: MediaLoader = .unavailable
}
