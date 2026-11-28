import Foundation

public enum AuthState: Equatable, Sendable {
    case starting
    case waitingForPhoneNumber
    case waitingForCode(CodeInfo)
    case waitingForPassword(hint: String)
    /// QR login: show `link` as a QR code to scan from another device.
    case waitingForQRConfirmation(link: String)
    /// A step this app doesn't implement (email setup, sign-up, premium purchase).
    case unsupported(String)
    case ready
    case loggingOut
    case closed

    public struct CodeInfo: Equatable, Sendable {
        public var phoneNumber: String
        public var deliveryDescription: String
        public var length: Int?

        public init(phoneNumber: String, deliveryDescription: String, length: Int?) {
            self.phoneNumber = phoneNumber
            self.deliveryDescription = deliveryDescription
            self.length = length
        }
    }
}

/// User-presentable failure, already localized by the data layer.
public struct DisplayableError: Error, Equatable, Sendable, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }

    public static func wrap(_ error: Error) -> DisplayableError {
        error as? DisplayableError ?? DisplayableError(error.localizedDescription)
    }
}
