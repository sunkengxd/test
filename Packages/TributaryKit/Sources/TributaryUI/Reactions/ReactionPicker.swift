import SwiftUI
import TributaryAnimation
import TributaryDesignSystem
import TributaryModel

/// Grid of reactions allowed in the chat, popping in with a staggered spring.
public struct ReactionPicker: View {
    private let load: @Sendable () async -> [ReactionKind]
    private let onPick: (ReactionKind) -> Void

    @State private var reactions: [ReactionKind]?
    @State private var appeared = false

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
                                PickerReaction(kind: kind, delay: Double(min(index, 24)) * 0.025)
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
            reactions = await load()
        }
    }
}

/// A reaction in the picker. With animations on, it plays Telegram's appear animation (staggered
/// across the grid) and stays on its last frame: the cell fades in once the animation is ready,
/// and never swaps to a separate static image. With animations off it shows the static icon.
private struct PickerReaction: View {
    let kind: ReactionKind
    let delay: Double

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var animations: ReactionAnimations?
    @State private var appear: SharedAnimation?
    @State private var usesStaticIcon = false

    private var animates: Bool { policy.animatesReactions(reduceMotion: reduceMotion) }

    var body: some View {
        ZStack {
            if usesStaticIcon || !animates {
                ReactionGlyph(kind: kind, size: 30, animations: animations)
            } else if let appear {
                // Holds its last frame when done.
                PreparedOneShotView(animation: appear, onFinished: {})
                    .transition(.opacity)
            }
        }
        .frame(width: 30, height: 30)
        .animation(.easeOut(duration: 0.15), value: appear == nil)
        // Loaded once per cell; redraws don't restart it.
        .task(id: kind) {
            guard appear == nil else { return }
            animations = await loader.reactionAnimations(kind)
            guard animates, case .emoji = kind, let sticker = animations?.appear else {
                usesStaticIcon = true
                return
            }
            try? await Task.sleep(for: .seconds(delay))
            let pixels = StickerAnimationLoader.pixelSize(for: 30, scale: displayScale)
            if let loaded = await StickerAnimationLoader.oneShot(for: sticker, pixels: pixels, loader: loader) {
                appear = loaded
            } else if !Task.isCancelled {
                usesStaticIcon = true
            }
        }
    }
}
