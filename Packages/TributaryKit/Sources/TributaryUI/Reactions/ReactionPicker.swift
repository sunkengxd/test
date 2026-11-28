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
                                Text(kind.glyph)
                                    .font(.system(size: 26))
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
