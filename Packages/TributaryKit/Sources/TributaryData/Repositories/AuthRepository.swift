import Foundation
@preconcurrency import TDLibKit
import TributaryModel
import TributaryTelegram

public protocol AuthRepository: Sendable {
    func states() -> AsyncStream<AuthState>
    func submitPhoneNumber(_ phoneNumber: String) async throws
    func submitCode(_ code: String) async throws
    func submitPassword(_ password: String) async throws
    func requestQRCode() async throws
    func logOut() async throws
}

final class TDLibAuthRepository: AuthRepository {
    private let client: TelegramClient

    init(client: TelegramClient) {
        self.client = client
    }

    func states() -> AsyncStream<AuthState> {
        let source = client.authorizationStates()
        return AsyncStream { continuation in
            let task = Task {
                for await state in source { continuation.yield(AuthState(state.value)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func submitPhoneNumber(_ phoneNumber: String) async throws {
        try await td { _ = try await client.api.setAuthenticationPhoneNumber(phoneNumber: phoneNumber, settings: nil) }
    }

    func submitCode(_ code: String) async throws {
        try await td { _ = try await client.api.checkAuthenticationCode(code: code) }
    }

    func submitPassword(_ password: String) async throws {
        try await td { _ = try await client.api.checkAuthenticationPassword(password: password) }
    }

    func requestQRCode() async throws {
        try await td { _ = try await client.api.requestQrCodeAuthentication(otherUserIds: []) }
    }

    func logOut() async throws {
        try await td { _ = try await client.api.logOut() }
    }
}

private extension AuthState {
    init(_ state: AuthorizationState) {
        switch state {
        case .authorizationStateWaitTdlibParameters: self = .starting
        case .authorizationStateWaitPhoneNumber: self = .waitingForPhoneNumber
        case .authorizationStateWaitCode(let wait): self = .waitingForCode(CodeInfo(wait.codeInfo))
        case .authorizationStateWaitPassword(let wait): self = .waitingForPassword(hint: wait.passwordHint)
        case .authorizationStateWaitOtherDeviceConfirmation(let wait): self = .waitingForQRConfirmation(link: wait.link)
        case .authorizationStateWaitEmailAddress, .authorizationStateWaitEmailCode:
            self = .unsupported("Telegram asks you to set up a login email. Finish signing in with the official app, then come back.")
        case .authorizationStateWaitRegistration:
            self = .unsupported("This number has no Telegram account yet. Sign up in the official app first.")
        case .authorizationStateWaitPremiumPurchase:
            self = .unsupported("Telegram requires Premium to sign in from this region. Finish in the official app.")
        case .authorizationStateReady: self = .ready
        case .authorizationStateLoggingOut: self = .loggingOut
        case .authorizationStateClosing, .authorizationStateClosed: self = .closed
        }
    }
}

private extension AuthState.CodeInfo {
    init(_ info: AuthenticationCodeInfo) {
        let (description, length): (String, Int?) = switch info.type {
        case .authenticationCodeTypeTelegramMessage(let type):
            ("We sent the code to your Telegram app on another device.", type.length)
        case .authenticationCodeTypeSms(let type): ("We sent you the code by SMS.", type.length)
        case .authenticationCodeTypeSmsWord: ("We sent you a word by SMS.", nil)
        case .authenticationCodeTypeSmsPhrase: ("We sent you a phrase by SMS.", nil)
        case .authenticationCodeTypeCall(let type): ("You'll receive a call that dictates the code.", type.length)
        case .authenticationCodeTypeFlashCall: ("We're calling you — the code is the number calling.", nil)
        case .authenticationCodeTypeMissedCall(let type):
            ("We'll give you a missed call. Enter the last \(type.length) digits of the number.", type.length)
        case .authenticationCodeTypeFragment(let type): ("Get the code from Fragment.", type.length)
        case .authenticationCodeTypeFirebaseAndroid(let type): ("We sent you the code by SMS.", type.length)
        case .authenticationCodeTypeFirebaseIos(let type): ("We sent you the code by SMS.", type.length)
        }
        self.init(phoneNumber: info.phoneNumber, deliveryDescription: description, length: length)
    }
}
