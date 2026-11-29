import Foundation

/// Reference to a TDLib-managed file. Download it through the media repository.
public struct FileRef: Hashable, Sendable, Codable {
    /// TDLib's file id. Only meaningful within the TDLib session that produced it: after a restart
    /// the same number can name a different file, so stored refs go through `remoteID` instead.
    public let id: Int
    public let size: Int64
    /// Path *relative to TDLib's files directory* when the file is fully downloaded. Relative, so
    /// persisted posts survive the app container moving (which happens on every app update).
    public var localPath: String?
    /// Telegram's persistent remote id: valid across restarts (and devices).
    public var remoteID: String?
    /// Which TDLib session `id` belongs to.
    public var session: Int

    public init(id: Int, size: Int64, localPath: String?, remoteID: String? = nil, session: Int = 0) {
        self.id = id
        self.size = size
        self.localPath = localPath
        self.remoteID = remoteID
        self.session = session
    }

    /// A key that names the same file across restarts (for caches).
    public var cacheKey: String { remoteID ?? "\(session).\(id)" }

    private enum CodingKeys: String, CodingKey { case id, size, localPath, remoteID, session }

    /// Tolerates refs stored before `session` existed: they decode as session 0, i.e. "not this
    /// session", and get resolved through `remoteID` like any other stored ref.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        size = try container.decode(Int64.self, forKey: .size)
        localPath = try container.decodeIfPresent(String.self, forKey: .localPath)
        remoteID = try container.decodeIfPresent(String.self, forKey: .remoteID)
        session = try container.decodeIfPresent(Int.self, forKey: .session) ?? 0
    }
}

public enum DownloadProgress: Sendable, Equatable {
    case downloading(fraction: Double)
    case completed(URL)
}
