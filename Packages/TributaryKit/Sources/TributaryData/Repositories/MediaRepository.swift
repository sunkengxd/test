import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram
import os

enum MediaLog {
    static let logger = Logger(subsystem: "app.tributary", category: "Media")
}

public enum DownloadPriority: Int, Sendable {
    /// Ahead of the reader, in the background.
    case prefetch = 1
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
    /// The file's URL if it's already on disk. Synchronous and TDLib-free, so the first frame after
    /// launch can show cached images before TDLib has even started.
    func cachedURL(for file: FileRef) -> URL?
    /// Starts low-priority downloads for files the reader is about to reach.
    func prefetch(_ files: [FileRef])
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

    func cachedURL(for file: FileRef) -> URL? {
        LocalFiles.url(for: file)
    }

    func prefetch(_ files: [FileRef]) {
        let missing = files.filter { LocalFiles.url(for: $0) == nil }
        guard !missing.isEmpty else { return }
        let client = self.client
        Task(priority: .utility) {
            await client.waitUntilAuthorized()
            for file in missing {
                _ = try? await Self.startDownload(file, priority: .prefetch, client: client)
            }
        }
    }

    /// Starts (or joins) TDLib's download.
    static func startDownload(_ file: FileRef, priority: DownloadPriority, client: TelegramClient) async throws -> TDLibKit.File {
        let id = try await FileIDResolver.shared.id(for: file, client: client)
        return try await client.api.downloadFile(fileId: id, limit: 0, offset: 0, priority: priority.rawValue, synchronous: false)
    }

    func download(_ file: FileRef, priority: DownloadPriority) -> AsyncStream<DownloadProgress> {
        AsyncStream { continuation in
            if let url = LocalFiles.url(for: file) {
                continuation.yield(.completed(url))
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

                await client.waitUntilAuthorized()
                if Task.isCancelled {
                    // Suspected: requests abandoned before sign-in completed still start downloading.
                    AuditLog.logger.notice("[download-abandoned] \(file.cacheKey, privacy: .public): starting a download nobody waits for any more")
                }
                let started: TDLibKit.File
                do {
                    started = try await Self.startDownload(file, priority: priority, client: client)
                } catch {
                    if !Task.isCancelled {
                        MediaLog.logger.error("downloadFile(\(file.cacheKey, privacy: .public)) failed: \(String(describing: error), privacy: .public)")
                    }
                    continuation.finish()
                    return
                }
                if report(started) { continuation.finish(); return }

                // TDLib can merge two records of the same Telegram file, after which its updates carry
                // the other id: match on the unique remote id too, and check the file's state every
                // second in case an update was missed anyway.
                let id = started.id
                let uniqueID = started.remote.uniqueId
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        for await update in updates {
                            guard case .updateFile(let change) = update.value,
                                  change.file.id == id || (!uniqueID.isEmpty && change.file.remote.uniqueId == uniqueID)
                            else { continue }
                            if report(change.file) { return }
                            if !change.file.local.isDownloadingActive, !change.file.local.canBeDownloaded {
                                MediaLog.logger.error("File \(file.cacheKey, privacy: .public) can't be downloaded")
                                return
                            }
                        }
                    }
                    group.addTask {
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(1))
                            guard let state = try? await client.api.getFile(fileId: id) else { continue }
                            if report(state) { return }
                            if !state.local.isDownloadingActive, state.local.canBeDownloaded {
                                // Stopped without finishing (e.g. superseded by another request): resume.
                                _ = try? await client.api.downloadFile(fileId: id, limit: 0, offset: 0,
                                                                      priority: priority.rawValue, synchronous: false)
                            }
                        }
                    }
                    await group.next()
                    group.cancelAll()
                }
                continuation.finish()
            }
            continuation.onTermination = { termination in
                task.cancel()
                guard case .cancelled = termination else { return }
                // Suspected: TDLib keeps downloading after the view that wanted the file went away.
                Task {
                    guard let id = try? await FileIDResolver.shared.id(for: file, client: client),
                          let state = try? await client.api.getFile(fileId: id),
                          state.local.isDownloadingActive else { return }
                    AuditLog.logger.notice("[download-abandoned] \(file.cacheKey, privacy: .public): still downloading (\(state.local.downloadedSize)/\(max(state.size, state.expectedSize)) bytes) after its view went away")
                }
            }
        }
    }
}

extension TDLibMediaRepository {
    func read(_ file: FileRef, offset: Int64, length: Int64) async throws -> Data {
        if let url = LocalFiles.url(for: file) {
            return try Self.readBytes(path: url.path(percentEncoded: false), offset: offset, length: length)
        }
        await client.waitUntilAuthorized()
        let id = try await FileIDResolver.shared.id(for: file, client: client)
        let path = try await streamer.waitForRange(fileID: id, offset: offset, length: length)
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

/// Turns a `FileRef` into a file id that's valid in *this* TDLib session. TDLib's local file ids are
/// per session: after a restart the same number can name a different file (that's how a stored
/// avatar turned into some channel's picture). Refs from earlier sessions — everything read back
/// from the feed database — are resolved through Telegram's persistent remote id instead.
actor FileIDResolver {
    static let shared = FileIDResolver()
    private var resolved: [String: Int] = [:]

    func id(for file: FileRef, client: TelegramClient) async throws -> Int {
        if file.session == LocalFiles.session { return file.id }
        guard let remoteID = file.remoteID else {
            throw DisplayableError("This file is no longer available.")
        }
        if let known = resolved[remoteID] { return known }
        let fresh = try await td { try await client.api.getRemoteFile(fileType: nil, remoteFileId: remoteID) }
        resolved[remoteID] = fresh.id
        return fresh.id
    }
}
