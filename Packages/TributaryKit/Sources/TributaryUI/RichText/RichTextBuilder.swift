import SwiftUI
import TributaryModel
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Builds TextKit attributed strings from `StyledText`, with custom emoji as live attachments,
/// and turns edited TextKit text back into `StyledText`.
enum RichTextBuilder {
    static var bodyFont: PlatformFont { PlatformFont.preferredFont(forTextStyle: .body) }

    static func attributedString(
        _ text: StyledText, accent: PlatformColor, foreground: PlatformColor,
        revealSpoilers: Bool, context: EmojiRenderContext
    ) -> NSAttributedString {
        let font = bodyFont
        let result = NSMutableAttributedString(string: text.string, attributes: [.font: font, .foregroundColor: foreground])
        let length = (text.string as NSString).length
        var emoji: [(NSRange, Int64)] = []

        for span in text.spans {
            let range = NSRange(location: span.offset, length: span.length)
            guard range.location >= 0, NSMaxRange(range) <= length, range.length > 0 else { continue }
            switch span.style {
            case .bold: addTrait(.bold, to: result, range: range)
            case .italic: addTrait(.italic, to: result, range: range)
            case .underline: result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case .strikethrough: result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case .code:
                result.addAttributes([.font: monospaced(font), .foregroundColor: accent], range: range)
            case .pre:
                result.addAttributes([.font: monospaced(font), .backgroundColor: foreground.withAlphaComponent(0.08)], range: range)
            case .quote:
                result.addAttribute(.foregroundColor, value: foreground.withAlphaComponent(0.7), range: range)
                addTrait(.italic, to: result, range: range)
            case .link(let url): result.addAttribute(.link, value: url, range: range)
            case .mention(let username):
                if let url = URL(string: "https://t.me/\(username)") { result.addAttribute(.link, value: url, range: range) }
            case .hashtag: result.addAttribute(.foregroundColor, value: accent, range: range)
            case .email:
                let address = (text.string as NSString).substring(with: range)
                if let url = URL(string: "mailto:\(address)") { result.addAttribute(.link, value: url, range: range) }
            case .phone:
                let digits = (text.string as NSString).substring(with: range).filter { $0.isNumber || $0 == "+" }
                if let url = URL(string: "tel:\(digits)") { result.addAttribute(.link, value: url, range: range) }
            case .spoiler where !revealSpoilers:
                result.addAttributes([.foregroundColor: PlatformColor.clear,
                                      .backgroundColor: foreground.withAlphaComponent(0.3)], range: range)
            case .spoiler:
                break
            case .customEmoji(let id):
                emoji.append((range, id))
            }
        }

        // Replace emoji last, from the end, so earlier ranges stay valid.
        for (range, id) in emoji.sorted(by: { $0.0.location > $1.0.location }) {
            let fallback = (text.string as NSString).substring(with: range)
            let attachment = CustomEmojiAttachment(emojiID: id, fallback: fallback, font: font, context: context)
            let replacement = NSMutableAttributedString(attachment: attachment)
            replacement.addAttributes(result.attributes(at: range.location, effectiveRange: nil), range: NSRange(location: 0, length: 1))
            result.replaceCharacters(in: range, with: replacement)
        }
        return result
    }

    /// Plain text with custom emoji written back as their fallback characters plus spans.
    static func styledText(from attributed: NSAttributedString) -> StyledText {
        var string = ""
        var spans: [StyledText.Span] = []
        var utf16Count = 0
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, range, _ in
            if let emoji = attributes[.attachment] as? CustomEmojiAttachment {
                for _ in 0..<range.length {
                    let length = emoji.fallback.utf16.count
                    spans.append(StyledText.Span(offset: utf16Count, length: length, style: .customEmoji(id: emoji.emojiID)))
                    string += emoji.fallback
                    utf16Count += length
                }
            } else {
                let piece = (attributed.string as NSString).substring(with: range)
                    .replacingOccurrences(of: "\u{FFFC}", with: "")
                string += piece
                utf16Count += piece.utf16.count
            }
        }
        return StyledText(string, spans: spans)
    }

    private enum Trait { case bold, italic }

    private static func addTrait(_ trait: Trait, to string: NSMutableAttributedString, range: NSRange) {
        string.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = (value as? PlatformFont) ?? bodyFont
            #if os(iOS)
            var traits = font.fontDescriptor.symbolicTraits
            traits.insert(trait == .bold ? .traitBold : .traitItalic)
            let descriptor = font.fontDescriptor.withSymbolicTraits(traits) ?? font.fontDescriptor
            let styled = UIFont(descriptor: descriptor, size: font.pointSize)
            #else
            var traits = font.fontDescriptor.symbolicTraits
            traits.insert(trait == .bold ? .bold : .italic)
            let descriptor = font.fontDescriptor.withSymbolicTraits(traits)
            let styled = NSFont(descriptor: descriptor, size: font.pointSize) ?? font
            #endif
            string.addAttribute(.font, value: styled, range: subrange)
        }
    }

    private static func monospaced(_ font: PlatformFont) -> PlatformFont {
        PlatformFont.monospacedSystemFont(ofSize: font.pointSize * 0.94, weight: .regular)
    }
}

extension Color {
    var platformColor: PlatformColor { PlatformColor(self) }
}
