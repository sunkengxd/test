import AVFoundation
import SwiftUI
import TributaryDesignSystem
import TributaryModel

/// A video inside a post. The feed's active video previews in place (muted or not, following the
/// shared mute switch); tapping plays it with the video chrome, whose full-screen button hands the
/// same player to the viewer. The still stays up until the player has a frame on screen, so
/// starting playback never flashes black.
struct VideoTile: View {
    let item: VisualMedia
    let file: FileRef
    let duration: Int
    let mimeType: String
    let hidesContent: Bool
    /// Opens the viewer on this video (after handing it the controller).
    let onFullScreen: () -> Void

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @State private var controller = InlineVideoController()
    @State private var chromeVisible = true

    private var focusID: ObjectIdentifier { ObjectIdentifier(controller) }

    var body: some View {
        ZStack {
            RemoteImage(file: item.still, preview: item.preview, priority: .preview)

            if let player = controller.player, !hidesContent {
                surface(for: player)
                    .opacity(controller.isReadyForDisplay ? 1 : 0)
            }

            if controller.mode == .playing, !hidesContent {
                VideoChrome(controller: controller, placement: .inline, isVisible: $chromeVisible) {
                    VideoHandoff.shared.offer(controller, for: item.id)
                    controller.isInViewer = true
                    onFullScreen()
                }
                .transition(.opacity)
            }

            if controller.mode != .playing && !hidesContent {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture(perform: play)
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
                    .overlay(alignment: .bottomLeading) { durationBadge }
                    .overlay(alignment: .bottomTrailing) {
                        if controller.mode == .preview { muteButton.transition(.scale.combined(with: .opacity)) }
                    }
            }
        }
        .animation(.snappyBounce, value: controller.mode)
        .onFeedVisibilityChange(threshold: 0.6) { visible in
            controller.isTileVisible = visible
            if visible {
                InlineVideoFocus.shared.becameVisible(focusID, activate: activate, deactivate: controller.leftScreen)
            } else {
                InlineVideoFocus.shared.becameHidden(focusID)
            }
        }
        .onChange(of: policy.canAutoplayVideos) { _, allowed in
            if allowed, InlineVideoFocus.shared.isActive(focusID) { activate() }
            else if !allowed, controller.mode == .preview { controller.stop() }
        }
        .onChange(of: policy.videosMuted) { _, muted in
            if controller.mode == .preview { controller.setMuted(muted) }
        }
        .onAppear {
            // Mute changes made in the system controls become the shared preference.
            controller.onMuteChanged = { muted in policy?.videosMuted = muted }
        }
        .onDisappear {
            InlineVideoFocus.shared.becameHidden(focusID)
            controller.stop() // no-op while full screen / Picture in Picture
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Video, \(DurationFormat.clock(duration))")
        .accessibilityAction(named: "Play", play)
    }

    @ViewBuilder private func surface(for player: AVPlayer) -> some View {
        let onReady: (Bool) -> Void = { ready in
            withAnimation(.easeOut(duration: 0.2)) { controller.isReadyForDisplay = ready }
        }
        #if os(iOS)
        // Feed cells can't host view controllers: a bare player layer, with SwiftUI controls.
        InlinePlayerSurface(player: player, fills: true, external: controller.external, onReadyForDisplay: onReady)
            .allowsHitTesting(false)
        #else
        PlayerSurface(player: player, fills: true, onReadyForDisplay: onReady)
            .allowsHitTesting(false)
        #endif
    }

    private func activate() {
        guard !hidesContent, policy.canAutoplayVideos else { return }
        controller.startPreview(file: file, mimeType: mimeType, loader: loader, muted: policy.videosMuted)
    }

    private func play() {
        InlineVideoFocus.shared.take(focusID)
        chromeVisible = true
        controller.play(file: file, mimeType: mimeType, loader: loader)
        // Watching with sound is the reader's choice for the next videos too.
        policy?.videosMuted = false
    }

    private var durationBadge: some View {
        Text(DurationFormat.clock(duration))
            .monospacedDigit()
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.black.opacity(0.45), in: .capsule)
            .padding(8)
    }

    private var muteButton: some View {
        Button {
            policy?.videosMuted.toggle()
        } label: {
            Image(systemName: policy.videosMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32)
                // Not `.interactive()`: inside feed cells its gravity-well view breaks the hosting hierarchy.
                .glassEffect(.regular.tint(.black.opacity(0.25)), in: .circle)
        }
        .buttonStyle(.pressable)
        .padding(8)
        .sensoryFeedback(.selection, trigger: policy.videosMuted)
        .accessibilityLabel(policy.videosMuted ? "Unmute" : "Mute")
    }
}
