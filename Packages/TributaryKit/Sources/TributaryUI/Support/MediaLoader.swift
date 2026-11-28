import SwiftUI
import TributaryModel

/// How UI components fetch TDLib files. Injected by the app so this module stays data-agnostic.
public struct MediaLoader: Sendable {
    public enum Priority: Sendable {
        case avatar, preview, full, playback
    }

    public var download: @Sendable (FileRef, Priority) -> AsyncStream<DownloadProgress>

    public init(download: @escaping @Sendable (FileRef, Priority) -> AsyncStream<DownloadProgress>) {
        self.download = download
    }

    public func url(for file: FileRef, priority: Priority) async -> URL? {
        for await progress in download(file, priority) {
            if case .completed(let url) = progress { return url }
        }
        return nil
    }

    public static let unavailable = MediaLoader { _, _ in AsyncStream { $0.finish() } }
}

public extension EnvironmentValues {
    @Entry var mediaLoader: MediaLoader = .unavailable
}
