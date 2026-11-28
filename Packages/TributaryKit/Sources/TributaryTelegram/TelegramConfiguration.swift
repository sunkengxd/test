import Foundation

public struct TelegramConfiguration: Sendable {
    public var apiID: Int
    public var apiHash: String
    public var databaseDirectory: URL
    public var filesDirectory: URL
    public var useTestDC: Bool

    public init(apiID: Int, apiHash: String, databaseDirectory: URL, filesDirectory: URL, useTestDC: Bool = false) {
        self.apiID = apiID
        self.apiHash = apiHash
        self.databaseDirectory = databaseDirectory
        self.filesDirectory = filesDirectory
        self.useTestDC = useTestDC
    }

    /// Reads `TelegramAPIID` / `TelegramAPIHash` from Info.plist (filled from Config/Secrets.xcconfig).
    public static func fromMainBundle() -> TelegramConfiguration? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard
            let idString = info["TelegramAPIID"] as? String, let apiID = Int(idString), apiID != 0,
            let apiHash = info["TelegramAPIHash"] as? String, !apiHash.isEmpty
        else { return nil }

        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Tributary/tdlib", directoryHint: .isDirectory)
        return TelegramConfiguration(
            apiID: apiID,
            apiHash: apiHash,
            databaseDirectory: support.appending(path: "db", directoryHint: .isDirectory),
            filesDirectory: support.appending(path: "files", directoryHint: .isDirectory)
        )
    }
}
