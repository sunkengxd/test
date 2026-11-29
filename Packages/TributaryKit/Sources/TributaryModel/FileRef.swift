import Foundation

/// Reference to a TDLib-managed file. Download it through the media repository.
public struct FileRef: Hashable, Sendable, Codable {
    /// TDLib's file id (stable across launches with TDLib's file database enabled).
    public let id: Int
    public let size: Int64
    /// Path *relative to TDLib's files directory* when the file is fully downloaded. Relative, so
    /// persisted posts survive the app container moving (which happens on every app update).
    public var localPath: String?
    /// Telegram's persistent remote id, to recover the file if the local id ever stops resolving.
    public var remoteID: String?

    public init(id: Int, size: Int64, localPath: String?, remoteID: String? = nil) {
        self.id = id
        self.size = size
        self.localPath = localPath
        self.remoteID = remoteID
    }
}

public enum DownloadProgress: Sendable, Equatable {
    case downloading(fraction: Double)
    case completed(URL)
}
