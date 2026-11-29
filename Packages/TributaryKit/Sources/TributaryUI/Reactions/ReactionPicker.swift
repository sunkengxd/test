import SwiftUI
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

/// A reaction in the picker: plays Telegram's appear animation once (staggered across the grid),
/// then rests on the static icon.
private struct PickerReaction: View {
    let kind: ReactionKind
    let delay: Double

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @State private var animations: ReactionAnimations?
    @State private var isAppearing = false

    var body: some View {
        ZStack {
            ReactionGlyph(kind: kind, size: 30, animations: animations)
                .opacity(isAppearing ? 0 : 1)
            if isAppearing, let appear = animations?.appear {
                OneShotStickerView(sticker: appear) { isAppearing = false }
                    .frame(width: 30, height: 30)
            }
        }
        .task(id: kind) {
            let loaded = await loader.reactionAnimations(kind)
            animations = loaded
            guard loaded?.appear != nil, policy.canAnimateStickers else { return }
            try? await Task.sleep(for: .seconds(delay))
            isAppearing = true
        }
    }
}
