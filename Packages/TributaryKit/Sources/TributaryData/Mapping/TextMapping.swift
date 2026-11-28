import Foundation
@preconcurrency import TDLibKit
import TributaryModel

extension StyledText {
    init(_ formatted: FormattedText) {
        let spans = formatted.entities.compactMap { entity -> Span? in
            guard let style = Span.Style(entity.type, in: formatted.text, offset: entity.offset, length: entity.length) else { return nil }
            return Span(offset: entity.offset, length: entity.length, style: style)
        }
        self.init(formatted.text, spans: spans)
    }
}

private extension StyledText.Span.Style {
    init?(_ type: TextEntityType, in text: String, offset: Int, length: Int) {
        func substring() -> String {
            let utf16 = text.utf16
            guard let start = utf16.index(utf16.startIndex, offsetBy: offset, limitedBy: utf16.endIndex),
                  let end = utf16.index(start, offsetBy: length, limitedBy: utf16.endIndex)
            else { return "" }
            return String(text[start..<end])
        }

        switch type {
        case .textEntityTypeBold: self = .bold
        case .textEntityTypeItalic: self = .italic
        case .textEntityTypeUnderline: self = .underline
        case .textEntityTypeStrikethrough: self = .strikethrough
        case .textEntityTypeSpoiler: self = .spoiler
        case .textEntityTypeCode: self = .code
        case .textEntityTypePre: self = .pre(language: nil)
        case .textEntityTypePreCode(let pre): self = .pre(language: pre.language)
        case .textEntityTypeBlockQuote, .textEntityTypeExpandableBlockQuote: self = .quote
        case .textEntityTypeHashtag, .textEntityTypeCashtag: self = .hashtag
        case .textEntityTypeEmailAddress: self = .email
        case .textEntityTypePhoneNumber: self = .phone
        case .textEntityTypeMention:
            self = .mention(username: String(substring().drop(while: { $0 == "@" })))
        case .textEntityTypeUrl:
            let raw = substring()
            guard let url = URL(string: raw.contains("://") ? raw : "https://\(raw)") else { return nil }
            self = .link(url)
        case .textEntityTypeTextUrl(let link):
            guard let url = URL(string: link.url) else { return nil }
            self = .link(url)
        case .textEntityTypeCustomEmoji(let emoji):
            self = .customEmoji(id: emoji.customEmojiId.rawValue)
        default:
            return nil
        }
    }
}

extension MessageContent {
    /// Caption or text, if this content carries any.
    var formattedText: FormattedText? {
        switch self {
        case .messageText(let content): content.text
        case .messagePhoto(let content): content.caption
        case .messageVideo(let content): content.caption
        case .messageAnimation(let content): content.caption
        case .messageDocument(let content): content.caption
        case .messageAudio(let content): content.caption
        case .messageVoiceNote(let content): content.caption
        default: nil
        }
    }

    var showsCaptionAboveMedia: Bool {
        switch self {
        case .messagePhoto(let content): content.showCaptionAboveMedia
        case .messageVideo(let content): content.showCaptionAboveMedia
        case .messageAnimation(let content): content.showCaptionAboveMedia
        default: false
        }
    }

    /// One-line summary, used for reply previews.
    var snippet: String {
        if let text = formattedText?.text, !text.isEmpty { return text }
        return switch self {
        case .messagePhoto: "Photo"
        case .messageVideo: "Video"
        case .messageAnimation: "GIF"
        case .messageDocument(let content): content.document.fileName
        case .messageAudio(let content): content.audio.title.isEmpty ? "Audio" : content.audio.title
        case .messageVoiceNote: "Voice message"
        case .messageVideoNote: "Video message"
        case .messageSticker(let content): "\(content.sticker.emoji) Sticker"
        case .messageAnimatedEmoji(let content): content.emoji
        case .messagePoll(let content): "📊 \(content.poll.question.text)"
        default: "Message"
        }
    }
}
