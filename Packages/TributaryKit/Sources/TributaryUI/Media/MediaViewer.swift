import AVFoundation
import SwiftUI
import TributaryDesignSystem
import TributaryModel

/// Full-screen, swipeable viewer for a post's photos and videos.
///
/// It opens with the tapped image flying out of its tile into place while the backdrop fades in,
/// and closes the same way back into the tile of whichever item is showing (or with a fade when
/// that tile is off screen). The tile stays hidden while it's "in" the viewer, so the image looks
/// like one object moving. Swipe down to close; the image follows the finger. Videos use the same
/// `VideoChrome` as in the feed, and a video opened from the feed keeps playing in the same player.
public struct MediaViewer: View {
    private let media: [VisualMedia]
    private let onClose: () -> Void

    private enum Stage { case entering, presented, leaving }
    private enum Entrance { case fromTile, fade }

    @State private var selection: Int64?
    @State private var chromeVisible = true
    @State private var stage = Stage.entering
    private let entrance: Entrance

    // The flying image (window coordinates) and the backdrop.
    @State private var heroRect: CGRect
    /// The flying image stands in for the pages (entering from, or leaving to, a tile).
    @State private var heroActive: Bool
    @State private var heroCorner: CGFloat = Metrics.mediaCornerRadius
    @State private var backdrop: Double = 0
    /// Fade entrance/exit when there's no tile to fly from or to.
    @State private var pagerScale: CGFloat = 1
    @State private var pagerOpacity: Double = 1

    @State private var dragOffset: CGSize = .zero
    @State private var container: CGRect = .zero

    /// One controller per video; a video opened from the feed brings its own (`borrowed`).
    @State private var videoControllers: [Int64: InlineVideoController]
    private let borrowed: Set<Int64>

    private static let tileCorner = Metrics.mediaCornerRadius

    public init(media: [VisualMedia], startIndex: Int, onClose: @escaping () -> Void) {
        self.media = media
        self.onClose = onClose
        let start = media.indices.contains(startIndex) ? media[startIndex] : media.first
        _selection = State(initialValue: start?.id)

        var controllers: [Int64: InlineVideoController] = [:]
        var borrowed: Set<Int64> = []
        for item in media {
            guard case .video = item.kind else { continue }
            if let handed = VideoHandoff.shared.take(item.id) {
                controllers[item.id] = handed
                borrowed.insert(item.id)
            } else {
                controllers[item.id] = InlineVideoController()
            }
        }
        _videoControllers = State(initialValue: controllers)
        self.borrowed = borrowed

        #if os(iOS)
        let source = start.flatMap { MediaTransitionRegistry.shared.frame(for: $0.id) }
        #else
        let source: CGRect? = nil // a sheet on the Mac: nothing to fly from
        #endif
        if let source {
            entrance = .fromTile
            _heroRect = State(initialValue: source)
            _heroActive = State(initialValue: true)
        } else {
            entrance = .fade
            _heroRect = State(initialValue: .zero)
            _heroActive = State(initialValue: false)
            _pagerScale = State(initialValue: 0.92)
            _pagerOpacity = State(initialValue: 0)
        }
    }

    private var currentIndex: Int { media.firstIndex { $0.id == selection } ?? 0 }
    private var currentItem: VisualMedia? { media.indices.contains(currentIndex) ? media[currentIndex] : nil }

    /// Swipe-down progress, 0...1.
    private var dragProgress: CGFloat { min(abs(dragOffset.height) / 420, 1) }
    private var dragScale: CGFloat { 1 - dragProgress * 0.25 }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                    .opacity(backdrop * (1 - dragProgress * 0.85))

                pager
                    .scaleEffect(dragScale * pagerScale)
                    .offset(dragOffset)
                    .opacity(heroActive ? 0 : pagerOpacity)

                if heroActive, let item = currentItem {
                    hero(item)
                }
            }
            .onAppear {
                container = proxy.frame(in: .global)
                enter()
            }
            .onChange(of: proxy.size) { _, _ in container = proxy.frame(in: .global) }
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            if chromeVisible, stage == .presented {
                topBar.transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay {
            if stage == .presented, let item = currentItem, let controller = videoControllers[item.id] {
                VideoChrome(controller: controller, placement: .fullScreen, isVisible: $chromeVisible,
                            handlesTaps: false, onToggleFullScreen: { close() })
                    .opacity(1 - dragProgress)
                    .id(item.id)
            }
        }
        .onChange(of: selection) { _, id in MediaTransitionRegistry.shared.hiddenID = id }
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
        #if os(iOS)
        .statusBarHidden(!chromeVisible && stage == .presented)
        #endif
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 560)
        #endif
        .preferredColorScheme(.dark)
    }

    // MARK: Pages

    private var pager: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(media) { item in
                    page(for: item)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(item.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $selection)
        .scrollIndicators(.hidden)
        .scrollDisabled(stage != .presented || dragOffset != .zero)
        #if os(iOS)
        .simultaneousGesture(dismissDrag, isEnabled: stage == .presented)
        #endif
        .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { chromeVisible.toggle() } }
    }

    @ViewBuilder private func page(for item: VisualMedia) -> some View {
        switch item.kind {
        case .photo:
            ZoomableContainer {
                ZStack {
                    // The tile's image (already decoded) under the full-size one, which fades in
                    // when ready: no placeholder flash after the flight.
                    RemoteImage(file: item.still, preview: item.preview, priority: .preview, contentMode: .fit)
                    if let full = item.fullStill, full != item.still {
                        RemoteImage(file: full, preview: nil, priority: .full, maxPixelSize: 3200,
                                    contentMode: .fit, showsPlaceholder: false)
                    }
                }
                .aspectRatio(CGFloat(item.size.aspectRatio), contentMode: .fit)
            }
        case .video(let file, _, _):
            if let controller = videoControllers[item.id] {
                VideoPage(item: item, file: file, controller: controller, isBorrowed: borrowed.contains(item.id),
                          isCurrent: item.id == selection && stage != .leaving)
            }
        case .animation(let file):
            ClipPage(file: file, still: item)
        }
    }

    private func hero(_ item: VisualMedia) -> some View {
        RemoteImage(file: item.still, preview: item.preview, priority: .preview, contentMode: .fill)
            .frame(width: heroRect.width, height: heroRect.height)
            .clipShape(RoundedRectangle(cornerRadius: heroCorner, style: .continuous))
            .position(x: heroRect.midX - container.minX, y: heroRect.midY - container.minY)
            .allowsHitTesting(false)
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack {
            Button {
                close()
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
        .opacity(1 - dragProgress)
    }

    // MARK: Entering and leaving

    /// Where an item sits when shown: fitted to the screen.
    private func fittedRect(for item: VisualMedia) -> CGRect {
        let ratio = CGFloat(item.size.aspectRatio)
        guard ratio > 0, container.width > 0, container.height > 0 else { return container }
        let width = min(container.width, container.height * ratio)
        let height = width / ratio
        return CGRect(x: container.midX - width / 2, y: container.midY - height / 2, width: width, height: height)
    }

    private func enter() {
        MediaTransitionRegistry.shared.hiddenID = selection
        switch entrance {
        case .fromTile:
            guard let item = currentItem else { return }
            let target = fittedRect(for: item)
            withAnimation(.spring(duration: 0.42, bounce: 0.14)) {
                heroRect = target
                heroCorner = 0
                backdrop = 1
            } completion: {
                stage = .presented
                heroActive = false
            }
        case .fade:
            withAnimation(.smooth(duration: 0.28)) {
                backdrop = 1
                pagerScale = 1
                pagerOpacity = 1
            } completion: {
                stage = .presented
            }
        }
    }

    /// Flies the current item back into its tile (from wherever the finger left it), or fades.
    private func close() {
        guard stage == .presented, let item = currentItem else { return }
        #if os(iOS)
        let source = MediaTransitionRegistry.shared.frame(for: item.id).flatMap { $0.intersects(container) ? $0 : nil }
        #else
        let source: CGRect? = nil
        #endif

        guard let source else {
            withAnimation(.smooth(duration: 0.25)) {
                stage = .leaving
                backdrop = 0
                pagerScale = dragScale * 0.92
                pagerOpacity = 0
            } completion: {
                finish()
            }
            return
        }

        // Start exactly where the image is now: fitted, then scaled and moved by the drag.
        let fitted = fittedRect(for: item)
        let scale = dragScale
        let center = CGPoint(x: container.midX, y: container.midY)
        let start = CGRect(
            x: center.x + (fitted.minX - center.x) * scale + dragOffset.width,
            y: center.y + (fitted.minY - center.y) * scale + dragOffset.height,
            width: fitted.width * scale, height: fitted.height * scale
        )
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            heroRect = start
            heroCorner = 0
            heroActive = true
            stage = .leaving
        }
        // Next frame, so the flight starts from what's on screen.
        DispatchQueue.main.async {
            withAnimation(.spring(duration: 0.38, bounce: 0.08)) {
                heroRect = source
                heroCorner = Self.tileCorner
                backdrop = 0
                dragOffset = .zero
            } completion: {
                finish()
            }
        }
    }

    private func finish() {
        for (id, controller) in videoControllers {
            if borrowed.contains(id) { controller.returnFromViewer() } else { controller.stop() }
        }
        MediaTransitionRegistry.shared.hiddenID = nil
        onClose()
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
                guard dragOffset != .zero || abs(value.translation.height) > abs(value.translation.width) else { return }
                dragOffset = value.translation
            }
            .onEnded { value in
                guard dragOffset != .zero else { return }
                if abs(value.translation.height) > 120 || abs(value.predictedEndTranslation.height) > 380 {
                    close()
                } else {
                    withAnimation(.snappyBounce) { dragOffset = .zero }
                }
            }
    }
    #endif
}

private struct ClipPage: View {
    let file: FileRef
    let still: VisualMedia
    @Environment(\.mediaLoader) private var loader
    @State private var url: URL?

    var body: some View {
        ZStack {
            RemoteImage(file: still.still, preview: still.preview, priority: .preview, contentMode: .fit)
            if let url { LoopingVideoView(url: url, fills: false) }
        }
        .aspectRatio(CGFloat(still.size.aspectRatio), contentMode: .fit)
        .task { url = await loader.url(for: file, priority: .playback) }
    }
}

/// A video page: the still until the player has a frame, then the player. The chrome is the
/// viewer's (`VideoChrome`, shared with the feed).
private struct VideoPage: View {
    let item: VisualMedia
    let file: FileRef
    let controller: InlineVideoController
    /// Handed over by a feed tile: it's already playing (or paused) where the reader left it.
    let isBorrowed: Bool
    let isCurrent: Bool

    @Environment(\.mediaLoader) private var loader

    var body: some View {
        ZStack {
            RemoteImage(file: item.still, preview: item.preview, priority: .preview, contentMode: .fit)
            if let player = controller.player {
                surface(for: player)
                    .opacity(controller.isReadyForDisplay ? 1 : 0)
            }
        }
        .aspectRatio(CGFloat(item.size.aspectRatio), contentMode: .fit)
        .onAppear { if isCurrent { start() } }
        .onChange(of: isCurrent) { _, current in current ? start() : controller.pause() }
    }

    @ViewBuilder private func surface(for player: AVPlayer) -> some View {
        let onReady: (Bool) -> Void = { ready in
            withAnimation(.easeOut(duration: 0.2)) { controller.isReadyForDisplay = ready }
        }
        #if os(iOS)
        InlinePlayerSurface(player: player, fills: false, external: controller.external, onReadyForDisplay: onReady)
            .allowsHitTesting(false)
        #else
        PlayerSurface(player: player, fills: false, onReadyForDisplay: onReady)
            .allowsHitTesting(false)
        #endif
    }

    private func start() {
        // A borrowed video carries on as it was; anything else starts with sound, like Telegram.
        if isBorrowed, controller.player != nil { return }
        controller.play(file: file, mimeType: "video/mp4", loader: loader)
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
    /// Presents the viewer: full screen on iOS (it animates itself in and out of the tapped
    /// tile), a sheet on the Mac.
    func mediaViewer(_ request: Binding<MediaViewerRequest?>) -> some View {
        modifier(MediaViewerPresenter(request: request))
    }
}

private struct MediaViewerPresenter: ViewModifier {
    @Binding var request: MediaViewerRequest?
    /// What's presented; changed without animation (the viewer does its own).
    @State private var shown: MediaViewerRequest?

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .fullScreenCover(item: $shown) { request in
                MediaViewer(media: request.media, startIndex: request.index, onClose: dismissNow)
                    .presentationBackground(.clear)
            }
            .onChange(of: request?.id) { _, _ in
                withoutAnimation { shown = request }
            }
        #else
        content.sheet(item: $request) { request in
            MediaViewer(media: request.media, startIndex: request.index, onClose: { self.request = nil })
        }
        #endif
    }

    private func dismissNow() {
        withoutAnimation {
            shown = nil
            request = nil
        }
    }

    private func withoutAnimation(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }
}
