import Foundation
import RLottie

/// Renders Lottie (Telegram .tgs) animations with rlottie: thread-safe, fast enough to render many
/// small emoji, with random access to any frame.
public final class LottieFrameDecoder: FrameDecoder {
    private let animation: OpaquePointer
    public let frameCount: Int
    public let frameDuration: Double

    /// `json` is the (already gunzipped) Lottie document; `cacheKey` lets rlottie share parsed models.
    public init?(json: Data, cacheKey: String) {
        var terminated = json
        terminated.append(0)
        guard let animation = terminated.withUnsafeBytes({ buffer -> OpaquePointer? in
            let base = buffer.baseAddress!.assumingMemoryBound(to: CChar.self)
            return lottie_animation_from_data(base, cacheKey, "")
        }) else { return nil }

        let frames = lottie_animation_get_totalframe(animation)
        let rate = lottie_animation_get_framerate(animation)
        guard frames > 0, rate > 0 else {
            lottie_animation_destroy(animation)
            return nil
        }
        self.animation = animation
        self.frameCount = Int(frames)
        self.frameDuration = 1 / rate
    }

    deinit {
        lottie_animation_destroy(animation)
    }

    public func render(frame index: Int, into canvas: FrameCanvas) -> Bool {
        canvas.clear()
        // rlottie writes premultiplied ARGB32 in host byte order (BGRA in memory), matching the canvas.
        lottie_animation_render(
            animation, index % frameCount,
            canvas.data.assumingMemoryBound(to: UInt32.self),
            canvas.width, canvas.height, canvas.bytesPerRow
        )
        return true
    }
}
