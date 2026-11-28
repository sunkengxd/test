import SwiftUI
import TributaryDesignSystem
import TributaryModel

/// A post's photos and videos, laid out as a justified album.
public struct MediaMosaic: View {
    private let media: [VisualMedia]
    private let namespace: Namespace.ID?
    private let maxRowHeight: CGFloat
    private let onOpen: (Int) -> Void

    @State private var revealedSpoilers: Set<Int64> = []

    public init(_ media: [VisualMedia], namespace: Namespace.ID? = nil, maxRowHeight: CGFloat = 520, onOpen: @escaping (Int) -> Void) {
        self.media = media
        self.namespace = namespace
        self.maxRowHeight = maxRowHeight
        self.onOpen = onOpen
    }

    public var body: some View {
        JustifiedLayout(aspectRatios: media.map { CGFloat($0.size.aspectRatio) }, maxRowHeight: maxRowHeight) {
            ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                let hidden = item.hasSpoiler && !revealedSpoilers.contains(item.id)
                if case .video(let file, let duration, _) = item.kind, !hidden {
                    // Videos play in place; their own controls handle taps.
                    VideoTile(item: item, file: file, duration: duration, mimeType: "video/mp4", hidesContent: false)
                } else {
                    Button {
                        if hidden {
                            withAnimation(.gentle) { _ = revealedSpoilers.insert(item.id) }
                        } else {
                            onOpen(index)
                        }
                    } label: {
                        MediaTile(item: item, hidesContent: hidden)
                    }
                    .buttonStyle(PressableStyle(scale: 0.98))
                    .modifier(ZoomSource(id: item.id, namespace: namespace))
                }
            }
        }
    }
}

/// Registers a tile as the source of the viewer's zoom transition (iOS only).
private struct ZoomSource: ViewModifier {
    let id: Int64
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        #if os(iOS)
        if let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

struct MediaTile: View {
    let item: VisualMedia
    let hidesContent: Bool
    @Environment(\.playbackPolicy) private var policy

    var body: some View {
        ZStack {
            RemoteImage(file: item.still, preview: item.preview, priority: .preview)

            if case .animation(let file) = item.kind, !hidesContent, policy.canAutoplayGIFs {
                AutoplayClip(file: file)
            }

            if hidesContent {
                Rectangle().fill(.ultraThinMaterial)
                Label("Spoiler", systemImage: "eye.slash.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
            }
        }
        .overlay(alignment: .bottomLeading) { badge }
        .overlay {
            if case .video = item.kind, !hidesContent {
                Image(systemName: "play.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .glassEffect(.regular.tint(.black.opacity(0.25)), in: .circle)
            }
        }
        .contentShape(.rect)
        .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder private var badge: some View {
        switch item.kind {
        case .video(_, let duration, _):
            Text(DurationFormat.clock(duration))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(.black.opacity(0.45), in: .capsule)
                .padding(8)
        case .animation:
            Text("GIF")
                .font(.caption2.weight(.heavy))
                .foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(.black.opacity(0.45), in: .capsule)
                .padding(8)
        case .photo:
            EmptyView()
        }
    }

    private var accessibilityLabel: Text {
        switch item.kind {
        case .photo: Text("Photo")
        case .video(_, let duration, _): Text("Video, \(DurationFormat.clock(duration))")
        case .animation: Text("GIF")
        }
    }
}

/// Downloads a short clip and loops it silently, like GIFs in Telegram.
private struct AutoplayClip: View {
    let file: FileRef
    @Environment(\.mediaLoader) private var loader
    @State private var url: URL?

    var body: some View {
        ZStack {
            if let url {
                LoopingVideoView(url: url)
                    .transition(.opacity)
            }
        }
        .task(id: file.id) {
            guard file.size < 12 * 1024 * 1024 else { return }
            let resolved = await loader.url(for: file, priority: .preview)
            withAnimation(.easeOut(duration: 0.2)) { url = resolved }
        }
    }
}
