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

    init(client: TelegramClient) {
        self.client = client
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
