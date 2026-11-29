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
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animations: ReactionAnimations?
    /// Set while the tap animations play (already decoded when set).
    @State private var celebration: PreparedCelebration?
    /// The icon steps aside while its tap animation plays in exactly its place.
    @State private var iconHidden = false
    @State private var pop = 0
    @State private var isStarting = false

    private var glyphSize: CGFloat { compact ? 17 : 20 }

    var body: some View {
        Button {
            // A tap on the chip itself: react right away, without waiting for the data round trip.
            if !reaction.isChosen, reaction.kind != .paid { celebrate() }
            action()
        } label: {
            HStack(spacing: 4) {
                ReactionGlyph(kind: reaction.kind, size: glyphSize, animations: animations)
                    .opacity(iconHidden ? 0 : 1)
                    .keyframeAnimator(initialValue: PopValues(), trigger: pop) { content, value in
                        content.scaleEffect(value.scale).rotationEffect(.degrees(value.rotation))
                    } keyframes: { _ in
                        KeyframeTrack(\.scale) {
                            SpringKeyframe(1.45, duration: 0.14, spring: .snappy)
                            SpringKeyframe(0.88, duration: 0.14)
                            SpringKeyframe(1.08, duration: 0.12)
                            SpringKeyframe(1.0, duration: 0.18)
                        }
                        KeyframeTrack(\.rotation) {
                            CubicKeyframe(-14, duration: 0.12)
                            CubicKeyframe(9, duration: 0.14)
                            CubicKeyframe(-3, duration: 0.12)
                            CubicKeyframe(0, duration: 0.14)
                        }
                    }
                    .overlay {
                        if let celebration {
                            ReactionCelebration(celebration: celebration, size: glyphSize, onInlineFinished: {
                                // The tap animation ends on the resting pose, which is what the icon shows:
                                // hand back in the same frame, with nothing animating.
                                withoutAnimation { iconHidden = false }
                            }, onFinished: {
                                withoutAnimation {
                                    if self.celebration?.id == celebration.id { self.celebration = nil }
                                    iconHidden = false
                                }
                            })
                            .id(celebration.id)
                        }
                    }
                Text(CountFormat.compact(reaction.count))
                    .font((compact ? Font.caption : .subheadline).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(reaction.isChosen ? accent : .primary)
                    .contentTransition(.numericText(value: Double(reaction.count)))
                    // Counts change through the store, outside any `withAnimation`: animate them here.
                    .animation(.snappy(duration: 0.3), value: reaction.count)
                    .animation(.easeInOut(duration: 0.25), value: reaction.isChosen)
            }
            .padding(.horizontal, compact ? 8 : 10)
            .frame(height: compact ? 26 : 30)
            .background {
                Capsule()
                    .fill(reaction.isChosen ? accent.opacity(0.16) : Color.secondary.opacity(0.1))
                    .animation(.easeInOut(duration: 0.25), value: reaction.isChosen)
            }
            .overlay {
                Capsule()
                    .strokeBorder(accent.opacity(reaction.isChosen ? 1 : 0), lineWidth: 1.5)
                    .animation(.easeInOut(duration: 0.25), value: reaction.isChosen)
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
        // The effect bursts out of the chip; keep it above neighbouring chips.
        .zIndex(celebration == nil ? 0 : 1)
        .sensoryFeedback(.impact(weight: .light), trigger: reaction.isChosen) { old, new in !old && new }
        .task(id: reaction.kind) {
            animations = await loader.reactionAnimations(reaction.kind)
            // Have the tap animations on disk before the tap, so they start without a wait.
            if let files = animations?.tapFiles, !files.isEmpty { loader.prefetch(files) }
        }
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

    private struct PopValues {
        var scale: CGFloat = 1
        var rotation: Double = 0
    }

    private func celebrateIfExpected() {
        guard let celebrationKey, ReactionCelebrations.shared.take(reaction.kind, for: celebrationKey) else { return }
        celebrate()
    }

    /// Telegram's tap animation when the reaction has one; a springy pop otherwise. The icon only
    /// steps aside once the animation is decoded and ready, so the chip is never blank.
    ///
    /// Like Telegram's chips: the center animation plays in the icon's own frame and the around
    /// animation bursts at three times its size. (Activate/effect are Telegram's large variant;
    /// they're only a fallback here.)
    private func celebrate() {
        guard !isStarting, celebration == nil else { return }
        // Reduce Motion: the colour and count transitions are acknowledgement enough.
        if reduceMotion { return }
        guard policy.canAnimateStickers else { pop += 1; return }
        isStarting = true
        let kind = reaction.kind
        let size = glyphSize
        let scale = displayScale
        let known = animations
        let loader = self.loader
        Task {
            defer { isStarting = false }
            // Chips added by the picker or a double-tap appear before their assets have loaded.
            var assets = known
            if assets == nil {
                assets = await withTimeout(.milliseconds(600)) { await loader.reactionAnimations(kind) }
            }
            if let assets { animations = assets }
            guard let assets else { pop += 1; return }

            // Same frame the icon is drawn in, so the hand-back is pixel-identical; the burst is
            // three times that frame (Telegram's proportions).
            let inlineScale: CGFloat = assets.center != nil ? ReactionGlyph.centerScale : 1
            async let inline = prepare(assets.center ?? assets.activate, points: size * inlineScale, scale: scale)
            async let burst = prepare(assets.around ?? assets.effect, points: size * inlineScale * 3, scale: scale)
            let prepared = PreparedCelebration(inline: await inline, burst: await burst, scale: inlineScale)
            guard prepared.inline != nil || prepared.burst != nil else { pop += 1; return }
            withoutAnimation {
                if prepared.inline != nil { iconHidden = true }
                celebration = prepared
            }
            if prepared.inline == nil { pop += 1 }
        }
    }

    private func prepare(_ sticker: StickerMedia?, points: CGFloat, scale: CGFloat) async -> SharedAnimation? {
        guard let sticker else { return nil }
        return await StickerAnimationLoader.prepareOneShot(for: sticker, points: points, scale: scale,
                                                           loader: loader, timeout: .milliseconds(900))
    }
}

/// Applies a state change with no implicit animation (the bar's `withAnimation` included).
@MainActor
private func withoutAnimation(_ body: () -> Void) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction, body)
}

private func withTimeout<T: Sendable>(_ timeout: Duration, _ operation: @escaping @Sendable () async -> T?) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await operation() }
        group.addTask { try? await Task.sleep(for: timeout); return nil }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

/// Decoded, ready-to-play animations for one tap.
struct PreparedCelebration {
    let id = UUID()
    /// Plays in the icon's frame.
    let inline: SharedAnimation?
    /// Plays around the icon, three times the inline frame.
    let burst: SharedAnimation?
    /// The inline frame relative to the icon's box.
    let scale: CGFloat
}

/// Telegram's reaction moment: the inline animation plays in place of the icon while the burst
/// plays around it.
struct ReactionCelebration: View {
    let celebration: PreparedCelebration
    let size: CGFloat
    let onInlineFinished: () -> Void
    let onFinished: () -> Void

    @State private var burstDone = false
    @State private var inlineDone = false

    var body: some View {
        ZStack {
            if let burst = celebration.burst, !burstDone {
                PreparedOneShotView(animation: burst) { burstDone = true; finishIfDone() }
                    .frame(width: size * celebration.scale * 3, height: size * celebration.scale * 3)
            }
            if let inline = celebration.inline, !inlineDone {
                PreparedOneShotView(animation: inline) {
                    onInlineFinished()
                    inlineDone = true
                    finishIfDone()
                }
                .frame(width: size * celebration.scale, height: size * celebration.scale)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            // Safety net: never leave the chip without its icon.
            try? await Task.sleep(for: .seconds(5))
            onFinished()
        }
    }

    private func finishIfDone() {
        if (celebration.burst == nil || burstDone) && (celebration.inline == nil || inlineDone) { onFinished() }
    }
}

/// A reaction's icon.
///
/// Emoji reactions show the last frame of Telegram's center animation (the one a tap plays in the
/// icon's place), rendered from the animation itself, so the tap hands back to identical pixels
/// and nothing visibly swaps. Without a center animation, the appear animation's last frame. Telegram's static image is used only when
/// animations are off (Reduce Motion, power saving). Custom emoji play their own animation.
public struct ReactionGlyph: View {
    let kind: ReactionKind
    let size: CGFloat
    let animations: ReactionAnimations?

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var loaded: ReactionAnimations?
    @State private var didLoad = false
    @State private var endFrame: DecodedImage?
    @State private var endFrameFailed = false

    public init(kind: ReactionKind, size: CGFloat, animations: ReactionAnimations? = nil) {
        self.kind = kind
        self.size = size
        self.animations = animations
    }

    private var assets: ReactionAnimations? { animations ?? loaded }
    private var restingAnimation: StickerMedia? { assets?.center ?? assets?.appear }
    /// Telegram draws a reaction's center animation at twice the icon's box (the emoji fills only
    /// the middle of its canvas), overflowing it.
    private var restingScale: CGFloat { assets?.center != nil ? ReactionGlyph.centerScale : 1 }
    static let centerScale: CGFloat = 2
    private var animates: Bool { policy.animatesReactions(reduceMotion: reduceMotion) }
    private var usesEndFrame: Bool {
        if case .emoji = kind { return animates && !endFrameFailed && restingAnimation != nil }
        return false
    }

    public var body: some View {
        ZStack {
            if usesEndFrame {
                if let endFrame {
                    endFrame.image.resizable().scaledToFit()
                        .frame(width: size * restingScale, height: size * restingScale)
                        .transition(.opacity)
                }
            } else if let icon = assets?.staticIcon {
                AnimatedStickerView(sticker: icon)
            } else if didLoad || kind == .paid {
                // No Telegram artwork: the emoji itself, never squeezed (glyphs are wider than their size).
                Text(kind.glyph)
                    .font(.system(size: size * 0.8))
                    .fixedSize()
            }
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.15), value: endFrame == nil)
        .task(id: kind) {
            if animations == nil { loaded = await loader.reactionAnimations(kind) }
            didLoad = true
        }
        .task(id: usesEndFrame) {
            guard usesEndFrame, endFrame == nil, let resting = restingAnimation else { return }
            let pixels = StickerAnimationLoader.pixelSize(for: size * restingScale, scale: displayScale)
            let frame = await StickerAnimationLoader.lastFrame(of: resting, pixels: pixels, loader: loader)
            if let frame { endFrame = frame } else if !Task.isCancelled { endFrameFailed = true }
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
    /// What's on screen; follows `reactions` with an animation of its own.
    @State private var shown: [Reaction]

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
        _shown = State(initialValue: reactions)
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
            ForEach(shown) { reaction in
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
        // Reactions change through the store, outside any animation (and the feed applies them
        // without one): chips moving, arriving and leaving are animated here.
        .onChange(of: reactions) { _, new in
            guard new != shown else { return }
            withAnimation(.snappyBounce) { shown = new }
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
