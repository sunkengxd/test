import CoreGraphics
import Foundation
import TributaryModel

/// One animation at one pixel size, shared by every view that shows it: ten copies of the same
/// emoji decode once and stay in sync, the way Telegram does it.
///
/// Small animations (emoji, reactions) keep every frame after the first loop. Large ones (stickers)
/// keep a short window of upcoming frames decoded in the background.
public final class SharedAnimation: @unchecked Sendable {
    public let key: String
    public let frameCount: Int
    public let frameDuration: Double
    public let pixelWidth: Int
    public let pixelHeight: Int
    /// Approximate memory held, for the store's cost accounting.
    public let estimatedCost: Int
    /// Looping animations wrap around; one-shots (reaction effects) stop on their last frame.
    public let loops: Bool

    private let decoder: FrameDecoder
    private let canvas: FrameCanvas
    private let keepsAllFrames: Bool
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var frames: [Int: CGImage] = [:]
    private var wanted: Set<Int> = []
    private var isDecoding = false

    private static let lookahead = 4
    /// Animations whose full frame set is under this many bytes are cached whole.
    private static let fullCacheLimit = 6 * 1024 * 1024
    private static let workQueue = DispatchQueue(label: "app.tributary.animation", qos: .userInitiated, attributes: .concurrent)

    // Playback position, touched only by the clock on the main thread.
    @MainActor var currentIndex = 0
    @MainActor var elapsed: Double = 0
    @MainActor let viewers = NSHashTable<AnimationLayerView>.weakObjects()

    init?(key: String, decoder: FrameDecoder, pixelWidth: Int, pixelHeight: Int, loops: Bool = true) {
        guard decoder.frameCount > 0, let canvas = FrameCanvas(width: pixelWidth, height: pixelHeight) else { return nil }
        self.key = key
        self.decoder = decoder
        self.canvas = canvas
        self.frameCount = decoder.frameCount
        self.frameDuration = max(decoder.frameDuration, 1.0 / 60)
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.loops = loops
        let frameBytes = pixelWidth * pixelHeight * 4
        self.keepsAllFrames = frameBytes * frameCount <= Self.fullCacheLimit
        self.estimatedCost = frameBytes * (keepsAllFrames ? frameCount : Self.lookahead + 1)
        self.queue = DispatchQueue(label: "app.tributary.animation.\(key)", target: Self.workQueue)
    }

    /// Decodes the first frame synchronously (call off the main thread).
    func prepareFirstFrame() {
        if let image = renderFrame(0) { lock.withLock { frames[0] = image } }
    }

    public func image(at index: Int) -> CGImage? {
        lock.withLock { frames[index] }
    }

    public var firstFrame: CGImage? { image(at: 0) }

    /// Asks for the frames after `index` to be ready ahead of time.
    func prefetch(after index: Int) {
        let upcoming = (1...Self.lookahead).map { (index + $0) % frameCount }
        let shouldStart: Bool = lock.withLock {
            if !keepsAllFrames {
                let keep = Set(upcoming + [index])
                frames = frames.filter { keep.contains($0.key) || $0.key == 0 }
            }
            for frame in upcoming where frames[frame] == nil { wanted.insert(frame) }
            guard !isDecoding, !wanted.isEmpty else { return false }
            isDecoding = true
            return true
        }
        if shouldStart { queue.async { [weak self] in self?.drain() } }
    }

    private func drain() {
        while true {
            // Decode in ascending order: sequential is the fast path for VP9.
            let next: Int? = lock.withLock {
                guard let frame = wanted.min() else {
                    isDecoding = false
                    return nil
                }
                wanted.remove(frame)
                return frame
            }
            guard let next else { return }
            let started = DispatchTime.now().uptimeNanoseconds
            if let image = renderFrame(next) { lock.withLock { frames[next] = image } }
            let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            if milliseconds > frameDuration * 1000 {
                slowFrames += 1
                if slowFrames == 1 || slowFrames % 30 == 0 {
                    // Suspected for large video stickers: decoding can't keep up, so playback stalls.
                    AuditLog.logger.notice("[sticker-decode] \(self.key, privacy: .public): frame \(next) took \(String(format: "%.1f", milliseconds), privacy: .public) ms, budget \(String(format: "%.1f", self.frameDuration * 1000), privacy: .public) ms (\(self.slowFrames) slow so far, caches all frames: \(self.keepsAllFrames))")
                }
            }
        }
    }

    /// Audit: frames that took longer to decode than they're shown for (touched on `queue` only).
    private var slowFrames = 0

    private func renderFrame(_ index: Int) -> CGImage? {
        guard decoder.render(frame: index, into: canvas) else { return nil }
        return canvas.makeImage()
    }

    enum Step {
        case unchanged
        case frame(CGImage)
        /// A one-shot reached its end.
        case finished
    }

    /// Moves playback forward. Stalls rather than skipping when the next frame isn't decoded yet.
    @MainActor func advance(by delta: Double) -> Step {
        guard frameCount > 1 else { return loops ? .unchanged : .finished }
        elapsed += delta
        guard elapsed >= frameDuration else { return .unchanged }
        if !loops, currentIndex == frameCount - 1 { return .finished }
        let next = (currentIndex + 1) % frameCount
        guard let image = image(at: next) else {
            elapsed = frameDuration
            prefetch(after: currentIndex)
            return .unchanged
        }
        elapsed -= frameDuration
        if elapsed > frameDuration { elapsed = 0 } // don't race to catch up after a hitch
        currentIndex = next
        if loops || next < frameCount - 1 { prefetch(after: next) }
        return .frame(image)
    }

    @MainActor var currentImage: CGImage? {
        image(at: currentIndex) ?? firstFrame
    }
}
