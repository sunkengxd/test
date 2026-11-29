#if os(iOS)
import SwiftUI
import TributaryDesignSystem

/// Controls for a video playing inside a feed cell (where the system player's own controls can't
/// be hosted): tap to show or hide them; play/pause in the middle; time, scrubber, mute, Picture
/// in Picture and full screen along the bottom. They fade out after a moment of playback.
///
/// No interactive glass here: inside feed cells it makes UIKit insert its own view into the
/// hosting controller's view, which breaks the hierarchy.
struct InlineVideoControls: View {
    let controller: InlineVideoController

    @State private var isVisible = true
    /// Bumped by every interaction; the auto-hide timer restarts on change.
    @State private var interaction = 0
    /// While dragging the scrubber: the fraction under the finger.
    @State private var scrubbing: Double?

    private var isWaiting: Bool { !controller.isReadyForDisplay || (controller.isBuffering && controller.isPlaying) }
    private var showsControls: Bool { isVisible || !controller.isPlaying || controller.didReachEnd }

    var body: some View {
        ZStack {
            Color.clear
                .contentShape(.rect)
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.2)) { isVisible.toggle() }
                    interaction += 1
                }

            if isWaiting {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .allowsHitTesting(false)
            } else if showsControls {
                centerButton.transition(.opacity.combined(with: .scale(scale: 0.85)))
            }

            if showsControls {
                bottomBar
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: showsControls)
        .animation(.easeOut(duration: 0.2), value: isWaiting)
        .task(id: interaction) {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, controller.isPlaying, scrubbing == nil else { return }
            withAnimation(.easeOut(duration: 0.3)) { isVisible = false }
        }
    }

    private var centerButton: some View {
        Button {
            controller.togglePlayPause()
            interaction += 1
        } label: {
            Image(systemName: controller.didReachEnd ? "arrow.counterclockwise" : (controller.isPlaying ? "pause.fill" : "play.fill"))
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 54, height: 54)
                .glassEffect(.regular.tint(.black.opacity(0.25)), in: .circle)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(controller.didReachEnd ? "Replay" : (controller.isPlaying ? "Pause" : "Play"))
    }

    private var bottomBar: some View {
        let duration = controller.duration
        let fraction = scrubbing ?? (duration > 0 ? controller.currentTime / duration : 0)
        return HStack(spacing: 10) {
            Text("\(DurationFormat.clock(Int(fraction * duration))) / \(DurationFormat.clock(Int(duration)))")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .fixedSize()

            Slider(
                value: Binding(get: { fraction }, set: { scrubbing = $0 }),
                in: 0...1,
                onEditingChanged: { editing in
                    if editing {
                        scrubbing = fraction
                    } else if let scrubbing {
                        controller.seek(toFraction: scrubbing)
                        self.scrubbing = nil
                    }
                    interaction += 1
                }
            )
            .tint(.white)
            .disabled(duration <= 0)
            .accessibilityLabel("Playback position")

            barButton(controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                      label: controller.isMuted ? "Unmute" : "Mute") { controller.toggleMuted() }
            if ExternalPlayback.supportsPictureInPicture {
                barButton("pip.enter", label: "Picture in Picture") { controller.external.startPictureInPicture() }
            }
            barButton("arrow.up.left.and.arrow.down.right", label: "Full Screen") {
                if let player = controller.player { controller.external.presentFullScreen(player) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 24)
        .padding(.bottom, 8)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
    }

    private func barButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            interaction += 1
        } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 30)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
    }
}
#endif
