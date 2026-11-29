import SwiftUI
import TributaryDesignSystem
import TributaryModel

struct ReactionChip: View {
    let reaction: Reaction
    let accent: Color
    let compact: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                ReactionGlyph(kind: reaction.kind, size: compact ? 16 : 19)
                    .keyframeAnimator(initialValue: 1.0, trigger: reaction.isChosen) { content, scale in
                        content.scaleEffect(scale)
                    } keyframes: { _ in
                        KeyframeTrack {
                            SpringKeyframe(1.45, duration: 0.16)
                            SpringKeyframe(0.9, duration: 0.14)
                            SpringKeyframe(1.0, duration: 0.2)
                        }
                    }
                Text(CountFormat.compact(reaction.count))
                    .font((compact ? Font.caption : .subheadline).weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(reaction.count)))
            }
            .padding(.horizontal, compact ? 8 : 10)
            .frame(height: compact ? 26 : 30)
            .foregroundStyle(reaction.isChosen ? accent : .primary)
            .background(reaction.isChosen ? accent.opacity(0.16) : Color.secondary.opacity(0.1), in: .capsule)
            .overlay {
                Capsule().strokeBorder(accent, lineWidth: reaction.isChosen ? 1.5 : 0)
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
        .sensoryFeedback(.selection, trigger: reaction.isChosen)
        .accessibilityLabel("\(reaction.kind.glyph), \(reaction.count)")
        .accessibilityAddTraits(reaction.isChosen ? .isSelected : [])
    }
}

/// An emoji, a (possibly animated) custom emoji, or the Star for paid reactions.
public struct ReactionGlyph: View {
    let kind: ReactionKind
    let size: CGFloat

    @Environment(\.mediaLoader) private var loader
    @State private var sticker: StickerMedia?

    public init(kind: ReactionKind, size: CGFloat) {
        self.kind = kind
        self.size = size
    }

    public var body: some View {
        Group {
            if let sticker {
                AnimatedStickerView(sticker: sticker)
            } else {
                Text(kind.glyph).font(.system(size: size * 0.85))
            }
        }
        .frame(width: size, height: size)
        .task(id: kind) {
            guard case .custom(let id, _) = kind else { return }
            sticker = await loader.customEmoji([id])[id]
        }
    }
}

/// Reaction chips plus an "add reaction" button that opens the picker.
public struct ReactionBar: View {
    private let reactions: [Reaction]
    private let accent: Color
    private let compact: Bool
    private let loadAvailable: @Sendable () async -> [ReactionKind]
    private let onToggle: (ReactionKind) -> Void

    @State private var isPickerPresented = false
    @State private var isConfirmingStar = false

    public init(
        reactions: [Reaction], accent: Color, compact: Bool = false,
        loadAvailable: @escaping @Sendable () async -> [ReactionKind],
        onToggle: @escaping (ReactionKind) -> Void
    ) {
        self.reactions = reactions
        self.accent = accent
        self.compact = compact
        self.loadAvailable = loadAvailable
        self.onToggle = onToggle
    }

    public var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(reactions) { reaction in
                ReactionChip(reaction: reaction, accent: reaction.kind == .paid ? .orange : accent, compact: compact) {
                    if reaction.kind == .paid {
                        isConfirmingStar = true
                    } else {
                        withAnimation(.snappyBounce) { onToggle(reaction.kind) }
                    }
                }
                .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            Button {
                isPickerPresented = true
            } label: {
                Image(systemName: "face.smiling")
                    .font(.system(size: compact ? 13 : 15, weight: .medium))
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "plus")
                            .font(.system(size: 7, weight: .heavy))
                            .offset(x: 4, y: -3)
                    }
                    .foregroundStyle(.secondary)
                    .frame(width: compact ? 30 : 36, height: compact ? 26 : 30)
                    .background(Color.secondary.opacity(0.1), in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Add reaction")
            .popover(isPresented: $isPickerPresented, arrowEdge: .bottom) {
                ReactionPicker(load: loadAvailable) { kind in
                    isPickerPresented = false
                    withAnimation(.snappyBounce) { onToggle(kind) }
                }
                .presentationCompactAdaptation(.popover)
            }
        }
        .confirmationDialog("Send a Star?", isPresented: $isConfirmingStar, titleVisibility: .visible) {
            Button("Send ⭐️ 1 Star") {
                withAnimation(.snappyBounce) { onToggle(.paid) }
            }
        } message: {
            Text("Stars are bought with real money and go to the channel. A sent Star can't be taken back.")
        }
    }
}
