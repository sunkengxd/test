import AVKit
import SwiftUI
import TributaryDesignSystem
import TributaryModel

/// Full-screen, swipeable viewer for a post's photos and videos.
public struct MediaViewer: View {
    private let media: [VisualMedia]
    @State private var selection: Int64?
    @State private var dragOffset: CGSize = .zero
    @State private var chromeVisible = true
    @Environment(\.dismiss) private var dismiss

    public init(media: [VisualMedia], startIndex: Int) {
        self.media = media
        _selection = State(initialValue: media.indices.contains(startIndex) ? media[startIndex].id : media.first?.id)
    }

    private var currentIndex: Int {
        media.firstIndex { $0.id == selection } ?? 0
    }

    public var body: some View {
        ZStack {
            Color.black
                .opacity(1 - min(abs(dragOffset.height) / 500, 0.7))
                .ignoresSafeArea()

            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(media) { item in
                        ViewerPage(item: item, isCurrent: item.id == selection)
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $selection)
            .scrollIndicators(.hidden)
            .ignoresSafeArea()
            .offset(y: dragOffset.height)
            .scaleEffect(1 - min(abs(dragOffset.height) / 2400, 0.12))
            #if os(iOS)
            .simultaneousGesture(dismissDrag)
            #endif
            .onTapGesture { withAnimation(.gentle) { chromeVisible.toggle() } }
        }
        .overlay(alignment: .top) {
            if chromeVisible { topBar.transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 560)
        #endif
        .preferredColorScheme(.dark)
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close")

            Spacer()

            if media.count > 1 {
                Text("\(currentIndex + 1) of \(media.count)")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText(value: Double(currentIndex)))
                    .padding(.horizontal, 14).frame(height: 36)
                    .glassEffect(.regular, in: .capsule)
                    .animation(.snappy, value: currentIndex)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private func step(_ delta: Int) {
        let target = currentIndex + delta
        guard media.indices.contains(target) else { return }
        withAnimation(.gentle) { selection = media[target].id }
    }

    #if os(iOS)
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                dragOffset = value.translation
            }
            .onEnded { value in
                if abs(value.translation.height) > 140 || abs(value.predictedEndTranslation.height) > 400 {
                    dismiss()
                } else {
                    withAnimation(.snappyBounce) { dragOffset = .zero }
                }
            }
    }
    #endif
}

private struct ViewerPage: View {
    let item: VisualMedia
    let isCurrent: Bool

    var body: some View {
        switch item.kind {
        case .photo:
            ZoomableContainer {
                RemoteImage(file: item.fullStill ?? item.still, preview: item.preview, priority: .full,
                            maxPixelSize: 3200, contentMode: .fit)
                    .aspectRatio(CGFloat(item.size.aspectRatio), contentMode: .fit)
            }
        case .video(let file, _, _):
            VideoPage(file: file, still: item, isCurrent: isCurrent)
        case .animation(let file):
            ClipPage(file: file, still: item)
        }
    }
}

private struct ClipPage: View {
    let file: FileRef
    let still: VisualMedia
    @Environment(\.mediaLoader) private var loader
    @State private var url: URL?

    var body: some View {
        ZStack {
            RemoteImage(file: still.still, preview: still.preview, contentMode: .fit)
            if let url { LoopingVideoView(url: url, fills: false) }
        }
        .aspectRatio(CGFloat(still.size.aspectRatio), contentMode: .fit)
        .task { url = await loader.url(for: file, priority: .playback) }
    }
}

private struct VideoPage: View {
    let file: FileRef
    let still: VisualMedia
    let isCurrent: Bool

    @Environment(\.mediaLoader) private var loader
    @State private var progress: Double = 0
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
                    .transition(.opacity)
            } else {
                RemoteImage(file: still.still, preview: still.preview, contentMode: .fit)
                    .aspectRatio(CGFloat(still.size.aspectRatio), contentMode: .fit)
                ProgressRing(progress: progress)
            }
        }
        .task {
            for await update in loader.download(file, .playback) {
                switch update {
                case .downloading(let fraction):
                    withAnimation(.linear(duration: 0.2)) { progress = fraction }
                case .completed(let url):
                    let player = AVPlayer(url: url)
                    withAnimation(.gentle) { self.player = player }
                    if isCurrent { player.play() }
                }
            }
        }
        .onChange(of: isCurrent) { _, current in
            current ? player?.play() : player?.pause()
        }
        .onDisappear { player?.pause() }
    }
}

private struct ProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.25), lineWidth: 4)
            Circle()
                .trim(from: 0, to: max(progress, 0.02))
                .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 48, height: 48)
        .padding(14)
        .glassEffect(.regular, in: .circle)
        .accessibilityLabel("Loading video")
        .accessibilityValue("\(Int(progress * 100)) percent")
    }
}

/// Pinch and double-tap to zoom, pan while zoomed.
private struct ZoomableContainer<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var scale: CGFloat = 1
    @State private var committedScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero

    var body: some View {
        content
            .scaleEffect(scale)
            .offset(offset)
            .gesture(
                MagnifyGesture()
                    .onChanged { scale = max(1, committedScale * $0.magnification) }
                    .onEnded { _ in
                        committedScale = scale
                        if scale <= 1.01 { reset() }
                    }
            )
            .simultaneousGesture(
                DragGesture()
                    .onChanged { value in
                        guard committedScale > 1 else { return }
                        offset = CGSize(width: committedOffset.width + value.translation.width,
                                        height: committedOffset.height + value.translation.height)
                    }
                    .onEnded { _ in committedOffset = offset },
                isEnabled: committedScale > 1
            )
            .onTapGesture(count: 2) {
                withAnimation(.snappyBounce) {
                    if committedScale > 1 { reset() } else { scale = 2.5; committedScale = 2.5 }
                }
            }
    }

    private func reset() {
        scale = 1; committedScale = 1; offset = .zero; committedOffset = .zero
    }
}

// MARK: - Presentation

public struct MediaViewerRequest: Identifiable {
    public let media: [VisualMedia]
    public let index: Int
    public var id: Int64 { media[index].id }

    public init(media: [VisualMedia], index: Int) {
        self.media = media
        self.index = index
    }
}

public extension View {
    /// Presents the viewer full screen (zooming out of the tapped tile on iOS) or as a sheet on macOS.
    func mediaViewer(_ request: Binding<MediaViewerRequest?>, zoomNamespace: Namespace.ID? = nil) -> some View {
        modifier(MediaViewerPresenter(request: request, namespace: zoomNamespace))
    }
}

private struct MediaViewerPresenter: ViewModifier {
    @Binding var request: MediaViewerRequest?
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(item: $request) { request in
            if let namespace {
                MediaViewer(media: request.media, startIndex: request.index)
                    .navigationTransition(.zoom(sourceID: request.id, in: namespace))
            } else {
                MediaViewer(media: request.media, startIndex: request.index)
            }
        }
        #else
        content.sheet(item: $request) { request in
            MediaViewer(media: request.media, startIndex: request.index)
        }
        #endif
    }
}
