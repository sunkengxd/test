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
    /// Set while the activate/effect animations play (already decoded when set).
    @State private var celebration: PreparedCelebration?
    /// The static icon steps aside while the activate animation plays in its place.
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
                    .scaleEffect(iconHidden ? 0.3 : 1)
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
                            ReactionCelebration(celebration: celebration, size: glyphSize, onActivateFinished: {
                                // Telegram's activate animation ends by shrinking away: the icon springs back
                                // into the chip as it does, while the effect plays out.
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) { iconHidden = false }
                            }, onFinished: {
                                if self.celebration?.id == celebration.id { self.celebration = nil }
                                if iconHidden { withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) { iconHidden = false } }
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

    private struct PopValues {
        var scale: CGFloat = 1
        var rotation: Double = 0
    }

    private func celebrateIfExpected() {
        guard let celebrationKey, ReactionCelebrations.shared.take(reaction.kind, for: celebrationKey) else { return }
        celebrate()
    }

    /// Telegram's animation when the reaction has one; a springy pop otherwise. Never nothing, and
    /// never a blank chip: the icon only steps aside once the animation is decoded and ready.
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
            guard let assets, assets.activate != nil || assets.effect != nil else { pop += 1; return }

            async let activate = prepare(assets.activate, points: size * 1.8, scale: scale)
            async let effect = prepare(assets.effect, points: size * 5, scale: scale)
            let prepared = PreparedCelebration(activate: await activate, effect: await effect)
            guard prepared.activate != nil || prepared.effect != nil else { pop += 1; return }
            if prepared.activate != nil { iconHidden = true } else { pop += 1 }
            celebration = prepared
        }
    }

    private func prepare(_ sticker: StickerMedia?, points: CGFloat, scale: CGFloat) async -> SharedAnimation? {
        guard let sticker else { return nil }
        return await StickerAnimationLoader.prepareOneShot(for: sticker, points: points, scale: scale,
                                                           loader: loader, timeout: .milliseconds(900))
    }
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

/// Decoded, ready-to-play animations for one reaction moment.
struct PreparedCelebration {
    let id = UUID()
    let activate: SharedAnimation?
    let effect: SharedAnimation?
}

/// Telegram's reaction moment: the activate animation plays over the icon while the effect
/// animation bursts around it.
struct ReactionCelebration: View {
    let celebration: PreparedCelebration
    let size: CGFloat
    let onActivateFinished: () -> Void
    let onFinished: () -> Void

    @State private var effectDone = false
    @State private var activateDone = false

    var body: some View {
        ZStack {
            if let effect = celebration.effect, !effectDone {
                PreparedOneShotView(animation: effect) { effectDone = true; finishIfDone() }
                    .frame(width: size * 5, height: size * 5)
            }
            if let activate = celebration.activate, !activateDone {
                PreparedOneShotView(animation: activate) {
                    withAnimation(.easeOut(duration: 0.15)) { activateDone = true }
                    onActivateFinished()
                    finishIfDone()
                }
                .frame(width: size * 1.8, height: size * 1.8)
                .transition(.opacity)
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
        if (celebration.effect == nil || effectDone) && (celebration.activate == nil || activateDone) { onFinished() }
    }
}

/// A reaction's icon.
///
/// Emoji reactions show the last frame of Telegram's appear animation, rendered from the animation
/// itself, which is exactly where the picker's animation stops and what the chip's activate
/// animation hands back to, so nothing visibly swaps. Telegram's static image is used only when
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
    private var animates: Bool { policy.animatesReactions(reduceMotion: reduceMotion) }
    private var usesEndFrame: Bool {
        if case .emoji = kind { return animates && !endFrameFailed && assets?.appear != nil }
        return false
    }

    public var body: some View {
        ZStack {
            if usesEndFrame {
                if let endFrame {
                    endFrame.image.resizable().scaledToFit()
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
            guard usesEndFrame, endFrame == nil, let appear = assets?.appear else { return }
            let pixels = StickerAnimationLoader.pixelSize(for: size, scale: displayScale)
            let frame = await StickerAnimationLoader.lastFrame(of: appear, pixels: pixels, loader: loader)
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
        // Chips are added and removed through the store too: animate their arrival and departure.
        .animation(.snappyBounce, value: reactions.map(\.kind))
        .confirmationDialog("Send a Star?", isPresented: $isConfirmingStar, titleVisibility: .visible) {
            Button("Send ⭐️ 1 Star") {
                withAnimation(.snappyBounce) { onToggle(.paid) }
            }
        } message: {
            Text("Stars are bought with real money and go to the channel. A sent Star can't be taken back.")
        }
    }
}
