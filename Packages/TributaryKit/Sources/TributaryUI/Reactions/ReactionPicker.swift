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

/// A reaction in the picker: shows the static icon right away, and plays Telegram's appear
/// animation (staggered across the grid) only once it's decoded, so icons never blank out while
/// dozens of animation files download.
private struct PickerReaction: View {
    let kind: ReactionKind
    let delay: Double

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @Environment(\.displayScale) private var displayScale
    @State private var animations: ReactionAnimations?
    @State private var appear: SharedAnimation?

    var body: some View {
        ZStack {
            ReactionGlyph(kind: kind, size: 30, animations: animations)
                .opacity(appear == nil ? 1 : 0)
            if let appear {
                PreparedOneShotView(animation: appear) {
                    withAnimation(.easeOut(duration: 0.12)) { self.appear = nil }
                }
                .frame(width: 30, height: 30)
            }
        }
        // Loaded once per cell; redraws don't restart it.
        .task(id: kind) {
            guard animations == nil else { return }
            let loaded = await loader.reactionAnimations(kind)
            animations = loaded
            guard let sticker = loaded?.appear, policy.canAnimateStickers else { return }
            try? await Task.sleep(for: .seconds(delay))
            appear = await StickerAnimationLoader.prepareOneShot(for: sticker, points: 30, scale: displayScale,
                                                                 loader: loader, timeout: .seconds(1.5))
        }
    }
}
