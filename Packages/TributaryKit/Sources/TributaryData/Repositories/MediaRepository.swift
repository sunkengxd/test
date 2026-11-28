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
    private let rangeQueue = PerFileQueue()
    private let customEmojiRepository: CustomEmojiRepository

    init(client: TelegramClient, customEmoji: CustomEmojiRepository) {
        self.client = client
        self.customEmojiRepository = customEmoji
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
        let api = client.api!
        // TDLib downloads one range per file at a time, so concurrent player requests are serialized.
        return try await rangeQueue.run(file.id) {
            try await td {
                _ = try await api.downloadFile(
                    fileId: file.id, limit: length, offset: offset, priority: DownloadPriority.playback.rawValue, synchronous: false)
                var state = try await api.getFile(fileId: file.id)
                while true {
                    try Task.checkCancellation()
                    let available = try await api.getFileDownloadedPrefixSize(fileId: file.id, offset: offset).size
                    let remaining = max(state.size, state.expectedSize) - offset
                    if available >= min(length, remaining) || state.local.isDownloadingCompleted { break }
                    if !state.local.isDownloadingActive {
                        // TDLib stopped (e.g. another range was requested in between): ask again.
                        _ = try await api.downloadFile(
                            fileId: file.id, limit: length, offset: offset, priority: DownloadPriority.playback.rawValue, synchronous: false)
                    }
                    try await Task.sleep(for: .milliseconds(50))
                    state = try await api.getFile(fileId: file.id)
                }
                return try Self.readBytes(path: state.local.path, offset: offset, length: length)
            }
        }
    }

    private static func readBytes(path: String, offset: Int64, length: Int64) throws -> Data {
        let handle = try FileHandle(forReadingFrom: URL(filePath: path))
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        return try handle.read(upToCount: Int(length)) ?? Data()
    }
}

/// Runs operations for the same key one after another.
private actor PerFileQueue {
    private var tails: [Int: Task<Void, Never>] = [:]

    func run<T: Sendable>(_ key: Int, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = tails[key]
        let task = Task<T, Swift.Error> {
            await previous?.value
            return try await operation()
        }
        tails[key] = Task { _ = try? await task.value }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
