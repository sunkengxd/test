import CoreGraphics
import Foundation
import TributaryModel

/// Gets images ready before they're on screen: downloads what's missing (low priority) and decodes
/// what's on disk into the memory cache, at the exact sizes the feed draws them, so scrolling and
/// relaunching show finished images instead of placeholders.
public enum MediaPrefetcher {
    /// Must match the sizes `PostCard` asks `RemoteImage`/`AvatarView` for.
    static let mediaPixels: CGFloat = 1400
    static let avatarPixels: CGFloat = 38 * 3

    static func images(in posts: [Post]) -> [(FileRef, CGFloat)] {
        posts.flatMap { post -> [(FileRef, CGFloat)] in
            var files: [(FileRef, CGFloat)] = []
            if let avatar = post.source.avatar.photo { files.append((avatar, avatarPixels)) }
            for item in post.media.prefix(4) {
                if let still = item.still { files.append((still, mediaPixels)) }
            }
            return files
        }
    }

    /// Downloads missing images and warms the decode cache for the given posts.
    public static func prefetch(_ posts: [Post], loader: MediaLoader) {
        let files = images(in: posts)
        loader.prefetch(files.filter { loader.cachedURL($0.0) == nil }.map(\.0))
        Task.detached(priority: .utility) { await warm(files, loader: loader) }
    }

    /// Decodes images already on disk, giving up after `timeout` (used before the first frame).
    public static func warm(_ posts: [Post], loader: MediaLoader, timeout: Duration) async {
        let files = images(in: posts)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await warm(files, loader: loader) }
            group.addTask { try? await Task.sleep(for: timeout) }
            await group.next()
            group.cancelAll()
        }
    }

    private static func warm(_ files: [(FileRef, CGFloat)], loader: MediaLoader) async {
        await withTaskGroup(of: Void.self) { group in
            for (file, pixels) in files {
                guard let url = loader.cachedURL(file), ImagePipeline.cached(url: url, maxPixelSize: pixels) == nil else { continue }
                group.addTask { _ = await ImagePipeline.decode(url: url, maxPixelSize: pixels) }
            }
        }
    }
}
