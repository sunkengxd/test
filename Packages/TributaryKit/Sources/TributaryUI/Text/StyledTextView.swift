import SwiftUI
import TributaryDesignSystem
import TributaryModel

public extension StyledText {
    /// Builds a SwiftUI-ready attributed string. Spans are UTF-16 based, like TDLib's.
    func attributed(accent: Color, revealSpoilers: Bool) -> AttributedString {
        var result = AttributedString(string)
        let utf16 = string.utf16

        for span in spans {
            guard
                let start = utf16.index(utf16.startIndex, offsetBy: span.offset, limitedBy: utf16.endIndex),
                let end = utf16.index(start, offsetBy: span.length, limitedBy: utf16.endIndex),
                let range = Range(start..<end, in: result)
            else { continue }

            func addIntent(_ intent: InlinePresentationIntent) {
                result[range].inlinePresentationIntent = (result[range].inlinePresentationIntent ?? []).union(intent)
            }

            switch span.style {
            case .bold: addIntent(.stronglyEmphasized)
            case .italic: addIntent(.emphasized)
            case .strikethrough: addIntent(.strikethrough)
            case .underline: result[range].underlineStyle = Text.LineStyle(pattern: .solid)
            case .code:
                addIntent(.code)
                result[range].foregroundColor = accent
            case .pre:
                addIntent(.code)
                result[range].backgroundColor = Color.secondary.opacity(0.12)
            case .quote:
                result[range].foregroundColor = Color.secondary
                addIntent(.emphasized)
            case .link(let url):
                result[range].link = url
            case .mention(let username):
                result[range].link = URL(string: "https://t.me/\(username)")
            case .hashtag:
                result[range].foregroundColor = accent
            case .email:
                result[range].link = URL(string: "mailto:\(String(result[range].characters))")
            case .phone:
                let digits = result[range].characters.filter { $0.isNumber || $0 == "+" }
                result[range].link = URL(string: "tel:\(String(digits))")
            case .spoiler where !revealSpoilers:
                result[range].foregroundColor = Color.clear
                result[range].backgroundColor = Color.secondary.opacity(0.35)
            case .spoiler, .customEmoji:
                break
            }
        }
        return result
    }
}

/// Telegram-formatted text with spoiler reveal and optional "Show more" collapsing.
public struct StyledTextView: View {
    private let text: StyledText
    private let collapsedLineLimit: Int?
    private let accent: Color

    @State private var revealSpoilers = false
    @State private var isExpanded = false
    @State private var emojiImages: [Int64: DecodedImage] = [:]
    @ScaledMetric(relativeTo: .body) private var emojiSize: CGFloat = 20
    @Environment(\.mediaLoader) private var loader

    public init(_ text: StyledText, accent: Color = .accentColor, collapsedLineLimit: Int? = nil) {
        self.text = text
        self.accent = accent
        self.collapsedLineLimit = collapsedLineLimit
    }

    /// The text with custom emoji spliced in as inline images (falling back to the plain emoji
    /// characters until they've loaded).
    private var composedText: Text {
        let attributed = text.attributed(accent: accent, revealSpoilers: revealSpoilers)
        guard !emojiImages.isEmpty else { return Text(attributed) }

        let utf16 = text.string.utf16
        let emojiSpans = text.spans
            .compactMap { span -> (StyledText.Span, Int64)? in
                if case .customEmoji(let id) = span.style { (span, id) } else { nil }
            }
            .sorted { $0.0.offset < $1.0.offset }

        var result = Text(verbatim: "")
        var cursor = attributed.startIndex
        for (span, id) in emojiSpans {
            guard
                let image = emojiImages[id],
                let start = utf16.index(utf16.startIndex, offsetBy: span.offset, limitedBy: utf16.endIndex),
                let end = utf16.index(start, offsetBy: span.length, limitedBy: utf16.endIndex),
                let range = Range(start..<end, in: attributed),
                range.lowerBound >= cursor
            else { continue }
            let before = Text(AttributedString(attributed[cursor..<range.lowerBound]))
            let emoji = Text(Image(decorative: image.cgImage, scale: CGFloat(image.cgImage.width) / emojiSize))
                .baselineOffset(-emojiSize * 0.2)
            result = Text("\(result)\(before)\(emoji)")
            cursor = range.upperBound
        }
        let rest = Text(AttributedString(attributed[cursor..<attributed.endIndex]))
        return Text("\(result)\(rest)")
    }

    private func loadCustomEmoji() async {
        let ids = text.customEmojiIDs
        guard !ids.isEmpty else { return }
        let stickers = await loader.customEmoji(ids)
        var images: [Int64: DecodedImage] = [:]
        for (id, sticker) in stickers {
            guard let still = sticker.still, let url = await loader.url(for: still, priority: .avatar),
                  let image = await ImagePipeline.decode(url: url, maxPixelSize: 96) else { continue }
            images[id] = image
        }
        withAnimation(.easeOut(duration: 0.2)) { emojiImages = images }
    }

    private var isCollapsible: Bool {
        collapsedLineLimit != nil && (text.string.count > 600 || text.string.filter { $0 == "\n" }.count > 10)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            composedText
                .lineLimit(isCollapsible && !isExpanded ? collapsedLineLimit : nil)
                .fixedSize(horizontal: false, vertical: true)
                .tint(accent)
                .onTapGesture {
                    guard text.hasSpoilers, !revealSpoilers else { return }
                    withAnimation(.gentle) { revealSpoilers = true }
                }
                #if os(macOS)
                .textSelection(.enabled)
                #endif
                .task(id: text.customEmojiIDs) { await loadCustomEmoji() }

            if isCollapsible {
                Button(isExpanded ? "Show less" : "Show more") {
                    withAnimation(.gentle) { isExpanded.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .buttonStyle(.plain)
            }
        }
    }
}
