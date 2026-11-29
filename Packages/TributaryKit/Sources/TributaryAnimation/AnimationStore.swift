import Foundation

/// Process-wide cache of decoded animations, keyed by source and pixel size.
public final class AnimationStore: @unchecked Sendable {
    public static let shared = AnimationStore()

    private let cache: NSCache<NSString, SharedAnimation> = {
        let cache = NSCache<NSString, SharedAnimation>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()
    private let lock = NSLock()
    private var inFlight: [String: Task<SharedAnimation?, Never>] = [:]

    /// A private animation that plays once from the start (reaction effects). Not cached: each
    /// play needs its own playback position.
    public func oneShot(
        pixelWidth: Int, pixelHeight: Int, makeDecoder: @escaping @Sendable () -> FrameDecoder?
    ) async -> SharedAnimation? {
        await Task.detached(priority: .userInitiated) { () -> SharedAnimation? in
            guard let decoder = makeDecoder(),
                  let animation = SharedAnimation(key: "oneshot-\(UUID().uuidString)", decoder: decoder,
                                                  pixelWidth: pixelWidth, pixelHeight: pixelHeight, loops: false)
            else { return nil }
            animation.prepareFirstFrame()
            animation.prefetch(after: 0)
            return animation
        }.value
    }

    /// Returns the shared animation for `key`, creating it with `makeDecoder` (run in the
    /// background) when needed. The first frame is ready when this returns.
    public func animation(
        key: String, pixelWidth: Int, pixelHeight: Int,
        makeDecoder: @escaping @Sendable () -> FrameDecoder?
    ) async -> SharedAnimation? {
        let fullKey = "\(key)@\(pixelWidth)x\(pixelHeight)"
        if let cached = cache.object(forKey: fullKey as NSString) { return cached }

        let task: Task<SharedAnimation?, Never> = lock.withLock {
            if let existing = inFlight[fullKey] { return existing }
            let task = Task.detached(priority: .userInitiated) { () -> SharedAnimation? in
                guard let decoder = makeDecoder(),
                      let animation = SharedAnimation(key: fullKey, decoder: decoder, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
                else { return nil }
                animation.prepareFirstFrame()
                return animation
            }
            inFlight[fullKey] = task
            return task
        }
        let animation = await task.value
        lock.withLock { inFlight[fullKey] = nil }
        if let animation { cache.setObject(animation, forKey: fullKey as NSString, cost: animation.estimatedCost) }
        return animation
    }
}
