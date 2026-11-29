import Foundation
@preconcurrency import TDLibKit
import TributaryModel

/// TDLib values are plain value types, but the generated code predates Sendable.
public struct TDValue<Value>: @unchecked Sendable {
    public let value: Value
    public init(_ value: Value) { self.value = value }
}

/// Owns the single TDLib instance and fans its update stream out to the data layer.
public final class TelegramClient: @unchecked Sendable {
    /// Raw TDLib API. Only the data layer talks to it.
    public private(set) var api: TDLibClient!

    /// TDLib allows a single receive loop per process, so every client shares one manager.
    private static let manager = TDLibClientManager()

    private let configuration: TelegramConfiguration
    private let updateBroadcast = AsyncBroadcast<TDValue<Update>>()
    private let authorizationBroadcast = AsyncBroadcast<TDValue<AuthorizationState>>(replaysLatest: true)
    private let foldersBroadcast = AsyncBroadcast<TDValue<[ChatFolderInfo]>>(replaysLatest: true)

    public init(configuration: TelegramConfiguration) {
        self.configuration = configuration
        self.api = Self.manager.createClient { [weak self] data, client in
            self?.handle(data, client: client)
        }
        _ = try? api.execute(query: DTO(SetLogVerbosityLevel(newVerbosityLevel: 1)))
    }

    /// Every TDLib update, as it arrives.
    public func updates() -> AsyncStream<TDValue<Update>> {
        updateBroadcast.stream()
    }

    /// Current authorization state first, then every change.
    public func authorizationStates() -> AsyncStream<TDValue<AuthorizationState>> {
        authorizationBroadcast.stream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Returns once TDLib is signed in and accepts regular requests. The UI shows cached content
    /// before that point, so anything that talks to Telegram waits here first.
    public func waitUntilAuthorized() async {
        if case .authorizationStateReady = authorizationBroadcast.currentValue?.value { return }
        for await state in authorizationStates() {
            if case .authorizationStateReady = state.value { return }
        }
    }

    /// TDLib's files directory; `FileRef.localPath` is relative to it.
    public var filesDirectory: URL { configuration.filesDirectory }

    /// Latest list of the user's chat folders.
    public var chatFolders: [ChatFolderInfo] {
        foldersBroadcast.currentValue?.value ?? []
    }

    private func handle(_ data: Data, client: TDLibClient) {
        guard let update = try? client.decoder.decode(Update.self, from: data) else { return }

        switch update {
        case .updateAuthorizationState(let change):
            if case .authorizationStateWaitTdlibParameters = change.authorizationState {
                Task {
                    do {
                        try await self.sendParameters()
                    } catch {
                        // Suspected after logging out: the previous instance still holds the database.
                        AuditLog.logger.error("[logout-restart] setTdlibParameters failed: \(String(describing: error), privacy: .public)")
                    }
                }
            }
            AuditLog.logger.debug("[auth] TDLib state: \(String(String(describing: change.authorizationState).prefix(60)), privacy: .public)")
            authorizationBroadcast.yield(TDValue(change.authorizationState))
        case .updateChatFolders(let folders):
            foldersBroadcast.yield(TDValue(folders.chatFolders))
        default:
            break
        }
        updateBroadcast.yield(TDValue(update))
    }

    private func sendParameters() async throws {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: configuration.databaseDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: configuration.filesDirectory, withIntermediateDirectories: true)

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        _ = try await api.setTdlibParameters(
            apiHash: configuration.apiHash,
            apiId: configuration.apiID,
            applicationVersion: version,
            databaseDirectory: configuration.databaseDirectory.path(percentEncoded: false),
            databaseEncryptionKey: Data(),
            deviceModel: Self.deviceModel,
            filesDirectory: configuration.filesDirectory.path(percentEncoded: false),
            systemLanguageCode: Locale.current.language.languageCode?.identifier ?? "en",
            systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            useChatInfoDatabase: true,
            useFileDatabase: true,
            useMessageDatabase: true,
            useSecretChats: false,
            useTestDc: configuration.useTestDC
        )
    }

    private static var deviceModel: String {
        #if os(macOS)
        "Mac"
        #else
        ProcessInfo.processInfo.isiOSAppOnMac ? "Mac" : "iPhone/iPad"
        #endif
    }
}
