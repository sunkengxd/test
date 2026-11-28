import SwiftUI
import TributaryDesignSystem
import TributaryModel

/// A video inside a post: previews muted while visible (if autoplay is allowed) and plays in place
/// with sound when tapped. The platform controls provide full screen and Picture in Picture.
struct VideoTile: View {
    let item: VisualMedia
    let file: FileRef
    let duration: Int
    let mimeType: String
    let hidesContent: Bool

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @State private var controller = InlineVideoController()
    @State private var isVisible = false

    var body: some View {
        ZStack {
            RemoteImage(file: item.still, preview: item.preview, priority: .preview)

            if let player = controller.player, !hidesContent {
                PlayerSurface(player: player, showsControls: controller.mode == .playing, fills: true)
                    .opacity(controller.isReady || controller.mode == .playing ? 1 : 0)
                    .animation(.easeOut(duration: 0.25), value: controller.isReady)
                    .allowsHitTesting(controller.mode == .playing)
            }

            if controller.mode != .playing && !hidesContent {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { controller.playWithSound(file: file, mimeType: mimeType, loader: loader) }
                    .overlay {
                        if controller.mode == .idle {
                            Image(systemName: "play.fill")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 54, height: 54)
                                .glassEffect(.regular.tint(.black.opacity(0.25)), in: .circle)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .overlay(alignment: .bottomLeading) { badge }
            }
        }
        .animation(.snappyBounce, value: controller.mode)
        .onScrollVisibilityChange(threshold: 0.6) { visible in
            isVisible = visible
            updatePreview()
        }
        .onChange(of: policy.canAutoplayVideos) { updatePreview() }
        .onDisappear { controller.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Video, \(DurationFormat.clock(duration))")
        .accessibilityAction(named: "Play") { controller.playWithSound(file: file, mimeType: mimeType, loader: loader) }
    }

    private func updatePreview() {
        if isVisible, !hidesContent, policy.canAutoplayVideos {
            controller.startPreview(file: file, mimeType: mimeType, loader: loader)
        } else if !isVisible {
            controller.leftScreen()
        } else if controller.mode == .preview {
            controller.stop()
        }
    }

    private var badge: some View {
        HStack(spacing: 4) {
            if controller.mode == .preview { Image(systemName: "speaker.slash.fill") }
            Text(DurationFormat.clock(duration)).monospacedDigit()
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(.black.opacity(0.45), in: .capsule)
        .padding(8)
    }
}
