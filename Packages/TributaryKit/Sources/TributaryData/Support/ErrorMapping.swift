import Foundation
@preconcurrency import TDLibKit
import TributaryModel

extension DisplayableError {
    /// Turns TDLib errors into copy a person can read.
    static func from(_ error: Swift.Error) -> DisplayableError {
        if let displayable = error as? DisplayableError { return displayable }
        guard let td = error as? TDLibKit.Error else {
            return DisplayableError(error.localizedDescription)
        }
        switch td.message {
        case "PHONE_NUMBER_INVALID": return DisplayableError("That phone number doesn't look right.")
        case "PHONE_CODE_INVALID": return DisplayableError("That code isn't right. Check it and try again.")
        case "PHONE_CODE_EXPIRED": return DisplayableError("The code expired. Request a new one.")
        case "PASSWORD_HASH_INVALID": return DisplayableError("Wrong password.")
        case "REACTION_INVALID": return DisplayableError("This reaction isn't available here.")
        case "CHAT_WRITE_FORBIDDEN", "CHAT_SEND_PLAIN_FORBIDDEN": return DisplayableError("You can't comment in this discussion.")
        case let message where message.hasPrefix("FLOOD_WAIT"):
            return DisplayableError("Too many attempts. Please wait a moment.")
        case let message:
            let words = message.replacingOccurrences(of: "_", with: " ").lowercased()
            return DisplayableError(words.prefix(1).uppercased() + words.dropFirst())
        }
    }
}

/// Runs a TDLib call, normalizing its error.
@discardableResult
func td<T>(_ operation: () async throws -> T) async throws -> T {
    do { return try await operation() } catch { throw DisplayableError.from(error) }
}
