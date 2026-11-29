import Foundation

/// Runs `operation` and returns its result, or `nil` once `timeout` passes, whichever comes first.
///
/// Unlike racing a sleep inside a task group (the group still waits for *every* child before it
/// returns, so a slow operation that ignores cancellation stretches the "timeout" to its own
/// duration), this returns the moment either side finishes. The losing side is cancelled and its
/// result dropped; work that ignores cancellation finishes in the background, unobserved.
public func withDeadline<T: Sendable>(
    _ timeout: Duration, _ operation: @escaping @Sendable () async -> T?
) async -> T? {
    let race = DeadlineRace<T>()
    return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            race.start(continuation)
            race.add(Task {
                let value = await operation()
                race.finish(value)
            })
            race.add(Task {
                try? await Task.sleep(for: timeout)
                race.finish(nil)
            })
        }
    } onCancel: {
        race.finish(nil)
    }
}

private final class DeadlineRace<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?
    private var tasks: [Task<Void, Never>] = []
    private var result: T??

    func start(_ continuation: CheckedContinuation<T?, Never>) {
        let early: T?? = lock.withLock {
            if let result { return result }
            self.continuation = continuation
            return nil
        }
        // Cancelled before it started.
        if let early { continuation.resume(returning: early) }
    }

    func add(_ task: Task<Void, Never>) {
        let finished = lock.withLock {
            if result != nil { return true }
            tasks.append(task)
            return false
        }
        if finished { task.cancel() }
    }

    func finish(_ value: T?) {
        let (continuation, tasks): (CheckedContinuation<T?, Never>?, [Task<Void, Never>]) = lock.withLock {
            guard result == nil else { return (nil, []) }
            result = .some(value)
            defer { self.continuation = nil; self.tasks = [] }
            return (self.continuation, self.tasks)
        }
        for task in tasks { task.cancel() }
        continuation?.resume(returning: value)
    }
}
