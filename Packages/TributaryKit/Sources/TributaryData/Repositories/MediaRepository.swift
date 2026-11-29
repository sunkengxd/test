import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

public enum DownloadPriority: Int, Sendable {
    case avatar = 4
    case preview = 12
    case full = 24
    case playback = 32
}

public protocol MediaRepository: Sendable {
    /// Progress updates, ending with `.completed` (or finishing early on failure).
    func download(_ file: FileRef, priority: DownloadPriority) -> AsyncStream<DownloadProgress>
    /// Downloads (only) the given byte range if needed and returns it. Used to stream video.
    func read(_ file: FileRef, offset: Int64, length: Int64) async throws -> Data
    func customEmoji(_ ids: [Int64]) async -> [Int64: StickerMedia]
}

public extension MediaRepository {
    func localURL(for file: FileRef, priority: DownloadPriority) async -> URL? {
        for await progress in download(file, priority: priority) {
            if case .completed(let url) = progress { return url }
        }
        return nil
    }
}

final class TDLibMediaRepository: MediaRepository {
    private let client: TelegramClient
    private let streamer: FileStreamer
    private let customEmojiRepository: CustomEmojiRepository

    init(client: TelegramClient, customEmoji: CustomEmojiRepository) {
        self.client = client
        self.customEmojiRepository = customEmoji
        self.streamer = FileStreamer(client: client)
    }

    func customEmoji(_ ids: [Int64]) async -> [Int64: StickerMedia] {
        await customEmojiRepository.stickers(for: ids)
    }

    func download(_ file: FileRef, priority: DownloadPriority) -> AsyncStream<DownloadProgress> {
        AsyncStream { continuation in
            if let path = file.localPath, FileManager.default.fileExists(atPath: path) {
                continuation.yield(.completed(URL(filePath: path)))
                continuation.finish()
                return
            }

            // Subscribe before starting so no progress update is missed.
            let updates = client.updates()
            let client = self.client
            let task = Task {
                func report(_ file: TDLibKit.File) -> Bool {
                    if file.local.isDownloadingCompleted, !file.local.path.isEmpty {
                        continuation.yield(.completed(URL(filePath: file.local.path)))
                        return true
                    }
                    let total = max(file.size, file.expectedSize)
                    if total > 0 {
                        continuation.yield(.downloading(fraction: Double(file.local.downloadedSize) / Double(total)))
                    }
                    return false
                }

                guard let started = try? await client.api.downloadFile(
                    fileId: file.id, limit: 0, offset: 0, priority: priority.rawValue, synchronous: false
                ) else {
                    continuation.finish()
                    return
                }
                if report(started) { continuation.finish(); return }

                for await update in updates {
                    guard case .updateFile(let change) = update.value, change.file.id == file.id else { continue }
                    if report(change.file) { break }
                    if !change.file.local.isDownloadingActive, !change.file.local.canBeDownloaded { break }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension TDLibMediaRepository {
    func read(_ file: FileRef, offset: Int64, length: Int64) async throws -> Data {
        if let path = file.localPath, FileManager.default.fileExists(atPath: path) {
            return try Self.readBytes(path: path, offset: offset, length: length)
        }
        let path = try await streamer.waitForRange(fileID: file.id, offset: offset, length: length)
        return try Self.readBytes(path: path, offset: offset, length: length)
    }

    static func readBytes(path: String, offset: Int64, length: Int64) throws -> Data {
        let handle = try FileHandle(forReadingFrom: URL(filePath: path))
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        return try handle.read(upToCount: Int(length)) ?? Data()
    }
}

/// Keeps one open-ended TDLib download per streamed file running from the playback point, so the
/// player's sequential range requests are usually already on disk by the time they arrive. The
/// download only jumps when a request lands outside the window being filled (a seek, or the
/// index at the end of a non-faststart MP4).
actor FileStreamer {
    private let client: TelegramClient
    /// How far ahead of the download's current position a request may be and still just wait.
    private let lookahead: Int64 = 2 * 1024 * 1024

    init(client: TelegramClient) {
        self.client = client
    }

    /// Returns the file's local path once `length` bytes at `offset` are on disk.
    func waitForRange(fileID: Int, offset: Int64, length: Int64) async throws -> String {
        let api = client.api!
        var file = try await td { try await api.getFile(fileId: fileID) }
        let total = max(file.size, file.expectedSize)
        let needed = total > 0 ? min(length, total - offset) : length

        while true {
            try Task.checkCancellation()
            if file.local.isDownloadingCompleted { return file.local.path }
            let available = try await td { try await api.getFileDownloadedPrefixSize(fileId: fileID, offset: offset) }.size
            if available >= needed, !file.local.path.isEmpty { return file.local.path }

            if needsNewWindow(offset: offset, file: file) {
                file = try await td {
                    try await api.downloadFile(fileId: fileID, limit: 0, offset: offset,
                                               priority: DownloadPriority.playback.rawValue, synchronous: false)
                }
            }
            try await Task.sleep(for: .milliseconds(30))
            file = try await td { try await api.getFile(fileId: fileID) }
        }
    }

    /// True when the running download (if any) won't reach `offset` soon.
    private func needsNewWindow(offset: Int64, file: TDLibKit.File) -> Bool {
        guard file.local.isDownloadingActive else { return true }
        let start = file.local.downloadOffset
        let frontier = start + file.local.downloadedPrefixSize
        return offset < start || offset > frontier + lookahead
    }
}
