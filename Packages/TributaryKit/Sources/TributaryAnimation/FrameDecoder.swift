import CoreGraphics
import Foundation

/// Produces the frames of an animation. Implementations are used from one thread at a time.
public protocol FrameDecoder: AnyObject {
    var frameCount: Int { get }
    /// Seconds per frame.
    var frameDuration: Double { get }
    /// Draws frame `index` into the canvas. Sequential indices are the fast path.
    func render(frame index: Int, into canvas: FrameCanvas) -> Bool
}

/// A premultiplied BGRA bitmap a decoder draws into; snapshots become `CGImage`s for layers.
public final class FrameCanvas {
    public let width: Int
    public let height: Int
    let context: CGContext

    public init?(width: Int, height: Int) {
        guard width > 0, height > 0,
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        self.width = width
        self.height = height
        self.context = context
    }

    public var data: UnsafeMutableRawPointer { context.data! }
    public var bytesPerRow: Int { context.bytesPerRow }

    public func clear() {
        memset(context.data, 0, bytesPerRow * height)
    }

    public func makeImage() -> CGImage? {
        context.makeImage()
    }
}

/// Decoder factories for the formats Telegram uses.
public enum AnimationDecoders {
    /// Whether WebM/VP9 (video sticker) decoding was compiled in (see scripts/build-libvpx.sh).
    public static var supportsVideoStickers: Bool {
        #if TRIBUTARY_VPX
        true
        #else
        false
        #endif
    }

    /// Telegram .tgs: gzipped Lottie JSON.
    public static func lottie(tgsAt url: URL, cacheKey: String) -> FrameDecoder? {
        guard let data = try? Data(contentsOf: url), let json = Gzip.inflate(data) else { return nil }
        return LottieFrameDecoder(json: json, cacheKey: cacheKey)
    }

    public static func webm(at url: URL) -> FrameDecoder? {
        #if TRIBUTARY_VPX
        guard let data = try? Data(contentsOf: url) else { return nil }
        return WebMFrameDecoder(data: data)
        #else
        return nil
        #endif
    }
}
