import SwiftUI
import TributaryDesignSystem

/// The one video chrome, inline in the feed and full screen alike (in the spirit of Telegram's
/// gallery): a play/pause button in the middle; along the bottom, elapsed time, a scrubber that
/// thickens under the finger and the remaining time, then mute, speed, Picture in Picture and the
/// full-screen toggle. It fades out after a moment of playback and stays while paused.
///
/// No interactive glass: inside feed cells it makes UIKit insert its own view into the hosting
/// controller's view, which breaks the hierarchy.
struct VideoChrome: View {
    enum Placement {
        case inline
        case fullScreen
    }

    let controller: InlineVideoController
    let placement: Placement
    /// Shown or hidden; owned by the container (the viewer hides its own chrome along with it).
    @Binding var isVisible: Bool
    /// Inline, the chrome toggles itself on tap; full screen, the viewer does.
    var handlesTaps = true
    let onToggleFullScreen: () -> Void

    /// Bumped by every interaction; the auto-hide timer restarts on change.
    @State private var interaction = 0
    @State private var scrubbing: Double?

    private var isFullScreen: Bool { placement == .fullScreen }
    private var isWaiting: Bool { !controller.isReadyForDisplay || (controller.isBuffering && controller.isPlaying) }
    private var showsControls: Bool { isVisible || !controller.isPlaying || controller.didReachEnd || scrubbing != nil }

    var body: some View {
        ZStack {
            if handlesTaps {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.2)) { isVisible.toggle() }
                        interaction += 1
                    }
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
                bottomPanel
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: showsControls)
        .animation(.easeOut(duration: 0.2), value: isWaiting)
        .task(id: interaction) {
            try? await Task.sleep(for: .seconds(isFullScreen ? 3 : 2.5))
            guard !Task.isCancelled, controller.isPlaying, scrubbing == nil else { return }
            withAnimation(.easeOut(duration: 0.3)) { isVisible = false }
        }
        .onChange(of: isVisible) { _, visible in if visible { interaction += 1 } }
    }

    // MARK: Center

    private var centerButton: some View {
        let size: CGFloat = isFullScreen ? 72 : 54
        return Button {
            controller.togglePlayPause()
            interaction += 1
        } label: {
            Image(systemName: controller.didReachEnd ? "arrow.counterclockwise" : (controller.isPlaying ? "pause.fill" : "play.fill"))
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .glassEffect(.regular.tint(.black.opacity(0.25)), in: .circle)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(controller.didReachEnd ? "Replay" : (controller.isPlaying ? "Pause" : "Play"))
    }

    // MARK: Bottom

    private var bottomPanel: some View {
        let duration = controller.duration
        let fraction = scrubbing ?? (duration > 0 ? min(controller.currentTime / duration, 1) : 0)
        let elapsed = Int((fraction * duration).rounded(.down))
        let remaining = max(Int(duration.rounded(.up)) - elapsed, 0)

        return VStack(spacing: isFullScreen ? 10 : 4) {
            HStack(spacing: 10) {
                timeLabel(DurationFormat.clock(elapsed))
                Scrubber(fraction: fraction, isEnabled: duration > 0, isScrubbing: scrubbing != nil) { value in
                    scrubbing = value
                    interaction += 1
                } onCommit: { value in
                    controller.seek(toFraction: value)
                    scrubbing = nil
                    interaction += 1
                }
                timeLabel("-" + DurationFormat.clock(remaining))
            }

            HStack(spacing: isFullScreen ? 18 : 10) {
                iconButton(controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           label: controller.isMuted ? "Unmute" : "Mute") { controller.toggleMuted() }
                Button {
                    controller.cycleRate()
                    interaction += 1
                } label: {
                    Text(rateLabel)
                        .font((isFullScreen ? Font.subheadline : .caption).weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                        .frame(minWidth: 34, minHeight: 30)
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Playback speed \(rateLabel)")

                Spacer(minLength: 0)

                #if os(iOS)
                if ExternalPlayback.supportsPictureInPicture {
                    iconButton("pip.enter", label: "Picture in Picture") { controller.external.startPictureInPicture() }
                }
                #endif
                iconButton(isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                           label: isFullScreen ? "Exit Full Screen" : "Full Screen", action: onToggleFullScreen)
            }
        }
        .padding(.horizontal, isFullScreen ? 20 : 12)
        .padding(.top, isFullScreen ? 40 : 28)
        .padding(.bottom, isFullScreen ? 12 : 6)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(isFullScreen ? 0.6 : 0.55)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
        .animation(.snappy(duration: 0.2), value: controller.rate)
    }

    private var rateLabel: String {
        let rate = controller.rate
        return rate == rate.rounded() ? "\(Int(rate))×" : "\(rate.formatted(.number.precision(.fractionLength(1))))×"
    }

    private func timeLabel(_ text: String) -> some View {
        Text(text)
            .font((isFullScreen ? Font.footnote : .caption2).weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .fixedSize()
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            interaction += 1
        } label: {
            Image(systemName: symbol)
                .font((isFullScreen ? Font.body : .footnote).weight(.semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: isFullScreen ? 40 : 30, height: isFullScreen ? 40 : 30)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
    }
}

/// A thin progress line that thickens and shows a knob while dragged; dragging anywhere on it
/// scrubs, and the seek happens on release.
private struct Scrubber: View {
    let fraction: Double
    let isEnabled: Bool
    let isScrubbing: Bool
    let onChange: (Double) -> Void
    let onCommit: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let thickness: CGFloat = isScrubbing ? 6 : 3
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3))
                Capsule().fill(.white)
                    .frame(width: width * fraction)
                Circle().fill(.white)
                    .frame(width: 14, height: 14)
                    .offset(x: width * fraction - 7)
                    .opacity(isScrubbing ? 1 : 0)
                    .scaleEffect(isScrubbing ? 1 : 0.4)
            }
            .frame(height: thickness)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in onChange(min(max(value.location.x / width, 0), 1)) }
                    .onEnded { value in onCommit(min(max(value.location.x / width, 0), 1)) },
                isEnabled: isEnabled
            )
            .animation(.snappy(duration: 0.18), value: isScrubbing)
        }
        .frame(height: 28)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(Int(fraction * 100)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onCommit(min(fraction + 0.05, 1))
            case .decrement: onCommit(max(fraction - 0.05, 0))
            @unknown default: break
            }
        }
    }
}
