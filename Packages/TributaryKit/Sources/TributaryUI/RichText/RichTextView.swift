import SwiftUI
import TributaryModel
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Read-only rich text backed by TextKit 2, used for text that contains custom emoji: each emoji
/// is an attachment view running on the shared animation clock, so text with dozens of animated
/// emoji costs no SwiftUI re-rendering per frame. Links, selection and spoilers work as usual.
@MainActor
struct RichTextView {
    let text: StyledText
    let accent: Color
    let foreground: Color?
    let lineLimit: Int?
    @Binding var revealSpoilers: Bool

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @Environment(\.displayScale) private var displayScale

    private func attributed() -> NSAttributedString {
        RichTextBuilder.attributedString(
            text,
            accent: accent.platformColor,
            foreground: foreground?.platformColor ?? defaultForeground,
            revealSpoilers: revealSpoilers,
            context: EmojiRenderContext(loader: loader, animates: policy.canAnimateStickers, scale: displayScale)
        )
    }

    private var defaultForeground: PlatformColor {
        #if os(iOS)
        .label
        #else
        .labelColor
        #endif
    }

    /// Rebuilding the string recreates the emoji views, so only do it when inputs change.
    private var signature: Int {
        var hasher = Hasher()
        hasher.combine(text)
        hasher.combine(revealSpoilers)
        hasher.combine(policy.canAnimateStickers)
        hasher.combine(accent.description)
        hasher.combine(foreground?.description)
        return hasher.finalize()
    }

    final class Coordinator: NSObject {
        var signature: Int?
        var revealSpoilers: Binding<Bool>
        var hasSpoilers = false
        init(revealSpoilers: Binding<Bool>) { self.revealSpoilers = revealSpoilers }

        @objc func tapped() {
            guard hasSpoilers, !revealSpoilers.wrappedValue else { return }
            withAnimation(.easeOut(duration: 0.25)) { revealSpoilers.wrappedValue = true }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(revealSpoilers: $revealSpoilers) }
}

#if os(iOS)
extension RichTextView: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.revealSpoilers = $revealSpoilers
        context.coordinator.hasSpoilers = text.hasSpoilers
        view.linkTextAttributes = [.foregroundColor: accent.platformColor]
        view.textContainer.maximumNumberOfLines = lineLimit ?? 0
        view.textContainer.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
        guard context.coordinator.signature != signature else { return }
        context.coordinator.signature = signature
        view.attributedText = attributed()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }
}
#else
extension RichTextView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(usingTextLayoutManager: true)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        let click = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        click.delaysPrimaryMouseButtonEvents = false
        view.addGestureRecognizer(click)
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.revealSpoilers = $revealSpoilers
        context.coordinator.hasSpoilers = text.hasSpoilers
        view.linkTextAttributes = [.foregroundColor: accent.platformColor, .cursor: NSCursor.pointingHand]
        view.textContainer?.maximumNumberOfLines = lineLimit ?? 0
        view.textContainer?.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
        guard context.coordinator.signature != signature else { return }
        context.coordinator.signature = signature
        view.textStorage?.setAttributedString(attributed())
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 480
        nsView.textContainer?.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        guard let layout = nsView.textLayoutManager else { return nil }
        layout.ensureLayout(for: layout.documentRange)
        return CGSize(width: width, height: ceil(layout.usageBoundsForTextContainer.height))
    }
}
#endif
