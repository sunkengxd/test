import SwiftUI
import TributaryDesignSystem
import TributaryModel
import TributaryUI

/// The user's custom emoji packs, animated as in Telegram. Every emoji on screen plays on the shared
/// animation clock from small cached frames, so a full grid stays smooth.
struct CustomEmojiPicker: View {
    let model: CommentsViewModel
    let onPick: (CustomEmojiSet.Item) -> Void

    @State private var showsPremiumNote = false
    private let columns = [GridItem(.adaptive(minimum: 40, maximum: 48), spacing: 6)]

    var body: some View {
        Group {
            if let sets = model.emojiSets {
                if sets.isEmpty {
                    ContentUnavailableView("No Custom Emoji", systemImage: "face.smiling",
                                           description: Text("Add emoji packs in Telegram and they'll show up here."))
                } else {
                    grid(sets)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 320, idealWidth: 360, minHeight: 300, idealHeight: 380)
        .task { await model.loadEmojiSets() }
    }

    private func grid(_ sets: [CustomEmojiSet]) -> some View {
        ScrollView {
            if !model.isPremium {
                Label("Sending custom emoji needs Telegram Premium.", systemImage: "star.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            LazyVGrid(columns: columns, spacing: 6, pinnedViews: [.sectionHeaders]) {
                ForEach(sets) { set in
                    Section {
                        ForEach(set.items) { item in
                            Button {
                                if model.isPremium { onPick(item) } else { showsPremiumNote = true }
                            } label: {
                                AnimatedStickerView(sticker: item.sticker)
                                    .frame(width: 34, height: 34)
                                    .frame(width: 44, height: 44)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(PressableStyle(scale: 0.8))
                            .opacity(model.isPremium ? 1 : 0.5)
                            .accessibilityLabel(item.sticker.emoji)
                        }
                    } header: {
                        Text(set.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 6)
                            .background(.bar)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
        }
        .alert("Telegram Premium Required", isPresented: $showsPremiumNote) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Telegram only lets Premium subscribers send custom emoji. Regular emoji work for everyone.")
        }
    }
}
