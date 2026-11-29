import Foundation

/// Plain text with Telegram formatting spans. Offsets/lengths are in UTF-16 code units,
/// matching TDLib's `textEntity`.
public struct StyledText: Hashable, Sendable, Codable {
    public struct Span: Hashable, Sendable, Codable {
        public enum Style: Hashable, Sendable, Codable {
            case bold, italic, underline, strikethrough, spoiler
            case code
            case pre(language: String?)
            case quote
            case link(URL)
            case mention(username: String)
            case hashtag
            case email
            case phone
            /// The text under the span is the fallback emoji.
            case customEmoji(id: Int64)
        }

        public let offset: Int
        public let length: Int
        public let style: Style

        public init(offset: Int, length: Int, style: Style) {
            self.offset = offset
            self.length = length
            self.style = style
        }
    }

    public var string: String
    public var spans: [Span]

    public init(_ string: String, spans: [Span] = []) {
        self.string = string
        self.spans = spans
    }

    public static let empty = StyledText("")
    public var isEmpty: Bool { string.isEmpty }
    public var hasSpoilers: Bool { spans.contains { $0.style == .spoiler } }

    /// Leading/trailing whitespace removed, with span offsets shifted to match.
    public func trimmed() -> StyledText {
        let leading = string.prefix { $0.isWhitespace || $0.isNewline }
        let trailing = string.reversed().prefix { $0.isWhitespace || $0.isNewline }
        guard leading.count < string.count else { return .empty }
        let shift = String(leading).utf16.count
        let newString = String(string.dropFirst(leading.count).dropLast(trailing.count))
        let limit = newString.utf16.count
        let newSpans = spans.compactMap { span -> Span? in
            let start = span.offset - shift
            guard start >= 0, start + span.length <= limit else { return nil }
            return Span(offset: start, length: span.length, style: span.style)
        }
        return StyledText(newString, spans: newSpans)
    }

    public var isBlank: Bool { string.allSatisfy { $0.isWhitespace || $0.isNewline } }

    public var customEmojiIDs: [Int64] {
        spans.compactMap { if case .customEmoji(let id) = $0.style { id } else { nil } }
    }
}
