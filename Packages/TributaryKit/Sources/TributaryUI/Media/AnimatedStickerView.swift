import SwiftUI
import TributaryAnimation
import TributaryModel

/// Loads the shared animation for a sticker or custom emoji at a given pixel size.
enum StickerAnimationLoader {
    /// Sizes are bucketed so nearby sizes share one decoded animation.
    static func pixelSize(for points: CGFloat, scale: CGFloat) -> Int {
        let pixels = Int((points * scale).rounded(.up))
        return max(16, (pixels + 15) / 16 * 16)
    }

    static func animation(for sticker: StickerMedia, pixels: Int, loader: MediaLoader) async -> SharedAnimation? {
        switch sticker.animation {
        case .lottie(let file):
            guard let url = await loader.url(for: file, priority: .preview) else { return nil }
            let key = "tgs-\(file.cacheKey)"
            return await AnimationStore.shared.animation(key: key, pixelWidth: pixels, pixelHeight: pixels) {
                AnimationDecoders.lottie(tgsAt: url, cacheKey: key)
            }
        case .video(let file):
            guard let url = await loader.url(for: file, priority: .preview) else { return nil }
            return await AnimationStore.shared.animation(key: "webm-\(file.cacheKey)", pixelWidth: pixels, pixelHeight: pixels) {
                AnimationDecoders.webm(at: url)
            }
        case nil:
            return nil
        }
    }

    /// A private, play-once instance (reaction activate/effect animations).
    static func oneShot(for sticker: StickerMedia, pixels: Int, loader: MediaLoader) async -> SharedAnimation? {
        switch sticker.animation {
        case .lottie(let file):
            guard let url = await loader.url(for: file, priority: .full) else {
                // A cancelled load (the view went away) isn't a failure.
                if !Task.isCancelled {
                    // A cancelled load (the view went away) isn't a failure.
                if !Task.isCancelled {
                    AnimationLog.logger.error("One-shot: download failed for file \(file.cacheKey, privacy: .public)")
                }
                }
                return nil
            }
            let key = "tgs-\(file.cacheKey)"
            return await AnimationStore.shared.oneShot(pixelWidth: pixels, pixelHeight: pixels) {
                AnimationDecoders.lottie(tgsAt: url, cacheKey: key)
            }
        case .video(let file):
            guard let url = await loader.url(for: file, priority: .full) else {
                AnimationLog.logger.error("One-shot: download failed for file \(file.cacheKey, privacy: .public)")
                return nil
            }
            return await AnimationStore.shared.oneShot(pixelWidth: pixels, pixelHeight: pixels) {
                AnimationDecoders.webm(at: url)
            }
        case nil:
            AnimationLog.logger.error("One-shot: sticker \(sticker.emoji, privacy: .public) has no animation")
            return nil
        }
    }
}

extension StickerAnimationLoader {
    /// The last frame of an animation as a still image, rendered from the animation itself (so a
    /// reaction icon looks exactly like the end of its animation, with no visible swap).
    static func lastFrame(of sticker: StickerMedia, pixels: Int, loader: MediaLoader) async -> DecodedImage? {
        let file: FileRef
        let isLottie: Bool
        switch sticker.animation {
        case .lottie(let lottie): file = lottie; isLottie = true
        case .video(let video): file = video; isLottie = false
        case nil: return nil
        }
        let key = "last-frame-\(file.cacheKey)@\(pixels)"
        if let cached = ImagePipeline.cached(key) { return cached }
        guard let url = await loader.url(for: file, priority: .preview) else { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            let decoder = isLottie ? AnimationDecoders.lottie(tgsAt: url, cacheKey: "tgs-\(file.cacheKey)")
                                   : AnimationDecoders.webm(at: url)
            guard let decoder, let canvas = FrameCanvas(width: pixels, height: pixels),
                  decoder.render(frame: decoder.frameCount - 1, into: canvas) else { return nil }
            return canvas.makeImage()
        }.value
        return image.map { ImagePipeline.store($0, forKey: key) }
    }
}

/// Plays an animation that's already loaded and decoded (see `StickerAnimationLoader.prepareOneShot`).
struct PreparedOneShotView: View {
    let animation: SharedAnimation
    let onFinished: () -> Void

    var body: some View {
        AnimationLayer(animation: animation, isPlaying: true, onFinished: onFinished)
    }
}

extension StickerAnimationLoader {
    /// Loads and decodes a one-shot, giving up after `timeout` so callers can fall back to something
    /// already on screen instead of showing a blank while a file downloads.
    static func prepareOneShot(for sticker: StickerMedia, points: CGFloat, scale: CGFloat,
                               loader: MediaLoader, timeout: Duration) async -> SharedAnimation? {
        let pixels = pixelSize(for: points, scale: scale)
        return await withTaskGroup(of: SharedAnimation?.self) { group in
            group.addTask { await oneShot(for: sticker, pixels: pixels, loader: loader) }
            group.addTask { try? await Task.sleep(for: timeout); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

/// Plays a sticker animation once from the start, then reports back (or reports right away if it
/// can't be loaded, so callers never wait forever).
struct OneShotStickerView: View {
    let sticker: StickerMedia
    let onFinished: () -> Void

    @Environment(\.mediaLoader) private var loader
    @Environment(\.displayScale) private var displayScale
    @State private var animation: SharedAnimation?
    @State private var side: CGFloat = 0

    var body: some View {
        AnimationLayer(animation: animation, isPlaying: true, onFinished: onFinished)
            .onGeometryChange(for: CGFloat.self) { min($0.size.width, $0.size.height) } action: { side = $0 }
            .task(id: side > 0) {
                guard side > 0, animation == nil else { return }
                let pixels = StickerAnimationLoader.pixelSize(for: side, scale: displayScale)
                if let loaded = await StickerAnimationLoader.oneShot(for: sticker, pixels: pixels, loader: loader) {
                    animation = loaded
                } else {
                    onFinished()
                }
            }
    }
}

/// Stickers, custom emoji and reactions. Animated ones run on the shared animation clock (and stay
/// on their first frame when the playback policy says so); static ones show their image.
public struct AnimatedStickerView: View {
    private let sticker: StickerMedia

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @Environment(\.displayScale) private var displayScale
    @State private var animation: SharedAnimation?
    @State private var side: CGFloat = 0

    public init(sticker: StickerMedia) {
        self.sticker = sticker
    }

    private var pixels: Int { StickerAnimationLoader.pixelSize(for: side, scale: displayScale) }

    public var body: some View {
        ZStack {
            if animation == nil {
                if let still = sticker.still {
                    RemoteImage(file: still, preview: nil, priority: .preview,
                                maxPixelSize: CGFloat(max(pixels, 64)), contentMode: .fit,
                                showsPlaceholder: false)
                } else {
                    Text(sticker.emoji).font(.system(size: max(side * 0.8, 8))).minimumScaleFactor(0.1)
                }
            }
            AnimationLayer(animation: animation, isPlaying: policy.canAnimateStickers)
        }
        .onGeometryChange(for: CGFloat.self) { min($0.size.width, $0.size.height) } action: { side = $0 }
        .task(id: "\(sticker.hashValue)-\(pixels)") {
            guard side > 0, sticker.animation != nil else { return }
            animation = await StickerAnimationLoader.animation(for: sticker, pixels: pixels, loader: loader)
        }
        .accessibilityLabel("\(sticker.emoji) sticker")
    }
}

/// Hosts an `AnimationLayerView` in SwiftUI.
struct AnimationLayer {
    let animation: SharedAnimation?
    let isPlaying: Bool
    var onFinished: (() -> Void)? = nil
}

#if os(iOS)
extension AnimationLayer: UIViewRepresentable {
    func makeUIView(context: Context) -> AnimationLayerView { AnimationLayerView(frame: .zero) }
    func updateUIView(_ view: AnimationLayerView, context: Context) {
        view.onFinished = onFinished
        view.isPlaying = isPlaying
        view.animation = animation
    }
}
#else
extension AnimationLayer: NSViewRepresentable {
    func makeNSView(context: Context) -> AnimationLayerView { AnimationLayerView(frame: .zero) }
    func updateNSView(_ view: AnimationLayerView, context: Context) {
        view.onFinished = onFinished
        view.isPlaying = isPlaying
        view.animation = animation
    }
}
#endif
