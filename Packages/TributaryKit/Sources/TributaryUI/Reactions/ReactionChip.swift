import SwiftUI
import TributaryAnimation
import TributaryDesignSystem
import TributaryModel

/// Reactions the reader just made somewhere other than the chip itself (the picker, a
/// double-tap, a context menu). The chip that ends up showing that reaction finds the entry when
/// it appears or becomes chosen, and plays the animation. Chips that scroll into view already
/// chosen, or change because of another device, find nothing.
@MainActor
final class ReactionCelebrations {
    static let shared = ReactionCelebrations()

    /// `kind == nil`: whichever reaction becomes chosen next (double-tap picks it in the view model).
    private var pending: [String: (kind: ReactionKind?, at: Date)] = [:]

    func expect(_ kind: ReactionKind?, for key: String) {
        pending[key] = (kind, .now)
    }

    /// True (once) if the reader just made this reaction on this message.
    func take(_ kind: ReactionKind, for key: String) -> Bool {
        guard let entry = pending[key], Date.now.timeIntervalSince(entry.at) < 4,
              entry.kind == nil || entry.kind == kind else { return false }
        pending[key] = nil
        return true
    }
}

struct ReactionChip: View {
    let reaction: Reaction
    let accent: Color
    let compact: Bool
    let celebrationKey: String?
    let action: () -> Void

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @State private var animations: ReactionAnimations?
    /// Non-nil while the activate/effect animation plays.
    @State private var celebration: UUID?
    @State private var fallbackBounce = 0
    /// Set synchronously when a celebration starts, so one reaction never plays twice.
    @State private var isStartingCelebration = false

    private var glyphSize: CGFloat { compact ? 17 : 20 }

    var body: some View {
        Button {
            // A tap on the chip itself: start right away, without waiting for the data round trip.
            if !reaction.isChosen, reaction.kind != .paid { startCelebration() }
            action()
        } label: {
            HStack(spacing: 4) {
                ReactionGlyph(kind: reaction.kind, size: glyphSize, animations: animations)
                    .opacity(celebration == nil ? 1 : 0)
                    .overlay {
                        if let celebration, let animations {
                            ReactionCelebration(animations: animations, size: glyphSize) {
                                if self.celebration == celebration { self.celebration = nil }
                            }
                            .id(celebration)
                        }
                    }
                    .keyframeAnimator(initialValue: 1.0, trigger: fallbackBounce) { content, scale in
                        content.scaleEffect(scale)
                    } keyframes: { _ in
                        KeyframeTrack {
                            SpringKeyframe(1.4, duration: 0.16)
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
        // The effect bursts out of the chip; keep it above neighbouring chips.
        .zIndex(celebration == nil ? 0 : 1)
        .sensoryFeedback(.impact(weight: .light), trigger: reaction.isChosen) { old, new in !old && new }
        .task(id: reaction.kind) { animations = await loader.reactionAnimations(reaction.kind) }
        .onChange(of: reaction.isChosen) { _, chosen in
            if chosen { celebrateIfExpected() }
        }
        .onAppear {
            // A chip that appears already chosen may have just been added by the reader.
            if reaction.isChosen { celebrateIfExpected() }
        }
        .accessibilityLabel("\(reaction.kind.glyph), \(reaction.count)")
        .accessibilityAddTraits(reaction.isChosen ? .isSelected : [])
    }

    private func celebrateIfExpected() {
        guard let celebrationKey, ReactionCelebrations.shared.take(reaction.kind, for: celebrationKey) else { return }
        startCelebration()
    }

    /// Plays Telegram's activate + effect animation, waiting for the assets if they're still loading
    /// (a chip added by the picker or a double-tap appears before its assets arrive).
    private func startCelebration() {
        guard !isStartingCelebration, celebration == nil else { return }
        isStartingCelebration = true
        let kind = reaction.kind
        Task {
            defer { isStartingCelebration = false }
            let assets: ReactionAnimations?
            if let animations {
                assets = animations
            } else {
                assets = await loader.reactionAnimations(kind)
            }
            animations = assets
            guard policy.canAnimateStickers else {
                fallbackBounce += 1
                return
            }
            guard let assets, assets.activate != nil || assets.effect != nil else {
                AnimationLog.logger.notice("No reaction animations for \(kind.glyph, privacy: .public); bouncing instead")
                fallbackBounce += 1
                return
            }
            celebration = UUID()
        }
    }
}

/// Telegram's reaction moment: the activate animation plays over the icon while the effect
/// animation bursts around it, then the static icon returns.
struct ReactionCelebration: View {
    let animations: ReactionAnimations
    let size: CGFloat
    let onFinished: () -> Void

    @State private var effectDone = false
    @State private var activateDone = false

    var body: some View {
        ZStack {
            if let effect = animations.effect, !effectDone {
                OneShotStickerView(sticker: effect) { effectDone = true; finishIfDone() }
                    .frame(width: size * 5, height: size * 5)
            }
            if let activate = animations.activate, !activateDone {
                OneShotStickerView(sticker: activate) { activateDone = true; finishIfDone() }
                    .frame(width: size * 1.8, height: size * 1.8)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            // Never leave the chip without its icon if an animation fails to load.
            try? await Task.sleep(for: .seconds(4))
            onFinished()
        }
    }

    private func finishIfDone() {
        if (animations.effect == nil || effectDone) && (animations.activate == nil || activateDone) { onFinished() }
    }
}

/// A reaction's icon: Telegram's static reaction artwork, a (possibly animated) custom emoji, or
/// the Star for paid reactions.
public struct ReactionGlyph: View {
    let kind: ReactionKind
    let size: CGFloat
    let animations: ReactionAnimations?

    @Environment(\.mediaLoader) private var loader
    @State private var loaded: ReactionAnimations?

    public init(kind: ReactionKind, size: CGFloat, animations: ReactionAnimations? = nil) {
        self.kind = kind
        self.size = size
        self.animations = animations
    }

    public var body: some View {
        Group {
            if let icon = (animations ?? loaded)?.staticIcon {
                AnimatedStickerView(sticker: icon)
            } else {
                // Emoji glyphs are wider than their point size: never squeeze them into the frame.
                Text(kind.glyph)
                    .font(.system(size: size * 0.8))
                    .fixedSize()
            }
        }
        .frame(width: size, height: size)
        .task(id: kind) {
            guard animations == nil else { return }
            loaded = await loader.reactionAnimations(kind)
        }
    }
}

/// Reaction chips plus an "add reaction" button that opens the picker.
public struct ReactionBar: View {
    private let reactions: [Reaction]
    private let accent: Color
    private let compact: Bool
    private let celebrationKey: String?
    private let loadAvailable: @Sendable () async -> [ReactionKind]
    private let onToggle: (ReactionKind) -> Void

    @State private var isPickerPresented = false
    @State private var isConfirmingStar = false

    /// `celebrationKey` identifies the message, so the reader's own reactions get Telegram's animation.
    public init(
        reactions: [Reaction], accent: Color, compact: Bool = false, celebrationKey: String? = nil,
        loadAvailable: @escaping @Sendable () async -> [ReactionKind],
        onToggle: @escaping (ReactionKind) -> Void
    ) {
        self.reactions = reactions
        self.accent = accent
        self.compact = compact
        self.celebrationKey = celebrationKey
        self.loadAvailable = loadAvailable
        self.onToggle = onToggle
    }

    /// Chips start their own animation on tap; reactions picked elsewhere leave a note for the
    /// chip that will show them.
    private func react(_ kind: ReactionKind, fromChip: Bool) {
        let isChosen = reactions.first(where: { $0.kind == kind })?.isChosen ?? false
        if !fromChip, !isChosen, let celebrationKey {
            ReactionCelebrations.shared.expect(kind, for: celebrationKey)
        }
        withAnimation(.snappyBounce) { onToggle(kind) }
    }

    public var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(reactions) { reaction in
                ReactionChip(reaction: reaction, accent: reaction.kind == .paid ? .orange : accent,
                             compact: compact, celebrationKey: celebrationKey) {
                    if reaction.kind == .paid { isConfirmingStar = true } else { react(reaction.kind, fromChip: true) }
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
                    react(kind, fromChip: false)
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
