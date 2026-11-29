import SwiftUI
import TributaryAnimation
import TributaryModel
#if os(iOS)
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#else
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#endif

/// Everything an emoji attachment needs to load and animate itself, captured from the SwiftUI
/// environment when the text is built.
final class EmojiRenderContext {
    let loader: MediaLoader
    let animates: Bool
    let scale: CGFloat

    init(loader: MediaLoader, animates: Bool, scale: CGFloat) {
        self.loader = loader
        self.animates = animates
        self.scale = scale
    }
}

/// A custom emoji inside TextKit text. It occupies one attachment character; `fallback` is the
/// plain emoji Telegram stores in the text (used when exporting and for accessibility).
final class CustomEmojiAttachment: NSTextAttachment {
    let emojiID: Int64
    let fallback: String
    let context: EmojiRenderContext

    init(emojiID: Int64, fallback: String, font: PlatformFont, context: EmojiRenderContext) {
        self.emojiID = emojiID
        self.fallback = fallback
        self.context = context
        super.init(data: nil, ofType: nil)
        // Sit on the baseline like a glyph, a touch larger than the cap height.
        let side = (font.ascender - font.descender) * 1.05
        bounds = CGRect(x: 0, y: font.descender - (side - (font.ascender - font.descender)) / 2, width: side, height: side)
        allowsTextAttachmentView = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    #if os(iOS)
    override func viewProvider(for parentView: UIView?, location: NSTextLocation, textContainer: NSTextContainer?) -> NSTextAttachmentViewProvider? {
        CustomEmojiViewProvider(textAttachment: self, parentView: parentView, textLayoutManager: textContainer?.textLayoutManager, location: location)
    }
    #else
    override func viewProvider(for parentView: NSView?, location: NSTextLocation, textContainer: NSTextContainer?) -> NSTextAttachmentViewProvider? {
        CustomEmojiViewProvider(textAttachment: self, parentView: parentView, textLayoutManager: textContainer?.textLayoutManager, location: location)
    }
    #endif
}

final class CustomEmojiViewProvider: NSTextAttachmentViewProvider {
    override func loadView() {
        guard let attachment = textAttachment as? CustomEmojiAttachment else { return }
        view = CustomEmojiView(attachment: attachment)
    }
}

/// Loads a custom emoji's sticker and plays it on the shared animation clock.
final class CustomEmojiView: AnimationLayerView {
    private var loadTask: Task<Void, Never>?

    init(attachment: CustomEmojiAttachment) {
        super.init(frame: attachment.bounds)
        isPlaying = attachment.context.animates
        let context = attachment.context
        let id = attachment.emojiID
        let pixels = StickerAnimationLoader.pixelSize(for: attachment.bounds.width, scale: context.scale)
        loadTask = Task { @MainActor [weak self] in
            guard let sticker = await context.loader.customEmoji([id])[id] else { return }
            if sticker.animation != nil,
               let animation = await StickerAnimationLoader.animation(for: sticker, pixels: pixels, loader: context.loader) {
                self?.animation = animation
            } else if let still = sticker.still,
                      let url = await context.loader.url(for: still, priority: .avatar),
                      let image = await ImagePipeline.decode(url: url, maxPixelSize: CGFloat(pixels)) {
                self?.showStill(image.cgImage)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit { loadTask?.cancel() }

    private func showStill(_ image: CGImage) {
        #if os(iOS)
        layer.contents = image
        #else
        layer?.contents = image
        #endif
    }
}
