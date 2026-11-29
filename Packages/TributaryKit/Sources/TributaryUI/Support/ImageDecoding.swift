import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// Immutable decoded bitmap that can cross actors.
public final class DecodedImage: @unchecked Sendable {
    public let cgImage: CGImage
    init(_ cgImage: CGImage) { self.cgImage = cgImage }

    public var image: Image { Image(decorative: cgImage, scale: 1) }
    public var aspectRatio: CGFloat { CGFloat(cgImage.width) / max(CGFloat(cgImage.height), 1) }
}

/// Decodes and downsamples images with ImageIO, caching the results in memory.
public enum ImagePipeline {
    private static let cache: NSCache<NSString, DecodedImage> = {
        let cache = NSCache<NSString, DecodedImage>()
        cache.totalCostLimit = 160 * 1024 * 1024
        return cache
    }()

    public static func cached(_ key: String) -> DecodedImage? {
        cache.object(forKey: key as NSString)
    }

    public static func store(_ image: CGImage, forKey key: String) -> DecodedImage {
        let decoded = DecodedImage(image)
        cache.setObject(decoded, forKey: key as NSString, cost: image.bytesPerRow * image.height)
        return decoded
    }

    public static func cached(url: URL, maxPixelSize: CGFloat) -> DecodedImage? {
        cached("\(url.path)#\(Int(maxPixelSize))")
    }

    public static func decode(url: URL, maxPixelSize: CGFloat) async -> DecodedImage? {
        let key = "\(url.path)#\(Int(maxPixelSize))"
        if let hit = cached(key) { return hit }
        let decoded = await Task.detached(priority: .userInitiated) { () -> DecodedImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return thumbnail(from: source, maxPixelSize: maxPixelSize)
        }.value
        if let decoded { cache.setObject(decoded, forKey: key as NSString, cost: decoded.cgImage.bytesPerRow * decoded.cgImage.height) }
        return decoded
    }

    /// Telegram's inline minithumbnails are ~40px JPEGs; decoding them synchronously is cheap.
    public static func decodePreview(_ data: Data) -> DecodedImage? {
        let key = "preview#\(data.hashValue)#\(data.count)"
        if let hit = cached(key) { return hit }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let decoded = DecodedImage(image)
        cache.setObject(decoded, forKey: key as NSString, cost: data.count * 4)
        return decoded
    }

    private static func thumbnail(from source: CGImageSource, maxPixelSize: CGFloat) -> DecodedImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return DecodedImage(image)
    }
}
