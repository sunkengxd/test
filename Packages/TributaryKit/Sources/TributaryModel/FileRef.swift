import Foundation

/// Reference to a TDLib-managed file. Download it through the media repository.
public struct FileRef: Hashable, Sendable {
    public let id: Int
    public let size: Int64
    /// Set when TDLib already has the file fully on disk.
    public var localPath: String?

    public init(id: Int, size: Int64, localPath: String?) {
        self.id = id
        self.size = size
        self.localPath = localPath
    }
}

public enum DownloadProgress: Sendable, Equatable {
    case downloading(fraction: Double)
    case completed(URL)
}
