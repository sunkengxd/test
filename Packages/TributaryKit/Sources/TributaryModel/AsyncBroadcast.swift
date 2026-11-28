import Foundation

/// Fan-out for AsyncStreams: every `stream()` subscriber receives every value yielded afterwards.
/// Optionally replays the latest value to new subscribers.
public final class AsyncBroadcast<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<Value>.Continuation] = [:]
    private var latest: Value?
    private let replaysLatest: Bool

    public init(replaysLatest: Bool = false, initial: Value? = nil) {
        self.replaysLatest = replaysLatest
        self.latest = initial
    }

    public var currentValue: Value? {
        lock.withLock { latest }
    }

    public func yield(_ value: Value) {
        let targets = lock.withLock {
            if replaysLatest { latest = value }
            return Array(continuations.values)
        }
        for continuation in targets { continuation.yield(value) }
    }

    public func stream(bufferingPolicy: AsyncStream<Value>.Continuation.BufferingPolicy = .unbounded) -> AsyncStream<Value> {
        AsyncStream(bufferingPolicy: bufferingPolicy) { continuation in
            let id = UUID()
            let replay: Value? = lock.withLock {
                continuations[id] = continuation
                return replaysLatest ? latest : nil
            }
            if let replay { continuation.yield(replay) }
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                _ = self.lock.withLock { self.continuations.removeValue(forKey: id) }
            }
        }
    }
}
