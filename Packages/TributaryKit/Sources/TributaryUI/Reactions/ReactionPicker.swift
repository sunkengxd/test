import SwiftUI
import Observation
import TributaryAnimation
import TributaryDesignSystem
import TributaryModel

/// Grid of reactions allowed in the chat, popping in with a staggered spring.
public struct ReactionPicker: View {
    private let load: @Sendable () async -> [ReactionKind]
    private let onPick: (ReactionKind) -> Void

    @State private var reactions: [ReactionKind]?
    @State private var appeared = false

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    public init(load: @escaping @Sendable () async -> [ReactionKind], onPick: @escaping (ReactionKind) -> Void) {
        self.load = load
        self.onPick = onPick
    }

    private let columns = Array(repeating: GridItem(.fixed(40), spacing: 4), count: 7)

    public var body: some View {
        Group {
            if let reactions, reactions.isEmpty {
                Text("Reactions are turned off here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding()
            } else if let reactions {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(Array(reactions.enumerated()), id: \.element) { index, kind in
                            Button {
                                onPick(kind)
                            } label: {
                                PickerReaction(kind: kind)
                                    .frame(width: 40, height: 40)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(PressableStyle(scale: 0.8))
                            .scaleEffect(appeared ? 1 : 0.3)
                            .opacity(appeared ? 1 : 0)
                            .animation(.snappyBounce.delay(Double(min(index, 20)) * 0.012), value: appeared)
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 260)
                .onAppear { appeared = true }
            } else {
                ProgressView()
                    .frame(width: 200, height: 80)
            }
        }
        .frame(width: 7 * 44 + 16)
        .task {
            let kinds = await load()
            if policy.animatesReactions(reduceMotion: reduceMotion) {
                PickerAnimations.shared.prepare(kinds, pixels: PickerReaction.pixels(scale: displayScale), loader: loader)
            }
            reactions = kinds
        }
        .onDisappear { PickerAnimations.shared.close() }
    }
}

/// The picker's appear animations, prepared up front in grid order the moment the picker opens,
/// so a reaction scrolled into view (mid-gesture or not) starts playing at once instead of
/// waiting for its cell to load it. A reaction that has played keeps its final frame for the rest
/// of the launch: reopening the picker or scrolling back shows it straight away.
@MainActor
@Observable
final class PickerAnimations {
    static let shared = PickerAnimations()

    /// Played this launch: the animation's final frame.
    private(set) var settled: [ReactionKind: DecodedImage] = [:]
    /// Decoded and ready to play, for the current opening of the picker.
    private(set) var ready: [ReactionKind: SharedAnimation] = [:]
    /// No appear animation (or it couldn't be loaded): shown with the static icon.
    private(set) var unavailable: Set<ReactionKind> = []

    @ObservationIgnored private var preparing: Task<Void, Never>?

    func prepare(_ kinds: [ReactionKind], pixels: Int, loader: MediaLoader) {
        preparing?.cancel()
        let pending = kinds.filter { kind in
            guard case .emoji = kind else { return false }
            return settled[kind] == nil && ready[kind] == nil && !unavailable.contains(kind)
        }
        preparing = Task {
            // A few at a time, in grid order: the first rows are ready first.
            for start in stride(from: 0, to: pending.count, by: 4) {
                guard !Task.isCancelled else { return }
                let batch = pending[start..<min(start + 4, pending.count)]
                await withTaskGroup(of: (ReactionKind, SharedAnimation?, Bool).self) { group in
                    for kind in batch {
                        group.addTask {
                            guard let appear = await loader.reactionAnimations(kind)?.appear else { return (kind, nil, true) }
                            let animation = await StickerAnimationLoader.oneShot(for: appear, pixels: pixels, loader: loader)
                            return (kind, animation, !Task.isCancelled)
                        }
                    }
                    for await (kind, animation, isFinal) in group {
                        if let animation { ready[kind] = animation } else if isFinal { unavailable.insert(kind) }
                    }
                }
            }
        }
    }

    /// Called when the animation has played: from now on the reaction shows its final frame.
    func settle(_ kind: ReactionKind) {
        guard let animation = ready.removeValue(forKey: kind),
              let last = animation.image(at: animation.frameCount - 1) ?? animation.firstFrame else { return }
        settled[kind] = DecodedImage(last)
    }

    /// Unplayed animations are dropped with the picker; settled frames stay.
    func close() {
        preparing?.cancel()
        preparing = nil
        ready = [:]
    }
}

/// A reaction in the picker. With animations on it plays Telegram's appear animation once and
/// stays on its final frame (a still of exactly those pixels once settled), never swapping to a
/// separate static image. With animations off, or without an appear animation, the static icon.
private struct PickerReaction: View {
    let kind: ReactionKind

    @Environment(\.playbackPolicy) private var policy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let side: CGFloat = 30
    static func pixels(scale: CGFloat) -> Int { StickerAnimationLoader.pixelSize(for: side, scale: scale) }

    var body: some View {
        let animations = PickerAnimations.shared
        ZStack {
            if !policy.animatesReactions(reduceMotion: reduceMotion) || !isEmoji || animations.unavailable.contains(kind) {
                ReactionGlyph(kind: kind, size: Self.side)
            } else if let still = animations.settled[kind] {
                still.image.resizable().scaledToFit()
            } else if let appear = animations.ready[kind] {
                PreparedOneShotView(animation: appear) { animations.settle(kind) }
                    // Fades in; on settling, the still of the same pixels takes over without a fade.
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.12)), removal: .identity))
            }
        }
        .frame(width: Self.side, height: Self.side)
    }

    private var isEmoji: Bool {
        if case .emoji = kind { return true }
        return false
    }
}
