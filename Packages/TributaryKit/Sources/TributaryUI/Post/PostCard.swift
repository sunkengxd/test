import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import TributaryDesignSystem
import TributaryModel

/// Everything a post card can ask its owner to do.
public struct PostActions {
    public var toggleReaction: (ReactionKind) -> Void
    public var quickReact: () -> Void
    public var loadAvailableReactions: @Sendable () async -> [ReactionKind]
    public var openComments: () -> Void
    public var openMedia: (Int) -> Void
    public var copyLink: () -> Void
    public var openInTelegram: () -> Void
    public var showSource: () -> Void
    /// Poll votes (0-based option ids; empty retracts).
    public var vote: ([Int]) -> Void

    public init(
        toggleReaction: @escaping (ReactionKind) -> Void,
        quickReact: @escaping () -> Void,
        loadAvailableReactions: @escaping @Sendable () async -> [ReactionKind],
        openComments: @escaping () -> Void,
        openMedia: @escaping (Int) -> Void,
        copyLink: @escaping () -> Void,
        openInTelegram: @escaping () -> Void,
        showSource: @escaping () -> Void,
        vote: @escaping ([Int]) -> Void = { _ in }
    ) {
        self.toggleReaction = toggleReaction
        self.quickReact = quickReact
        self.loadAvailableReactions = loadAvailableReactions
        self.openComments = openComments
        self.openMedia = openMedia
        self.copyLink = copyLink
        self.openInTelegram = openInTelegram
        self.showSource = showSource
        self.vote = vote
    }
}

public struct PostCard: View {
    public enum Style {
        /// In the feed: full card with comments bar.
        case feed
        /// Pinned above a comment thread: no comments bar, media less tall.
        case threadHeader
    }

    private let post: Post
    private let style: Style
    private let isSelected: Bool
    private let mediaNamespace: Namespace.ID?
    private let actions: PostActions

    @State private var burstTrigger = 0

    public init(post: Post, style: Style = .feed, isSelected: Bool = false, mediaNamespace: Namespace.ID? = nil, actions: PostActions) {
        self.post = post
        self.style = style
        self.isSelected = isSelected
        self.mediaNamespace = mediaNamespace
        self.actions = actions
    }

    private var accent: Color { PeerPalette.nameColor(for: post.source.avatar.colorSeed) }
    private var hasText: Bool { !post.text.isEmpty }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Metrics.cardPadding)
                .padding(.top, Metrics.cardPadding)
                .padding(.bottom, 10)

            // Double-tap to react works on the text only: over media it would delay every single
            // tap (and swallow taps meant for the video controls).
            content
                .overlay { ReactionBurst(trigger: burstTrigger) }

            footer
                .padding(.horizontal, Metrics.cardPadding)
                .padding(.top, 12)
                .padding(.bottom, style == .feed && post.interactions.replies != nil ? 4 : Metrics.cardPadding)

            if style == .feed, let replies = post.interactions.replies {
                CommentsBar(replies: replies, accent: accent, action: actions.openComments)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardCornerRadius, style: .continuous)
                .strokeBorder(accent.opacity(isSelected ? 0.9 : 0), lineWidth: 2)
        }
        .animation(.gentle, value: isSelected)
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: actions.showSource) {
                AvatarView(post.source.avatar, size: 38)
            }
            .buttonStyle(.pressable)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(post.source.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if post.source.kind == .group {
                        Image(systemName: "person.2.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                subtitle
            }

            Spacer(minLength: 0)

            Menu { menuItems } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel("More")
        }
    }

    private var subtitle: some View {
        HStack(spacing: 4) {
            if let author = post.author {
                Text(author.name)
                    .foregroundStyle(PeerPalette.nameColor(for: author.avatar.colorSeed))
                    .fontWeight(.medium)
                Text("·")
            } else if let signature = post.signature {
                Text(signature)
                Text("·")
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(PostDateFormat.short(post.date, now: context.date))
            }
            if post.editDate != nil { Text("· edited") }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let forwardedFrom = post.forwardedFrom {
                Label("Forwarded from \(forwardedFrom)", systemImage: "arrowshape.turn.up.right.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(accent)
                    .padding(.horizontal, Metrics.cardPadding)
            }

            if post.textAboveMedia || post.media.isEmpty { textBlock }

            if !post.media.isEmpty {
                MediaMosaic(post.media, namespace: mediaNamespace, maxRowHeight: style == .feed ? 520 : 280, onOpen: actions.openMedia)
                    .clipShape(.rect(cornerRadius: Metrics.mediaCornerRadius, style: .continuous))
                    .padding(.horizontal, 6)
            }

            if !post.textAboveMedia && !post.media.isEmpty { textBlock }

            ForEach(Array(post.attachments.enumerated()), id: \.offset) { _, attachment in
                AttachmentView(attachment, accent: accent, onVote: actions.vote)
                    .padding(.horizontal, Metrics.cardPadding)
            }
        }
    }

    @ViewBuilder private var textBlock: some View {
        if hasText {
            StyledTextView(post.text, accent: accent, collapsedLineLimit: style == .feed ? 12 : 6)
                .font(.body)
                .padding(.horizontal, Metrics.cardPadding)
                .contentShape(.rect)
                .onTapGesture(count: 2) {
                    burstTrigger += 1
                    actions.quickReact()
                }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(alignment: .bottom, spacing: 12) {
            ReactionBar(
                reactions: post.interactions.reactions,
                accent: accent,
                loadAvailable: actions.loadAvailableReactions,
                onToggle: actions.toggleReaction
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            if post.interactions.viewCount > 0 {
                Label(CountFormat.compact(post.interactions.viewCount), systemImage: "eye")
                    .labelStyle(.titleAndIcon)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(post.interactions.viewCount)))
                    .animation(.snappy, value: post.interactions.viewCount)
                    .padding(.bottom, 6)
                    .accessibilityLabel("\(post.interactions.viewCount) views")
            }
        }
    }

    @ViewBuilder private var menuItems: some View {
        if hasText {
            Button("Copy Text", systemImage: "doc.on.doc") { Clipboard.copy(post.text.string) }
        }
        Button("Copy Link", systemImage: "link", action: actions.copyLink)
        Button("Open in Telegram", systemImage: "paperplane", action: actions.openInTelegram)
        if style == .feed, post.interactions.replies != nil {
            Divider()
            Button("Comments", systemImage: "bubble.left.and.bubble.right", action: actions.openComments)
        }
    }
}

/// Telegram's "N comments" bar at the bottom of channel posts.
private struct CommentsBar: View {
    let replies: Post.Replies
    let accent: Color
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider().padding(.horizontal, Metrics.cardPadding)
            Button(action: action) {
                HStack(spacing: 10) {
                    if replies.recentRepliers.isEmpty {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.subheadline)
                            .foregroundStyle(accent)
                    } else {
                        AvatarStack(replies.recentRepliers.map(\.avatar))
                    }
                    Text(replies.count == 0 ? "Leave a comment" : "\(CountFormat.compact(replies.count)) comments")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .contentTransition(.numericText(value: Double(replies.count)))
                        .animation(.snappy, value: replies.count)
                    Spacer()
                    if replies.hasUnread {
                        Circle().fill(accent).frame(width: 8, height: 8)
                            .transition(.scale.combined(with: .opacity))
                    }
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, Metrics.cardPadding)
                .frame(height: 46)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(replies.count == 0 ? "Leave a comment" : "\(replies.count) comments")
        }
    }
}

/// Heart pop shown on double-tap.
private struct ReactionBurst: View {
    let trigger: Int

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 84))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
            .keyframeAnimator(initialValue: BurstValues(), trigger: trigger) { content, value in
                content
                    .scaleEffect(value.scale)
                    .opacity(value.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    CubicKeyframe(0.2, duration: 0.01)
                    SpringKeyframe(1.15, duration: 0.25, spring: .bouncy)
                    SpringKeyframe(1.0, duration: 0.2)
                    CubicKeyframe(1.3, duration: 0.25)
                }
                KeyframeTrack(\.opacity) {
                    CubicKeyframe(trigger == 0 ? 0 : 1, duration: 0.01)
                    LinearKeyframe(1, duration: 0.45)
                    CubicKeyframe(0, duration: 0.25)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    struct BurstValues {
        var scale: CGFloat = 0
        var opacity: Double = 0
    }
}

public enum Clipboard {
    public static func copy(_ string: String) {
        #if os(iOS)
        UIPasteboard.general.string = string
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #endif
    }
}
