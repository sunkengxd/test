import SwiftUI
import TributaryDesignSystem
import TributaryModel

/// Where a bubble sits in a run of consecutive comments by the same author.
public struct BubbleGrouping: Equatable, Sendable {
    public var isFirst: Bool
    public var isLast: Bool
    public init(isFirst: Bool, isLast: Bool) {
        self.isFirst = isFirst
        self.isLast = isLast
    }
}

public struct CommentBubble: View {
    private let comment: Comment
    private let replyPreview: ReplyPreview?
    private let grouping: BubbleGrouping
    private let loadAvailableReactions: @Sendable () async -> [ReactionKind]
    private let onToggleReaction: (ReactionKind) -> Void
    private let onReply: () -> Void
    private let onOpenMedia: (Int) -> Void
    private let onVote: ([Int]) -> Void

    public init(
        comment: Comment, replyPreview: ReplyPreview?, grouping: BubbleGrouping,
        loadAvailableReactions: @escaping @Sendable () async -> [ReactionKind],
        onToggleReaction: @escaping (ReactionKind) -> Void,
        onReply: @escaping () -> Void,
        onOpenMedia: @escaping (Int) -> Void,
        onVote: @escaping ([Int]) -> Void = { _ in }
    ) {
        self.comment = comment
        self.replyPreview = replyPreview
        self.grouping = grouping
        self.loadAvailableReactions = loadAvailableReactions
        self.onToggleReaction = onToggleReaction
        self.onReply = onReply
        self.onOpenMedia = onOpenMedia
        self.onVote = onVote
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var swipeOffset: CGFloat = 0

    private var celebrationKey: String { "\(comment.chatID):\(comment.id)" }
    private var nameColor: Color { PeerPalette.nameColor(for: comment.author.avatar.colorSeed) }
    private var isOutgoing: Bool { comment.isOutgoing }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if isOutgoing {
                Spacer(minLength: 48)
            } else {
                Group {
                    if grouping.isLast { AvatarView(comment.author.avatar, size: 34) } else { Color.clear }
                }
                .frame(width: 34, height: 34)
            }

            VStack(alignment: isOutgoing ? .trailing : .leading, spacing: 4) {
                bubble
                if !comment.reactions.isEmpty {
                    ReactionBar(reactions: comment.reactions, accent: isOutgoing ? .accentColor : nameColor, compact: true,
                                celebrationKey: celebrationKey,
                                loadAvailable: loadAvailableReactions, onToggle: onToggleReaction)
                        .fixedSize()
                }
            }

            if !isOutgoing { Spacer(minLength: 48) }
        }
        .padding(.top, grouping.isFirst ? 8 : 1)
        .offset(x: swipeOffset)
        .overlay(alignment: .trailing) { replyHint }
        #if os(iOS)
        .simultaneousGesture(swipeToReply)
        #endif
        .contextMenu { menu }
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 4) {
            if grouping.isFirst && !isOutgoing {
                Text(comment.author.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(nameColor)
                    .lineLimit(1)
            }

            if let replyPreview {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5).fill(isOutgoing ? Color.white : nameColor).frame(width: 3)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(replyPreview.authorName).font(.caption.weight(.semibold))
                        Text(replyPreview.snippet).font(.caption).lineLimit(1).opacity(0.8)
                    }
                }
                .padding(.vertical, 4).padding(.horizontal, 6)
                .background((isOutgoing ? Color.white : nameColor).opacity(0.14), in: .rect(cornerRadius: 6))
                .fixedSize(horizontal: false, vertical: true)
            }

            if !comment.media.isEmpty {
                MediaMosaic(comment.media, maxRowHeight: 260, onOpen: onOpenMedia)
                    .frame(maxWidth: 280)
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
            }

            ForEach(Array(comment.attachments.enumerated()), id: \.offset) { _, attachment in
                AttachmentView(attachment, accent: isOutgoing ? .white : nameColor, onVote: onVote)
                    .frame(maxWidth: 280)
            }

            HStack(alignment: .lastTextBaseline, spacing: 6) {
                if !comment.text.isEmpty {
                    StyledTextView(comment.text, accent: isOutgoing ? .white : .accentColor,
                                   foreground: isOutgoing ? .white : nil)
                        .font(.body)
                }
                meta
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .foregroundStyle(isOutgoing ? Color.white : Color.primary)
        .background(bubbleFill, in: bubbleShape)
        .opacity(comment.isPending ? 0.75 : 1)
    }

    private var meta: some View {
        HStack(spacing: 3) {
            if comment.editDate != nil { Text("edited") }
            Text(comment.date, format: .dateTime.hour().minute())
            if isOutgoing {
                Image(systemName: comment.isPending ? "clock" : "checkmark")
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .font(.caption2)
        .foregroundStyle(isOutgoing ? Color.white.opacity(0.75) : Color.secondary)
        .frame(maxWidth: comment.text.isEmpty ? .infinity : nil, alignment: .trailing)
    }

    private var bubbleFill: AnyShapeStyle {
        isOutgoing ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(Color.incomingBubble)
    }

    private var bubbleShape: UnevenRoundedRectangle {
        let big = Metrics.bubbleCornerRadius, small: CGFloat = 6
        return isOutgoing
            ? UnevenRoundedRectangle(topLeadingRadius: big, bottomLeadingRadius: big,
                                     bottomTrailingRadius: grouping.isLast ? small : big,
                                     topTrailingRadius: grouping.isFirst ? big : small, style: .continuous)
            : UnevenRoundedRectangle(topLeadingRadius: grouping.isFirst ? big : small,
                                     bottomLeadingRadius: grouping.isLast ? small : big,
                                     bottomTrailingRadius: big, topTrailingRadius: big, style: .continuous)
    }

    @ViewBuilder private var menu: some View {
        Button("Reply", systemImage: "arrowshape.turn.up.left", action: onReply)
        if !comment.text.isEmpty {
            Button("Copy", systemImage: "doc.on.doc") { Clipboard.copy(comment.text.string) }
        }
        ControlGroup {
            ForEach(["👍", "❤️", "🔥", "😁", "😢", "🙏"], id: \.self) { emoji in
                Button(emoji) {
                    ReactionCelebrations.shared.expect(.emoji(emoji), for: celebrationKey)
                    onToggleReaction(.emoji(emoji))
                }
            }
        }
        .controlGroupStyle(.compactMenu)
    }

    private var replyHint: some View {
        Image(systemName: "arrowshape.turn.up.left.circle.fill")
            .font(.title2)
            .foregroundStyle(Color.accentColor)
            .opacity(min(Double(-swipeOffset) / 60, 1))
            .scaleEffect(min(-swipeOffset / 60, 1))
            .padding(.trailing, 8)
            .allowsHitTesting(false)
    }

    #if os(iOS)
    private var swipeToReply: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard value.translation.width < 0, abs(value.translation.width) > abs(value.translation.height) else { return }
                swipeOffset = max(value.translation.width * 0.6, -72)
            }
            .onEnded { _ in
                if swipeOffset <= -54 { onReply() }
                withAnimation(.snappyBounce) { swipeOffset = 0 }
            }
    }
    #endif
}
