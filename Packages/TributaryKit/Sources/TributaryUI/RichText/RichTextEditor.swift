import SwiftUI
import TributaryModel
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Lets SwiftUI code insert custom emoji at the caret and move focus into the editor.
@MainActor
@Observable
public final class RichTextEditorController {
    @ObservationIgnored fileprivate var insertEmoji: ((Int64, String) -> Void)?
    @ObservationIgnored fileprivate var focus: (() -> Void)?

    public init() {}

    /// Inserts a custom emoji (with its fallback emoji character) at the caret.
    public func insertCustomEmoji(id: Int64, fallback: String) { insertEmoji?(id, fallback) }
    public func becomeFirstResponder() { focus?() }
}

/// The comment composer's text field: TextKit 2, so custom emoji you insert are live, animated
/// attachments, exactly like they appear once sent. Grows from one to `maxLines` lines, then scrolls.
@MainActor
public struct RichTextEditor {
    @Binding var text: StyledText
    let controller: RichTextEditorController
    let maxLines: Int
    let onSubmit: () -> Void

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @Environment(\.displayScale) private var displayScale

    public init(text: Binding<StyledText>, controller: RichTextEditorController,
                maxLines: Int = 6, onSubmit: @escaping () -> Void) {
        _text = text
        self.controller = controller
        self.maxLines = maxLines
        self.onSubmit = onSubmit
    }

    private var renderContext: EmojiRenderContext {
        EmojiRenderContext(loader: loader, animates: policy.canAnimateStickers, scale: displayScale)
    }

    private var foreground: PlatformColor {
        #if os(iOS)
        .label
        #else
        .labelColor
        #endif
    }

    private func build(_ value: StyledText) -> NSAttributedString {
        RichTextBuilder.attributedString(value, accent: PlatformColor(Color.accentColor), foreground: foreground,
                                         revealSpoilers: true, context: renderContext)
    }

    private var typingAttributes: [NSAttributedString.Key: Any] {
        [.font: RichTextBuilder.bodyFont, .foregroundColor: foreground]
    }

    private var maxHeight: CGFloat { RichTextBuilder.bodyFont.lineHeight * CGFloat(maxLines) }

    @MainActor
    public final class Coordinator: NSObject {
        var parent: RichTextEditor
        /// The last value this editor reported, to tell our own edits from outside changes.
        var lastReported: StyledText?
        init(parent: RichTextEditor) { self.parent = parent }

        func report(_ attributed: NSAttributedString) {
            let value = RichTextBuilder.styledText(from: attributed)
            lastReported = value
            if parent.text != value { parent.text = value }
        }
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    private func wireController(insert: @escaping (Int64, String) -> Void, focus: @escaping () -> Void) {
        controller.insertEmoji = insert
        controller.focus = focus
    }
}

#if os(iOS)
extension RichTextEditor: UIViewRepresentable {
    public func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.backgroundColor = .clear
        view.font = RichTextBuilder.bodyFont
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.delegate = context.coordinator
        view.typingAttributes = typingAttributes
        view.attributedText = build(text)
        context.coordinator.lastReported = text
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    public func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        wireController(
            insert: { [weak view, coordinator = context.coordinator] id, fallback in
                guard let view else { return }
                let attachment = CustomEmojiAttachment(emojiID: id, fallback: fallback, font: RichTextBuilder.bodyFont,
                                                       context: renderContext)
                let piece = NSMutableAttributedString(attachment: attachment)
                piece.addAttributes(typingAttributes, range: NSRange(location: 0, length: piece.length))
                let range = view.selectedRange
                view.textStorage.replaceCharacters(in: range, with: piece)
                view.selectedRange = NSRange(location: range.location + piece.length, length: 0)
                view.typingAttributes = typingAttributes
                coordinator.report(view.attributedText)
                view.invalidateIntrinsicContentSize()
            },
            focus: { [weak view] in view?.becomeFirstResponder() }
        )
        // Outside change (sent → cleared, or restored after a failure).
        if context.coordinator.lastReported != text {
            view.attributedText = build(text)
            view.typingAttributes = typingAttributes
            context.coordinator.lastReported = text
        }
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 280
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let height = min(max(fitting, RichTextBuilder.bodyFont.lineHeight), maxHeight)
        // Scroll only once the text outgrows the maximum height.
        let shouldScroll = fitting > maxHeight
        if uiView.isScrollEnabled != shouldScroll {
            DispatchQueue.main.async { uiView.isScrollEnabled = shouldScroll }
        }
        return CGSize(width: width, height: ceil(height))
    }
}

extension RichTextEditor.Coordinator: UITextViewDelegate {
    public func textViewDidChange(_ textView: UITextView) {
        report(textView.attributedText)
    }
}
#else
extension RichTextEditor: NSViewRepresentable {
    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        guard let view = scrollView.documentView as? NSTextView else { return scrollView }
        view.drawsBackground = false
        view.isRichText = true
        view.allowsUndo = true
        view.font = RichTextBuilder.bodyFont
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.typingAttributes = typingAttributes
        view.textStorage?.setAttributedString(build(text))
        context.coordinator.lastReported = text
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scrollView.documentView as? NSTextView else { return }
        wireController(
            insert: { [weak view, coordinator = context.coordinator] id, fallback in
                guard let view, let storage = view.textStorage else { return }
                let attachment = CustomEmojiAttachment(emojiID: id, fallback: fallback, font: RichTextBuilder.bodyFont,
                                                       context: renderContext)
                let piece = NSMutableAttributedString(attachment: attachment)
                piece.addAttributes(typingAttributes, range: NSRange(location: 0, length: piece.length))
                let range = view.selectedRange()
                storage.replaceCharacters(in: range, with: piece)
                view.setSelectedRange(NSRange(location: range.location + piece.length, length: 0))
                view.typingAttributes = typingAttributes
                coordinator.report(storage)
            },
            focus: { [weak view] in view?.window?.makeFirstResponder(view) }
        )
        if context.coordinator.lastReported != text {
            view.textStorage?.setAttributedString(build(text))
            view.typingAttributes = typingAttributes
            context.coordinator.lastReported = text
        }
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        guard let view = nsView.documentView as? NSTextView, let layout = view.textLayoutManager else { return nil }
        view.textContainer?.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: layout.documentRange)
        let fitting = layout.usageBoundsForTextContainer.height
        let height = min(max(fitting, RichTextBuilder.bodyFont.ascender - RichTextBuilder.bodyFont.descender), maxHeight)
        return CGSize(width: width, height: ceil(height))
    }
}

extension RichTextEditor.Coordinator: NSTextViewDelegate {
    public func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? NSTextView, let storage = view.textStorage else { return }
        report(storage)
    }

    /// Return sends; Option- or Shift-Return inserts a newline, as in Telegram for Mac.
    public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if flags.contains(.option) || flags.contains(.shift) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
        parent.onSubmit()
        return true
    }
}

private extension NSFont {
    var lineHeight: CGFloat { ascender - descender + leading }
}
#endif
