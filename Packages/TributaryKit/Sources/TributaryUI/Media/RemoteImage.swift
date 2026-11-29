import SwiftUI
import TributaryDesignSystem
import TributaryModel

/// Shows Telegram's blurred inline preview immediately, then the real image.
///
/// Images already on disk are decoded right away and appear without a fade, so a relaunch shows
/// the feed as it was instead of a wave of placeholders resolving. Only images that actually had
/// to be downloaded cross-fade in.
public struct RemoteImage: View {
    private let file: FileRef?
    private let preview: Data?
    private let priority: MediaLoader.Priority
    private let maxPixelSize: CGFloat
    private let contentMode: ContentMode
    /// Stickers and reaction icons have no frame to fill: they show nothing until loaded.
    private let showsPlaceholder: Bool

    @Environment(\.mediaLoader) private var loader
    /// The decoded image and the file it belongs to: a view whose file changes (a reused avatar
    /// slot) must never keep showing the previous file's picture.
    @State private var loaded: (key: String, image: DecodedImage)?

    public init(
        file: FileRef?, preview: Data?, priority: MediaLoader.Priority = .preview,
        maxPixelSize: CGFloat = 1400, contentMode: ContentMode = .fill, showsPlaceholder: Bool = true
    ) {
        self.showsPlaceholder = showsPlaceholder
        self.file = file
        self.preview = preview
        self.priority = priority
        self.maxPixelSize = maxPixelSize
        self.contentMode = contentMode
    }

    /// An already-decoded image for this file, if the memory cache has one.
    private var cachedImage: DecodedImage? {
        guard let file, let url = loader.cachedURL(file) else { return nil }
        return ImagePipeline.cached(url: url, maxPixelSize: maxPixelSize)
    }

    private var image: DecodedImage? {
        guard let loaded, loaded.key == file?.cacheKey else { return nil }
        return loaded.image
    }

    public var body: some View {
        let shown = image ?? cachedImage
        Color.clear
            .overlay {
                ZStack {
                    if shown == nil {
                        if let preview, let decoded = ImagePipeline.decodePreview(preview) {
                            decoded.image
                                .resizable()
                                .aspectRatio(contentMode: contentMode)
                                .blur(radius: 14, opaque: true)
                        } else if showsPlaceholder {
                            Rectangle().fill(.quaternary).shimmering()
                        }
                    }
                    if let shown {
                        shown.image
                            .resizable()
                            .aspectRatio(contentMode: contentMode)
                    }
                }
            }
            .clipped()
            .task(id: file?.cacheKey) {
                guard let file, cachedImage == nil else { return }
                let key = file.cacheKey
                // On disk already: decode and swap in without animation.
                if let url = loader.cachedURL(file) {
                    let decoded = await ImagePipeline.decode(url: url, maxPixelSize: maxPixelSize)
                    if !Task.isCancelled { loaded = decoded.map { (key: key, image: $0) } }
                    return
                }
                guard let url = await loader.url(for: file, priority: priority) else { return }
                let decoded = await ImagePipeline.decode(url: url, maxPixelSize: maxPixelSize)
                guard !Task.isCancelled, let decoded else { return }
                withAnimation(.easeOut(duration: 0.25)) { loaded = (key: key, image: decoded) }
            }
    }
}
